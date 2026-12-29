const safeHeaders = {'Cache-Control':'no-store','X-Content-Type-Options':'nosniff'};
const json = (body,status=200) => Response.json(body,{status,headers:safeHeaders});
// Legacy trial ceiling. Production explicitly disables this cumulative cap;
// existing usage and recent request deduplication remain in the same object.
const capNano = 900000000;
const content = {
  '/privacy': `<h1>太极健康助手隐私政策</h1><p>更新日期：2026年11月5日</p><p>开发者：太极应用团队。联系：support@example.invalid。</p><h2>保存在手机的内容</h2><p>本App无需账户。经你同意及系统授权后，只读Apple健康的睡眠、运动分钟、步数和锻炼，用于本地节律分类及回顾，不写入Apple健康。健康库、来源信息、目标、判定历史和本地练习记录留在手机。原始健康副本在成功同步时按最近45天裁剪；历史摘要、聊天及练习保留到你删除。静置期间不会自动定时删除。</p><h2>摄像头与录音</h2><p>你主动开始后才使用摄像头，图像在iPhone本地交给Apple Vision处理，不录制或上传相机画面。暂停、离页或进入后台停止采集，回来需主动继续。麦克风仅在主动录音时使用，每段最多15秒；录音可先取消，确认转写后才上传。</p><h2>可选联网语音</h2><p>主动朗读的单段文字、或你确认转写的录音，经Cloudflare转发到MiniMax国内官方，可能经过境外。不自动发送健康库、整段聊天或相机画面；联网语音不生成八态或医学建议。可以切换系统朗读和文字输入。Cloudflare服务不存储文字、录音或音频正文，只保存总用量预留及防止重复收费的随机请求标识；MiniMax和Cloudflare作为处理方，适用其公开隐私条款。第三方自身的留存政策及你的账户设置需参照相应条款，不能承诺第三方零留存。</p><h2>导出、删除及撤回</h2><p>完整JSON/结构CSV含本机聊天、目标、摘要、判定及训练；逐日CSV只含健康日摘要。导出由你选择系统分享去向。删除本机副本不删除Apple健康原件、系统授权或你另存的文件。系统设置中可关闭健康、相机、麦克风与通知权限。关闭联网语音后不再主动提交，正在处理的请求可能已经产生费用。重新安装或丢失手机后没有已验证的云恢复服务，导出不等于可恢复备份。</p><p>没有广告、追踪或健康数据营销。节律分类和动作计数是日常辅助，不能诊断疾病或代替专业教学。教学素材审核及真机动作准确性另行验收。</p><p><a href="https://www.minimax.io/privacy-policy">MiniMax隐私政策</a> · <a href="https://www.cloudflare.com/privacypolicy/">Cloudflare隐私政策</a> · <a href="/support">支持</a></p>`,
  '/support': `<h1>太极健康助手支持</h1><p>开发者：太极应用团队</p><p><a href="mailto:support@example.invalid">support@example.invalid</a></p><p>反馈时请提供App“关于”中的版本号、发生步骤和错误类别。不要发送健康数值、聊天正文、录音、密钥或相机画面。</p><p>无健康数据时显示暂不定态；没有云语音连接时可使用系统朗读、本地音景和文字输入。Apple Watch通过配对iPhone的Apple健康提供历史记录，不代表手表在线。</p><p><a href="/privacy">隐私政策</a></p>`,
};
function page(body){return new Response(`<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>太极健康助手</title><style>body{max-width:46rem;margin:3rem auto;padding:0 1.2rem;font:18px/1.8 system-ui;background:#f7f5ed;color:#253d32}a{color:#284e3b}h1{font-size:1.8rem}h2{font-size:1.25rem}</style>${body}</html>`,{headers:{...safeHeaders,'Content-Type':'text/html;charset=utf-8','Content-Security-Policy':"default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'"}});}
export async function handleRequest(request,env){
  const path=new URL(request.url).pathname;
  if(request.method==='GET' && content[path]) return page(content[path]);
  if(request.method==='GET' && path==='/health') return json({status:'ok',service:'taiji-voice',version:1,trial_budget_enabled:env.TRIAL_BUDGET_ENABLED!=='false'});
  if(request.method==='GET' && path==='/v1/session') {
    if(!env.DEVICE_TOKEN || request.headers.get('Authorization')!==`Bearer ${env.DEVICE_TOKEN}`)return json({message:'配对凭据无效'},401);
    return json({status:'verified',configured:!!env.MINIMAX_API_KEY,trial_budget_enabled:env.TRIAL_BUDGET_ENABLED!=='false'});
  }
  if(request.method!=='POST' || !['/v1/tts','/v1/asr'].includes(path))return json({message:'接口不存在'},404);
  if(!env.DEVICE_TOKEN || request.headers.get('Authorization')!==`Bearer ${env.DEVICE_TOKEN}`)return json({message:'请先配对语音服务'},401);
  if(!env.MINIMAX_API_KEY)return json({message:'语音服务尚未配置'},503);
  if(request.headers.has('Origin'))return json({message:'只接受已配对的App请求'},403);
  const id=request.headers.get('X-Request-ID');
  if(!id || !/^[0-9a-f-]{36}$/i.test(id))return json({message:'缺少有效请求标识'},400);
  const limit=path==='/v1/tts'?8000:500000;
  if(Number(request.headers.get('Content-Length')??0)>limit)return json({message:'请求太长'},413);
  let body,charge;
  try{
    const chunks=[];let length=0;const reader=request.body?.getReader();
    if(!reader)throw Error();
    while(true){const {done,value}=await reader.read();if(done)break;length+=value.length;if(length>limit){await reader.cancel();return json({message:'请求太长'},413);}chunks.push(value);}
    const bytes=new Uint8Array(length);let at=0;for(const chunk of chunks){bytes.set(chunk,at);at+=chunk.length;}
    if(path==='/v1/tts'){
      if(!request.headers.get('Content-Type')?.startsWith('application/json'))throw Error();
      const value=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes));
      if(typeof value.text!=='string' || !value.text.trim() || [...value.text].length>500)throw Error();
      body={text:value.text};charge=[...value.text].length*2*350000;
    }else{
      if(request.headers.get('Content-Type')!=='audio/wav')throw Error();
      const seconds=wavSeconds(bytes);body=bytes;charge=Math.ceil(seconds*2500000000/3600);
    }
  }catch{return json({message:'语音请求格式无效；录音须为15秒以内单声道16kHz WAV'},400);}
  const budget=env.VOICE_BUDGET.get(env.VOICE_BUDGET.idFromName('global-v1'));
  const reserved=await budget.fetch('https://budget/reserve',{method:'POST',body:JSON.stringify({id,charge})});
  if(!reserved.ok){
    const reason=(await reserved.json()).status;
    return json({code:reason,message:reason==='duplicate'?'请求已处理，请勿重复提交':reason==='rate'?'请求过快，请等5秒后再试':'语音已到旧版试听额度，请使用本地朗读'},reserved.status);
  }
  try{
    const signal=AbortSignal.timeout(25000);
    let upstream;
    if(path==='/v1/tts'){
      upstream=await fetch('https://api.minimax.cn/v1/t2a_v2',{method:'POST',redirect:'error',signal,headers:{Authorization:`Bearer ${env.MINIMAX_API_KEY}`,'Content-Type':'application/json'},body:JSON.stringify({model:'speech-2.8-hd',text:body.text,stream:false,voice_setting:{voice_id:'Chinese (Mandarin)_Gentle_Senior',speed:0.88,vol:1,pitch:0},audio_setting:{sample_rate:32000,bitrate:128000,format:'mp3',channel:1},language_boost:'Chinese',output_format:'hex'})});
      if(!upstream.ok)return upstreamFailure(upstream);
      // Keep the large hex body streaming here; the phone decodes it off the
      // main thread. This avoids burning the free Worker's 10ms CPU allowance.
      return ttsResponse(upstream);
    }
    const form=new FormData();form.append('model','asr-1.0');form.append('response_format','json');form.append('file',new Blob([body],{type:'audio/wav'}),'voice.wav');
    upstream=await fetch('https://api.minimax.cn/v1/speech_to_text',{method:'POST',redirect:'error',signal,headers:{Authorization:`Bearer ${env.MINIMAX_API_KEY}`,language:'zh'},body:form});
    if(!upstream.ok)return upstreamFailure(upstream);
    const result=await upstream.json();
    if(Number.isInteger(result.base_resp?.status_code) && result.base_resp.status_code!==0)return providerFailure(upstream.status,result.base_resp.status_code);
    if(typeof result.text!=='string' || result.text.length>4000)return json({code:'upstream_payload',upstream_status:upstream.status,message:'MiniMax返回了无法识别的转写格式；费用以MiniMax实际账单为准'},502);
    return json({text:result.text});
  }catch(error){
    const timeout=error?.name==='TimeoutError' || error?.name==='AbortError';
    return json({code:timeout?'upstream_timeout':'upstream_connection',message:timeout?'MiniMax请求超时（25秒），请稍后再试或切回系统朗读；费用以MiniMax实际账单为准':'未能连接MiniMax，请稍后再试或切回系统朗读；费用以MiniMax实际账单为准'},502);
  }
}
async function readPrefix(body){
  if(!body)return {reader:null,parts:[],length:0,done:true};
  const reader=body.getReader(),parts=[];let length=0,done=false;
  while(length<4096){const item=await reader.read();if(item.done){done=true;break;}parts.push(item.value);length+=item.value.length;}
  return {reader,parts,length,done};
}
function prefixText(prefix){
  const bytes=new Uint8Array(Math.min(prefix.length,4096));let offset=0;
  for(const part of prefix.parts){const count=Math.min(part.length,bytes.length-offset);bytes.set(part.subarray(0,count),offset);offset+=count;if(offset===bytes.length)break;}
  return new TextDecoder().decode(bytes);
}
function businessCode(text){
  try{const value=JSON.parse(text)?.base_resp?.status_code;return Number.isInteger(value)?value:null;}catch{return null;}
}
function providerFailure(status,code){
  const detail=`（HTTP ${status}${code===null?'':`；代码 ${code}`}）`;
  const message=code===1004 || status===401 ? 'MiniMax密钥未通过验证，请核对国内普通API密钥' : code===1008 ? 'MiniMax余额或语音额度不足，请在官方后台核对；不会自动充值' : 'MiniMax拒绝或未完成此请求';
  return json({code:status>=200&&status<300?'upstream_business':'upstream_http',upstream_status:status,upstream_code:code,message:`${message}${detail}；费用以MiniMax实际账单为准`},502);
}
async function upstreamFailure(response){
  const prefix=await readPrefix(response.body);
  if(!prefix.done)await prefix.reader?.cancel();
  return providerFailure(response.status,businessCode(prefixText(prefix)));
}
async function ttsResponse(response){
  const prefix=await readPrefix(response.body),text=prefixText(prefix);
  const code=businessCode(text);
  if(code!==null && code!==0){if(!prefix.done)await prefix.reader?.cancel();return providerFailure(response.status,code);}
  if(prefix.done && code===null)return json({code:'upstream_payload',upstream_status:response.status,message:'MiniMax返回了无法识别的语音格式；费用以MiniMax实际账单为准'},502);
  // Official large successes start their hex audio within this bounded prefix.
  // Do not pass an oversized, non-audio error body back to the phone.
  if(!prefix.done && !/"audio"\s*:\s*"[0-9a-f]{16}/i.test(text)){
    await prefix.reader?.cancel();return json({code:'upstream_payload',upstream_status:response.status,message:'MiniMax返回了无法识别的语音格式；费用以MiniMax实际账单为准'},502);
  }
  const stream=new ReadableStream({
    async pull(controller){
      if(prefix.parts.length){controller.enqueue(prefix.parts.shift());return;}
      if(prefix.done){controller.close();return;}
      const item=await prefix.reader.read();if(item.done){controller.close();return;}controller.enqueue(item.value);
    },
    cancel(reason){return prefix.reader?.cancel(reason);},
  });
  return new Response(stream,{headers:{...safeHeaders,'Content-Type':'application/json'}});
}
export function wavSeconds(bytes){
  const v=new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength), ascii=(o,n)=>String.fromCharCode(...bytes.subarray(o,o+n));
  if(bytes.length<44 || ascii(0,4)!=='RIFF' || ascii(8,4)!=='WAVE' || v.getUint32(4,true)+8!==bytes.length)throw Error('invalid WAV');
  let format=false,size=null;
  for(let offset=12;offset+8<=bytes.length;){const type=ascii(offset,4),n=v.getUint32(offset+4,true),start=offset+8;if(start+n>bytes.length)throw Error('truncated WAV');
    if(type==='fmt '){if(n<16 || v.getUint16(start,true)!==1 || v.getUint16(start+2,true)!==1 || v.getUint32(start+4,true)!==16000 || v.getUint32(start+8,true)!==32000 || v.getUint16(start+12,true)!==2 || v.getUint16(start+14,true)!==16)throw Error('unsupported WAV');format=true;}
    if(type==='data'){if(size!==null || n%2)throw Error('invalid data');size=n;}
    offset=start+n+(n%2);
  }
  const seconds=size/32000;if(!format || size===null || seconds<=0 || seconds>15)throw Error('invalid duration');return seconds;
}
export async function reserve(storage,id,charge,cap,now){
  return storage.transaction(async tx=>{
    const b=await tx.get('budget')??{used:0,ids:[],last:0};
    if(b.ids.includes(id))return 'duplicate';
    if(now-b.last<5000)return 'rate';
    if(cap!==null && b.used+charge>cap)return 'budget';
    await tx.put('budget',{used:b.used+charge,ids:[...b.ids,id].slice(-512),last:now});return 'ok';
  });
}
export class VoiceBudget{
  constructor(ctx,env){this.storage=ctx.storage;const configured=Number(env.TEST_CAP_NANOY??0);this.cap=env.TRIAL_BUDGET_ENABLED==='false'?null:Number.isSafeInteger(configured)&&configured>=0?Math.min(capNano,configured):0;}
  async fetch(request){const {id,charge}=await request.json();const status=await reserve(this.storage,id,charge,this.cap,Date.now());return json({status},status==='ok'?200:status==='duplicate'?409:429);}
}
export default {fetch:handleRequest};
