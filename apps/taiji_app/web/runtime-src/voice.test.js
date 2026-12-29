import test from 'node:test';
import assert from 'node:assert/strict';
import {MicVAD} from '@ricky0123/vad-web';
import {VoiceService} from './voice.js';
import {AudioService} from './audio.js';

test('recording releases the microphone and restores media playback before announcing readiness',async t=>{
  const window=globalThis.window,document=globalThis.document,navigator=Object.getOwnPropertyDescriptor(globalThis,'navigator');
  const session={type:'auto'};let stopped=false;
  const stream={getTracks:()=>[{stop:()=>{stopped=true;}}]};
  globalThis.window={AudioContext:class {resume(){return Promise.resolve();}async close(){}}};
  globalThis.document={baseURI:'http://localhost/'};
  Object.defineProperty(globalThis,'navigator',{configurable:true,value:{audioSession:session,mediaDevices:{getUserMedia:async()=>{
    assert.equal(session.type,'play-and-record');return stream;
  }}}});
  t.after(()=>{globalThis.window=window;globalThis.document=document;if(navigator)Object.defineProperty(globalThis,'navigator',navigator);else delete globalThis.navigator;});
  t.mock.method(globalThis,'fetch',async()=>new Response('{"status":"ok","data":{"connected":true}}',{headers:{'content-type':'application/json'}}));
  t.mock.method(MicVAD,'new',async options=>({start:()=>options.getStream(),pause:async()=>{stream.getTracks().forEach(track=>track.stop());},destroy:async()=>{}}));
  const ready=[];
  const voice=new VoiceService((channel,event)=>{if(event.status==='ready')ready.push({type:session.type,stopped});});
  try {
    assert.equal((await voice.start()).status,'ok');
    assert.equal(session.type,'play-and-record');
    // Runtime activates audio on every real tap; tapping while listening must keep the microphone alive.
    await new AudioService(()=>{}).unlock();
    assert.equal(session.type,'play-and-record');
    await voice.finish(new Float32Array(512));
    assert.deepEqual(ready,[{type:'playback',stopped:true}]);
    assert.equal(session.type,'playback');
  } finally {await voice.cancel();}
});

test('failed microphone startup and cancellation both return to media playback',async t=>{
  const window=globalThis.window,document=globalThis.document,navigator=Object.getOwnPropertyDescriptor(globalThis,'navigator');
  const session={type:'auto'};
  globalThis.window={AudioContext:class {resume(){return Promise.resolve();}async close(){}}};
  globalThis.document={baseURI:'http://localhost/'};
  Object.defineProperty(globalThis,'navigator',{configurable:true,value:{audioSession:session,mediaDevices:{getUserMedia:async()=>{
    assert.equal(session.type,'play-and-record');throw new DOMException('synthetic denied input','NotAllowedError');
  }}}});
  t.after(()=>{globalThis.window=window;globalThis.document=document;if(navigator)Object.defineProperty(globalThis,'navigator',navigator);else delete globalThis.navigator;});
  t.mock.method(globalThis,'fetch',async()=>new Response('{"status":"ok","data":{"connected":true}}',{headers:{'content-type':'application/json'}}));
  t.mock.method(MicVAD,'new',async options=>({start:()=>options.getStream(),destroy:async()=>{}}));
  const voice=new VoiceService(()=>{});
  try {
    assert.equal((await voice.start()).status,'denied');
    assert.equal(session.type,'playback');
  } finally {await voice.cancel();}
  assert.equal(session.type,'playback');
});

test('cancelling a partially initialized real VAD releases model, tracks and context',async()=>{
  let released=0,stopped=0,closed=0;
  const voice=new VoiceService(()=>{});
  voice.vad=new MicVAD({}, {}, {release:async()=>{released++;}},512);
  voice.stream={getTracks:()=>[{stop:()=>{stopped++;}}]};
  voice.context={close:async()=>{closed++;}};
  await voice.cancel();
  assert.deepEqual({released,stopped,closed},{released:1,stopped:1,closed:1});
  assert.equal(voice.status,'idle');
  assert.equal(voice.vad,null);
  assert.equal(voice.context,null);
});

