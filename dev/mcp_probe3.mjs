import { spawn } from 'node:child_process';
const exe='D:\\Coding\\fgo-next\\zig-out\\bin\\fgo-mcp.exe';
const args=['-templates','assets/templates','-templates-fallback','../fgo-go/assets/templates','-ocr','../fgo-go/assets/ocr','-screenshot-dir','D:\\Coding\\fgo-next\\debug\\mcp_shots','-device','127.0.0.1:16384'];
const proc=spawn(exe,args,{stdio:['pipe','pipe','pipe'],windowsHide:true});
proc.stderr.on('data',()=>{});
let buf=''; const waiters=[];
proc.stdout.on('data',d=>{buf+=d.toString('utf8'); while(true){const idx=buf.indexOf('\n'); if(idx<0) break; let line=buf.slice(0,idx); buf=buf.slice(idx+1); line=line.replace(/\r$/,''); if(!line.trim()) continue; let msg; try{msg=JSON.parse(line);}catch{continue;} if(msg.id!=null){const i=waiters.findIndex(w=>w.id===msg.id); if(i>=0){waiters.splice(i,1)[0].resolve(msg);} } }});
let nextId=1; function send(o){proc.stdin.write(JSON.stringify(o)+'\n');}
function rpc(method,params,timeoutMs=60000){const id=nextId++; return new Promise((resolve)=>{const timer=setTimeout(()=>resolve({error:'timeout'}),timeoutMs); waiters.push({id,resolve:(v)=>{clearTimeout(timer);resolve(v);}}); send({jsonrpc:'2.0',id,method,params:params??{}});});}
function tool(name,arguments_,timeoutMs=120000){return rpc('tools/call',{name,arguments:arguments_??{}},timeoutMs);} 
function toolText(r){try{return r.result.content[0].text;}catch{return JSON.stringify(r);}}
async function main(){
 await rpc('initialize',{protocolVersion:'2024-11-05',capabilities:{},clientInfo:{name:'p3',version:'1.0'}},30000);
 send({jsonrpc:'2.0',method:'notifications/initialized',params:{}});
 console.log('[connect]', toolText(await tool('connect_device',{serial:'127.0.0.1:16384'},60000)));
 console.log('[screenshot]', toolText(await tool('screenshot',{filename:'probe3.jpg'},60000)));
 for (const name of ['attack','stage1','stage2','stage3','close','close_cn','close_text_cn','cross','menu','menu_cn','battlebegin','decidedisabled','support','addfriend','后退按钮','choosefriend']) {
   const r = await tool('match',{name,threshold:0.1},60000);
   console.log(`[match ${name}]`, toolText(r).slice(0,300));
 }
 for (const roi of [
   {x:0,y:0,w:1280,h:100},
   {x:0,y:100,w:1280,h:100},
   {x:0,y:500,w:1280,h:220},
   {x:200,y:200,w:880,h:320},
 ]) {
   const r = await tool('ocr', roi, 120000);
   console.log(`[ocr ${roi.x},${roi.y},${roi.w},${roi.h}]`, toolText(r).slice(0,800));
 }
 proc.stdin.end(); setTimeout(()=>{try{proc.kill();}catch{} process.exit(0);},500);
}
main().catch(e=>{console.error(e); process.exit(1);});
