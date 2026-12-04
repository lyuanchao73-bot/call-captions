// 极简实时字幕示例服务器（仅用 Node 内置模块）
// 启动：SUB_KEY=my-secret PORT=8787 node example-server.mjs
import http from 'node:http';
import { timingSafeEqual } from 'node:crypto';

const SUB_KEY = String(process.env.SUB_KEY || '').trim();
const PORT = Number(process.env.PORT || 8787);
if (!SUB_KEY) { console.error('请先设置环境变量 SUB_KEY'); process.exit(1); }

const MAX_LINES = 6;
const ENDED_KEEP_MS = 10_000;
let state = { active: false, status: 'ended', callId: null, partner: undefined, lines: [], updatedAt: 0, endedAt: 0 };

const authOk = (req, url) => {
  const a = Buffer.from(String(url.searchParams.get('key') || req.headers['x-sub-key'] || ''));
  const b = Buffer.from(SUB_KEY);
  return a.length === b.length && timingSafeEqual(a, b);
};

const sendJson = (res, code, data) => {
  res.writeHead(code, { 'Content-Type': 'application/json; charset=utf-8' });
  res.end(JSON.stringify(data));
};

const readBody = req => new Promise((resolve, reject) => {
  let raw = '';
  req.on('data', c => { raw += c; if (raw.length > 65536) reject(new Error('too large')); });
  req.on('end', () => { try { resolve(raw ? JSON.parse(raw) : {}); } catch { resolve({}); } });
  req.on('error', reject);
});

http.createServer(async (req, res) => {
  const url = new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`);
  if (!authOk(req, url)) return sendJson(res, 401, { error: 'unauthorized' });

  if (req.method === 'GET' && url.pathname === '/api/subtitles/live') {
    if (state.active && state.status === 'ended' && Date.now() - state.endedAt > ENDED_KEEP_MS) {
      state = { active: false, status: 'ended', callId: null, partner: undefined, lines: [], updatedAt: Date.now(), endedAt: 0 };
    }
    if (!state.active) return sendJson(res, 200, { active: false, lines: [] });
    return sendJson(res, 200, {
      active: true, status: state.status, callId: state.callId,
      ...(state.partner ? { partner: state.partner } : {}),
      lines: state.lines.slice(-MAX_LINES), updatedAt: state.updatedAt,
    });
  }

  if (req.method === 'POST' && url.pathname === '/push') {
    const body = await readBody(req).catch(() => null);
    const text = String(body?.text ?? body?.display ?? '').trim();
    if (!text) return sendJson(res, 400, { error: 'text required' });
    const now = Date.now();
    if (!state.active || state.status === 'ended') {
      state = { active: true, status: 'active', callId: `call-${now}`, partner: undefined, lines: [], updatedAt: now, endedAt: 0 };
    }
    const role = body.role === 'her' || body.role === 'user' ? 'her' : 'him';
    const name = String(body.name || '').trim() || undefined;
    if (body.partner) state.partner = String(body.partner).trim() || undefined;
    state.lines = [...state.lines, { role, ...(name ? { name } : {}), display: text, at: now }].slice(-MAX_LINES);
    state.updatedAt = now;
    return sendJson(res, 200, { ok: true, count: state.lines.length });
  }

  if (req.method === 'POST' && url.pathname === '/end') {
    if (state.active) { state.status = 'ended'; state.endedAt = Date.now(); state.updatedAt = state.endedAt; }
    return sendJson(res, 200, { ok: true });
  }

  sendJson(res, 404, { error: 'not found' });
}).listen(PORT, () => console.log(`[sub-example] listening on http://127.0.0.1:${PORT}`));
