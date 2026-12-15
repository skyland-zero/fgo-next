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
async function main(){
 await rpc('initialize',{protocolVersion:'2024-11-05',capabilities:{},clientInfo:{name:'sp',version:'1'}},30000);
 proc.stdin.write(JSON.stringify({jsonrpc:'2.0',method:'notifications/initialized',params:{}})+'\n');
 console.log('connect',txt(await tool('connect_device',{serial:'127.0.0.1:16384'},60000)));
 for(const t of [{name:'battle/跳过',region:{x:1120,y:8,w:160,h:64},threshold:0.3},{name:'battle/跳过',region:{x:1100,y:0,w:180,h:90},threshold:0.15},{name:'返回按钮',region:{x:0,y:0,w:230,h:100},threshold:0.04},{name:'battle/是',region:{x:756,y:535,w:144,h:49},threshold:0.08}]) console.log('match',JSON.stringify(t),txt(await tool('match',t,120000)));
 for(const r of [{x:1143,y:24,w:80,h:35},{x:1100,y:0,w:180,h:90},{x:420,y:570,w:340,h:85},{x:0,y:0,w:1280,h:720}]) console.log('ocr',JSON.stringify(r),txt(await tool('ocr',r,120000)));
 proc.stdin.end();setTimeout(()=>{proc.kill();process.exit(0)},500);
}
main().catch(e=>{console.error(e);process.exit(1)});