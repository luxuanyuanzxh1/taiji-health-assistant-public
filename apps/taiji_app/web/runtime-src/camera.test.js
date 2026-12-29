import test from 'node:test';
import assert from 'node:assert/strict';
import {Camera} from './camera.js';
globalThis.requestAnimationFrame=()=>1;globalThis.cancelAnimationFrame=()=>{};

test('hardware is the default and an explicit source survives a page runtime restart',t=>{
  const document=globalThis.document,storage=Object.getOwnPropertyDescriptor(globalThis,'localStorage');
  globalThis.document={createElement:()=>({style:{},replaceChildren(){}})};
  const values=new Map();
  Object.defineProperty(globalThis,'localStorage',{configurable:true,value:{getItem:key=>values.get(key)??null,setItem:(key,value)=>values.set(key,value)}});
  t.after(()=>{globalThis.document=document;if(storage)Object.defineProperty(globalThis,'localStorage',storage);else delete globalThis.localStorage;});
  const create=()=>new Camera(()=>{},()=>({}));
  assert.equal(create().source,'lan');
  const first=create();first.selectSource('local');assert.equal(create().source,'local');
  first.selectSource('lan');first.stop();assert.equal(create().source,'lan');
  Object.defineProperty(globalThis,'localStorage',{configurable:true,get(){throw new DOMException('Storage blocked','SecurityError');}});
  assert.equal(create().source,'lan');
});

test('an offline hardware camera reports failure without opening the iPad camera',async t=>{
  const document=globalThis.document,navigator=Object.getOwnPropertyDescriptor(globalThis,'navigator');
  globalThis.document={baseURI:'https://mini.example.test/',createElement:()=>({style:{},replaceChildren(){}})};
  let localRequests=0;
  Object.defineProperty(globalThis,'navigator',{configurable:true,value:{mediaDevices:{getUserMedia:async()=>{localRequests++;throw new Error('Local input must not be requested');}}}});
  t.after(()=>{globalThis.document=document;if(navigator)Object.defineProperty(globalThis,'navigator',navigator);else delete globalThis.navigator;});
  t.mock.method(globalThis,'fetch',async()=>new Response('',{status:503}));
  const camera=new Camera(()=>{},()=>({}));
  const receipt=await camera.start({session_id:'preview'});
  assert.equal(receipt.status,'unavailable');assert.equal(localRequests,0);assert.equal(camera.source,'lan');
});

test('an ended camera cannot keep counting a frozen final frame as live input',()=>{
  globalThis.document={createElement:()=>({style:{},replaceChildren(){},readyState:4,paused:false,currentTime:1,videoWidth:640,videoHeight:480})};
  globalThis.requestAnimationFrame=()=>1;globalThis.cancelAnimationFrame=()=>{};
  const events=[],camera=new Camera((_,value)=>events.push(value),()=>({src:'',paused:true}));
  camera.stream={active:false,getTracks:()=>[]};camera.active=true;camera.generation=1;camera.frames=0;camera.validFrames=0;
  camera.detector={detectForVideo:()=>({landmarks:[]})};
  camera.tick(1);
  assert.equal(camera.frames,0);assert.equal(camera.validFrames,0);
  assert.equal(events.at(-1).status,'interrupted');assert.equal(camera.stream,null);
});

test('LAN preview uses same-origin frames without requesting a local camera and closes on exit',async t=>{
  const document=globalThis.document,navigator=Object.getOwnPropertyDescriptor(globalThis,'navigator'),bitmap=globalThis.createImageBitmap;
  globalThis.document={baseURI:'https://mini.example.test/',createElement:()=>({style:{},replaceChildren(...nodes){this.children=nodes;},getContext:()=>({drawImage(){}})})};
  globalThis.createImageBitmap=async()=>({width:320,height:240,close(){}});
  Object.defineProperty(globalThis,'navigator',{configurable:true,value:{mediaDevices:{getUserMedia:async()=>{throw new Error('Local camera must not open');}}}});
  t.after(()=>{globalThis.document=document;globalThis.createImageBitmap=bitmap;if(navigator)Object.defineProperty(globalThis,'navigator',navigator);else delete globalThis.navigator;});
  let cancelled=false;
  t.mock.method(globalThis,'fetch',async url=>{
    assert.equal(String(url),'https://mini.example.test/api/v1/camera/stream');
    const header=new TextEncoder().encode('--frame\r\nContent-Type: image/jpeg\r\nContent-Length: 4\r\n\r\n');
    return new Response(new ReadableStream({start(c){c.enqueue(new Uint8Array([...header,255,216,255,217]));},cancel(){cancelled=true;}}),{headers:{'content-type':'application/octet-stream','x-taiji-camera-content-type':'multipart/x-mixed-replace; boundary=frame'}});
  });
  const events=[],camera=new Camera((channel,event)=>events.push(event),()=>({src:'',paused:true}));
  try {
    assert.equal(camera.selectSource('lan').status,'ok');
    assert.equal(camera.selectSource('http://example.test').status,'error');
    const receipt=await camera.start({session_id:'preview'});
    assert.equal(receipt.status,'ok');assert.equal(receipt.data.frameAspect,4/3);
    assert.equal(camera.view.children[0].width,320);
    camera.interrupt();
    assert.equal(events.at(-1).status,'interrupted');assert.equal(camera.active,false);
    assert.equal(cancelled,true);assert.equal(camera.source,'lan');
    cancelled=false;
    const resumed=await camera.start({session_id:'preview'});
    assert.equal(resumed.status,'ok');
    assert.notEqual(resumed.data.segment_id,receipt.data.segment_id);
    assert.equal(camera.view.children[0].width,320);
    camera.stop();assert.equal(cancelled,true);
  } finally {camera.stop();}
});
