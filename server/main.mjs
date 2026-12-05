import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { readFile } from 'node:fs/promises';
import { openKernel } from './kernel.mjs';
import { Game, RequestError } from './game.mjs';

const frontend = fileURLToPath(new URL('../frontend/', import.meta.url));
const kernel = await openKernel(fileURLToPath(new URL('../lua_kernel/', import.meta.url)));
const game = new Game(kernel);
const port = Number(process.env.PORT ?? 4173);
const dayMs = 5000;
let started = false;
let timer;
let deadline;
// Express unfinished time at 1× so pauses and speed changes preserve day progress.
let remainingDayMs = dayMs;
let tail = Promise.resolve();

// Timer advances and HTTP actions share one ordered stream into the single Lua world.
function enqueue(work) {
  const result = tail.then(work);
  tail = result.catch(() => {});
  return result;
}

function stopDay() {
  if (timer === undefined) return;
  remainingDayMs = Math.max(0, deadline - performance.now()) * game.speed;
  clearTimeout(timer);
  timer = undefined;
}

function scheduleDay() {
  if (!started || game.snapshot.paused || timer !== undefined) return;
  const delay = remainingDayMs / game.speed;
  deadline = performance.now() + delay;
  const next = setTimeout(() => {
    enqueue(async () => {
      if (next !== timer) return;
      timer = undefined;
      await game.step();
      remainingDayMs = dayMs;
      scheduleDay();
    }).catch(error => console.error('游戏时钟已停止', error.message));
  }, Math.ceil(delay));
  timer = next;
}

async function readBody(request) {
  if (request.headers['content-type']?.split(';')[0].trim() !== 'application/json') {
    throw new RequestError(415, '请使用 application/json');
  }
  const parts = [];
  let bytes = 0;
  for await (const chunk of request) {
    bytes += chunk.length;
    if (bytes > 65536) throw new RequestError(413, '请求过大');
    parts.push(chunk);
  }
  try {
    const data = JSON.parse(Buffer.concat(parts).toString('utf8'));
    if (typeof data !== 'object' || data === null || Array.isArray(data)) throw Error();
    return data;
  } catch {
    throw new RequestError(400, '请求内容应为 JSON 对象');
  }
}

async function api(method, url, data) {
  if (method === 'GET') {
    if (url === '/api/state') {
      if (!started) {
        started = true;
        scheduleDay();
      }
      return game.state();
    }
    if (url === '/api/governance') return game.governance();
    if (url === '/api/reports') return game.fiscalReports();
    const observation = url.match(/^\/api\/reports\/observations\/(month|year)\/([1-9]\d*)$/);
    if (observation) return game.reportObservation(observation[1], observation[2]);
    const evidence = url.match(/^\/api\/reports\/(\d+)\/evidence$/);
    if (evidence) return game.reportEvidence(Number(evidence[1]));
    const agent = url.match(/^\/api\/agents\/([\w-]+)$/);
    if (agent) return game.agent(agent[1]);
  }
  if (method === 'POST') {
    const decree = url.match(/^\/api\/decrees\/([\w-]+)\/confirm$/);
    if (url === '/api/decrees' || decree) {
      if (data.session_id !== undefined && data.session_id !== game.reports.session_id) {
        throw new RequestError(409, '对局已变更，请核对本局草案后再提交');
      }
      return decree ? game.confirm(decree[1], data.interpretation) : game.submit(data.text);
    }
    if (url === '/api/pause') {
      if (data.paused !== game.snapshot.paused) {
        await game.pause(data.paused);
        if (data.paused) stopDay();
        else scheduleDay();
      }
      return game.state();
    }
    if (url === '/api/speed') {
      if (!Number.isInteger(data.speed) || data.speed < 1 || data.speed > 5) {
        throw new RequestError(400, '倍速必须为 1 至 5 的整数');
      }
      if (data.speed !== game.speed) {
        stopDay();
        game.speed = data.speed;
        scheduleDay();
      }
      return game.state();
    }
    if (url === '/api/reset') {
      const state = await game.reset();
      stopDay();
      remainingDayMs = dayMs;
      scheduleDay();
      return state;
    }
  }
  throw new RequestError(404, '接口不存在');
}

const mimeTypes = new Map(Object.entries({
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8',
  '.svg': 'image/svg+xml', '.png': 'image/png', '.webp': 'image/webp',
  '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.ico': 'image/x-icon',
  '.woff2': 'font/woff2', '.woff': 'font/woff',
  '.md': 'text/plain; charset=utf-8', '.txt': 'text/plain; charset=utf-8'
}));

async function staticFile(url, response) {
  // All scenes run in the same world. Keep their directory URLs canonical so
  // their styles, artwork and scripts can use relative paths.
  const scene = url.match(/^\/(room|studio|atlas|institutions)(\/?)$/);
  if (url === '/' || url === '/index.html' || (scene && !scene[2])) {
    response.writeHead(302, { Location: scene ? '/' + scene[1] + '/' : '/studio/' }).end();
    return;
  }
  let filename;
  try { filename = scene ? url + 'index.html' : decodeURIComponent(url); }
  catch { throw new RequestError(400, '资源路径无效'); }
  if (filename.includes('\\') || filename.includes('\0') || filename.split('/').some(part => part.startsWith('.'))) {
    throw new RequestError(404, '资源不存在');
  }
  const resolved = path.resolve(frontend, '.' + filename);
  const mime = mimeTypes.get(path.extname(resolved).toLowerCase());
  if (!resolved.startsWith(frontend) || !mime) throw new RequestError(404, '资源不存在');
  let file;
  try { file = await readFile(resolved); }
  catch { throw new RequestError(404, '资源不存在'); }
  response.writeHead(200, { 'Content-Type': mime }).end(file);
}

const server = http.createServer(async (request, response) => {
  response.setHeader('Cache-Control', 'no-store');
  response.setHeader('X-Content-Type-Options', 'nosniff');
  try {
    const host = request.headers.host;
    if (!/^(localhost|127\.0\.0\.1)(:\d+)?$/i.test(host ?? '')) throw new RequestError(403, '仅接受本机访问');
    const url = new URL(request.url, 'http://' + host);
    if (url.pathname.startsWith('/api/')) {
      const origin = request.headers.origin;
      if (origin && origin !== 'http://' + host) throw new RequestError(403, '仅接受游戏页面的同源请求');
      const data = request.method === 'POST' ? await readBody(request) : null;
      const result = await enqueue(() => api(request.method, url.pathname, data));
      response.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' }).end(JSON.stringify(result));
    } else if (request.method === 'GET' || request.method === 'HEAD') {
      await staticFile(url.pathname, response);
    } else throw new RequestError(405, '请求方式不受支持');
  } catch (error) {
    if (!error.status) console.error('游戏服务错误', error.message);
    const detail = error.status ? error.message : 'Lua 内核或本地服务出错，请检查服务终端';
    response.writeHead(error.status ?? 500, { 'Content-Type': 'application/json; charset=utf-8' })
      .end(JSON.stringify({ error: detail }));
  }
});

try {
  await game.reset();
  server.once('error', error => {
    console.error(error.message);
    kernel.close();
    process.exitCode = 1;
  });
  server.listen(port, '127.0.0.1', () => console.log(`国家模拟器 http://127.0.0.1:${server.address().port}/`));
} catch (error) {
  kernel.close();
  throw error;
}
for (const signal of ['SIGINT', 'SIGTERM']) {
  process.once(signal, () => {
    clearTimeout(timer);
    server.close();
    kernel.close();
  });
}
