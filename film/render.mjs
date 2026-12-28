import {spawn} from 'child_process';import fs from 'fs';
const [,,mode,arg]=process.argv;const plan=JSON.parse(fs.readFileSync('out/plan.json'));const D=process.cwd();
const N=Math.round(plan.total*plan.fps);let list;
if(mode==='all')list=[...Array(N).keys()];else list=arg.split(',').map(x=>Math.round(x*plan.fps));
const dir=mode==='all'?'out/fr':'out/prev';fs.rmSync(dir,{recursive:true,force:true});fs.mkdirSync(dir);
const W=mode==='all'?4:1;
async function worker(k){const port=9400+k;const c=spawn('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',['--headless=new','--remote-debugging-port='+port,`--user-data-dir=${D}/out/chrome${k}`,'--allow-file-access-from-files','--hide-scrollbars','--window-size=1920,1080','about:blank'],{stdio:'ignore'});
 try{let ts;for(let i=0;i<60;i++){try{ts=await(await fetch(`http://127.0.0.1:${port}/json`)).json();if(ts.some(x=>x.type==='page'))break}catch{}await new Promise(r=>setTimeout(r,200))}
 const ws=new WebSocket(ts.find(x=>x.type==='page').webSocketDebuggerUrl);await new Promise(r=>ws.onopen=r);let id=0;const m=new Map();ws.onmessage=e=>{const d=JSON.parse(e.data);if(m.has(d.id)){m.get(d.id)(d.result);m.delete(d.id)}};
 const s=(method,params={})=>new Promise(r=>{m.set(++id,r);ws.send(JSON.stringify({id,method,params}))});
 await s('Emulation.setDeviceMetricsOverride',{width:1920,height:1080,deviceScaleFactor:1,mobile:false});await s('Page.navigate',{url:`file://${D}/film.html`});
 for(let i=0;i<50;i++){const r=await s('Runtime.evaluate',{expression:'window.READY'});if(r?.result?.value)break;await new Promise(r=>setTimeout(r,200))}
 for(let i=k;i<list.length;i+=W){const f=list[i];const e=await s('Runtime.evaluate',{expression:`seek(${f/plan.fps})`});if(e.exceptionDetails)throw Error(JSON.stringify(e.exceptionDetails));
  const r=await s('Page.captureScreenshot',{format:'jpeg',quality:96});fs.writeFileSync(`${dir}/${String(mode==='all'?f:i).padStart(5,'0')}.jpg`,Buffer.from(r.data,'base64'))}
 }finally{c.kill()}}
const t0=Date.now();await Promise.all([...Array(W).keys()].map(worker));console.log(list.length,'Bilder',(Date.now()-t0)/1000,'s');process.exit(0)
