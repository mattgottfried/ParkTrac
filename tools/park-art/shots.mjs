// node shots.mjs jobs.json | node shots.mjs url out w h scale : one browser, many pictures. A job may carry "eval" to run JS and print the result.
import {spawn} from 'node:child_process'; import {tmpdir} from 'node:os'; import {readFileSync,writeFileSync,mkdtempSync,rmSync,existsSync} from 'node:fs';
const a=process.argv.slice(2), jobs=a.length===1?JSON.parse(readFileSync(a[0])):[{url:a[0],out:a[1],w:+a[2],h:+a[3],s:+a[4]}];
const P=mkdtempSync(tmpdir()+'/park-art-'), sleep=(t)=>new Promise(r=>setTimeout(r,t));
const ch=spawn('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',['--headless=new','--disable-gpu','--user-data-dir='+P,'--no-first-run','--disable-extensions','--hide-scrollbars','--allow-file-access-from-files','--remote-debugging-port=0','about:blank'],{stdio:'ignore'});
const stop=(c)=>{ch.kill(); ch.once('exit',()=>{try{rmSync(P,{recursive:true,force:true})}catch{}; process.exit(c)}); setTimeout(()=>process.exit(c),3000)}; setTimeout(()=>{console.log('TIMED OUT');stop(1)},85000);
while(!existsSync(P+'/DevToolsActivePort')) await sleep(100); await sleep(100);
const port=readFileSync(P+'/DevToolsActivePort','utf8').split('\n')[0]; let t; while(!(t=(await (await fetch(`http://127.0.0.1:${port}/json`)).json()).find(x=>x.type==='page'))) await sleep(100);
const ws=new WebSocket(t.webSocketDebuggerUrl); await new Promise(r=>ws.onopen=r); let n=0; const wait={},ev={}; ws.onmessage=(m)=>{const d=JSON.parse(m.data); if(d.id) wait[d.id]?.(d); else if(ev[d.method]) {ev[d.method](d.params); delete ev[d.method]}};
const send=(method,params={})=>new Promise(r=>{wait[++n]=r; ws.send(JSON.stringify({id:n,method,params}))}); await send('Page.enable'); await send('Runtime.enable');
for(const j of jobs){ const t0=Date.now(); await send('Emulation.setDeviceMetricsOverride',{width:j.w,height:j.h,deviceScaleFactor:j.s||1,mobile:false}); const load=new Promise(r=>ev['Page.loadEventFired']=r); await send('Page.navigate',{url:j.url}); await load;
 await send('Runtime.evaluate',{expression:'Promise.all([...document.images].map(i=>i.decode().catch(()=>0))).then(()=>new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r))))',awaitPromise:true}); if(j.wait) await sleep(j.wait);
 if(j.eval){const r=await send('Runtime.evaluate',{expression:j.eval,awaitPromise:true,returnByValue:true}); console.log(r.result?.result?.value??JSON.stringify(r.result))}
 if(j.out){const jpg=/jpe?g$/.test(j.out), r=await send('Page.captureScreenshot',{format:jpg?'jpeg':'png',...(jpg?{quality:84}:{})}); writeFileSync(j.out,Buffer.from(r.result.data,'base64')); console.log('ok',j.out.split('/').pop(),Date.now()-t0+'ms')} }
stop(0);
