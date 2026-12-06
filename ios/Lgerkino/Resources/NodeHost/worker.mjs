// Lgerkino CatPawOpen Worker Thread
// Runs a single CatPawOpen (Fastify / CatVodNode) spider bundle in an isolated Worker thread
// with a bounded V8 heap so a memory-heavy bundle never crashes the host iOS app.
import http from 'node:http';
import { createRequire } from 'node:module';
import { parentPort, workerData } from 'node:worker_threads';
import { inspect } from 'node:util';

const { bundlePath, configPath, bridgePort: initialBridgePort } = workerData;
let bridgePort = initialBridgePort;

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

globalThis.catServerFactory = (handler) => {
  httpServer = http.createServer((req, res) => {
    try {
      const maybePromise = handler.call(httpServer, req, res);
      if (maybePromise && typeof maybePromise.then === 'function') {
        maybePromise.catch((err) => {
          safeLog('HANDLER_ERR', err?.stack || String(err));
          if (!res.headersSent) {
            res.writeHead(500, { 'content-type': 'application/json' });
            res.end(JSON.stringify({ error: err?.message || String(err) }));
          }
        });
      }
    } catch (err) {
      safeLog('HANDLER_SYNC_ERR', err?.stack || String(err));
      if (!res.headersSent) {
        res.writeHead(500, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ error: err?.message || String(err) }));
      }
    }
  });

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

async function boot() {
  try {
    const req = createRequire(bundlePath);
    let userConfig = {};
    if (configPath) {
      try {
        const cfgMod = req(configPath);
        userConfig = cfgMod?.default ?? cfgMod ?? {};
      } catch (err) {
        safeLog('CONFIG_LOAD_SKIPPED', err?.message || String(err));
      }
    }

    const bundleMod = req(bundlePath);
    const startFn = bundleMod?.start ?? bundleMod?.default?.start;
    if (typeof startFn !== 'function') {
      throw new Error('该脚本不是有效的 CatPawOpen/CatVodNode 包（缺少 start 入口）');
    }

    await startFn(userConfig);

    const deadline = Date.now() + 25_000;
    while (!httpServer?.listening) {
      if (Date.now() > deadline) {
        throw new Error('CatPawOpen 服务启动超时');
      }
      await new Promise((r) => setTimeout(r, 50));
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
