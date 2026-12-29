import {MicVAD} from '@ricky0123/vad-web';
import {endpoint,reply,request,rpc} from './api.js';
import {pcmWav} from './signal.js';
import {microphoneAudioSession} from './audio-session.js';

export class VoiceService {
  constructor(emit){this.emit=emit;this.status='idle';this.generation=0;}
  state(status,level=0){this.status=status;this.emit('app.taiji/voice.v1',{status,level});}
  async start() {
    await this.cancel();const generation=++this.generation;
    if(!navigator.mediaDevices?.getUserMedia)return reply('unavailable','录音需要 HTTPS 和设备麦克风支持。');
    let stage='audio';
    try {
      const AudioContext=window.AudioContext||window.webkitAudioContext;
      this.context=new AudioContext();void this.context.resume().catch(()=>{});
      stage='connection';
      const connected=await rpc('voiceStatus');
      if(generation!==this.generation)return reply('cancelled');
      if(!connected.data.connected){await this.cancel();return reply('unavailable','请先连接 MiniMax，文字输入仍可用。');}
      this.frames=[];this.hasSpeech=false;this.hasSignal=false;this.started=performance.now();
      stage='model';
      const vad=await MicVAD.new({
        model:'v5',audioContext:this.context,startOnLoad:false,
        getStream:async()=>{
          stage='microphone';
          microphoneAudioSession(true);
          const stream=await navigator.mediaDevices.getUserMedia({audio:{channelCount:1,echoCancellation:true,autoGainControl:true,noiseSuppression:true}});
          if(generation!==this.generation){stream.getTracks().forEach(track=>track.stop());throw new DOMException('Recording cancelled','AbortError');}
          this.stream=stream;stage='processor';return stream;
        },
        baseAssetPath:endpoint('runtime/vendor/vad/').toString(),onnxWASMBasePath:endpoint('runtime/vendor/ort-1.18.0/').toString(),
        ortConfig:ort=>{ort.env.wasm.numThreads=1;ort.env.wasm.proxy=false;ort.env.wasm.simd=false;},
        redemptionMs:900,preSpeechPadMs:250,minSpeechMs:250,
        onSpeechStart:()=>{if(generation===this.generation)this.hasSpeech=true;},
        onFrameProcessed:(_,frame)=>{
          if(generation!==this.generation||this.status!=='recording')return;
          this.frames.push(frame.slice());const rms=Math.sqrt(frame.reduce((a,x)=>a+x*x,0)/frame.length);
          this.hasSignal ||= rms>0;this.state('recording',Math.max(0,Math.min(1,(20*Math.log10(Math.max(rms,0.000001))+65)/45)));
          if(performance.now()-this.started>=15000){if(this.hasSpeech)void this.stop();else void this.cancel('quiet');}
        },
        onSpeechEnd:audio=>{if(generation===this.generation&&this.status==='recording')void this.finish(audio);},
      });
      if(generation!==this.generation){await disposeVad(vad);return reply('cancelled');}
      this.vad=vad;
      this.state('recording');await this.vad.start();
      if(generation!==this.generation)return reply('cancelled');
      this.signalTimer=setTimeout(()=>{if(generation===this.generation&&this.status==='recording'&&!this.hasSignal)void this.cancel('input_unavailable');},3500);
      return reply('ok','正在聆听。');
    } catch(error){
      if(generation!==this.generation)return reply('cancelled');
      const name=/^[A-Za-z]+Error$/.test(error?.name??'')?error.name:'Error';
      const denied=stage==='microphone'&&name==='NotAllowedError';
      if(stage==='model')void request('api/v1/diagnostics/voice',{body:JSON.stringify({
        stage:'model',error_name:name,build:'20261107-vad-low-memory-1-18',
        detail:String(error?.message??'Model initialization failed').replace(/(?:https?|blob):\S+/g,'[资源地址]').replace(/[\r\n\t]+/g,' ').slice(0,240),
      })}).catch(()=>{});
      await this.cancel(denied?'idle':'detection_failed');
      const message=denied?'麦克风未允许，可以继续输入文字。':{
        audio:'录音设备初始化失败',connection:'语音服务连接失败',model:'人声模型加载失败',
        microphone:'麦克风无法启动',processor:'麦克风已连接，但声音处理未启动',
      }[stage];
      return reply(denied?'denied':'error',denied?message:`${message}（检查码：${stage}/${name}）`,{diagnostic:{stage,error_name:name}});
    }
  }
  async finish(audio) {
    if(this.status!=='recording')return reply('cancelled');
    this.wav=pcmWav(audio);clearTimeout(this.signalTimer);
    this.stream?.getTracks().forEach(track=>track.stop());this.stream=null;
    microphoneAudioSession(false);
    this.state('ready');await this.vad?.pause();this.frames=[];
    return reply('ok','录音结束。');
  }
  async stop() {
    if(this.status!=='recording')return reply('error','当前没有录音。');
    const audio=new Float32Array(this.frames.reduce((n,x)=>n+x.length,0));let at=0;
    for(const frame of this.frames){audio.set(frame,at);at+=frame.length;}
    return this.finish(audio.subarray(0,240000));
  }
  async cancel(status='idle') {
    this.generation++;this.abort?.abort();this.abort=null;clearTimeout(this.signalTimer);this.wav=null;this.frames=[];
    const vad=this.vad,context=this.context,stream=this.stream;this.vad=null;this.context=null;this.stream=null;this.state(status);
    stream?.getTracks().forEach(track=>track.stop());
    microphoneAudioSession(false);
    await disposeVad(vad);
    try{await context?.close();}catch{}
    return reply('ok','已取消录音或转写。');
  }
  async transcribe() {
    if(this.status!=='ready'||!this.wav)return reply('error','没有可转写的录音，请重新录制。');
    const generation=this.generation;this.abort=new AbortController();this.state('transcribing');
    try {
      const data=await (await request('v1/asr',{body:this.wav,headers:{'content-type':'audio/wav'},signal:this.abort.signal})).json();
      if(generation!==this.generation)return reply('cancelled');
      await this.cancel();return reply('ok','转写完成。',{text:data.text});
    }catch(error){if(generation===this.generation)await this.cancel();return reply(error.name==='AbortError'?'cancelled':'error',error.message);}
  }
}

async function disposeVad(vad) {
  if(!vad)return;
  try{await vad.destroy();}catch{
    // vad-web 0.0.30 throws before releasing its model when audio initialization failed.
    try{await vad.model?.release();}catch{}
  }
}
