// xcc runtime: IPC on the web transport, host side under Node (#1792).
//
// The broker of IPCWeb.xc and the loader's `xcipc` package, for programs
// that run under Node as worker_threads of a rig: the counter-files of the
// page-side broker a browser has later. It owns the services, the
// connections (a MessagePort pair each, postMessage with the frame's
// ArrayBuffer and the SharedBuffers' buffers as transferables) and the
// SharedBuffers' host buffers (a SharedArrayBuffer where the host allows
// it, a transferable ArrayBuffer otherwise).
//
// Each program is a worker_thread running a compiled wasm32 program (its
// loader .js); the rig starts it with workerData.xccIpc = { ctl, hub,
// keepAlive }:
//   - ctl: a SharedArrayBuffer(64) the program's threads and the broker
//     share. i32 words: 0 state (0 idle, 1 asked, 2 answered), 1 op,
//     2..7 arguments, 8 lock, 9 and 10 answers, 12 events.
//   - hub: a BroadcastChannel name; the program posts on it to wake the
//     broker, which answers on the state word and notifies.
//   - keepAlive: a worker program's main realm stays open (its channel is
//     ref'd); a client program exits when main returns and its timers are
//     done.
// The program's first message to its parent carries its shared memory
// ({ xccIpcBoot: { memory } }), which the broker reads and writes itself.
'use strict';

const crypto = require('crypto');
const fs = require('fs');
const wt = require('worker_threads');

const OP = { LISTEN: 1, ACCEPT: 2, CONNECT: 3, SEND: 4, RECV: 5, TAKE: 6, DROP: 7, CLOSE: 8,
             PEER: 9, SELF: 10, SHB_NEW: 11, SHB_PUT: 12, SHB_GET: 13, SHB_FREE: 14, EXIT: 15,
             INSTALL: 16, UNINSTALL: 17, STATUS: 18, RECORD: 19 };
const ERR_NOT_INSTALLED = 3;                    // IPCError.notInstalled()

let procSeq = 0;

// The SHA-256 of a worker's script (its loader .js), lowercase hex.
function scriptHash(file) {
  return crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
}

class Rig {
  // opts: shared (false: SharedBuffers are transferable ArrayBuffers; the
  // default is SharedArrayBuffers), restart(name) (called when a connect
  // finds no worker: the rig starts one), corruptAt (deliveries to the
  // client before one arrives with its frame damaged, for the tests)
  constructor(opts = {}) {
    this.opts = opts;
    this.hub = 'xcc-ipc-' + process.pid + '-' + (++procSeq);
    this.progs = new Map();
    this.services = new Map();
    this.pendingConnect = new Map();            // name -> [{prog}] awaiting a listener
    this.nextProg = 0;
    this.nextConn = 0;
    this.bufId = 0;
    this.corruptLeft = opts.corruptAt;
  }

  // A program thread: `entry` is its loader .js. `role`: 'client' or
  // 'worker'; `service` is the name a worker was started to serve; `origin`
  // and `hash` are what the broker reports of it; `argv` reach Process.
  spawn(entry, o = {}) {
    const id = ++this.nextProg;
    const ctlSab = new SharedArrayBuffer(64);
    const ctl = new Int32Array(ctlSab);
    const hub = this.hub + '/' + id;
    const bc = new BroadcastChannel(hub);
    bc.unref();
    const prog = {
      id, role: o.role || 'client', entry, origin: o.origin || 'https://example.test',
      hash: o.hash !== undefined ? o.hash : scriptHash(entry),
      service: o.service || null, ctl, ctlSab, hub, bc, memory: null, ready: false,
      listening: false, alive: true, worker: null, accepts: [], conns: new Map(),
      queues: new Map(), bufs: new Map(), nextHandle: 1, exitListeners: [], listenListeners: [],
    };
    bc.onmessage = () => {
      try { this._handle(prog); } catch (err) { console.error('xcc-ipc: broker: ' + (err && err.stack || err)); }
    };
    this.progs.set(id, prog);
    const worker = new wt.Worker(entry, {
      workerData: { xccIpc: { ctl: ctlSab, hub, keepAlive: prog.role === 'worker' } },
      argv: o.argv || [],
      env: Object.assign({}, process.env, o.env || {}),
    });
    prog.worker = worker;
    worker.on('message', (m) => {
      if (m && m.xccIpcBoot) { prog.memory = m.xccIpcBoot.memory; prog.ready = true; this._handle(prog); }
    });
    worker.on('error', (e) => console.error(`xcc-ipc: ${prog.role} program error:`, e));
    worker.on('exit', (code) => this._exited(prog, code));
    return prog;
  }

  // A worker program, once it listens for its service.
  startWorker(entry, o = {}) {
    const prog = this.spawn(entry, Object.assign({}, o, { role: 'worker' }));
    return new Promise((res, rej) => {
      if (prog.listening) { res(prog); return; }
      if (!prog.alive) { rej(new Error('the worker exited before it listened')); return; }
      prog.listenListeners.push(() => res(prog));
      prog.exitListeners.push((code) => { if (!prog.listening) rej(new Error(`the worker exited (${code}) before it listened`)); });
    });
  }

  // Runs a client program to its end.
  runClient(entry, o = {}) {
    const prog = this.spawn(entry, Object.assign({}, o, { role: 'client' }));
    return new Promise((res) => {
      prog.exitListeners.push((code) => res({ code, prog }));
    });
  }

  close() {
    for (const p of this.progs.values()) this._kill(p);
    this.progs.clear();
  }

  _kill(p) {
    if (p.bc) { try { p.bc.close(); } catch (e) {} p.bc = null; }
    if (p.worker) { try { p.worker.terminate(); } catch (e) {} }
    for (const e of p.conns.values()) {
      const c = e.conn;
      if (c.portsClosed) continue;
      c.portsClosed = true;
      try { c.ports[0].close(); } catch (err) {}
      try { c.ports[1].close(); } catch (err) {}
    }
    p.alive = false;
  }

