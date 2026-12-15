import { spawn } from 'node:child_process';
import fs from 'node:fs';
const exe = 'D:\\Coding\\fgo-next\\zig-out\\bin\\fgo-mcp.exe';
const templates = 'assets/templates';
const templatesFallback = '../fgo-go/assets/templates';
const ocrDir = '../fgo-go/assets/ocr';
const device = '127.0.0.1:16384';
const screenshotDir = 'D:\\Coding\\fgo-next\\debug\\mcp_shots';
const proc = spawn(exe, ['-templates',templates,'-templates-fallback',templatesFallback,'-ocr',ocrDir,'-screenshot-dir',screenshotDir,'-device',device], {stdio:['pipe','pipe','pipe'], windowsHide:true});
proc.stderr.on('data', ()=>{});
let buf=''; const waiters=[];
proc.stdout.on('data', d=>{ buf+=d.toString('utf8'); while(true){ const idx=buf.indexOf('\n'); if(idx<0) break; let line=buf.slice(0,idx); buf=buf.slice(idx+1); line=line.replace(/\r$/,''); if(!line.trim()) continue; let msg; try{msg=JSON.parse(line);}catch{continue;} if(msg.id!=null){ const i=waiters.findIndex(w=>w.id===msg.id); if(i>=0){waiters.splice(i,1)[0].resolve(msg);} } } });
let nextId=1;
function send(obj){ proc.stdin.write(JSON.stringify(obj)+'\n'); }
function rpc(method, params, timeoutMs=60000){ const id=nextId++; return new Promise((resolve)=>{ const timer=setTimeout(()=>{ resolve({error:'timeout'}); }, timeoutMs); waiters.push({id, resolve:(v)=>{clearTimeout(timer); resolve(v);}}); send({jsonrpc:'2.0',id,method,params:params??{}}); }); }
function tool(name, arguments_, timeoutMs=120000){ return rpc('tools/call',{name,arguments:arguments_??{}}, timeoutMs); }
function toolText(resp){ try{return resp.result.content[0].text;}catch{return JSON.stringify(resp);} }
async function main(){
  await rpc('initialize',{protocolVersion:'2024-11-05',capabilities:{},clientInfo:{name:'probe2',version:'1.0'}},30000);
  send({jsonrpc:'2.0',method:'notifications/initialized',params:{}});
  console.log('[connect]', toolText(await tool('connect_device',{serial:device},60000)));
  console.log('[screenshot]', toolText(await tool('screenshot',{filename:'probe2.jpg'},60000)));
  const tn = await tool('template_names',{prefix:''},60000);
  console.log('[templates]', toolText(tn).slice(0,4000));
  // OCR full screen in bands
  for (const roi of [
    {x:0,y:0,w:1280,h:180},
    {x:0,y:180,w:1280,h:180},
    {x:0,y:360,w:1280,h:180},
    {x:0,y:540,w:1280,h:180},
  ]) {
    const r = await tool('ocr', roi, 120000);
    console.log(`[ocr ${roi.y}]`, toolText(r).slice(0,800));
  }
  // match some likely templates
  for (const name of ['attack','next','close','dialog_ok','ok','cancel','back','menu','quest_clear','apply_friend','support']) {
    const r = await tool('match',{name, threshold:0.1},60000);
    console.log(`[match ${name}]`, toolText(r).slice(0,300));
  }
  proc.stdin.end();
  setTimeout(()=>{ try{proc.kill();}catch{} process.exit(0); }, 500);
}
main().catch(e=>{ console.error(e); process.exit(1); });
