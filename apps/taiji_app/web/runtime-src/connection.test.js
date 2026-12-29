import test from 'node:test';
import assert from 'node:assert/strict';
import {AudioService} from './audio.js';
import {VoiceService} from './voice.js';
import {disconnectVoice} from './connection.js';

test('disconnecting releases live recording, speech and chat before reporting disconnection',async()=>{
  const events=[],emit=(channel,value)=>events.push({channel,value});
  const voice=new VoiceService(emit),audio=new AudioService(emit),chat=new AbortController();
  voice.status='recording';voice.wav=new Uint8Array([1,2]);audio.speech='speaking';
  const result=await disconnectVoice(voice,audio,()=>chat.abort(),async()=>({status:'ok'}),emit);
  assert.equal(result.status,'ok');
  assert.equal(voice.status,'idle');assert.equal(voice.wav,null);
  assert.equal(audio.state().speech_status,'idle');assert.equal(chat.signal.aborted,true);
  assert.equal(events.at(-1).value.connected,false);assert.equal(events.at(-1).value.can_speak,false);
});
