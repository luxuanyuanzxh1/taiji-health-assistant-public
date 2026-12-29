import {test} from 'node:test';
import assert from 'node:assert/strict';
import {handleRequest,VoiceBudget} from './worker.js';
import {VoiceBudget as LegacyBudget,handleRequest as legacyRequest} from './fixtures/legacy-worker-v1.js';
const original={used:1200000000,ids:['previous'],last:1};
for(const text of ['非私人合成测试','null','{}','[true]','&=+%'])test('new Worker contacting legacy object leaves ledger unchanged: '+text,async t=>{
 let row=structuredClone(original),calls=0;const store={transaction:fn=>fn(store),get:async()=>row,put:async(_k,v)=>{row=v;}};
 const env={DEVICE_TOKEN:'synthetic',MINIMAX_API_KEY:'synthetic',TRIAL_BUDGET_ENABLED:'false'};
 const object=new LegacyBudget({storage:store},env);env.VOICE_BUDGET={idFromName:()=>1,get:()=>({fetch:(u,o)=>object.fetch(new Request(u,o))})};
 t.mock.method(globalThis,'fetch',()=>{calls++;throw Error('no upstream allowed');});
 const response=await handleRequest(new Request('https://offline.invalid/v1/tts',{method:'POST',headers:{Authorization:'Bearer synthetic','Content-Type':'application/json','X-Request-ID':'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'},body:JSON.stringify({text})}),env);
 assert.equal(response.status,503);assert.equal((await response.json()).code,'service_unavailable');assert.deepEqual(row,original);assert.equal(calls,0);
});

test('legacy Worker still calls the new object reservation route once before one upstream call',async t=>{
 let row=structuredClone(original),calls=0;const store={transaction:fn=>fn(store),get:async()=>row,put:async(_k,v)=>{row=v;}};
 const env={DEVICE_TOKEN:'synthetic',MINIMAX_API_KEY:'synthetic',TRIAL_BUDGET_ENABLED:'false'};
 const object=new VoiceBudget({storage:store},env);env.VOICE_BUDGET={idFromName:()=>1,get:()=>({fetch:(u,o)=>object.fetch(new Request(u,o))})};
 t.mock.method(globalThis,'fetch',async()=>{calls++;return Response.json({base_resp:{status_code:0},data:{audio:'ff00'}});});
 const r=await legacyRequest(new Request('https://offline.invalid/v1/tts',{method:'POST',headers:{Authorization:'Bearer synthetic','Content-Type':'application/json','X-Request-ID':'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'},body:JSON.stringify({text:'非私人合成测试'})}),env);
 assert.equal(r.status,200);assert.equal(calls,1);assert.equal(row.ids.length,2);assert.equal(row.used,original.used+[...'非私人合成测试'].length*2*350000);
});
