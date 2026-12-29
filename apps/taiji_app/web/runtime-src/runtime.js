import {endpoint,rpc,request,reply,configure} from './api.js';
import {Camera,poseDetector} from './camera.js';
import {AudioService} from './audio.js';
import {VoiceService} from './voice.js';
import {exportText} from './export.js';
import {disconnectVoice} from './connection.js';
import {mountComposer} from './composer.js';

const listeners=new Map();
function emit(channel,event){for(const cb of listeners.get(channel)??[])cb(JSON.stringify(event));}
const course=document.createElement('video');course.playsInline=true;course.controls=true;course.preload='metadata';course.style.cssText='width:100%;height:100%;object-fit:contain;background:#000';
const camera=new Camera(emit,()=>course),audio=new AudioService(emit),voice=new VoiceService(emit);
for(const type of ['touchend','click','keydown'])document.addEventListener(type,event=>{
  if(event.isTrusted)void audio.unlock();
},{capture:true,passive:true});
let courseId,chatAbort,reference=null;
const analysisJobs=new Map();

async function prepare(id) {
  const receipt=await rpc('prepareCourseVideo',{course_id:id});
  if(receipt.status!=='ok')return receipt;
  if(courseId!==id){course.pause();courseId=id;course.src=endpoint(receipt.data.url);course.load();}
  return receipt;
}
async function playCourse(id) {
  const result=await prepare(id);if(result.status!=='ok')return result;
  const dialog=document.createElement('dialog');dialog.style.cssText='width:min(1000px,90vw);height:75vh;border:0;border-radius:16px;background:#111;padding:16px';
  const close=document.createElement('button');close.textContent='关闭播放';close.style.cssText='position:absolute;right:24px;top:24px;z-index:2;padding:12px;border:0;border-radius:20px';
  const container=document.createElement('div');container.style.cssText='width:100%;height:100%';container.append(course);
  const finish=()=>{course.pause();dialog.close();dialog.remove();};close.onclick=finish;dialog.oncancel=event=>{event.preventDefault();finish();};
  dialog.append(container,close);document.body.append(dialog);dialog.showModal();
  try{await course.play();return reply('ok');}catch{return reply('error','视频未开始，请点击播放器的播放按钮。');}
}
async function selectFile(capture=false) {
  return new Promise(resolve=>{
    const input=document.createElement('input');input.type='file';input.accept='video/mp4,video/quicktime,video/webm';
    if(capture)input.setAttribute('capture','environment');
    input.oncancel=()=>resolve(null);
    input.onchange=async()=>{
      const file=input.files?.[0];if(!file){resolve(null);return;}
      const ext=file.name.split('.').pop().toLowerCase();if(!['mp4','mov','webm'].includes(ext)){resolve(null);return;}
      const metadata=document.createElement('video'),url=URL.createObjectURL(file);metadata.src=url;metadata.preload='metadata';
      let duration=0;await new Promise(done=>{metadata.onloadedmetadata=()=>{duration=Number.isFinite(metadata.duration)?metadata.duration:0;done();};metadata.onerror=done;});URL.revokeObjectURL(url);
      try{const response=await request(`api/v1/courses/upload?ext=${ext}&title=${encodeURIComponent(file.name.replace(/\.[^.]+$/,''))}&duration=${duration}`,{body:file,headers:{'content-type':file.type||'application/octet-stream'}});resolve(await response.json());}
      catch(error){alert(error.message);resolve(null);}
    };
    input.click();
  });
}
async function analyze(id) {
  try {
    const response=await fetch(endpoint(`media/${encodeURIComponent(id)}/reference.json`));
    if(response.ok){const existing=await response.json();if(existing.clips?.length)return {status:'ok',frames:existing.clips.length};}
  }catch{}
  const receipt=await rpc('prepareCourseVideo',{course_id:id});if(receipt.status!=='ok')return receipt;
  const token={cancelled:false};analysisJobs.set(id,token);
  const video=document.createElement('video');video.muted=true;video.playsInline=true;video.preload='auto';video.src=endpoint(receipt.data.url);
  try {
    await new Promise((resolve,reject)=>{video.onloadedmetadata=resolve;video.onerror=()=>reject(new Error('视频不能解码。'));});
    const detector=await poseDetector('IMAGE'),clips=[],window=[];
    for(let t=0;t<video.duration;t+=0.225) {
      if(token.cancelled)return reply('cancelled','分析已取消。');
      video.currentTime=t;await new Promise(resolve=>{video.onseeked=resolve;});
      const detected=detector.detect(video),p=detected.landmarks?.length===1?detected.landmarks[0]:null;
      // Keep this extraction formula aligned with CoursePose.poseDirections.
      const directions=p?directionsFor(p,video.videoWidth/video.videoHeight):null;
      if(!directions){window.length=0;continue;}
      window.push({directions});if(window.length>3)window.shift();
      if(window.length===3)clips.push({start:t-0.45,poses:[...window]});
    }
    if(!clips.length)return reply('unavailable','没有提取到连续可比较的单人全身动作。');
    const result={id,version:4,duration:video.duration,clips};
    await request('api/v1/courses/reference',{body:JSON.stringify({id,reference:result})});
    return {status:'ok',message:'动作分析已完成。',frames:clips.length};
  }catch(error){return reply('error',error.message);}finally{analysisJobs.delete(id);video.removeAttribute('src');video.load();}
}
function directionsFor(p,aspect) {
  const pairs=[[11,13],[13,15],[12,14],[14,16],[23,11],[24,12],[11,12],[23,24],[23,25],[25,27],[24,26],[26,28]];
  const usable=x=>x&&(x.visibility??0)>=0.55&&(x.presence??1)>=0.55&&x.x>0.015&&x.x<0.985&&x.y>0.015&&x.y<0.985;
  const angles=pairs.map(([a,b])=>{if(!usable(p[a])||!usable(p[b]))return null;const dx=(p[b].x-p[a].x)*aspect,dy=p[b].y-p[a].y;return Math.hypot(dx,dy)>0.012?Math.atan2(dy,dx):null;});
  return angles.slice(4,8).filter(x=>x!==null).length>=2&&angles.slice(8,10).some(x=>x!==null)&&angles.slice(10,12).some(x=>x!==null)?angles:null;
}
async function chat(args) {
  chatAbort?.abort();const abort=new AbortController();chatAbort=abort;
  const response=await request('api/v1/chat',{body:JSON.stringify(args),signal:abort.signal});
  const reader=response.body.getReader(),decoder=new TextDecoder();let pending='',result=null;
  try {
    while(true){const {value,done}=await reader.read();if(done)break;pending+=decoder.decode(value,{stream:true});
      let end;while((end=pending.indexOf('\n'))>=0){const line=pending.slice(0,end);pending=pending.slice(end+1);if(!line.startsWith('data:'))continue;
        const event=JSON.parse(line.slice(5));if(event.error)throw new Error(event.error);if(event.text)emit('app.taiji/chat.v1',event);if(event.done)result=event.data;}}
    if(abort.signal.aborted)return reply('cancelled');
    return result?reply('ok','',result):reply('error','回答未完成，请重试。');
  } finally {reader.releaseLock();if(chatAbort===abort)chatAbort=null;}
}
async function invoke(channel,method,args) {
  switch(method) {
    case 'configureMiniMax':return configure('minimax');
    case 'disconnectVoice':return disconnectVoice(voice,audio,()=>chatAbort?.abort(),()=>rpc('disconnectVoice'),emit);
    case 'configureJev':return configure('jev');
    case 'webSyncStatus': {
      const state=await rpc('appInfo');return reply('ok','',{endpoint:location.origin+'/',last_sync:state.data.phone_sync?.last_sync??null});
    }
    case 'authorizeJev':case 'authorizeJevCoach':
      if(!confirm(method==='authorizeJev'?'允许将本轮健康判断所需的数值摘要交给 Jev？不发送原始健康历史。':'允许将手臂、躯干、腿部匹配摘要交给 Jev，用于偶尔的练习提醒？不发送相机画面。'))return reply('cancelled');
      return rpc(method,args);
    case 'setReference':
      try {const response=await fetch(endpoint(`media/${encodeURIComponent(args.id)}/reference.json`));reference=response.ok?await response.json():null;}catch{reference=null;}
      return reference!==null;
    case 'clearReference':reference=null;return null;
    case 'prepareCourseVideo':return prepare(args.course_id);
    case 'playCourse':return playCourse(String(args.number).padStart(3,'0'));
    case 'playUserCourse': {
      const users=await rpc('listUserCourses'),item=users.find(x=>x.id===args.id);
      if(item?.kind==='link'){window.open(item.url,'_blank','noopener,noreferrer');return null;}
      return playCourse(args.id);
    }
    case 'cancelCourse':course.pause();return reply('ok');
    case 'cameraSource':return camera.selectSource(args.source);
    case 'startCamera': {
      if(args.course_id){const prepared=await prepare(args.course_id);if(prepared.status!=='ok')return prepared;}
      const receipt=await camera.start(args);
      if(receipt.status==='ok'&&args.session_id!=='preview'&&args.course_id){try{await course.play();}catch{if(camera.segment===receipt.data.segment_id)camera.stop();return reply('error','请先点击示范视频允许播放，再开始练习。');}}
      if(receipt.status==='ok'&&(!camera.active||camera.session!==args.session_id||camera.segment!==receipt.data.segment_id)) {
        if(camera.segment===receipt.data.segment_id)course.pause();return reply('cancelled','摄像头已中断，请重新开始。');
      }
      return receipt;
    }
    case 'stopCamera':course.pause();return camera.stop();
    case 'videoTextures':return reply('ok','',{camera:null,course:null});
    case 'audioStatus':return reply('ok','',audio.state());
    case 'speak':case 'speakCloud':return audio.speak(args.text,args.volume??0.7,method==='speakCloud');
    case 'stopSpeech':return audio.stop();
    case 'music':return audio.music(args.action,args.track_id,args.volume??0.6);
    case 'startVoice':return voice.start();
    case 'stopVoice':return voice.stop();
    case 'cancelVoice':return voice.cancel();
    case 'transcribeVoice':return voice.transcribe();
    case 'trainingVoiceMode':return reply('ok','', {enabled:args.enabled});
    case 'voiceStatus': {const state=await rpc(method,args);state.data.recording_status=voice.status;return state;}
    case 'cloudChat':return chat(args);
    case 'cancelCloudChat':chatAbort?.abort();return reply('ok','已取消联网聊天。');
    case 'importVideo':case 'captureVideo':return selectFile(method==='captureVideo');
    case 'analyzeCourse':return analyze(args.id);
    case 'cancelAnalysis':{const job=analysisJobs.get(args.id);if(job)job.cancelled=true;return null;}
    case 'export': {
      const text=exportText(args.format,args.payload),ext=args.format==='json'?'json':'csv',blob=new Blob([text],{type:ext==='json'?'application/json':'text/csv;charset=utf-8'}),file=new File([blob],`太极资料-${new Date().toISOString().slice(0,10)}.${ext}`,{type:blob.type});
      if(navigator.canShare?.({files:[file]})){try{await navigator.share({files:[file]});return reply('ok','系统已完成分享。');}catch(error){if(error.name==='AbortError')return reply('cancelled','已取消导出。');}}
      const url=URL.createObjectURL(blob),link=document.createElement('a');link.href=url;link.download=file.name;link.click();setTimeout(()=>URL.revokeObjectURL(url),60000);return reply('ok','已交给浏览器下载，请检查下载列表。');
    }
    default:return rpc(method,args);
  }
}
window.taijiWeb={
  mountComposer,
  async invoke(channel,method,args){try{return JSON.stringify(await invoke(channel,method,JSON.parse(args)));}catch(error){if(['load','save','clearAll','writePersonalMemory','prepareRecordImport'].includes(method))throw error;return JSON.stringify(reply(error.name==='AbortError'?'cancelled':'error',error.message));}},
  subscribe(channel,callback){if(!listeners.has(channel))listeners.set(channel,new Set());listeners.get(channel).add(callback);},
  unsubscribe(channel,callback){listeners.get(channel)?.delete(callback);},
  mountVideo(source,element){element.style.cssText='width:100%;height:100%;background:#151515';element.append(source==='camera'?camera.view:course);},
  get referenceJson(){return JSON.stringify(reference);},
};
document.addEventListener('visibilitychange',()=>{if(document.hidden){camera.stop();course.pause();void voice.cancel();audio.stop();void audio.music('pause',audio.track,0.6);chatAbort?.abort();}});
window.addEventListener('flutter-first-frame',()=>document.getElementById('loading')?.remove());
