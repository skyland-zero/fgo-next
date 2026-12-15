import { spawn } from 'node:child_process';
import fs from 'node:fs';

const args = process.argv.slice(2);
const get = (k, d) => { const i = args.indexOf('--'+k); return i>=0 && i+1<args.length ? args[i+1] : d; };
const exe = get('exe', 'D:\\Coding\\fgo-next\\zig-out\\bin\\fgo-mcp.exe');
const templates = get('templates', 'assets/templates');
const templatesFallback = get('templates-fallback', '../fgo-go/assets/templates');
const ocrDir = get('ocr', '../fgo-go/assets/ocr');
const device = get('device', '127.0.0.1:16384');
const screenshotDir = get('screenshot-dir', 'D:\\Coding\\fgo-next\\debug\\mcp_shots');
fs.mkdirSync(screenshotDir, { recursive: true });

const proc = spawn(exe, ['-templates',templates,'-templates-fallback',templatesFallback,'-ocr',ocrDir,'-screenshot-dir',screenshotDir,'-device',device], {stdio:['pipe','pipe','pipe'], windowsHide:true});
proc.stderr.on('data', d=>{ for(const line of d.toString('utf8').split(/\r?\n/)) if(line.trim()) console.log('[mcp-err]', line); });
let buf=''; const waiters=[];
proc.stdout.on('data', d=>{ buf+=d.toString('utf8'); while(true){ const idx=buf.indexOf('\n'); if(idx<0) break; let line=buf.slice(0,idx); buf=buf.slice(idx+1); line=line.replace(/\r$/,''); if(!line.trim()) continue; let msg; try{msg=JSON.parse(line);}catch{console.log('[bad]',line.slice(0,200)); continue;} if(msg.id!==undefined&&msg.id!==null){ const i=waiters.findIndex(w=>w.id===msg.id); if(i>=0){waiters.splice(i,1)[0].resolve(msg);} } else { console.log('[notify]', JSON.stringify(msg).slice(0,300)); } } });
let nextId=1;
function send(obj){ proc.stdin.write(JSON.stringify(obj)+'\n'); }
function rpc(method, params, timeoutMs=60000){ const id=nextId++; return new Promise((resolve)=>{ const timer=setTimeout(()=>{ const i=waiters.findIndex(w=>w.id===id); if(i>=0) waiters.splice(i,1); resolve({error:'timeout',id,method}); }, timeoutMs); waiters.push({id, resolve:(v)=>{clearTimeout(timer); resolve(v);}}); send({jsonrpc:'2.0',id,method,params:params??{}}); }); }
function tool(name, arguments_, timeoutMs=120000){ return rpc('tools/call',{name,arguments:arguments_??{}}, timeoutMs); }
function toolText(resp){ try{return resp.result.content[0].text;}catch{return JSON.stringify(resp);} }
const sleep=(ms)=>new Promise(r=>setTimeout(r,ms));

async function main(){
  console.log('[init]', JSON.stringify(await rpc('initialize',{protocolVersion:'2024-11-05',capabilities:{},clientInfo:{name:'probe',version:'1.0'}},30000)).slice(0,500));
  send({jsonrpc:'2.0',method:'notifications/initialized',params:{}});
  console.log('[connect]', toolText(await tool('connect_device',{serial:device},60000)));
  console.log('[status]', toolText(await tool('status',{},30000)));
  console.log('[screenshot]', toolText(await tool('screenshot',{filename:'probe.jpg'},60000)));

  const names = [
    'battle/attack','battle/attack_btn','battle/next','battle/next_btn',
    'quest/next','quest/next_btn','quest/close','quest/quest_clear','quest/apply_friend',
    'quest/support_list','quest/support_confirm',
    'interlude/entrance','interlude/quest_mark','interlude/clear','interlude/story',
    'menu/terminal','menu/free_quest','menu/interlude',
    'dialog/close','dialog/cancel','dialog/ok',
    'quest/result_next','quest/bond_up','quest/master_exp',
  ];
  for (const name of names){
    const r = await tool('match',{name, threshold:0.08},60000);
    console.log(`[match ${name}]`, toolText(r).slice(0,300));
  }
  // also try to OCR a few regions
  for (const roi of [{x:0,y:0,w:1280,h:120},{x:0,y:560,w:1280,h:160},{x:400,y:300,w:480,h:120}]) {
    const r = await tool('ocr', roi, 60000);
    console.log(`[ocr ${roi.x},${roi.y},${roi.w},${roi.h}]`, toolText(r).slice(0,500));
  }
  // list interlude templates
  const tn = await tool('template_names',{prefix:''},60000);
  const txt = toolText(tn);
  try {
    const names = JSON.parse(txt).names || [];
    const filt = names.filter(n=>n.includes('interlude')||n.includes('幕间')||n.includes('next')||n.includes('attack')||n.includes('result'));
    console.log('[templates relevant]', JSON.stringify(filt.slice(0,80)));
    console.log('[templates total]', names.length);
  } catch { console.log('[templates raw]', txt.slice(0,500)); }

  proc.stdin.end();
  setTimeout(()=>{ try{proc.kill();}catch{} process.exit(0); }, 500);
}
main().catch(e=>{ console.error(e); process.exit(1); });
