import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import {webcrypto} from 'node:crypto';
import {build} from 'esbuild';

for(const replacement of [false,true])test(`a disconnected camera cannot return success or pause a newer capture (replacement=${replacement})`,async()=>{
  const compiled=await build({entryPoints:[new URL('./runtime.js',import.meta.url).pathname],bundle:true,format:'iife',write:false,
    plugins:[{name:'isolated-platform',setup(b){
      b.onResolve({filter:/^(@mediapipe\/tasks-vision|\.\/audio\.js|\.\/voice\.js|\.\/export\.js|\.\/connection\.js)$/},args=>({path:args.path,namespace:'fixture'}));
      b.onLoad({filter:/.*/,namespace:'fixture'},args=>({loader:'js',contents:args.path==='@mediapipe/tasks-vision'
        ? 'export const FilesetResolver={forVisionTasks:async()=>({})};export const PoseLandmarker={createFromOptions:async()=>({detectForVideo:()=>({landmarks:[]})})};'
        : args.path==='./audio.js'?'export class AudioService {unlock(){}stop(){}music(){}}'
        : args.path==='./voice.js'?'export class VoiceService {cancel(){}}'
        : args.path==='./export.js'?'export function exportText(){}':'export function disconnectVoice(){}'}));
    }}],
  });
  let playStarted,playRelease,controller,playCount=0;
  const started=new Promise(resolve=>{playStarted=resolve;}),playback=new Promise(resolve=>{playRelease=resolve;});
  const course={style:{},paused:true,ended:false,currentTime:0,src:'',load(){},pause(){this.paused=true;},play(){playCount++;playStarted();return playback.then(()=>{this.paused=false;});}};
  const context={
    document:{baseURI:'https://fixture.test/',createElement:type=>type==='video'?course:{style:{},width:0,height:0,replaceChildren(){},getContext:()=>({drawImage(){}})},addEventListener(){},getElementById(){return null;}},
    window:{addEventListener(){}},navigator:{},location:{origin:'https://fixture.test'},console,crypto:webcrypto,performance,
    AbortController,DOMException,Blob,TextDecoder,URL,setTimeout,clearTimeout,cancelAnimationFrame(){},requestAnimationFrame(){},
    createImageBitmap:async()=>({width:320,height:240,close(){}}),
    fetch:async url=>{
      if(String(url).includes('/bridge/prepareCourseVideo'))return Response.json({status:'ok',data:{url:'fixture.mp4'}});
      return new Response(new ReadableStream({start(c){controller=c;const header=new TextEncoder().encode('--frame\r\nContent-Type: image/jpeg\r\nContent-Length: 4\r\n\r\n');c.enqueue(new Uint8Array([...header,255,216,255,217]));}}),{headers:{'content-type':'multipart/x-mixed-replace; boundary=frame'}});
    },
  };
  vm.runInNewContext(compiled.outputFiles[0].text,context);
  const events=[];context.window.taijiWeb.subscribe('app.taiji/camera.v1',raw=>events.push(JSON.parse(raw)));
  const invoke=async(method,args={})=>JSON.parse(await context.window.taijiWeb.invoke('app.taiji/apple.v1',method,JSON.stringify(args)));
  try {
    await invoke('cameraSource',{source:'lan'});
    const opening=invoke('startCamera',{course_id:'fixture',session_id:'training'});
    await started;controller.error(new Error('Synthetic disconnect'));await new Promise(r=>setTimeout(r,0));
    let next;
    if(replacement){next=invoke('startCamera',{course_id:'fixture',session_id:'replacement'});const end=Date.now()+1000;while(playCount<2&&Date.now()<end)await new Promise(r=>setTimeout(r,0));assert.equal(playCount,2);}
    playRelease();
    const receipt=await opening;
    assert.equal(events.at(-1)?.status,'interrupted');
    assert.equal(receipt.status,'cancelled');
    if(next)assert.equal((await next).status,'ok');
    assert.equal(course.paused,!replacement);
  } finally {playRelease();await invoke('stopCamera');}
});
