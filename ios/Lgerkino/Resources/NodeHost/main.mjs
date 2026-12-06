// Lgerkino Embedded CatPawOpen Node Host
// Manages isolated Worker threads for CatPawOpen (.js.md5 / index.js) bundles,
// persists CatPawOpen config profiles on disk, bridges openInternalWebview/openWeb
// config-page triggers, and recovers sockets automatically after iOS background suspension.
import crypto from 'node:crypto';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { Worker } from 'node:worker_threads';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const controlFile = process.argv[2];
const relistenFile = process.argv[3];
const storageDir = process.argv[4] || path.dirname(controlFile);

if (!controlFile || !relistenFile) {
  process.stderr.write('Usage: node main.mjs <control.json> <relisten-file> [storage-dir]\n');
  process.exit(2);
}

const profilesDir = path.join(storageDir, 'profiles');
fs.mkdirSync(profilesDir, { recursive: true });
const defaultProfilePath = path.join(profilesDir, 'catpaw-profile.json');

const authToken = crypto.randomBytes(24).toString('hex');
const workerHeapMB = Math.round(Math.min(512, Math.max(256, os.totalmem() / (1024 * 1024) / 8)));

const log = (...parts) => {
  try {
    process.stderr.write(`[LgerkinoNodeHost] ${parts.join(' ')}\n`);
  } catch {
    // ignore
  }
};

process.on('uncaughtException', (err) => log('UNCAUGHT', err?.stack || String(err)));
process.on('unhandledRejection', (err) => log('UNHANDLED', err?.stack || String(err)));

// MARK: - Profile Persistence & Message Bridge (catDartServerPort)

const webviewWatchers = new Set();

function readPersistedProfile() {
  try {
    if (!fs.existsSync(defaultProfilePath)) return null;
    const raw = fs.readFileSync(defaultProfilePath, 'utf8');
    return JSON.parse(raw);
  } catch {
    return null;
  }
}

function writePersistedProfile(data) {
  try {
    const tmp = `${defaultProfilePath}.tmp.${process.pid}`;
    fs.writeFileSync(tmp, JSON.stringify(data), 'utf8');
    fs.renameSync(tmp, defaultProfilePath);
  } catch (err) {
    log('PROFILE_SAVE_ERR', err?.message || String(err));
  }
}

let bridgePort = 0;
const bridgeServer = http.createServer(async (req, res) => {
  if (req.method !== 'POST' || req.url !== '/msg') {
    res.writeHead(404);
    res.end();
    return;
  }

  const chunks = [];
  for await (const c of req) chunks.push(c);
  let msg = {};
  try {
    msg = JSON.parse(Buffer.concat(chunks).toString('utf8')) || {};
  } catch {
    // ignore invalid JSON
  }

  const action = String(msg.action || '');
  if (action === 'queryProfile') {
    const saved = readPersistedProfile();
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify(saved));
    return;
  }

  if (action === 'saveProfile') {
    if (msg.opt && typeof msg.opt === 'object') {
      writePersistedProfile(msg.opt);
    }
    res.writeHead(200, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ ok: true }));
    return;
  }

  if (action === 'openInternalWebview' || action === 'openWeb') {
    const url = String(msg.opt?.url || '').trim();
    if (/^http:\/\/(127\.0\.0\.1|localhost|\d+\.\d+\.\d+\.\d+):\d+(\/|$)/i.test(url)) {
      for (const fn of webviewWatchers) {
        try {
          fn(url);
        } catch {
          // ignore
        }
      }
    }
  }

  res.writeHead(200, { 'content-type': 'application/json' });
  res.end('null');
});

// MARK: - Bundle Worker Registry

// bundleKey -> { worker, port, previousPorts: Set<number>, bundlePath, configPath, readyPromise }
const workers = new Map();
let relistenSeq = 1;

