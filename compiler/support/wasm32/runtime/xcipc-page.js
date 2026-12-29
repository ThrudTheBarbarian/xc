// xcc runtime: IPC on the web transport, the page's broker (#1792).
//
// The broker of IPCWeb.xc and the loader's `xcipc` package for a browser: a
// page includes this script (xccIpcHost) alongside its program, and serves
// and starts the workers the program connects to. It owns the services, the
// connections (a MessageChannel pair each, postMessage with the frame's
// ArrayBuffer and the SharedBuffers' buffers, all transferable
// ArrayBuffers) and it reads and writes each program's linear memory itself.
//
// A program — the page's own program, or a worker program this broker
// started — reaches the broker through a control block in shared memory
// ({ ctl, hub, argv } in its boot: the xccIpc message) and a
// BroadcastChannel named by `hub`; the program's memory reaches the broker
// as a message from the worker to its creator.
//
//   xccIpcHost.declare({ service, url, kind, worker, origin, argv, hash, restart })
//     "worker": a same-origin Web Worker whose script is `url` (the worker
//       program's loader .js).
//     "iframe": a page at `url` on another origin that loads this script too
//       and calls xccIpcHost.serveParent(): the worker program's script is
//       `worker` (relative to `url`). The iframe's own broker runs the
//       worker program and is the broker for its memory; this page's broker
//       asks it to start and connect it, and a connection between a client
//       here and that worker is a pair of MessagePorts transferred across
//       (a SharedArrayBuffer cannot cross origins, so a connection's frames
//       and buffers are transferred ArrayBuffers).
//     `origin` overrides the origin reported for a "worker" (default: its
//     URL's); `hash` is its script's integrity ("sha256-<base64>" or 64
//     hex digits), else the script is fetched and hashed (unknown if that
//     fails); `argv` are the program's arguments after its name; `restart`
//     (default true) starts the worker on a connect when it is not running.
//   xccIpcHost.attach({ script, argv }) -> Promise<{ ipc, memory }>
//     attaches the page's own program as a client: `ipc` goes to its worker
//     as the boot's xccIpc; `memory(m)` is called with the program's shared
//     memory when the worker sends it. `script` is the URL of its loader
//     .js, hashed as its identity when given.
//   xccIpcHost.serveParent()
//     in an iframe: this page's broker serves the parent page's broker
//     (xccIpcHello, xccIpcSpawn, xccIpcConnect).
//   xccIpcHost.onExit = (service, code) => {}   called when a worker
//     program exits or crashes (optional).
//
// Identity of a program is its origin and its script's SHA-256 (as in
// xcipc-node.js, the Node rig).
(function () {
  'use strict';

  const OP = { LISTEN: 1, ACCEPT: 2, CONNECT: 3, SEND: 4, RECV: 5, TAKE: 6, DROP: 7, CLOSE: 8,
               PEER: 9, SELF: 10, SHB_NEW: 11, SHB_PUT: 12, SHB_GET: 13, SHB_FREE: 14, EXIT: 15 };
  const ERR_NOT_INSTALLED = 3;                  // IPCError.notInstalled()

  const COI_MSG = 'a worker on the web needs a cross-origin isolated page: serve it with the headers ' +
    'Cross-Origin-Opener-Policy: same-origin and Cross-Origin-Embedder-Policy: require-corp; ' +
    "a worker in the program's own process works without them " +
    '(https://compile-xc.org/compiler/api/ipc/#a-worker-on-the-web)';

  const dec = new TextDecoder();
  const enc = new TextEncoder();

  const hexOf = (bytes) => Array.from(new Uint8Array(bytes), (b) => b.toString(16).padStart(2, '0')).join('');

  // "sha256-<base64>" (an SRI integrity value) or 64 hex digits -> lowercase hex.
  function parseHash(h) {
    if (!h) return '';
    const s = String(h).trim();
    const m = /^sha256-(.+)$/i.exec(s);
    if (m) {
      try { const b = atob(m[1]); return hexOf(Uint8Array.from(b, (c) => c.charCodeAt(0))); }
      catch (e) { return ''; }
    }
    return /^[0-9a-fA-F]{64}$/.test(s) ? s.toLowerCase() : '';
  }

  const randId = () => hexOf(crypto.getRandomValues(new Uint8Array(12)));

  async function fetchHash(url) {
    try {
      const r = await fetch(url, { cache: 'no-store' });
      if (!r.ok) return '';
      return hexOf(await crypto.subtle.digest('SHA-256', await r.arrayBuffer()));
    } catch (e) { return ''; }
  }

  class Broker {
    constructor() {
      this.progs = new Map();
      this.services = new Map();
      this.decl = new Map();                    // service name -> spec
      this.pendingConnect = new Map();          // name -> [prog] awaiting a local listener
      this.starting = new Map();                // name -> Promise of its start
      this.remotes = new Map();                 // service name -> an iframe's broker
      this.pendingRemote = [];                  // far side: connects awaiting its worker's LISTEN
      this.remoteSpec = null;                   // far side: the worker program it runs
      this.nextProg = 0;
      this.nextConn = 0;
      this.bufId = 0;
      this.onExit = null;
      window.addEventListener('message', (e) => this._onWindow(e));
    }

    _requireCOI() {
      if (!globalThis.crossOriginIsolated) throw new Error('xcc: ' + COI_MSG);
    }

    declare(spec) {
      if (!spec || !spec.service || !spec.url)
        throw new Error('xccIpcHost.declare: service and url are required');
      this._requireCOI();
      const s = Object.assign({ kind: 'worker', restart: true }, spec);
      s.absUrl = new URL(s.url, location.href).href;
      let origin = '';
      try { origin = new URL(s.absUrl).origin; } catch (e) {}
      s.originStr = s.origin || origin;
      this.decl.set(s.service, s);
    }

    async attach(o = {}) {
      this._requireCOI();
      const id = ++this.nextProg;
      const ctlSab = new SharedArrayBuffer(64);
      const ctl = new Int32Array(ctlSab);
      const hub = 'xcc-ipc-' + randId();
      const hash = o.script ? await fetchHash(new URL(o.script, location.href).href) : '';
      const prog = {
        id, role: 'client', kind: 'page', service: null, entry: o.script || null,
        origin: location.origin, hash, ctl, ctlSab, hub, bc: null, memory: null, ready: false,
        listening: false, alive: true, worker: null, iframe: null, pool: [], poolTimer: 0,
        argv: o.argv || null, accepts: [], conns: new Map(), queues: new Map(), bufs: new Map(),
        nextHandle: 1,
      };
      this.progs.set(id, prog);
      this._listenChannel(prog);
      return {
        ipc: { ctl: ctlSab, hub, argv: prog.argv },
        memory: (m) => { if (prog.alive) { prog.memory = m; prog.ready = true; this._handle(prog); } },
      };
    }

    _listenChannel(prog) {
      const bc = new BroadcastChannel(prog.hub);
      prog.bc = bc;
      bc.onmessage = () => { if (prog.alive) this._handle(prog); };
    }

    // ── An iframe's broker (another origin) ────────────────────────────
    //
    // In an iframe page that loaded this script and called serveParent():
    // the parent's broker says what worker program to run and asks for
    // connections to it.
    serveParent() {
      this._requireCOI();
      if (globalThis.parent === globalThis)
        throw new Error('xccIpcHost.serveParent: only in an iframe');
      window.addEventListener('message', (e) => {
        if (e.source !== parent) return;
        const d = e.data;
        if (!d || typeof d !== 'object') return;
        if (d.xccIpcSpawn) {
          const s = d.xccIpcSpawn;
          let abs = '';
          try { abs = new URL(s.url, location.href).href; } catch (err) {}
          this.remoteSpec = { service: s.service, url: s.url, absUrl: abs, kind: 'worker',
                              originStr: location.origin, argv: s.argv || null,
                              restart: s.restart !== false, hash: s.hash || null };
        } else if (d.xccIpcConnect) {
          this._connectFromParent(d.xccIpcConnect);
        }
      });
      parent.postMessage({ xccIpcHello: 1 }, '*');
    }

    _connectFromParent(c) {
      const spec = this.remoteSpec;
      if (!spec || c.name !== spec.service) {
        parent.postMessage({ xccIpcConnected: { id: c.id, ok: false } }, '*');
        return;
      }
      const l = this.services.get(c.name);
      if (l && l.alive && l.listening) { this._makeRemoteConn(c, l); return; }
      if (spec.restart !== false || !spec.started) {
        spec.started = true;
        this.pendingRemote.push({ c });
        this._startService(spec);
      } else {
        parent.postMessage({ xccIpcConnected: { id: c.id, ok: false } }, '*');
      }
    }

    // A connection whose client end is in the parent page: the client's
    // port is transferred to the parent; this side keeps the worker's.
    _makeRemoteConn(c, worker) {
      const hw = worker.nextHandle++;
      const ch = new MessageChannel();
      const portFar = ch.port1, portTop = ch.port2;
      const conn = { id: ++this.nextConn,
                     ends: [{ prog: { remote: true, origin: c.origin || '', hash: c.hash || '', alive: true }, handle: 0 },
                            { prog: worker, handle: hw }],
                     ports: [null, portFar], closed: [false, false] };
      portFar.onmessage = (ev) => this._deliver(conn, 1, ev.data);
      worker.conns.set(hw, { conn, side: 1 });
      worker.accepts.push(hw);
      this._notify(worker);
      parent.postMessage({ xccIpcConnected: { id: c.id, ok: true, port: portTop, origin: worker.origin, hash: worker.hash } },
                         '*', [portTop]);
    }

    // The parent's broker: a declaration of kind "iframe" starts its page on
    // the first connect and asks it for the connection.
    _remoteConnect(spec, clientProg) {
      let r = this.remotes.get(spec.service);
      if (!r) {
        r = { spec, iframe: null, hello: false, queue: [], rpc: new Map(), nextRpc: 1, origin: '', workerAbs: '' };
        try {
          r.origin = new URL(spec.absUrl).origin;
          r.workerAbs = new URL(spec.worker || 'worker.js.js', spec.absUrl).href;
        } catch (e) {}
        this.remotes.set(spec.service, r);
      }
      const id = r.nextRpc++;
      r.rpc.set(id, { client: clientProg });
      const c = { id, name: spec.service, origin: clientProg.origin, hash: clientProg.hash };
      if (!r.iframe) {
        const f = document.createElement('iframe');
        f.setAttribute('allow', 'cross-origin-isolated');
        f.style.display = 'none';
        f.src = spec.absUrl;
        r.iframe = f;
        document.body.appendChild(f);
      }
      if (r.hello) this._remoteSend(r, { xccIpcConnect: c });
      else r.queue.push(c);
    }

    _remoteSend(r, msg) {
      try { r.iframe.contentWindow.postMessage(msg, r.origin); }
      catch (err) { this._remoteFailed(r, err); }
    }

    _remoteFailed(r, err) {
      console.error('xcipc: the worker page at ' + r.spec.absUrl + ' failed: ' + (err && err.message || err) +
                    ' (' + COI_MSG + ')');
      for (const c of r.queue) {
        const w = r.rpc.get(c.id);
        if (w) { r.rpc.delete(c.id); this._answer(w.client, -ERR_NOT_INSTALLED, 0); }
      }
      r.queue = [];
      for (const w of r.rpc.values()) this._answer(w.client, -ERR_NOT_INSTALLED, 0);
      r.rpc.clear();
    }

    _attachRemoteConn(clientProg, port, origin, hash) {
      const hc = clientProg.nextHandle++;
      const conn = { id: ++this.nextConn,
                     ends: [{ prog: clientProg, handle: hc },
                            { prog: { remote: true, origin: origin || '', hash: hash || '', alive: true }, handle: 0 }],
                     ports: [port, null], closed: [false, false] };
      port.onmessage = (ev) => this._deliver(conn, 0, ev.data);
      clientProg.conns.set(hc, { conn, side: 0 });
      this._answer(clientProg, hc, 0);
    }

    _onWindow(e) {
      const d = e.data;
      if (!d || typeof d !== 'object') return;
      for (const r of this.remotes.values()) {
        if (!r.iframe || r.iframe.contentWindow !== e.source) continue;
        if (d.xccIpcHello) {
          if (r.hello) return;
          r.hello = true;
          this._remoteSend(r, { xccIpcSpawn: { service: r.spec.service, url: r.workerAbs, argv: r.spec.argv || null,
                                               hash: r.spec.hash || null, restart: r.spec.restart !== false } });
          for (const c of r.queue) this._remoteSend(r, { xccIpcConnect: c });
          r.queue = [];
          return;
        }
        if (d.xccIpcConnected) {
          const c = d.xccIpcConnected;
          const w = r.rpc.get(c.id);
          if (!w) return;
          r.rpc.delete(c.id);
          if (!c.ok) { this._answer(w.client, -ERR_NOT_INSTALLED, 0); return; }
          this._attachRemoteConn(w.client, c.port, c.origin, c.hash);
          return;
        }
      }
    }

    // ── Programs ────────────────────────────────────────────────────────
    _handleMessage(prog, d) {
      if (d.xccIpcBoot !== undefined) {
        if (prog.alive) { prog.memory = d.xccIpcBoot.memory; prog.ready = true; this._handle(prog); }
        return;
      }
      if (!prog.alive) return;
      if (d.xccOut !== undefined) { (globalThis.xccOut || console.log)(d.xccOut); return; }
      if (d.xccLog !== undefined) {
        if (globalThis.xccLog) globalThis.xccLog(d.xccLog, d.lvl);
        else (d.lvl >= 2 ? console.error : d.lvl === 1 ? console.warn : console.log)(d.xccLog);
        return;
      }
      if (d.xccPool !== undefined) { this._startPool(prog, d.xccPool); return; }
      if (d.xccExit !== undefined) { if (d.xccExit) console.warn(`main() returned ${d.xccExit}`); return; }
    }

    _startPool(prog, p) {
      const q = new Int32Array(p.queue);
      const add = () => {
        Atomics.add(q, 3, 1);
        const w = new Worker(prog.entry);
        w.onerror = (e) => console.error('xcipc: pool worker error: ' + (e && e.message || e));
        w.onmessage = (e) => this._handleMessage(prog, e.data || {});
        prog.pool.push(w);
        w.postMessage({ xccThread: { module: p.module, memory: p.memory, queue: p.queue, fs: p.fs, ipc: p.ipc }, env: p.env });
      };
      for (let k = 0; k < p.want; k++) add();
      prog.poolTimer = setInterval(() => {
        if (!prog.alive) { clearInterval(prog.poolTimer); return; }
        const waiting = Atomics.load(q, 1) - Atomics.load(q, 0);
        if (waiting > Atomics.load(q, 2) + Atomics.load(q, 3)) add();
      }, 20);
    }

    async _hashOf(spec) {
      const declared = parseHash(spec.hash);
      if (declared) return declared;
      return fetchHash(spec.absUrl);
    }

    _startService(spec) {
      if (this.starting.has(spec.service)) return;
      const p = this._start(spec);
      this.starting.set(spec.service, p);
      p.then((prog) => { if (prog && prog.alive) this.starting.delete(spec.service); },
             (err) => { this.starting.delete(spec.service); this._startFailed(null, err, spec); });
    }

    async _start(spec) {
      const hash = await this._hashOf(spec);
      const id = ++this.nextProg;
      const ctlSab = new SharedArrayBuffer(64);
      const ctl = new Int32Array(ctlSab);
      const hub = 'xcc-ipc-' + randId();
      const prog = {
        id, role: 'worker', kind: spec.kind, service: spec.service, entry: spec.absUrl,
        origin: spec.originStr, hash, ctl, ctlSab, hub, bc: null, memory: null, ready: false,
        listening: false, alive: true, worker: null, iframe: null, pool: [], poolTimer: 0,
        argv: spec.argv || null, accepts: [], conns: new Map(), queues: new Map(), bufs: new Map(),
        nextHandle: 1,
      };
      this.progs.set(id, prog);
      this._listenChannel(prog);
      const w = new Worker(spec.absUrl);
      prog.worker = w;
      w.onmessage = (e) => this._handleMessage(prog, e.data || {});
      w.onerror = (e) => console.error('xcipc: worker program error: ' + (e && e.message || e));
      w.postMessage({ xccIpc: { ctl: ctlSab, hub, argv: prog.argv }, env: globalThis.xccEnv || null });
      return prog;
    }

    _startFailed(prog, err, spec) {
      const service = spec ? spec.service : prog && prog.service;
      console.error('xcipc: ' + service + ' did not start: ' + (err && err.message || err));
      if (prog) { prog.alive = false; this._kill(prog); }
      const pend = this.pendingConnect.get(service);
      if (pend) {
        this.pendingConnect.delete(service);
        for (const p of pend) this._answer(p, -ERR_NOT_INSTALLED, 0);
      }
      if (this.pendingRemote.length) {
        const p = this.pendingRemote;
        this.pendingRemote = [];
        for (const w of p) parent.postMessage({ xccIpcConnected: { id: w.c.id, ok: false } }, '*');
      }
    }

    _kill(p) {
      p.alive = false;
      if (p.bc) { try { p.bc.close(); } catch (e) {} p.bc = null; }
      if (p.poolTimer) { clearInterval(p.poolTimer); p.poolTimer = 0; }
      // Let what the program was printing go out before it is ended.
      const end = () => {
        for (const w of p.pool) { try { w.terminate(); } catch (e) {} }
        p.pool = [];
        if (p.worker) { try { p.worker.terminate(); } catch (e) {} p.worker = null; }
        if (p.iframe) { try { p.iframe.remove(); } catch (e) {} p.iframe = null; }
      };
      if (p.worker || p.iframe) setTimeout(end, 50);
      for (const e of p.conns.values()) {
        const c = e.conn;
        if (c.portsClosed) continue;
        c.portsClosed = true;
        for (const port of c.ports) if (port) { try { port.close(); } catch (err) {} }
      }
    }

    _exited(prog, code) {
      if (!prog.alive) return;
      prog.alive = false;
      prog.exitCode = code;
      if (prog.service && this.services.get(prog.service) === prog) this.services.delete(prog.service);
      // Every other end of its connections hears the hangup: a local end on
      // its queue, a remote one (an iframe's) on the link.
      for (const e of prog.conns.values()) {
        const conn = e.conn, other = conn.ends[1 - e.side];
        if (other.prog.remote) {
          if (other.prog.alive && conn.ports[e.side]) {
            other.prog.alive = false;
            try { conn.ports[e.side].postMessage({ xccIpcClose: 1 }); } catch (err) {}
          }
        } else if (other.prog.alive) {
          const q = this._queue(other.prog, other.handle);
          if (!q.closedSent) { q.closedSent = true; q.push({ closed: true }); this._notify(other.prog); }
        }
      }
      if (prog.bc) { try { prog.bc.close(); } catch (e) {} prog.bc = null; }
      if (prog.role === 'worker' && typeof this.onExit === 'function') {
        try { this.onExit(prog.service, code); } catch (e) {}
      }
    }

    _queue(prog, handle) {
      let q = prog.queues.get(handle);
      if (!q) { q = []; prog.queues.set(handle, q); }
      return q;
    }

    _notify(prog) {
      if (!prog.alive) return;
      Atomics.add(prog.ctl, 12, 1);
      Atomics.notify(prog.ctl, 12);
    }

    _answer(prog, r1, r2) {
      prog.ctl[9] = r1 | 0;
      prog.ctl[10] = (r2 || 0) | 0;
      Atomics.store(prog.ctl, 0, 2);
      Atomics.notify(prog.ctl, 0);
    }

    _mem(prog) { return new Uint8Array(prog.memory.buffer); }

    // A copy first: TextDecoder will not read a view of shared memory.
    _str(prog, ptr, len) { return dec.decode(this._mem(prog).slice(ptr, ptr + len)); }

    _end(prog, handle) { return prog.conns.get(handle); }

    _makeConn(client, worker) {
      const hc = client.nextHandle++;
      const hw = worker.nextHandle++;
      const ch = new MessageChannel();
      const conn = { id: ++this.nextConn,
                     ends: [{ prog: client, handle: hc }, { prog: worker, handle: hw }],
                     ports: [ch.port1, ch.port2], closed: [false, false] };
      ch.port1.onmessage = (ev) => this._deliver(conn, 0, ev.data);
      ch.port2.onmessage = (ev) => this._deliver(conn, 1, ev.data);
      client.conns.set(hc, { conn, side: 0 });
      worker.conns.set(hw, { conn, side: 1 });
      worker.accepts.push(hw);
      this._notify(worker);
      return hc;
    }

    _deliver(conn, toSide, msg) {
      const end = conn.ends[toSide];
      const prog = end.prog;
      if (prog.remote || !prog.alive) return;
      if (conn.closed[toSide]) return;
      const q = this._queue(prog, end.handle);
      if (msg && msg.xccIpcClose) {
        const sender = conn.ends[1 - toSide].prog;
        if (sender && sender.remote) sender.alive = false;
        if (!q.closedSent) { q.closedSent = true; q.push({ closed: true }); this._notify(prog); }
        this._maybeClosePorts(conn);
        return;
      }
      if (!msg || !msg.xccIpc) return;
      q.push({ frame: msg.frame, buffers: msg.buffers || [] });
      this._notify(prog);
    }

    _maybeClosePorts(conn) {
      if (!conn.closed[0] || !conn.closed[1] || conn.portsClosed) return;
      conn.portsClosed = true;
      for (const port of conn.ports) if (port) { try { port.close(); } catch (e) {} }
    }

    _handle(prog) {
      if (!prog.alive || !prog.ready) return;
      const ctl = prog.ctl;
      if (Atomics.load(ctl, 0) !== 1) return;
      const op = ctl[1];
      const a = ctl[2] | 0, b = ctl[3] | 0, c = ctl[4] | 0, d = ctl[5] | 0, e = ctl[6] | 0, f = ctl[7] | 0;
      const u = (x) => x >>> 0;
      let r1 = 0, r2 = 0;
      let deferred = false;
      switch (op) {
        case OP.LISTEN: {
          const name = this._str(prog, u(a), u(b));
          if (prog.role !== 'worker' || prog.service !== name || prog.listening) { r1 = -1; break; }
          prog.listening = true;
          this.services.set(name, prog);
          r1 = 0;
          deferred = true;
          break;
        }
        case OP.ACCEPT:
          r1 = prog.accepts.length ? prog.accepts.shift() : 0;
          break;
        case OP.CONNECT: {
          const name = this._str(prog, u(a), u(b));
          const l = this.services.get(name);
          if (l && l.alive && l.listening) {
            r1 = this._makeConn(prog, l);
            break;
          }
          const spec = this.decl.get(name);
          // Started on the first connect if not already running; started
          // again later only when restarts are allowed (the default).
          if (spec && (spec.restart !== false || !spec.started)) {
            spec.started = true;
            if (spec.kind === 'iframe') { this._remoteConnect(spec, prog); deferred = true; break; }
            // Started on demand; the answer comes when it listens.
            let pend = this.pendingConnect.get(name);
            if (!pend) { pend = []; this.pendingConnect.set(name, pend); }
            pend.push(prog);
            this._startService(spec);
            deferred = true;
            break;
          }
          r1 = -ERR_NOT_INSTALLED;
          break;
        }
        case OP.SEND: {
          const end = this._end(prog, a);
          if (!end) { r1 = 1; break; }
          const conn = end.conn, side = end.side;
          if (conn.closed[side] || conn.closed[1 - side]) { r1 = 1; break; }
          const framePtr = u(b), frameLen = u(c), idsPtr = u(d), nIds = u(e);
          if (nIds > 64) { r1 = 2; break; }
          const m = this._mem(prog);
          const frame = m.slice(framePtr, framePtr + frameLen).buffer;
          const dv = new DataView(prog.memory.buffer);
          const buffers = [], transfer = [];
          let bad = false;
          for (let i = 0; i < nIds; i++) {
            const id = dv.getUint32(idsPtr + 4 * i, true);
            const rec = prog.bufs.get(id);
            if (!rec) { bad = true; break; }
            prog.bufs.delete(id);
            buffers.push(rec.buf);
            if (!rec.shared) transfer.push(rec.buf);
          }
          if (bad) { r1 = 3; break; }
          conn.ports[side].postMessage({ xccIpc: 1, frame, buffers }, transfer);
          r1 = 0;
          break;
        }
        case OP.RECV: {
          const end = this._end(prog, a);
          if (!end) { r1 = -1; break; }
          const q = this._queue(prog, a);
          const front = q[0];
          if (!front) r1 = 0;
          else if (front.closed) r1 = -1;
          else r1 = front.frame.byteLength;
          break;
        }
        case OP.TAKE: {
          const end = this._end(prog, a);
          if (!end) { r1 = -2; break; }
          const bufPtr = u(b), cap = u(c), descPtr = u(d), descCap = u(e);
          const q = this._queue(prog, a);
          const front = q[0];
          if (!front) { r1 = -2; break; }
          if (front.closed) { r1 = -1; break; }
          const len = front.frame.byteLength;
          const n = Math.min(cap, len);
          const m = this._mem(prog);
          m.set(new Uint8Array(front.frame, 0, n), bufPtr);
          q.shift();
          if (cap < len) { r1 = 0; break; }        // the header only (an over-limit message)
          const dv = new DataView(prog.memory.buffer);
          const bufs = front.buffers || [];
          let nDesc = 0;
          for (let i = 0; i < bufs.length; i++) {
            const bb = bufs[i];
            if (i >= descCap) { r1 = -6; break; }  // more buffers than the caller can take
            const id = ++this.bufId;
            prog.bufs.set(id, { buf: bb, shared: false, len: bb.byteLength });
            dv.setUint32(descPtr + 8 * i, id, true);
            dv.setUint32(descPtr + 8 * i + 4, bb.byteLength, true);
            nDesc++;
          }
          r1 = nDesc;
          break;
        }
        case OP.DROP: {
          const q = this._queue(prog, a);
          q.shift();
          r1 = 0;
          break;
        }
        case OP.CLOSE: {
          const end = this._end(prog, a);
          if (end && !end.conn.closed[end.side]) {
            end.conn.closed[end.side] = true;
            // The hangup travels in order, after what this side already sent.
            end.conn.ports[end.side].postMessage({ xccIpcClose: 1 });
          }
          r1 = 0;
          break;
        }
        case OP.PEER:
        case OP.SELF: {
          // PEER: conn, what, whatLen, buf, cap. SELF: what, whatLen, buf, cap.
          let who = prog, whatPtr, whatLen, bufPtr, cap;
          if (op === OP.PEER) {
            const end = this._end(prog, a);
            who = end ? end.conn.ends[1 - end.side].prog : null;
            whatPtr = u(b); whatLen = u(c); bufPtr = u(d); cap = u(e);
          } else {
            whatPtr = u(a); whatLen = u(b); bufPtr = u(c); cap = u(d);
          }
          const what = this._str(prog, whatPtr, whatLen);
          const val = !who ? '' : what === 'origin' ? (who.origin || '') : what === 'hash' ? (who.hash || '') : '';
          const bytes = enc.encode(val);
          const n = Math.min(bytes.length, cap);
          this._mem(prog).set(bytes.subarray(0, n), bufPtr);
          r1 = bytes.length;
          break;
        }
        case OP.SHB_NEW: {
          // Host buffers are transferable ArrayBuffers: a SharedArrayBuffer
          // cannot be posted to another origin (an iframe's broker).
          const len = u(a);
          if (len > 0x7fffffff) { r1 = 0; break; }
          let buf;
          try { buf = new ArrayBuffer(len); } catch (err) { r1 = 0; break; }
          const id = ++this.bufId;
          prog.bufs.set(id, { buf, shared: false, len });
          r1 = id;
          break;
        }
        case OP.SHB_PUT: {
          const rec = prog.bufs.get(a);
          const ptr = u(b), len = u(c);
          if (!rec || len > rec.len) { r1 = -1; break; }
          new Uint8Array(rec.buf).set(this._mem(prog).subarray(ptr, ptr + len));
          r1 = 0;
          break;
        }
        case OP.SHB_GET: {
          const rec = prog.bufs.get(a);
          const ptr = u(b), len = u(c);
          if (!rec || len > rec.len) { r1 = -1; break; }
          this._mem(prog).set(new Uint8Array(rec.buf).subarray(0, len), ptr);
          r1 = 0;
          break;
        }
        case OP.SHB_FREE:
          prog.bufs.delete(a);
          r1 = 0;
          break;
        case OP.EXIT:
          this._answer(prog, 0, 0);
          this._exited(prog, a);
          this._kill(prog);
          return;
        default:
          r1 = -1;
          break;
      }
      if (deferred) {
        if (op === OP.LISTEN) {
          const name = this._str(prog, u(a), u(b));
          this._answer(prog, r1, r2);
          if (r1 === 0) {
            const pend = this.pendingConnect.get(name);
            if (pend) {
              this.pendingConnect.delete(name);
              for (const p of pend) this._answer(p, this._makeConn(p, prog));
            }
            if (this.pendingRemote.length) {
              const still = [];
              for (const w of this.pendingRemote) {
                if (w.c.name === name) this._makeRemoteConn(w.c, prog);
                else still.push(w);
              }
              this.pendingRemote = still;
            }
          }
        }
        return;
      }
      this._answer(prog, r1, r2);
    }
  }

  globalThis.xccIpcHost = new Broker();
})();
