import { spawn } from 'node:child_process';
import fs from 'node:fs';
const EXE='D:\\Coding\\fgo-next\\zig-out\\bin\\fgo-mcp.exe';
const dir='D:\\Coding\\fgo-next\\debug\\mcp_shots';
const proc=spawn(EXE,['-templates','assets/templates','-templates-fallback','../fgo-go/assets/templates','-ocr','../fgo-go/assets/ocr','-screenshot-dir',dir,'-device','127.0.0.1:16384'],{stdio:['pipe','pipe','pipe'],windowsHide:true});
proc.stderr.on('data',()=>{});
let buf=''; const waiters=[];
proc.stdout.on('data',d=>{buf+=d.toString('utf8');for(;;){const i=buf.indexOf('\n');if(i<0)break;let l=buf.slice(0,i).replace(/\r$/,'');buf=buf.slice(i+1);if(!l.trim())continue;let m;try{m=JSON.parse(l)}catch{continue}if(m.id!=null){const k=waiters.findIndex(w=>w.id===m.id);if(k>=0)waiters.splice(k,1)[0].resolve(m);}}});
let id=1;
function rpc(method,params,t=60000){const i=id++;return new Promise(r=>{const tm=setTimeout(()=>r({error:'timeout'}),t);waiters.push({id:i,resolve:v=>{clearTimeout(tm);r(v)}});proc.stdin.write(JSON.stringify({jsonrpc:'2.0',id:i,method,params:params??{}})+'\n');});}
function tool(n,a,t=120000){return rpc('tools/call',{name:n,arguments:a??{}},t);}
function txt(r){try{return r.result.content[0].text}catch{return JSON.stringify(r)}}
const sleep=ms=>new Promise(r=>setTimeout(r,ms));
async function main(){
 await rpc('initialize',{protocolVersion:'2024-11-05',capabilities:{},clientInfo:{name:'probe',version:'1'}},30000);
 proc.stdin.write(JSON.stringify({jsonrpc:'2.0',method:'notifications/initialized',params:{}})+'\n');
 console.log('connect',txt(await tool('connect_device',{serial:'127.0.0.1:16384'},60000)));
 console.log('shot1',txt(await tool('screenshot',{filename:'scroll_top.jpg'},60000)));
 console.log('ocr1',txt(await tool('ocr',{x:760,y:90,w:330,h:560},120000)));
 // 内容区下滑一次，让列表离开顶部
 console.log('swipe-down',txt(await tool('swipe',{x1:980,y1:200,x2:980,y2:560,duration_ms:400},60000)));
 await sleep(900);
 console.log('shot2',txt(await tool('screenshot',{filename:'scroll_down.jpg'},60000)));
 console.log('ocr2',txt(await tool('ocr',{x:760,y:90,w:330,h:560},120000)));
 proc.stdin.end();setTimeout(()=>{proc.kill();process.exit(0)},500);
}
main().catch(e=>{console.error(e);process.exit(1)});