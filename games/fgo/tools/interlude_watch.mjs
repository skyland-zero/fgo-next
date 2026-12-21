// 幕间物语自动化长期监控（automation-mcp stdio / Node）
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../..');
const EXE = process.env.AUTOMATION_MCP_EXE || path.join(ROOT, 'zig-out', 'bin', 'automation-mcp.exe');
const TEMPLATES = path.join(ROOT, 'games/fgo/templates');
const FALLBACK = path.join(ROOT, 'games/fgo/templates');
const OCR = path.join(ROOT, 'assets/ocr');
const SHOTS = path.join(ROOT, 'debug', 'mcp_shots');
const DEVICE = process.env.AUTOMATION_DEVICE || 'mumu:0';
const FALLBACK_DEVICE = '127.0.0.1:16384';
const LOG = path.join(ROOT, 'debug', 'interlude_watch.log');
const STATE = path.join(ROOT, 'debug', 'interlude_watch_state.json');
const STOP = path.join(ROOT, 'debug', 'STOP_INTERLUDE');

fs.mkdirSync(SHOTS, { recursive: true });
fs.mkdirSync(path.dirname(LOG), { recursive: true });
// 保留上一次崩溃/上一会话的日志，避免重启后覆盖掉 panic 栈。
try {
  if (fs.existsSync(LOG) && fs.statSync(LOG).size > 0) fs.copyFileSync(LOG, LOG.replace(/\.log$/, '.prev.log'));
} catch {}
fs.writeFileSync(LOG, '', 'utf8');
try { if (fs.existsSync(STOP)) fs.unlinkSync(STOP); } catch {}

const recent = [];
const alertCooldown = new Map();
let stateObj = {};

function ts() { return new Date().toISOString().slice(0, 19); }
function log(line) {
  const full = ts() + ' ' + line;
  fs.appendFileSync(LOG, full + '\n', 'utf8');
  recent.push({ t: Date.now(), s: full });
  if (recent.length > 400) recent.shift();
}
function saveState(extra = {}) {
  stateObj = { ...stateObj, ...extra, updated: ts() };
  fs.writeFileSync(STATE, JSON.stringify(stateObj, null, 2), 'utf8');
}
function alert(key, msg, cooldown = 90000) {
  const now = Date.now();
  if (now - (alertCooldown.get(key) ?? -1e12) < cooldown) return;
  alertCooldown.set(key, now);
  log('### ALERT [' + key + '] ' + msg);
  log('--- 最近日志上下文 ---');
  for (const r of recent.slice(-18)) log('  ' + r.s);
  log('--- 上下文结束 ---');
  saveState({ alert: msg, alert_time: ts() });
}

const proc = spawn(EXE, ['-templates', TEMPLATES, '-templates-fallback', FALLBACK,
  '-ocr', OCR, '-screenshot-dir', SHOTS, '-device', DEVICE],
  { stdio: ['pipe', 'pipe', 'pipe'], windowsHide: true });

proc.stderr.on('data', d => {
  for (const line of d.toString('utf8').split(/\r?\n/)) {
    const t = line.trim();
    if (!t) continue;
    // MuMu 渲染/输入层每次触控都会往 stderr 打坐标轨迹，逐行记录会淹没监控日志。
    if (/^(x: \d+, y: \d+, width:|after convert, x_point:)/.test(t)) continue;
    log('[mcp-err] ' + t);
  }
});

let buf = '';
const waiters = [];
proc.stdout.on('data', d => {
  buf += d.toString('utf8');
  for (;;) {
    const i = buf.indexOf('\n');
    if (i < 0) break;
    let line = buf.slice(0, i).replace(/\r$/, '');
    buf = buf.slice(i + 1);
    if (!line.trim()) continue;
    let msg;
    try { msg = JSON.parse(line); } catch { log('[badjson] ' + line.slice(0, 300)); continue; }
    if (msg.id != null) {
      const k = waiters.findIndex(w => w.id === msg.id);
      if (k >= 0) waiters.splice(k, 1)[0].resolve(msg);
      else log('[unmatched] ' + JSON.stringify(msg).slice(0, 300));
    } else {
      log('[notify] ' + JSON.stringify(msg).slice(0, 300));
    }
  }
});
let shuttingDown = false;
proc.on('exit', code => {
  log('[mcp-exit] ' + code);
  if (!shuttingDown) {
    log('[fatal] MCP 子进程退出，监控即将重启');
    saveState({ running: false, fatal: 'mcp-exit:' + code });
    setTimeout(() => {
      try { fs.copyFileSync(LOG, LOG.replace(/\.log$/, '.crash-' + Date.now() + '.log')); } catch {}
      process.exit(2);
    }, 1500);
  }
});

