#!/usr/bin/env node
// web-rig.js — the Node rig tests/ipc/web-node.sh runs the web IPC programs
// under: a worker program (its own thread), one or more client programs
// (each a thread of its own), and the broker of support/wasm32/runtime/
// xcipc-node.js between them.
//
//   web-rig.js --worker W.js --case add [--worker-arg old] [--no-sab]
//              [--restart] [--corrupt N] [--worker-origin O] [--client-origin O]
//              --name NAME -- client-args...
//
// --case add:      one client run, its output on stdout
// --case gonecount: one client run (add), then the client with client-args
// --case idle:     one client run, then whether the worker exited within 8 s
// --case print-hash: the worker script's SHA-256, then exit
'use strict';

const path = require('path');
const { Rig, scriptHash } = require(path.join(__dirname, '..', '..', 'support', 'wasm32', 'runtime', 'xcipc-node.js'));

const DEFAULT_ORIGIN = 'https://example.test';

function parse(argv) {
  const o = { clientArgs: [], workerArgs: [] };
  for (let i = 2; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--') { o.clientArgs = argv.slice(i + 1); break; }
    else if (a === '--worker') o.worker = argv[++i];
    else if (a === '--client') o.client = argv[++i];
    else if (a === '--worker-arg') o.workerArgs.push(argv[++i]);
    else if (a === '--case') o.caseName = argv[++i];
    else if (a === '--name') o.name = argv[++i];
    else if (a === '--no-sab') o.shared = false;
    else if (a === '--restart') o.restart = true;
    else if (a === '--corrupt') o.corruptAt = parseInt(argv[++i], 10);
    else if (a === '--worker-origin') o.workerOrigin = argv[++i];
    else if (a === '--client-origin') o.clientOrigin = argv[++i];
    else o.clientArgs.push(a);
  }
  return o;
}

function waitListen(prog) {
  return new Promise((res, rej) => {
    if (prog.listening) { res(prog); return; }
    if (!prog.alive) { rej(new Error('the worker exited before it listened')); return; }
    prog.listenListeners.push(() => res(prog));
    prog.exitListeners.push((code) => { if (!prog.listening) rej(new Error(`the worker exited (${code}) before it listened`)); });
  });
}

function waitExit(prog, ms) {
  return new Promise((res) => {
    if (!prog.alive) { res(true); return; }
    const t = setTimeout(() => res(false), ms);
    prog.exitListeners.push(() => { clearTimeout(t); res(true); });
  });
}

async function main() {
  const o = parse(process.argv);
  if (o.caseName === 'print-hash') { process.stdout.write(scriptHash(o.worker) + '\n'); return; }
  const wOrigin = o.workerOrigin || DEFAULT_ORIGIN;
  const cOrigin = o.clientOrigin || DEFAULT_ORIGIN;
  const rig = new Rig({
    shared: o.shared,
    corruptAt: o.corruptAt,
    restart: o.restart ? () => { spawnWorker(); } : undefined,
  });
  const spawnWorker = () => rig.spawn(o.worker, {
    role: 'worker', service: o.name, argv: [o.name].concat(o.workerArgs), origin: wOrigin,
  });
  let w = spawnWorker();
  try {
    await waitListen(w);
  } catch (e) {
    console.error('web-rig: ' + e.message);
    rig.close();
    process.exitCode = 1;
    return;
  }
  const client = (args) => rig.runClient(o.client, { argv: args, origin: cOrigin });
  if (o.caseName === 'gonecount') {
    const first = await client(['add', o.name]);
    await new Promise((r) => setTimeout(r, 200));
    const second = await client(o.clientArgs);
    rig.close();
    process.exitCode = first.code || second.code;
    return;
  }
  const r = await client(o.clientArgs);
  if (o.caseName === 'idle') {
    const gone = await waitExit(w, 8000);
    process.stdout.write(`worker exited when idle: ${gone ? 'yes' : 'no'}\n`);
    rig.close();
    process.exitCode = r.code || (gone ? 0 : 1);
    return;
  }
  rig.close();
  process.exitCode = r.code;
}

main().then(() => {
  // Everything the rig started is stopped; exit so no handle lingers. A
  // short pause lets the threads' output reach ours before they are gone.
  setTimeout(() => process.stdout.write('', () => process.exit(process.exitCode || 0)), 300);
}).catch((e) => { console.error(e); process.exit(1); });
