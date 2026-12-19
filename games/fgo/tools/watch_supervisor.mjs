// 守护进程：监控脚本异常退出时自动拉起；正常退出（STOP_INTERLUDE）则停止。
import { spawn } from 'node:child_process';
import fs from 'node:fs';
const NODE = 'C:\\Program Files\\nodejs\\node.exe';
const WATCH = 'games/fgo/tools/interlude_watch.mjs';
const ARGS = ['--max-minutes=720', '--interval=5', '--screenshot-every=30', '--stall-seconds=75'];
const WD = 'D:\\Coding\\fgo-next';
const LOG = 'D:\\Coding\\fgo-next\\debug\\watch_supervisor.log';
function log(s) {
  fs.appendFileSync(LOG, new Date().toISOString().slice(0, 19) + ' ' + s + '\n', 'utf8');
}
let restarts = 0;
function start() {
  const child = spawn(NODE, [WATCH, ...ARGS], { cwd: WD, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
  log('supervisor: started watch pid=' + child.pid + ' restarts=' + restarts);
  child.stdout.on('data', d => { for (const l of d.toString('utf8').split(/\r?\n/)) if (l.trim()) log('watch: ' + l.trim()); });
  child.stderr.on('data', d => { for (const l of d.toString('utf8').split(/\r?\n/)) if (l.trim()) log('watch-err: ' + l.trim()); });
  child.on('exit', (code, signal) => {
    log('supervisor: watch exited code=' + code + ' signal=' + signal);
    if (code === 0 || signal) { log('supervisor: normal stop, exit'); return; }
    try { fs.copyFileSync('D:\\Coding\\fgo-next\\debug\\interlude_watch.log', 'D:\\Coding\\fgo-next\\debug\\interlude_watch.crash-' + Date.now() + '.log'); } catch {}
    restarts++;
    setTimeout(start, 5000);
  });
}
start();