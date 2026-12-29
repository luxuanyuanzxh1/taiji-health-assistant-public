import test from 'node:test';
import assert from 'node:assert/strict';
import {AudioService} from './audio.js';

function fixture(t,{fetchAudio,decodeAudio}={}) {
  let gesture=false;
  const events=[],contexts=[];
  class AudioContext {
    constructor(){this.state='suspended';this.destination={};this.sources=[];contexts.push(this);}
    resume(){if(gesture)this.state='running';return Promise.resolve();}
    createBuffer(){return {silent:true};}
    createBufferSource(){
      const source={connect(){},disconnect(){},start(){source.started=true;},stop(){source.stopped=true;},onended:null};
      this.sources.push(source);return source;
    }
    createGain(){return {gain:{value:1},connect(){},disconnect(){}};}
    async decodeAudioData(bytes){return decodeAudio?decodeAudio(bytes):{numberOfChannels:1,getChannelData:()=>new Float32Array([0.1,-0.2])};}
  }
  t.mock.method(globalThis,'fetch',fetchAudio??(async()=>new Response(new Uint8Array([1,2]),{headers:{'content-type':'audio/mpeg'}})));
  const originalContext=globalThis.AudioContext,originalAudio=globalThis.Audio,originalDocument=globalThis.document;
  globalThis.AudioContext=AudioContext;
  globalThis.Audio=class {async play(){throw new DOMException('A new media element has no gesture permission','NotAllowedError');}pause(){}removeAttribute(){}load(){}};
  globalThis.document={baseURI:'http://localhost/'};
  t.after(()=>{globalThis.AudioContext=originalContext;globalThis.Audio=originalAudio;globalThis.document=originalDocument;});
  const audio=new AudioService((channel,value)=>events.push(value));
  return {audio,events,contexts,async tap(){gesture=true;const unlocked=audio.unlock?.();gesture=false;await unlocked;}};
}

test('a tapped voice session plays delayed cloud replies and subsequent sentences without another gesture',async t=>{
  const {audio,events,contexts,tap}=fixture(t);
  await tap();
  assert.equal((await audio.speak('synthetic reply',0.4,true)).status,'ok');
  assert.equal(audio.state().speech_status,'speaking');
  const first=contexts[0].sources.at(-1);
  first.onended();
  assert.equal(audio.state().speech_status,'idle');
  assert.equal((await audio.speak('next synthetic reply',0.4,true)).status,'ok');
  assert.equal(contexts.length,1);
  audio.stop();
  assert.equal(audio.state().speech_status,'idle');
  assert.equal(contexts[0].sources.at(-1).stopped,true);
  assert.ok(events.some(event=>event.type==='speech_status'&&event.status==='speaking'));
});

test('stopping while cloud audio decodes prevents late playback',async t=>{
  let release,decoding;
  const started=new Promise(resolve=>{decoding=resolve;});
  const pending=new Promise(resolve=>{release=resolve;});
  const {audio,contexts,tap}=fixture(t,{decodeAudio:()=>{decoding();return pending;}});
  await tap();
  const speaking=audio.speak('synthetic reply',0.5,true);
  await started;
  audio.stop();
  release({duration:1});
  assert.equal((await speaking).status,'cancelled');
  assert.equal(audio.state().speech_status,'idle');
  assert.equal(contexts[0].sources.filter(source=>source.started&&!source.buffer?.silent).length,0);
});

test('quiet cloud speech is amplified while mute and loud-sample headroom are preserved',async t=>{
  const buffer={numberOfChannels:1,getChannelData:()=>new Float32Array([0.1,-0.2,0.05])};
  const {audio,tap}=fixture(t,{decodeAudio:()=>buffer});
  await tap();
  assert.equal((await audio.speak('synthetic quiet speech',0.7,true)).status,'ok');
  assert.ok(Math.abs(audio.speechGain.gain.value-2.1)<0.00001);
  audio.stop();
  await audio.speak('synthetic muted speech',0,true);
  assert.equal(audio.speechGain.gain.value,0);
  audio.stop();
  buffer.numberOfChannels=2;
  buffer.getChannelData=channel=>new Float32Array(channel===0?[0.1,-0.2]:[0.8,-0.5]);
  await audio.speak('synthetic stereo speech',1,true);
  assert.ok(Math.abs(audio.speechGain.gain.value*0.8-0.9)<0.00001);
  audio.stop();
  buffer.getChannelData=()=>new Float32Array([0,0]);
  await audio.speak('synthetic silence',0.7,true);
  assert.equal(audio.speechGain.gain.value,0.7);
  audio.stop();
});

test('cloud replies select media playback even after the browser was in a recording session',async t=>{
  const navigator=Object.getOwnPropertyDescriptor(globalThis,'navigator');
  const session={type:'play-and-record'};
  Object.defineProperty(globalThis,'navigator',{configurable:true,value:{audioSession:session}});
  t.after(()=>{if(navigator)Object.defineProperty(globalThis,'navigator',navigator);else delete globalThis.navigator;});
  const {audio,tap}=fixture(t);
  await tap();
  assert.equal(session.type,'playback');
  assert.equal((await audio.speak('synthetic media reply',1,true)).status,'ok');
  assert.equal(session.type,'playback');
  audio.stop();
});