async function ensureWorker(bundleKey, bundlePath, configPath) {
  const existing = workers.get(bundleKey);
  if (existing && !existing.exited) {
    await existing.readyPromise;
    return existing;
  }

  // Keep memory lean on iOS: terminate any older idle bundle when loading a new one
  for (const [oldKey, oldEntry] of workers.entries()) {
    if (oldKey !== bundleKey) {
      try {
        await oldEntry.worker.terminate();
      } catch {
        // ignore
      }
      workers.delete(oldKey);
    }
  }

  const workerFile = path.join(__dirname, 'worker.mjs');
  const worker = new Worker(workerFile, {
    workerData: {
      bundlePath,
      configPath: configPath || '',
      bridgePort,
    },
    resourceLimits: {
      maxOldGenerationSizeMb: workerHeapMB,
    },
  });

  const entry = {
    bundleKey,
    bundlePath,
    configPath: configPath || '',
    worker,
    port: 0,
    previousPorts: new Set(),
    exited: false,
    pendingRelistens: new Map(),
    readyPromise: null,
  };

  entry.readyPromise = new Promise((resolve, reject) => {
    const onMessage = (msg) => {
      if (!msg || typeof msg !== 'object') return;
      if (msg.type === 'ready') {
        if (msg.error) {
          reject(new Error(msg.error));
        } else {
          entry.port = msg.port;
          resolve(entry);
        }
      } else if (msg.type === 'relistened') {
        const waiter = entry.pendingRelistens.get(msg.reqId);
        if (waiter) {
          entry.pendingRelistens.delete(msg.reqId);
          if (msg.error) {
            waiter.reject(new Error(msg.error));
          } else {
            if (msg.previousPort) entry.previousPorts.add(msg.previousPort);
            entry.port = msg.port;
            waiter.resolve(msg.port);
          }
        }
      }
    };

    worker.on('message', onMessage);
    worker.on('error', (err) => {
      entry.exited = true;
      workers.delete(bundleKey);
      reject(err);
    });
    worker.on('exit', (code) => {
      entry.exited = true;
      if (workers.get(bundleKey) === entry) {
        workers.delete(bundleKey);
      }
      if (!entry.port) {
        reject(new Error(`CatPawOpen Worker 异常退出 (code=${code})`));
      }
    });
  });

  workers.set(bundleKey, entry);
  await entry.readyPromise;
  return entry;
}

function relistenWorker(entry) {
  return new Promise((resolve, reject) => {
    const reqId = relistenSeq++;
    const timer = setTimeout(() => {
      entry.pendingRelistens.delete(reqId);
      reject(new Error('worker relisten timeout'));
    }, 4000);
    entry.pendingRelistens.set(reqId, {
      resolve: (port) => {
        clearTimeout(timer);
        resolve(port);
      },
      reject: (err) => {
        clearTimeout(timer);
        reject(err);
      },
    });
    entry.worker.postMessage({ type: 'relisten', reqId, bridgePort });
  });
}

async function forwardToWorker(entry, route, method, body) {
  const cleanRoute = route.startsWith('/') ? route : `/${route}`;
  const targetURL = `http://127.0.0.1:${entry.port}${cleanRoute}`;
  const isDetail = cleanRoute.endsWith('/detail');

  let openedWebURL = null;
  let notifyOpened = null;
  const watcher = (url) => {
    openedWebURL = url;
    if (notifyOpened) notifyOpened();
  };

  if (isDetail) webviewWatchers.add(watcher);

  try {
    const init = {
      method: method || 'POST',
      headers: {},
    };
    if (init.method !== 'GET' && init.method !== 'HEAD') {
      init.headers['content-type'] = 'application/json';
      init.body = typeof body === 'string' ? body : JSON.stringify(body ?? {});
    }

    const resp = await fetch(targetURL, init);
    const text = await resp.text();

    if (isDetail && !openedWebURL) {
      let hasPlayable = false;
      try {
        const parsed = JSON.parse(text);
        hasPlayable = Array.isArray(parsed?.list) && parsed.list.some((v) => v && v.vod_play_url);
      } catch {
        hasPlayable = true;
      }
      if (!hasPlayable) {
        await new Promise((resolve) => {
          notifyOpened = resolve;
          setTimeout(resolve, 260);
        });
      }
    }

    return {
      status: resp.status,
      body: text,
      port: entry.port,
      openedWebURL,
    };
  } finally {
    if (isDetail) webviewWatchers.delete(watcher);
  }
}

// MARK: - Control HTTP Server

let controlPort = 0;

function writeControlFile(payload) {
  const tmp = `${controlFile}.tmp.${process.pid}`;
  fs.writeFileSync(tmp, JSON.stringify(payload), 'utf8');
  fs.renameSync(tmp, controlFile);
}

