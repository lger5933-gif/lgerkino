// Lgerkino CatPawOpen Direct Worker Thread (v1.6.0)
// - Runs a single CatPawOpen (Fastify / CatVodNode) spider bundle directly on 127.0.0.1:<port>
// - Uses V8 bytecode compile cache + writable NODE_PATH / dataDir
// - Performs automatic deduplicated `/init` in-process before the first spider call so Swift
//   only needs ONE zero-hop HTTP request per action (home/category/detail/play/search)
// - Attaches captured bridge events (`X-Lgerkino-Opened-Web-URL`, `X-Lgerkino-Danmu-URL`)
//   directly on response headers and caches `/config` in memory for sub-millisecond reads.
import fs from 'node:fs';
import http from 'node:http';
import moduleAPI, { createRequire } from 'node:module';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { inspect } from 'node:util';
import { parentPort, workerData } from 'node:worker_threads';

const {
  bundlePath,
  configPath,
  bridgePort: initialBridgePort,
  dataDir,
  compileCacheDir,
} = workerData;

let bridgePort = initialBridgePort;

if (dataDir) {
  try {
    fs.mkdirSync(dataDir, { recursive: true });
    process.env.NODE_PATH = dataDir;
  } catch {
    // ignore
  }
}

if (compileCacheDir && typeof moduleAPI.enableCompileCache === 'function') {
  try {
    moduleAPI.enableCompileCache(compileCacheDir);
  } catch {
    // ignore
  }
}

function formatLogItem(val) {
  if (typeof val === 'string') return val;
  try {
    return JSON.stringify(val);
  } catch {
    return inspect(val, { depth: 2 });
  }
}

function safeLog(...args) {
  try {
    process.stderr.write(`[CatPawWorker] ${args.map(formatLogItem).join(' ')}\n`);
  } catch {
    // Never allow console logging to throw inside uncaught handlers
  }
}

process.env.NODE_ENV = 'development';
process.env.HOST = '127.0.0.1';
process.env.CATVOD_DISABLE_AUTOSTART = '1';

Object.assign(console, {
  log: safeLog,
  info: safeLog,
  warn: safeLog,
  error: safeLog,
  debug: safeLog,
});

process.on('uncaughtException', (err) => {
  safeLog('UNCAUGHT', err?.stack || String(err));
});
process.on('unhandledRejection', (err) => {
  safeLog('UNHANDLED', err?.stack || String(err));
});

// Expose CatVod message bridge port to the bundle
globalThis.catDartServerPort = () => bridgePort;

let httpServer = null;
let boundPort = 0;

// In-process auto-init state (eliminates extra Swift -> Node round-trips)
const initializedSpiders = new Set();
const initInFlight = new Map();
const loopbackAgent = new http.Agent({ keepAlive: true, maxSockets: 16 });

// Bridge event tracking (forwarded from main.mjs bridgeServer)
let lastOpenWebEvent = { url: '', ts: 0 };
let lastDanmuEvent = { url: '', ts: 0 };

// Short-lived /config cache (invalidated whenever profile is saved)
let cachedConfigResponse = null; // { body: Buffer, contentType: string, expiresAt: number }

function extractSpiderRoutePrefix(reqUrl) {
  if (!reqUrl) return null;
  const pathOnly = reqUrl.split('?')[0];
  const m = /^(\/spider\/[^/]+\/[^/]+)\/([^/]+)$/.exec(pathOnly);
  if (!m) return null;
  return { prefix: m[1], method: m[2] };
}

