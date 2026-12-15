import { spawn } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

function parseArgs(argv) {
  const out = {};
  for (let i = 2; i < argv.length; i++) {
    const a = argv[i];
    if (a.startsWith('--')) {
      const k = a.slice(2);
      const v = (i + 1 < argv.length && !argv[i+1].startsWith('--')) ? argv[++i] : 'true';
      out[k] = v;
    }
  }
  return out;
}

const args = parseArgs(process.argv);
const exe = args.exe || 'D:\\Coding\\fgo-next\\zig-out\\bin\\fgo-mcp.exe';
const templates = args.templates || 'assets/templates';
const templatesFallback = args['templates-fallback'] || '../fgo-go/assets/templates';
const ocr = args.ocr || '../fgo-go/assets/ocr';
const device = args.device || '127.0.0.1:16384';
const task = args.task || 'interlude';
const screenshotDir = args['screenshot-dir'] || 'D:\\Coding\\fgo-next\\debug\\mcp_shots';
const intervalMs = Number(args['interval-ms'] || '5000');
const maxMinutes = Number(args['max-minutes'] || '120');
const stopFile = args['stop-file'] || 'D:\\Coding\\fgo-next\\debug\\STOP_INTERLUDE';
const noStart = args['no-start'] === 'true';

fs.mkdirSync(screenshotDir, { recursive: true });
try { if (fs.existsSync(stopFile)) fs.unlinkSync(stopFile); } catch {}

const cmdArgs = ['-templates', templates, '-templates-fallback', templatesFallback, '-ocr', ocr, '-screenshot-dir', screenshotDir, '-device', device];
console.log('[spawn]', exe, cmdArgs.join(' '));
const proc = spawn(exe, cmdArgs, { stdio: ['pipe', 'pipe', 'pipe'], windowsHide: true });

proc.stderr.on('data', (d) => {
  for (const line of d.toString('utf8').split(/\r?\n/)) {
    if (line.trim()) console.log('[mcp-err]', line);
  }
});

let buf = '';
const waiters = [];
proc.stdout.on('data', (d) => {
  buf += d.toString('utf8');
  while (true) {
    const idx = buf.indexOf('\n');
    if (idx < 0) break;
    let line = buf.slice(0, idx);
    buf = buf.slice(idx + 1);
    line = line.replace(/\r$/, '');
    if (!line.trim()) continue;
    let msg;
    try { msg = JSON.parse(line); } catch (e) { console.log('[badjson]', line.slice(0, 500)); continue; }
    if (msg.id !== undefined && msg.id !== null) {
      const i = waiters.findIndex(w => w.id === msg.id);
      if (i >= 0) {
        const w = waiters.splice(i, 1)[0];
        w.resolve(msg);
      } else {
        console.log('[unmatched]', JSON.stringify(msg).slice(0, 500));
      }
    } else {
      console.log('[notify]', JSON.stringify(msg).slice(0, 500));
    }
  }
});
proc.on('exit', (code) => { console.log('[mcp-exit]', code); process.exit(code ?? 0); });

let nextId = 1;
function send(obj) {
  proc.stdin.write(JSON.stringify(obj) + '\n');
}
function rpc(method, params, timeoutMs = 60000) {
  const id = nextId++;
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      const i = waiters.findIndex(w => w.id === id);
      if (i >= 0) waiters.splice(i, 1);
      resolve({ error: 'timeout', id, method });
    }, timeoutMs);
    waiters.push({ id, resolve: (v) => { clearTimeout(timer); resolve(v); } });
    send({ jsonrpc: '2.0', id, method, params: params ?? {} });
  });
}
function tool(name, arguments_, timeoutMs = 120000) {
  return rpc('tools/call', { name, arguments: arguments_ ?? {} }, timeoutMs);
}
function toolText(resp) {
  try { return resp.result.content[0].text; } catch { return JSON.stringify(resp); }
}
const sleep = (ms) => new Promise(r => setTimeout(r, ms));

async function main() {
  const init = await rpc('initialize', { protocolVersion: '2024-11-05', capabilities: {}, clientInfo: { name: 'monitor', version: '1.0' } }, 30000);
  console.log('[init]', JSON.stringify(init).slice(0, 800));
  send({ jsonrpc: '2.0', method: 'notifications/initialized', params: {} });

  console.log('[connect]', toolText(await tool('connect_device', { serial: device }, 60000)));
  console.log('[status]', toolText(await tool('status', {}, 30000)));
  console.log('[screenshot]', toolText(await tool('screenshot', { filename: 'start.jpg' }, 60000)).slice(0, 1000));

  const tn = await tool('template_names', { prefix: 'interlude' }, 60000);
  console.log('[templates interlude]', toolText(tn).slice(0, 1000));

  if (!noStart) {
    console.log('[start_task]', toolText(await tool('start_task', { task_id: task }, 60000)));
  } else {
    console.log('[start_task] skipped (--no-start)');
  }

  let lastEventId = 0;
  let shotN = 0;
  let lastShot = 0;
  const started = Date.now();
  while (true) {
    if (fs.existsSync(stopFile)) {
      console.log('[stop-file] detected, stopping task...');
      console.log('[stop_task]', toolText(await tool('stop_task', {}, 30000)));
      break;
    }
    if ((Date.now() - started) > maxMinutes * 60 * 1000) {
      console.log('[timeout] max minutes reached');
      break;
    }

    const evResp = await tool('events', { after_id: lastEventId, limit: 80 }, 30000);
    const evText = toolText(evResp);
    try {
      const data = JSON.parse(evText);
      const evs = data.events || [];
      for (const ev of evs) {
        const eid = ev.id ?? lastEventId;
        if (eid > lastEventId) lastEventId = eid;
        const etype = ev.event || '';
        const d = ev.data ?? {};
        if (etype === 'log') {
          const lvl = d.level || '';
          const msg = d.msg || d.message || JSON.stringify(d);
          console.log(`[log#${eid}] ${lvl} ${msg}`);
        } else if (etype === 'status') {
          console.log(`[status#${eid}] ${JSON.stringify(d)}`);
        } else if (etype === 'frame') {
          // skip noisy frame events
        } else {
          console.log(`[event#${eid}] ${etype} ${JSON.stringify(d).slice(0, 500)}`);
        }
      }
    } catch {
      console.log('[events-raw]', evText.slice(0, 1000));
    }

    const st = await tool('status', {}, 30000);
    console.log('[status]', toolText(st));

    const now = Date.now();
    if (now - lastShot >= 30000) {
      shotN++;
      const sr = await tool('screenshot', { filename: `mon_${String(shotN).padStart(3,'0')}.jpg` }, 60000);
      console.log(`[shot#${shotN}]`, toolText(sr).slice(0, 500));
      lastShot = now;
    }

    await sleep(intervalMs);
  }
}

main().catch(e => { console.error('[fatal]', e); process.exit(1); });