async function handleControlRequest(req, res) {
  const sendJSON = (status, obj) => {
    const raw = JSON.stringify(obj);
    res.writeHead(status, {
      'content-type': 'application/json; charset=utf-8',
      'content-length': Buffer.byteLength(raw),
    });
    res.end(raw);
  };

  if (req.headers['x-lgerkino-token'] !== authToken) {
    sendJSON(401, { error: 'unauthorized' });
    return;
  }

  if (req.method !== 'POST' || req.url !== '/call') {
    sendJSON(404, { error: 'not found' });
    return;
  }

  const chunks = [];
  for await (const c of req) chunks.push(c);
  let payload = {};
  try {
    payload = JSON.parse(Buffer.concat(chunks).toString('utf8')) || {};
  } catch {
    sendJSON(400, { error: 'invalid json' });
    return;
  }

  const action = String(payload.action || '');
  try {
    if (action === 'ping') {
      sendJSON(200, { ok: true, controlPort, bridgePort });
      return;
    }

    if (action === 'loadBundle') {
      const { bundleKey, bundlePath, configPath } = payload;
      const entry = await ensureWorker(bundleKey, bundlePath, configPath);
      const cfg = await forwardToWorker(entry, '/config', 'GET', null);
      sendJSON(200, {
        port: entry.port,
        websiteURL: `http://127.0.0.1:${entry.port}/website`,
        status: cfg.status,
        body: cfg.body,
      });
      return;
    }

    if (action === 'request') {
      const { bundleKey, bundlePath, configPath, route, method, body } = payload;
      const entry = await ensureWorker(bundleKey, bundlePath, configPath);
      const result = await forwardToWorker(entry, route, method || 'POST', body ?? {});
      sendJSON(200, result);
      return;
    }

    if (action === 'websiteURL') {
      const { bundleKey, bundlePath, configPath } = payload;
      const entry = await ensureWorker(bundleKey, bundlePath, configPath);
      sendJSON(200, {
        port: entry.port,
        websiteURL: `http://127.0.0.1:${entry.port}/website`,
      });
      return;
    }

    if (action === 'relocate') {
      const rawURL = String(payload.url || '');
      try {
        const parsed = new URL(rawURL);
        const portNum = Number(parsed.port);
        for (const entry of workers.values()) {
          if (!entry.exited && entry.port && entry.previousPorts.has(portNum)) {
            parsed.port = String(entry.port);
            sendJSON(200, { relocatedURL: parsed.toString() });
            return;
          }
        }
      } catch {
        // ignore invalid URL
      }
      sendJSON(200, { relocatedURL: null });
      return;
    }

    sendJSON(400, { error: `unknown action: ${action}` });
  } catch (err) {
    sendJSON(500, { error: err?.message || String(err) });
  }
}

const controlServer = http.createServer((req, res) => {
  handleControlRequest(req, res).catch((err) => {
    log('CONTROL_ERR', err?.stack || String(err));
    try {
      res.writeHead(500, { 'content-type': 'application/json' });
      res.end(JSON.stringify({ error: err?.message || String(err) }));
    } catch {
      // ignore
    }
  });
});

function listenLocal(srv) {
  return new Promise((resolve, reject) => {
    const onErr = (err) => {
      srv.off('listening', onListen);
      reject(err);
    };
    const onListen = () => {
      srv.off('error', onErr);
      const addr = srv.address();
      resolve(addr && typeof addr === 'object' ? addr.port : 0);
    };
    srv.once('error', onErr);
    srv.once('listening', onListen);
    srv.listen(0, '127.0.0.1');
  });
}

let relistening = false;
async function relistenAll() {
  if (relistening) return;
  relistening = true;
  try {
    try { bridgeServer.close(); } catch { /* ignore */ }
    bridgePort = await listenLocal(bridgeServer);

    for (const entry of workers.values()) {
      if (!entry.exited) {
        try {
          await relistenWorker(entry);
        } catch (err) {
          log('WORKER_RELISTEN_ERR', err?.message || String(err));
        }
      }
    }

    try { controlServer.close(); } catch { /* ignore */ }
    controlPort = await listenLocal(controlServer);
    writeControlFile({ port: controlPort, token: authToken, bridgePort });
    log('RELISTENED', `control=${controlPort}`, `bridge=${bridgePort}`);
  } catch (err) {
    log('RELISTEN_FAIL', err?.message || String(err));
  } finally {
    relistening = false;
  }
}

async function main() {
  bridgePort = await listenLocal(bridgeServer);
  controlPort = await listenLocal(controlServer);
  writeControlFile({ port: controlPort, token: authToken, bridgePort });
  log('READY', `control=${controlPort}`, `bridge=${bridgePort}`, `heap=${workerHeapMB}MB`);

  try {
    fs.watch(relistenFile, () => {
      relistenAll().catch(() => {});
    });
  } catch (err) {
    log('WATCH_ERR', err?.message || String(err));
  }
}

main().catch((err) => {
  log('FATAL', err?.stack || String(err));
  try {
    writeControlFile({ error: err?.message || String(err) });
  } catch {
    // ignore
  }
  process.exit(1);
});
