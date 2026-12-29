import {test} from 'node:test';
import assert from 'node:assert/strict';
import {handleRequest,reserve,wavSeconds,VoiceBudget} from './worker.js';
class Storage { data=new Map(); async transaction(fn){return fn(this);} async get(k){return this.data.get(k);}async put(k,v){this.data.set(k,structuredClone(v));}}
const env={DEVICE_TOKEN:'synthetic-device-token-for-offline-test',MINIMAX_API_KEY:'synthetic-key'};
function binding(){const object=new VoiceBudget({storage:new Storage()},{...env,TRIAL_BUDGET_ENABLED:'false'});return {idFromName:()=>1,get:()=>({fetch:(u,o)=>object.fetch(new Request(u,o))})};}
test('chat uses only approved text through MiniMax and requires pairing',async(t)=>{
 let calls=0;
 t.mock.method(globalThis,'fetch',async(url,options)=>{
  calls++;assert.equal(url,'https://api.minimax.cn/v1/chat/completions');
  const sent=JSON.parse(options.body);assert.equal(sent.messages.at(-1).content,'合成消息');
  assert.equal(sent.messages.length,2);assert.equal(sent.model,'MiniMax-M3.1-Flash');
  return Response.json({choices:[{message:{content:'合成回答',reasoning_content:'private'}}]});
 });
 const request=(token)=>new Request('https://example.test/v1/chat',{method:'POST',headers:{Authorization:`Bearer ${token}`,'Content-Type':'application/json','X-Request-ID':'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'},body:JSON.stringify({text:'合成消息'})});
 assert.equal((await handleRequest(request('wrong'),{...env,VOICE_BUDGET:binding()})).status,401);
 const response=await handleRequest(request(env.DEVICE_TOKEN),{...env,VOICE_BUDGET:binding()});
 assert.equal(response.status,200);assert.deepEqual(await response.json(),{text:'合成回答'});assert.equal(calls,1);
});
test('chat provider failure never exposes provider response',async(t)=>{
 t.mock.method(globalThis,'fetch',async()=>Response.json({base_resp:{status_code:1008,status_msg:'private-marker'}}));
 const response=await handleRequest(new Request('https://example.test/v1/chat',{method:'POST',headers:{Authorization:`Bearer ${env.DEVICE_TOKEN}`,'Content-Type':'application/json','X-Request-ID':'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'},body:JSON.stringify({text:'合成消息'})}),{...env,VOICE_BUDGET:binding()});
 assert.equal(response.status,502);assert.doesNotMatch(await response.text(),/private-marker|synthetic-key/);
});
test('public support page is usable without voice authorization',async()=>{const r=await handleRequest(new Request('https://example.test/support'),env);assert.equal(r.status,200);assert.match(await r.text(),/support@example.invalid/);});
test('missing device authorization cannot call a paid endpoint',async()=>{const r=await handleRequest(new Request('https://example.test/v1/tts',{method:'POST',body:JSON.stringify({text:'测试'})}),env);assert.equal(r.status,401);});
test('budget refuses duplicate, over-limit and requests within the interval',async()=>{const s=new Storage();assert.equal(await reserve(s,'a',60,100,10000),'ok');assert.equal(await reserve(s,'a',10,100,16000),'duplicate');assert.equal(await reserve(s,'b',10,100,12000),'rate');assert.equal(await reserve(s,'c',41,100,20000),'budget');assert.equal(await reserve(s,'d',40,100,20000),'ok');assert.equal(await reserve(s,'e',1,100,30000),'budget');});
test('PCM WAV duration is verified from actual container fields',()=>{const b=new Uint8Array(44+32000);const v=new DataView(b.buffer);for(const [o,s] of [[0,'RIFF'],[8,'WAVE'],[12,'fmt '],[36,'data']])for(let i=0;i<s.length;i++)b[o+i]=s.charCodeAt(i);v.setUint32(4,b.length-8,true);v.setUint32(16,16,true);v.setUint16(20,1,true);v.setUint16(22,1,true);v.setUint32(24,16000,true);v.setUint32(28,32000,true);v.setUint16(32,2,true);v.setUint16(34,16,true);v.setUint32(40,32000,true);assert.equal(wavSeconds(b),1);v.setUint32(40,32002,true);assert.throws(()=>wavSeconds(b));});
test('TTS returns only normalized audio and success status for native decoding',async(t)=>{
 const upstream={base_resp:{status_code:0},data:{audio:'ff00a1'}};
 t.mock.method(globalThis,'fetch',async()=>Response.json(upstream));
 const budget=binding();
 const r=await handleRequest(new Request('https://example.test/v1/tts',{method:'POST',headers:{Authorization:`Bearer ${env.DEVICE_TOKEN}`,'Content-Type':'application/json','X-Request-ID':'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'},body:JSON.stringify({text:'合成测试'})}),{...env,VOICE_BUDGET:budget});
 assert.equal(r.headers.get('content-type'),'application/json');assert.deepEqual(await r.json(),upstream);
});
test('pairing probe verifies credentials without a paid request or budget',async(t)=>{
 t.mock.method(globalThis,'fetch',async()=>{throw Error('must not call upstream');});
 for(const [token,status] of [['wrong',401],[env.DEVICE_TOKEN,200]]){
  const r=await handleRequest(new Request('https://example.test/v1/session',{headers:{Authorization:`Bearer ${token}`}}),env);assert.equal(r.status,status);
 }
});
test('provider failure returns numeric diagnosis without echoing provider message or secrets',async(t)=>{
 t.mock.method(globalThis,'fetch',async()=>Response.json({base_resp:{status_code:1004,status_msg:'do-not-echo-secret-or-private-input'}},{status:401}));
 const budget=binding();
 const r=await handleRequest(new Request('https://example.test/v1/tts',{method:'POST',headers:{Authorization:`Bearer ${env.DEVICE_TOKEN}`,'Content-Type':'application/json','X-Request-ID':'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'},body:JSON.stringify({text:'合成测试'})}),{...env,VOICE_BUDGET:budget});
 const body=await r.json();assert.equal(r.status,502);assert.equal(body.upstream_status,401);assert.equal(body.upstream_code,1004);assert.match(body.message,/密钥/);assert.doesNotMatch(JSON.stringify(body),/do-not-echo|synthetic-key/);
});
test('network timeout is distinguishable without exposing raw exception text',async(t)=>{
 t.mock.method(globalThis,'fetch',async()=>{throw new DOMException('do-not-echo-network-detail','TimeoutError');});
 const budget=binding();
 const r=await handleRequest(new Request('https://example.test/v1/tts',{method:'POST',headers:{Authorization:`Bearer ${env.DEVICE_TOKEN}`,'Content-Type':'application/json','X-Request-ID':'cccccccc-cccc-cccc-cccc-cccccccccccc'},body:JSON.stringify({text:'合成测试'})}),{...env,VOICE_BUDGET:budget});
 const body=await r.json();assert.equal(body.code,'upstream_timeout');assert.doesNotMatch(JSON.stringify(body),/do-not-echo/);
});
test('normal billing mode ignores old trial cap and preserves usage, dedup and rate protection',async(t)=>{
 const storage=new Storage();await storage.put('budget',{used:900000000,ids:['previous'],last:1000});t.mock.method(Date,'now',()=>20000);
 const {VoiceBudget}=await import('./worker.js');const object=new VoiceBudget({storage},{TRIAL_BUDGET_ENABLED:'false',TEST_CAP_NANOY:'0'});
 const send=(id)=>object.fetch(new Request('https://budget/reserve',{method:'POST',body:JSON.stringify({id,charge:10000000})}));
 assert.equal((await send('new')).status,200);assert.equal((await storage.get('budget')).used,910000000);
 assert.equal((await send('new')).status,409);assert.equal((await send('next')).status,429);assert.deepEqual((await storage.get('budget')).ids,['previous','new']);
});
test('rate rejection is distinct from trial cap rejection',async()=>{
 for(const [reason,pattern] of [['rate',/5秒/],['budget',/额度/]]){
  const storage=new Storage();if(reason==='rate')await storage.put('budget',{used:0,ids:[],last:Date.now(),lastByPath:{'/v1/tts':Date.now()}});
  const object=new VoiceBudget({storage},{...env,TRIAL_BUDGET_ENABLED:reason==='rate'?'false':'true',TEST_CAP_NANOY:'0'});
  const budget={idFromName:()=>1,get:()=>({fetch:(u,o)=>object.fetch(new Request(u,o))})};
  const r=await handleRequest(new Request('https://example.test/v1/tts',{method:'POST',headers:{Authorization:`Bearer ${env.DEVICE_TOKEN}`,'Content-Type':'application/json','X-Request-ID':'dddddddd-dddd-dddd-dddd-dddddddddddd'},body:JSON.stringify({text:'合成测试'})}),{...env,VOICE_BUDGET:budget});
  const body=await r.json();assert.equal(body.code,reason);assert.match(body.message,pattern);
 }
});
test('normal mode bounds recent dedup entries without resetting accumulated usage',async()=>{
 const storage=new Storage();await storage.put('budget',{used:1200000000,ids:Array.from({length:600},(_,i)=>`older-${i}`),last:1});
 assert.equal(await reserve(storage,'newer',1000000,null,10000),'ok');const saved=await storage.get('budget');assert.equal(saved.used,1201000000);assert.equal(saved.ids.length,512);assert.equal(saved.ids.at(-1),'newer');
});
test('HTTP 200 provider business failures are numeric and sanitized for TTS and ASR',async(t)=>{
 t.mock.method(globalThis,'fetch',async()=>Response.json({base_resp:{status_code:1008,status_msg:'private-provider-marker'}}));
 const budget=binding();
 const b=new Uint8Array(44+32000),v=new DataView(b.buffer);for(const [o,s] of [[0,'RIFF'],[8,'WAVE'],[12,'fmt '],[36,'data']])for(let i=0;i<s.length;i++)b[o+i]=s.charCodeAt(i);v.setUint32(4,b.length-8,true);v.setUint32(16,16,true);v.setUint16(20,1,true);v.setUint16(22,1,true);v.setUint32(24,16000,true);v.setUint32(28,32000,true);v.setUint16(32,2,true);v.setUint16(34,16,true);v.setUint32(40,32000,true);
 for(const path of ['tts','asr']){
  const r=await handleRequest(new Request(`https://example.test/v1/${path}`,{method:'POST',headers:{Authorization:`Bearer ${env.DEVICE_TOKEN}`,'Content-Type':path==='tts'?'application/json':'audio/wav','X-Request-ID':'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee'},body:path==='tts'?JSON.stringify({text:'合成测试'}):b}),{...env,TRIAL_BUDGET_ENABLED:'false',VOICE_BUDGET:binding()});
  const body=await r.json();assert.equal(r.status,502);assert.equal(body.code,'upstream_business');assert.equal(body.upstream_status,200);assert.equal(body.upstream_code,1008);assert.doesNotMatch(JSON.stringify(body),/private-provider-marker|预留/);assert.match(body.message,/实际账单/);
 }
});
test('large TTS audio is validated completely and copied without provider metadata',async(t)=>{
 const audio='ff00'.repeat(800000);t.mock.method(globalThis,'fetch',async()=>Response.json({data:{audio},base_resp:{status_code:0,status_msg:'private-marker'},unused:'private-marker'}));
 const r=await handleRequest(new Request('https://example.test/v1/tts',{method:'POST',headers:{Authorization:`Bearer ${env.DEVICE_TOKEN}`,'Content-Type':'application/json','X-Request-ID':'ffffffff-ffff-ffff-ffff-ffffffffffff'},body:JSON.stringify({text:'合成测试'})}),{...env,VOICE_BUDGET:binding()});assert.equal(r.status,200);assert.deepEqual(await r.json(),{base_resp:{status_code:0},data:{audio}});
});
test('oversized HTTP 200 non-audio error is cancelled and never echoed',async(t)=>{
 let cancelled=false;const bytes=new TextEncoder().encode(JSON.stringify({base_resp:{status_code:1008,status_msg:'private-marker'.repeat(1250000)}}));const stream=new ReadableStream({start(c){c.enqueue(bytes);},cancel(){cancelled=true;}});
 t.mock.method(globalThis,'fetch',async()=>new Response(stream,{headers:{'Content-Type':'application/json'}}));const budget=binding();
 const r=await handleRequest(new Request('https://example.test/v1/tts',{method:'POST',headers:{Authorization:`Bearer ${env.DEVICE_TOKEN}`,'Content-Type':'application/json','X-Request-ID':'11111111-1111-1111-1111-111111111111'},body:JSON.stringify({text:'合成测试'})}),{...env,VOICE_BUDGET:budget});assert.equal(r.status,502);assert.doesNotMatch(await r.text(),/private-marker/);assert.equal(cancelled,true);
});
test('voice conversation permits rapid ASR then chat then TTS while blocking repeated calls to the same service', async t => {
  const storage = new Storage();
  const object = new VoiceBudget({storage}, {...env, TRIAL_BUDGET_ENABLED:'false'});
  const budget = {idFromName:()=>1, get:()=>({fetch:(u,o)=>object.fetch(new Request(u,o))})};
  t.mock.method(globalThis,'fetch',async url => {
    if(url.includes('speech_to_text')) return Response.json({text:'你好'});
    if(url.includes('chat/completions')) return Response.json({choices:[{message:{content:'你好呀'}}]});
    return Response.json({base_resp:{status_code:0},data:{audio:'ff00'}});
  });
  const wav=new Uint8Array(44+32000), view=new DataView(wav.buffer);
  for(const [offset,text] of [[0,'RIFF'],[8,'WAVE'],[12,'fmt '],[36,'data']]) for(let i=0;i<text.length;i++) wav[offset+i]=text.charCodeAt(i);
  view.setUint32(4,wav.length-8,true);view.setUint32(16,16,true);view.setUint16(20,1,true);view.setUint16(22,1,true);view.setUint32(24,16000,true);view.setUint32(28,32000,true);view.setUint16(32,2,true);view.setUint16(34,16,true);view.setUint32(40,32000,true);
  const call=(path,id,body,ct)=>handleRequest(new Request(`https://example.test/v1/${path}`,{method:'POST',headers:{Authorization:`Bearer ${env.DEVICE_TOKEN}`,'Content-Type':ct,'X-Request-ID':id},body}),{...env,VOICE_BUDGET:budget});
  assert.equal((await call('asr','aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',wav,'audio/wav')).status,200);
  assert.equal((await call('chat','bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',JSON.stringify({text:'你好'}),'application/json')).status,200);
  assert.equal((await call('tts','cccccccc-cccc-cccc-cccc-cccccccccccc',JSON.stringify({text:'你好呀'}),'application/json')).status,200);
  assert.equal((await call('tts','dddddddd-dddd-dddd-dddd-dddddddddddd',JSON.stringify({text:'你好呀'}),'application/json')).status,429);
});