function triggerLoopbackInit(prefix) {
  if (initializedSpiders.has(prefix)) return Promise.resolve();
  const existing = initInFlight.get(prefix);
  if (existing) return existing;

  const p = new Promise((resolve) => {
    if (!boundPort) {
      resolve();
      return;
    }
    const payload = Buffer.from('{}');
    const req = http.request(
      {
        hostname: '127.0.0.1',
        port: boundPort,
        path: `${prefix}/init`,
        method: 'POST',
        agent: loopbackAgent,
        headers: {
          'content-type': 'application/json',
          'content-length': payload.length,
        },
        timeout: 12_000,
      },
      (res) => {
        res.resume();
        res.on('end', () => {
          initializedSpiders.add(prefix);
          initInFlight.delete(prefix);
          resolve();
        });
      }
    );
    req.on('error', () => {
      initInFlight.delete(prefix);
      resolve();
    });
    req.on('timeout', () => {
      req.destroy();
      initInFlight.delete(prefix);
      resolve();
    });
    req.end(payload);
  });

  initInFlight.set(prefix, p);
  return p;
}

globalThis.catServerFactory = (handler) => {
  httpServer = http.createServer((req, res) => {
    const reqStartTs = Date.now();
    const urlPath = (req.url || '').split('?')[0];

    // Fast path: serve cached GET /config in <1ms
    if (req.method === 'GET' && urlPath === '/config' && cachedConfigResponse && Date.now() < cachedConfigResponse.expiresAt) {
      res.writeHead(200, {
        'content-type': cachedConfigResponse.contentType,
        'content-length': cachedConfigResponse.body.length,
      });
      res.end(cachedConfigResponse.body);
      return;
    }

    const dispatch = async () => {
      const spiderInfo = req.method === 'POST' ? extractSpiderRoutePrefix(req.url) : null;
      if (spiderInfo && spiderInfo.method !== 'init' && !initializedSpiders.has(spiderInfo.prefix)) {
        await triggerLoopbackInit(spiderInfo.prefix);
      }

      // Attach captured bridge events onto /detail and /play response headers
      if (spiderInfo && (spiderInfo.method === 'detail' || spiderInfo.method === 'play')) {
        const origWriteHead = res.writeHead.bind(res);
        res.writeHead = (...args) => {
          if (spiderInfo.method === 'detail' && lastOpenWebEvent.ts >= reqStartTs && lastOpenWebEvent.url) {
            res.setHeader('x-lgerkino-opened-web-url', lastOpenWebEvent.url);
          }
          if (spiderInfo.method === 'play' && lastDanmuEvent.ts >= reqStartTs && lastDanmuEvent.url) {
            res.setHeader('x-lgerkino-danmu-url', lastDanmuEvent.url);
          }
          return origWriteHead(...args);
        };
      }

      // Cache GET /config body on first fetch
      if (req.method === 'GET' && urlPath === '/config') {
        const chunks = [];
        const origWrite = res.write.bind(res);
        const origEnd = res.end.bind(res);
        res.write = (chunk, encoding, cb) => {
          if (chunk) chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk, encoding));
          return origWrite(chunk, encoding, cb);
        };
        res.end = (chunk, encoding, cb) => {
          if (chunk && typeof chunk !== 'function') {
            chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk, encoding));
          }
          if (res.statusCode === 200 && chunks.length > 0) {
            const full = Buffer.concat(chunks);
            if (full.length > 10) {
              cachedConfigResponse = {
                body: full,
                contentType: String(res.getHeader('content-type') || 'application/json; charset=utf-8'),
                expiresAt: Date.now() + 8_000,
              };
            }
          }
          return origEnd(chunk, encoding, cb);
        };
      }

      const maybePromise = handler.call(httpServer, req, res);
      if (maybePromise && typeof maybePromise.then === 'function') {
        await maybePromise;
      }
    };

    dispatch().catch((err) => {
      safeLog('HANDLER_ERR', err?.stack || String(err));
      if (!res.headersSent) {
        res.writeHead(500, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ error: err?.message || String(err) }));
      }
    });
  });

  httpServer.keepAliveTimeout = 60_000;
  httpServer.headersTimeout = 65_000;

  httpServer.on('listening', () => {
    const addr = httpServer.address();
    if (addr && typeof addr === 'object') {
      boundPort = addr.port;
    }
  });

  const origListen = httpServer.listen.bind(httpServer);
  httpServer.listen = (...args) => {
    const cb = args.find((a) => typeof a === 'function');
    return origListen(0, '127.0.0.1', cb);
  };

  return httpServer;
};

