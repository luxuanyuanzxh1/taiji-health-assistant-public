import test from 'node:test';
import assert from 'node:assert/strict';
import { pcmWav, OperationGeneration } from './signal.js';

test('PCM WAV carries signed samples, mono rate and correct byte lengths', () => {
  const bytes=pcmWav(new Float32Array([-1,0,1]),16000),view=new DataView(bytes.buffer);
  assert.equal(new TextDecoder().decode(bytes.slice(0,4)),'RIFF');
  assert.equal(view.getUint32(4,true),42);
  assert.equal(view.getUint32(24,true),16000);
  assert.equal(view.getUint32(40,true),6);
  assert.equal(view.getInt16(44,true),-32768);
  assert.equal(view.getInt16(46,true),0);
  assert.equal(view.getInt16(48,true),32767);
});
test('cancelling an operation makes its late completion unusable', () => {
  const operations=new OperationGeneration(),first=operations.begin();
  operations.cancel();
  assert.equal(operations.current(first),false);
  const second=operations.begin();
  assert.equal(operations.current(second),true);
  assert.equal(operations.current(first),false);
});