let nextId = 1;
function rpc(method, params, timeoutMs = 60000) {
  const id = nextId++;
  return new Promise(resolve => {
    const timer = setTimeout(() => {
      const k = waiters.findIndex(w => w.id === id);
      if (k >= 0) waiters.splice(k, 1);
      resolve({ error: 'timeout', id, method });
    }, timeoutMs);
    waiters.push({ id, resolve: v => { clearTimeout(timer); resolve(v); } });
    proc.stdin.write(JSON.stringify({ jsonrpc: '2.0', id, method, params: params ?? {} }) + '\n');
  });
}
function tool(name, args, timeoutMs = 120000) {
  return rpc('tools/call', { name, arguments: args ?? {} }, timeoutMs);
}
function ttext(r) {
  try { return r.result.content[0].text; } catch { return JSON.stringify(r); }
}
function tobj(r) {
  const t = ttext(r);
  try { return JSON.parse(t); } catch { return { _raw: t }; }
}
const sleep = ms => new Promise(r => setTimeout(r, ms));

async function connectWatchDevice() {
  const candidates = [DEVICE, FALLBACK_DEVICE].filter((v, i, a) => v && a.indexOf(v) === i);
  for (const serial of candidates) {
    const r = await tool('connect_device', { serial }, 60000);
    const o = tobj(r);
    log('[connect] ' + serial + ' ' + ttext(r).slice(0, 400));
    if (o && (o.connected === true || o.ok === true)) {
      if (serial !== DEVICE) saveState({ device: serial });
      return serial;
    }
  }
  log('[connect] 所有候选设备连接失败');
  return null;
}

