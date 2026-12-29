import test from 'node:test';
import assert from 'node:assert/strict';
import {MjpegParser,LanCamera} from './mjpeg.js';

const encode=new TextEncoder();
const jpeg=new Uint8Array([255,216,1,2,255,217]);
function part(bytes=jpeg){return new Uint8Array([...encode.encode(`--frame\r\nContent-Type: image/jpeg\r\nContent-Length: ${bytes.length}\r\n\r\n`),...bytes,13,10]);}
test('multipart JPEG survives every chunk boundary and returns complete frames only',()=>{
  const bytes=new Uint8Array([...part(),...part(new Uint8Array([255,216,3,255,217]))]);
  for(let split=1;split<bytes.length;split++){
    const parser=new MjpegParser('multipart/x-mixed-replace; boundary="frame"');
    const frames=[...parser.push(bytes.slice(0,split)),...parser.push(bytes.slice(split))];
    assert.deepEqual(frames,[jpeg,new Uint8Array([255,216,3,255,217])]);
  }
  const parser=new MjpegParser('multipart/x-mixed-replace; boundary=frame'),frames=[];
  for(const byte of bytes)frames.push(...parser.push(new Uint8Array([byte])));
  assert.equal(frames.length,2);
});
test('invalid frame type, unbounded headers and oversized JPEG are rejected',()=>{
  assert.throws(()=>new MjpegParser('image/jpeg'));
  for(const header of ['--frame\r\nContent-Type: text/html\r\nContent-Length: 6\r\n\r\n','--frame\r\nContent-Type: image/jpeg\r\nContent-Length: 2000000\r\n\r\n','x'.repeat(4097)]){
    assert.throws(()=>new MjpegParser('multipart/x-mixed-replace; boundary=frame').push(encode.encode(header)));
  }
});
function platform(t){
  const document=globalThis.document,bitmap=globalThis.createImageBitmap;
  globalThis.document={baseURI:'http://localhost/',createElement:()=>({style:{},width:0,height:0,getContext:()=>({drawImage(){}})})};
  globalThis.createImageBitmap=async()=>({width:320,height:240,close(){}});
  t.after(()=>{globalThis.document=document;globalThis.createImageBitmap=bitmap;});
}
test('a stalled live MJPEG source interrupts instead of replaying its last frame',async t=>{
  platform(t);let cancelled=false;
  t.mock.method(globalThis,'fetch',async()=>new Response(new ReadableStream({start(c){c.enqueue(part());},cancel(){cancelled=true;}}),{headers:{'content-type':'multipart/x-mixed-replace; boundary=frame'}}));
  let frames=0,interrupted;
  const ended=new Promise(resolve=>{interrupted=resolve;});
  const camera=new LanCamera(()=>{frames++;},interrupted,{frameTimeout:15});
  await camera.start();await ended;
  assert.equal(frames,1);assert.equal(cancelled,true);assert.equal(camera.stopped,true);
});
test('stopping during JPEG decoding closes a late frame without presenting it',async t=>{
  platform(t);let decoding,release,closed=false,frames=0;
  const started=new Promise(resolve=>{decoding=resolve;});
  globalThis.createImageBitmap=()=>{decoding();return new Promise(resolve=>{release=()=>resolve({width:320,height:240,close(){closed=true;}});});};
  t.mock.method(globalThis,'fetch',async()=>new Response(new ReadableStream({start(c){c.enqueue(part());}}),{headers:{'content-type':'multipart/x-mixed-replace; boundary=frame'}}));
  const camera=new LanCamera(()=>{frames++;},()=>{});
  const opening=camera.start();const cancelled=assert.rejects(opening,{name:'AbortError'});
  await started;camera.stop();release();await cancelled;await camera.reading;
  assert.equal(frames,0);assert.equal(closed,true);
});
test('a connection without its first JPEG fails and releases the reader',async t=>{
  platform(t);let cancelled=false;
  t.mock.method(globalThis,'fetch',async()=>new Response(new ReadableStream({cancel(){cancelled=true;}}),{headers:{'content-type':'multipart/x-mixed-replace; boundary=frame'}}));
  const camera=new LanCamera(()=>{},()=>{},{startTimeout:15});
  await assert.rejects(camera.start());
  assert.equal(cancelled,true);
});
