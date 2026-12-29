import {randomCast} from './cast.js';
const $=id=>document.getElementById(id);
const question=$('question'),status=$('status'),answer=$('answer'),record=$('record');
let cast=null,castQuestion='',recording=false,ready=false,processing=false;
const invoke=async(method,args={})=>JSON.parse(await window.taijiWeb.invoke('app.taiji/system.v1',method,JSON.stringify(args)));
function busy(value){processing=value;$('cast').disabled=value;record.disabled=value;$('retry').disabled=value;}
function showError(e){status.textContent=e?.message||'操作未完成，请重试。';}
async function interpret(){
  busy(true);$('retry').hidden=true;status.textContent='正在解读…';answer.textContent='';
  try {
    const context=`以下是本地六爻排盘结果，只按此卦解释，不要重新起卦。以传统文化角度分析，语言通俗，说明不确定性，不作医疗或投资保证。\n${JSON.stringify(cast)}`;
    const response=await fetch('/v1/chat',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({text:castQuestion,context,purpose:'chat'})});
    let data;try{data=await response.json();}catch{throw new Error('解读服务未连接，请检查网页服务后重试。');}
    if(!response.ok||!data.text)throw new Error(data.message||'解读暂不可用，请检查 MiniMax 连接。');
    answer.textContent=data.text;$('speak').hidden=false;$('stop').hidden=false;status.textContent='解读完成。';
  }catch(e){showError(e);$('retry').hidden=false;}finally{busy(false);}
}
$('cast').onclick=async()=>{
  if(!question.value.trim()){status.textContent='请先输入或说出想问的问题。';return;}
  if(recording){status.textContent='请先结束录音。';return;}
  castQuestion=question.value.trim();cast=randomCast();$('result').hidden=false;$('name').textContent=cast.guaName+(cast.bianGuaName?' → '+cast.bianGuaName:'');
  $('lines').textContent=cast.lines.slice().reverse().map(l=>(l.状态.includes('阳')?'━━━━━━':'━━  ━━')+(l.是否动爻?'  ○':'')).join('\n');
  $('detail').textContent=`${cast.dateText} · ${cast.fourPillarsText} · ${cast.kongText}`;
  $('speak').hidden=true;$('stop').hidden=true;await interpret();
};
$('retry').onclick=interpret;
$('speak').onclick=async()=>{const r=await invoke('speak',{text:answer.textContent,volume:0.8});if(r.status!=='ok')status.textContent=r.message;};
$('stop').onclick=()=>invoke('stopSpeech');
record.onclick=async()=>{
  try{if(!recording){await invoke('stopSpeech');const r=await invoke('startVoice');if(r.status!=='ok')throw new Error(r.message);recording=true;record.textContent='结束录音';status.textContent='正在聆听，说完后点结束录音。';}
  else{record.disabled=true;if(!ready){const r=await invoke('stopVoice');if(r.status!=='ok')throw new Error(r.message);}await transcribe();}}
  catch(e){ready=false;recording=false;record.textContent='🎙 开始说话';showError(e);}finally{record.disabled=processing;}
};
async function transcribe(){
  if(!recording)return;recording=false;ready=false;record.textContent='🎙 开始说话';status.textContent='正在转写…';
  const r=await invoke('transcribeVoice');if(r.status!=='ok')throw new Error(r.message);question.value=r.data.text||'';status.textContent=question.value?'转写完成，请检查后摇卦。':'没有听清，请再试一次。';
}
window.taijiWeb.subscribe('app.taiji/voice.v1',raw=>{const event=JSON.parse(raw);if(event.status==='ready'&&recording){ready=true;record.textContent='转写录音';status.textContent='录音结束，点“转写录音”继续。';}else if(recording&&['quiet','input_unavailable','detection_failed'].includes(event.status)){recording=false;ready=false;record.textContent='🎙 开始说话';status.textContent='没有检测到有效语音，请检查麦克风后重试。';}});
window.addEventListener('pagehide',()=>{void invoke('cancelVoice');void invoke('stopSpeech');});