async function main() {
  const arg = (name, d) => {
    const a = process.argv.find(x => x.startsWith('--' + name + '='));
    return a ? a.slice(name.length + 3) : d;
  };
  const maxMinutes = Number(arg('max-minutes', 720));
  const intervalMs = Number(arg('interval', 5)) * 1000;
  const shotEveryMs = Number(arg('screenshot-every', 30)) * 1000;
  const stallMs = Number(arg('stall-seconds', 75)) * 1000;

  const init = await rpc('initialize', {
    protocolVersion: '2024-11-05', capabilities: {},
    clientInfo: { name: 'interlude-watch', version: '1.0' }}, 30000);
  log('[init] ' + JSON.stringify(init).slice(0, 300));
  proc.stdin.write(JSON.stringify({ jsonrpc: '2.0', method: 'notifications/initialized', params: {} }) + '\n');

  await connectWatchDevice();
  log('[preflight-shot] ' + ttext(await tool('screenshot', { filename: 'watch_preflight.jpg' }, 60000)).slice(0, 300));
  log('[status-before] ' + JSON.stringify(tobj(await tool('status', {}, 30000))).slice(0, 600));

  const opts = { task_id: 'interlude', max_challenges: 0, skip_story: true,
                 auto_handle_restrictions: true, battle_profile: 'fast' };
  let restarts = 0;
  let lastStart = Date.now();
  async function startTask(tag) {
    log('[' + (tag || 'start_task') + '] ' + ttext(await tool('start_task', opts, 60000)).slice(0, 500));
    lastStart = Date.now();
    saveState({ task_started: true, running: true, restarts });
  }
  await startTask('start_task');

  let lastId = 0, lastLogTime = Date.now(), lastShot = 0;
  let lastTurn = -1, lastStage = '';
  const start = Date.now();
  let totalLogs = 0, seenRunning = true, tick = 0;
  const recentMsgs = [];

  for (;;) {
    if (fs.existsSync(STOP)) {
      log('[stop-file] 请求 stop_task');
      log('[stop_task] ' + ttext(await tool('stop_task', {}, 30000)).slice(0, 300));
      saveState({ running: false, stop_reason: 'stop-file' });
      break;
    }
    if (Date.now() - start > maxMinutes * 60 * 1000) {
      log('[timeout] 达到最长监控时间');
      saveState({ running: false, stop_reason: 'timeout' });
      break;
    }

    const evs = tobj(await tool('events', { after_id: lastId, limit: 80 }, 30000));
    for (const ev of (evs.events || [])) {
      const eid = ev.id ?? lastId;
      if (eid > lastId) lastId = eid;
      const kind = ev.event || '';
      let d = ev.data ?? {};
      if (typeof d === 'string') d = { message: d };
      if (kind === 'log') {
        totalLogs++;
        lastLogTime = Date.now();
        const lvl = d.level || '';
        const msg = d.msg || d.message || '';
        log('[log#' + eid + '] ' + lvl + ' ' + msg);
        if (['失败', '败北', '卡住', '超时', '错误', 'error', '不确定', '停机', '结束（完成'].some(k => msg.includes(k))) {
          log('[FLAG#' + eid + '] ' + msg);
        }
        recentMsgs.push(msg);
        if (recentMsgs.length > 12) recentMsgs.shift();
        if (recentMsgs.length >= 8 && new Set(recentMsgs.slice(-8)).size === 1) {
          alert('repeat', '连续 8 条相同日志：' + recentMsgs.at(-1).slice(0, 100));
        }
      } else if (kind === 'status') {
        const s = d.status ?? d;
        const stTurn = s.turn ?? 0;
        const stStage = s.stage ?? '';
        if (stTurn !== lastTurn || stStage !== lastStage) {
          lastLogTime = Date.now();
          lastTurn = stTurn;
          lastStage = stStage;
        }
        log('[status#' + eid + '] ' + JSON.stringify(d).slice(0, 300));
      } else if (kind !== 'frame') {
        log('[event#' + eid + '] ' + kind + ' ' + JSON.stringify(d).slice(0, 200));
      }
    }

    const st = tobj(await tool('status', {}, 30000));
    const status = st.status ?? st;
    const stage = status.stage ?? '';
    const turn = status.turn ?? 0;
    const running = !!status.task_id;
    if (turn !== lastTurn || stage !== lastStage) {
      lastLogTime = Date.now();
      lastTurn = turn;
      lastStage = stage;
    }
    tick++;
    log('[tick#' + tick + '] running=' + running + ' stage=' + stage + ' turn=' + turn +
        ' logs=' + totalLogs + ' last_event=#' + lastId +
        ' idle=' + ((Date.now() - lastLogTime) / 1000).toFixed(0) + 's');
    saveState({ running, stage, turn, last_event_id: lastId, total_logs: totalLogs,
                idle_seconds: Number(((Date.now() - lastLogTime) / 1000).toFixed(1)), alert: null });

    if (seenRunning && !running) {
      log('[task-ended] 任务进程报告已结束（task_id 为空）');
      alert('task-ended', '任务意外结束，status=' + JSON.stringify(status).slice(0, 300), 0);
      if (Date.now() - lastStart > 180000) restarts = 0;
      if (restarts < 6 && !fs.existsSync(STOP)) {
        restarts++;
        log('[auto-restart] ' + restarts + '/6，12 秒后重新启动任务');
        await sleep(12000);
        if (!fs.existsSync(STOP)) {
          await startTask('auto-restart');
          seenRunning = true;
          lastLogTime = Date.now();
          lastTurn = -1;
          lastStage = '';
          recentMsgs.length = 0;
        }
      } else {
        log('[auto-restart] 已达重启上限或收到停止信号，结束监控');
        saveState({ running: false, stop_reason: 'restart-limit' });
        break;
      }
    }
    seenRunning = running;

    if (running && Date.now() - lastLogTime > stallMs) {
      alert('stall', '超过 ' + (stallMs / 1000) + 's 无新日志，stage=' + stage + ' turn=' + turn);
    }

    if (Date.now() - lastShot >= shotEveryMs) {
      lastShot = Date.now();
      log('[shot] ' + ttext(await tool('screenshot', { filename: 'watch_' + lastShot + '.jpg' }, 60000)).slice(0, 250));
    }

    await sleep(intervalMs);
  }
}
main().then(() => {
  shuttingDown = true;
  try { proc.stdin.end(); } catch {}
  try { proc.kill(); } catch {}
  fs.appendFileSync(LOG, ts() + ' [exit] 监控进程退出\n', 'utf8');
}).catch(e => {
  shuttingDown = true;
  log('[fatal] ' + (e && e.stack ? e.stack : e));
  saveState({ running: false, fatal: String(e) });
  try { proc.kill(); } catch {}
  process.exit(2);
});