test('a microphone-start error reports the microphone stage without recording',async t=>{
  const window=globalThis.window,document=globalThis.document,navigator=Object.getOwnPropertyDescriptor(globalThis,'navigator');
  globalThis.window={AudioContext:class {resume(){return Promise.resolve();}async close(){}}};
  globalThis.document={baseURI:'http://localhost/'};
  Object.defineProperty(globalThis,'navigator',{configurable:true,value:{mediaDevices:{getUserMedia:async()=>{throw new DOMException('synthetic unavailable device','NotReadableError');}}}});
  t.after(()=>{globalThis.window=window;globalThis.document=document;if(navigator)Object.defineProperty(globalThis,'navigator',navigator);else delete globalThis.navigator;});
  t.mock.method(globalThis,'fetch',async()=>new Response('{"status":"ok","data":{"connected":true}}',{headers:{'content-type':'application/json'}}));
  t.mock.method(MicVAD,'new',async options=>({start:()=>options.getStream(),destroy:async()=>{}}));
  const voice=new VoiceService(()=>{});
  const result=await voice.start();
  assert.equal(result.status,'error');
  assert.deepEqual(result.data.diagnostic,{stage:'microphone',error_name:'NotReadableError'});
  assert.equal(voice.context,null);
});

test('a cancelled processor startup cannot return a late successful recording receipt',async t=>{
  const window=globalThis.window,document=globalThis.document,navigator=Object.getOwnPropertyDescriptor(globalThis,'navigator');
  globalThis.window={AudioContext:class {resume(){return Promise.resolve();}async close(){}}};
  globalThis.document={baseURI:'http://localhost/'};
  Object.defineProperty(globalThis,'navigator',{configurable:true,value:{mediaDevices:{getUserMedia:async()=>{throw new Error('No microphone is used in this test');}}}});
  t.after(()=>{globalThis.window=window;globalThis.document=document;if(navigator)Object.defineProperty(globalThis,'navigator',navigator);else delete globalThis.navigator;});
  t.mock.method(globalThis,'fetch',async()=>new Response('{"status":"ok","data":{"connected":true}}',{headers:{'content-type':'application/json'}}));
  let ready,release;
  const started=new Promise(resolve=>{ready=resolve;});
  const pending=new Promise(resolve=>{release=resolve;});
  t.mock.method(MicVAD,'new',async()=>({start:async()=>{ready();await pending;},destroy:async()=>{}}));
  const voice=new VoiceService(()=>{});
  const starting=voice.start();
  await started;
  await voice.cancel();
  release();
  assert.equal((await starting).status,'cancelled');
  assert.equal(voice.status,'idle');
  assert.equal(voice.signalTimer,undefined);
});

test('model startup failures report sanitized diagnostics only to the local service',async t=>{
  const window=globalThis.window,document=globalThis.document,navigator=Object.getOwnPropertyDescriptor(globalThis,'navigator');
  globalThis.window={AudioContext:class {resume(){return Promise.resolve();}async close(){}}};
  globalThis.document={baseURI:'https://mini.example.test/'};
  Object.defineProperty(globalThis,'navigator',{configurable:true,value:{mediaDevices:{getUserMedia:async()=>{throw new Error('No microphone is used in this test');}}}});
  t.after(()=>{globalThis.window=window;globalThis.document=document;if(navigator)Object.defineProperty(globalThis,'navigator',navigator);else delete globalThis.navigator;});
  const reported=[];
  t.mock.method(globalThis,'fetch',async(url,options)=>{
    if(new URL(url).pathname==='/api/v1/diagnostics/voice'){reported.push({url:String(url),body:JSON.parse(options.body)});return new Response('{}');}
    return new Response('{"status":"ok","data":{"connected":true}}',{headers:{'content-type':'application/json'}});
  });
  t.mock.method(MicVAD,'new',async()=>{throw new Error('no available backend https://mini.example.test/runtime/model.wasm');});
  const voice=new VoiceService(()=>{});
  const result=await voice.start();
  assert.equal(result.status,'error');
  assert.equal(reported.length,1);
  assert.equal(new URL(reported[0].url).origin,'https://mini.example.test');
  assert.equal(reported[0].body.stage,'model');
  assert.equal(reported[0].body.error_name,'Error');
  assert.ok(!reported[0].body.detail.includes('https://'));
  assert.ok(!('audio' in reported[0].body));
});