parentPort.on('message', (msg) => {
  if (!msg || typeof msg !== 'object') return;
  if (typeof msg.bridgePort === 'number' && msg.bridgePort > 0) {
    bridgePort = msg.bridgePort;
  }
  if (msg.type === 'profileSaved') {
    cachedConfigResponse = null;
    return;
  }
  if (msg.type === 'bridgeEvent') {
    if (msg.kind === 'openWeb' && msg.url) {
      lastOpenWebEvent = { url: msg.url, ts: Date.now() };
    } else if (msg.kind === 'danmuPush' && msg.url) {
      lastDanmuEvent = { url: msg.url, ts: Date.now() };
    }
    return;
  }
  if (msg.type === 'relisten') {
    const reqId = msg.reqId;
    if (!httpServer) {
      parentPort.postMessage({ type: 'relistened', reqId, error: 'server not initialized' });
      return;
    }
    const previousPort = boundPort;
    const onError = (err) => {
      httpServer.off('listening', onListening);
      parentPort.postMessage({ type: 'relistened', reqId, error: err?.message || String(err) });
    };
    const onListening = () => {
      httpServer.off('error', onError);
      const addr = httpServer.address();
      boundPort = addr && typeof addr === 'object' ? addr.port : 0;
      cachedConfigResponse = null;
      parentPort.postMessage({ type: 'relistened', reqId, port: boundPort, previousPort });
    };
    try {
      httpServer.close();
      httpServer.once('error', onError);
      httpServer.once('listening', onListening);
      httpServer.listen();
    } catch (err) {
      httpServer.off('error', onError);
      httpServer.off('listening', onListening);
      parentPort.postMessage({ type: 'relistened', reqId, error: err?.message || String(err) });
    }
  }
});

async function loadOptionalUserConfig(req, cfgPath) {
  if (!cfgPath || !fs.existsSync(cfgPath)) return undefined;
  try {
    const cfgMod = req(cfgPath);
    const val = cfgMod?.default ?? cfgMod;
    if (val && typeof val === 'object' && Object.keys(val).length > 0) {
      return val;
    }
  } catch (cjsErr) {
    // Support ESM `export default { ... }` config files as well
    try {
      const esmMod = await import(pathToFileURL(cfgPath).href);
      const val = esmMod?.default ?? esmMod;
      if (val && typeof val === 'object' && Object.keys(val).length > 0) {
        return val;
      }
    } catch {
      safeLog('CONFIG_LOAD_SKIPPED', cjsErr?.message || String(cjsErr));
    }
  }
  return undefined;
}

async function boot() {
  try {
    const req = createRequire(bundlePath);
    const userConfig = await loadOptionalUserConfig(req, configPath);

    const bundleMod = req(bundlePath);
    const startFn = bundleMod?.start ?? bundleMod?.default?.start;
    if (typeof startFn !== 'function') {
      throw new Error('该脚本不是有效的 CatPawOpen/CatVodNode 包（缺少 start 入口）');
    }

    // Pass undefined when no user config exists so the bundle preserves its built-in defaults
    if (userConfig !== undefined) {
      await startFn(userConfig);
    } else {
      await startFn();
    }

    const deadline = Date.now() + 25_000;
    while (!httpServer?.listening) {
      if (Date.now() > deadline) {
        throw new Error('CatPawOpen 服务启动超时');
      }
      await new Promise((r) => setTimeout(r, 30));
    }

    const addr = httpServer.address();
    boundPort = addr && typeof addr === 'object' ? addr.port : 0;
    if (!boundPort) {
      throw new Error('无法获取 CatPawOpen 监听端口');
    }
    parentPort.postMessage({ type: 'ready', port: boundPort });
  } catch (err) {
    parentPort.postMessage({ type: 'ready', error: err?.message || String(err) });
  }
}

boot();