  _exited(prog, code) {
    if (!prog.alive) return;
    prog.alive = false;
    prog.exitCode = code;
    if (prog.service && this.services.get(prog.service) === prog) this.services.delete(prog.service);
    // Every other end of its connections hears the hangup.
    for (const e of prog.conns.values()) {
      const other = e.conn.ends[1 - e.side];
      if (other.prog.alive) {
        const q = this._queue(other.prog, other.handle);
        if (!q.closedSent) { q.closedSent = true; q.push({ closed: true }); this._notify(other.prog); }
      }
    }
    if (prog.bc) { try { prog.bc.close(); } catch (e) {} prog.bc = null; }
    for (const f of prog.exitListeners) f(code);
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

  // The reply of an install, uninstall, status or record request, at
  // outPtr: u32 code (0: ok), u32 value, u32 msgLen, the message's UTF-8
  // bytes (cut to fit outCap), as xcipc-page.js writes it.
  _reply(prog, outPtr, outCap, code, value, msg) {
    if (outCap < 12) return 0;
    const bytes = Buffer.from(String(msg || ''), 'utf8');
    const n = Math.min(bytes.length, outCap - 12);
    const dv = new DataView(prog.memory.buffer);
    dv.setUint32(outPtr, code >>> 0, true);
    dv.setUint32(outPtr + 4, (value || 0) >>> 0, true);
    dv.setUint32(outPtr + 8, n, true);
    if (n) this._mem(prog).set(bytes.subarray(0, n), outPtr + 12);
    return 12 + n;
  }

  _mem(prog) {
    return new Uint8Array(prog.memory.buffer);
  }

  _str(prog, ptr, len) {
    return Buffer.from(this._mem(prog).subarray(ptr, ptr + len)).toString('utf8');
  }

  _end(prog, handle) {
    return prog.conns.get(handle);
  }

  _makeConn(client, worker) {
    const hc = client.nextHandle++;
    const hw = worker.nextHandle++;
    const ch = new wt.MessageChannel();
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
    if (!prog.alive) return;
    if (conn.closed[toSide]) return;
    const q = this._queue(prog, end.handle);
    if (msg && msg.xccIpcClose) {
      if (!q.closedSent) { q.closedSent = true; q.push({ closed: true }); this._notify(prog); }
      this._maybeClosePorts(conn);
      return;
    }
    if (!msg || !msg.xccIpc) return;
    let frame = msg.frame;
    if (toSide === 0 && this.corruptLeft !== undefined && this.corruptLeft-- <= 0) {
      const b = new Uint8Array(frame, 0, 1); b[0] = 0x5A;      // 'Z': not an IPC message
    }
    q.push({ frame, buffers: msg.buffers || [] });
    this._notify(prog);
  }

  _maybeClosePorts(conn) {
    if (!conn.closed[0] || !conn.closed[1] || conn.portsClosed) return;
    conn.portsClosed = true;
    try { conn.ports[0].close(); } catch (e) {}
    try { conn.ports[1].close(); } catch (e) {}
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
        if (typeof this.opts.restart === 'function') {
          // The rig starts the worker again; the answer comes when it listens.
          let pend = this.pendingConnect.get(name);
          if (!pend) { pend = []; this.pendingConnect.set(name, pend); }
          pend.push(prog);
          if (!prog.restartAsked) { prog.restartAsked = true; this.opts.restart(name); }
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
          prog.bufs.set(id, { buf: bb, shared: typeof SharedArrayBuffer !== 'undefined' && bb instanceof SharedArrayBuffer, len: bb.byteLength });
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
        const bytes = Buffer.from(val, 'utf8');
        const n = Math.min(bytes.length, cap);
        this._mem(prog).set(bytes.subarray(0, n), bufPtr);
        r1 = bytes.length;
        break;
      }
      case OP.SHB_NEW: {
        const len = u(a);
        if (len > 0x7fffffff) { r1 = 0; break; }
        let buf;
        try {
          buf = (this.opts.shared === false || typeof SharedArrayBuffer === 'undefined')
              ? new ArrayBuffer(len) : new SharedArrayBuffer(len);
        } catch (err) { r1 = 0; break; }
        const id = ++this.bufId;
        prog.bufs.set(id, { buf, shared: !(buf instanceof ArrayBuffer), len });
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
      // Installing a worker needs a browser page (its origin storage):
      // under Node there is no record, so no worker is installed, and a
      // client's default requirement stays sameOrigin().
      case OP.INSTALL:
        r1 = this._reply(prog, u(c), u(d), ERR_NOT_INSTALLED, 0, 'IPC.install: a worker is installed by a browser page, not under Node');
        break;
      case OP.UNINSTALL:
        r1 = this._reply(prog, u(c), u(d), 0, 0, '');
        break;
      case OP.STATUS:
        r1 = this._reply(prog, u(c), u(d), 0, 0, '');
        break;
      case OP.RECORD:
        r1 = this._reply(prog, u(c), u(d), 0, 0, '');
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
        this._answer(prog, r1, r2);
        for (const f of prog.listenListeners) f();
        prog.listenListeners = [];
        const pend = this.pendingConnect.get(this._str(prog, u(a), u(b)));
        if (pend) {
          this.pendingConnect.delete(this._str(prog, u(a), u(b)));
          for (const p of pend) {
            p.restartAsked = false;
            this._answer(p, this._makeConn(p, prog));
          }
        }
      }
      return;
    }
    this._answer(prog, r1, r2);
  }
}

module.exports = { Rig, OP, scriptHash };
