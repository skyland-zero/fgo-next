import { spawn } from 'node:child_process';
const EXE='D:\\Coding\\fgo-next\\zig-out\\bin\\fgo-mcp.exe';
const proc=spawn(EXE,['-templates','assets/templates','-templates-fallback','../fgo-go/assets/templates','-ocr','../fgo-go/assets/ocr','-screenshot-dir','D:\\Coding\\fgo-next\\debug\\mcp_shots','-device','127.0.0.1:16384'],{stdio:['pipe','pipe','pipe'],windowsHide:true});
proc.stderr.on('data',()=>{});
let buf='';const w=[];
proc.stdout.on('data',d=>{buf+=d.toString('utf8');for(;;){const i=buf.indexOf('\n');if(i<0)break;let l=buf.slice(0,i).replace(/\r$/,'');buf=buf.slice(i+1);if(!l.trim())continue;let m;try{m=JSON.parse(l)}catch{continue}if(m.id!=null){const k=w.findIndex(x=>x.id===m.id);if(k>=0)w.splice(k,1)[0].resolve(m);}}});
let id=1;
function rpc(method,params,t=60000){const i=id++;return new Promise(r=>{const tm=setTimeout(()=>r({error:'timeout'}),t);w.push({id:i,resolve:v=>{clearTimeout(tm);r(v)}});proc.stdin.write(JSON.stringify({jsonrpc:'2.0',id:i,method,params:params??{}})+'\n');});}
function tool(n,a,t=120000){return rpc('tools/call',{name:n,arguments:a??{}},t);}
function txt(r){try{return r.result.content[0].text}catch{return JSON.stringify(r)}}
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
async function main(){
 await rpc('initialize',{protocolVersion:'2024-11-05',capabilities:{},clientInfo:{name:'ub',version:'1'}},30000);
 proc.stdin.write(JSON.stringify({jsonrpc:'2.0',method:'notifications/initialized',params:{}})+'\n');
 console.log('connect',txt(await tool('connect_device',{serial:'127.0.0.1:16384'},60000)));
 for(let i=0;i<10;i++){
   const skip=txt(await tool('ocr',{x:1100,y:0,w:180,h:80},120000));
   const dlg=txt(await tool('ocr',{x:420,y:230,w:440,h:180},120000));
   console.log('STEP',i,'skip',skip,'dialog',dlg);
   if(dlg.includes('跳过')){console.log('tap-yes',txt(await tool('tap',{x:825,y:560},30000)));await sleep(900);continue;}
   if(skip.includes('跳过')){console.log('tap-skip',txt(await tool('tap',{x:1195,y:40},30000)));await sleep(900);continue;}
   console.log('no story action, stop');
   break;
 }
 console.log('final',txt(await tool('screenshot',{filename:'unblock_final.jpg'},60000)));
 proc.stdin.end();setTimeout(()=>{proc.kill();process.exit(0)},500);
}
main().catch(e=>{console.error(e);process.exit(1)});