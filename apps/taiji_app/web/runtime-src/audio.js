import {endpoint,request,reply} from './api.js';
import {OperationGeneration} from './signal.js';
import {playbackAudioSession} from './audio-session.js';

export class AudioService {
  constructor(emit){this.emit=emit;this.sequence=0;this.speech='idle';this.musicState='stopped';this.generation=new OperationGeneration();}
  event(type,status){this.emit('app.taiji/events.v1',{type,status,sequence:++this.sequence,track_id:this.track});}
  state(){return {speech_status:this.speech,music_status:this.musicState,track_id:this.track??null,position_seconds:this.musicPlayer?.currentTime??0};}
  speechState(status){this.speech=status;this.event('speech_status',status);if(this.musicPlayer)this.musicPlayer.volume=(this.musicVolume??0.6)*(status==='speaking'?0.25:1);}
  unlock() {
    playbackAudioSession();
    try {
      const Context=globalThis.AudioContext||globalThis.webkitAudioContext;
      if(!Context)return Promise.resolve(false);
      this.context??=new Context();
      if(this.context.state==='running')return Promise.resolve(true);
      // Safari needs the shared output activated during the actual tap, before TTS arrives.
      const resumed=this.context.resume().then(()=>this.context.state==='running',()=>false);
      const silent=this.context.createBufferSource();silent.buffer=this.context.createBuffer(1,1,22050);
      silent.connect(this.context.destination);silent.onended=()=>silent.disconnect();silent.start();
      return resumed;
    }catch{return Promise.resolve(false);}
  }
  stop(){this.generation.cancel();this.abort?.abort();this.abort=null;globalThis.speechSynthesis?.cancel();
    if(this.speechSource){this.speechSource.onended=null;this.speechSource.stop();this.speechSource.disconnect();this.speechSource=null;}
    this.speechGain?.disconnect();this.speechGain=null;
    this.speechState('idle');return reply('ok','朗读已停止。',this.state());
  }
  async speak(text,volume,cloud=false) {
    playbackAudioSession();
    this.stop();const generation=this.generation.begin();
    if(!cloud) {
      if(!globalThis.speechSynthesis)return reply('unavailable','此浏览器没有可用系统朗读。');
      const utterance=new SpeechSynthesisUtterance(text);utterance.lang='zh-CN';utterance.volume=volume;utterance.rate=1;
      utterance.onstart=()=>{if(this.generation.current(generation))this.speechState('speaking');};
      utterance.onend=utterance.onerror=()=>{if(this.generation.current(generation))this.speechState('idle');};
      this.speechState('generating');speechSynthesis.speak(utterance);return reply('ok','已提交朗读。',this.state());
    }
    this.abort=new AbortController();this.speechState('generating');
    try {
      const context=this.context;
      if(!context)throw new DOMException('Audio output has not been activated','NotAllowedError');
      void context.resume().catch(()=>{});
      const response=await request('api/v1/tts',{body:JSON.stringify({text}),signal:this.abort.signal});
      const bytes=await response.arrayBuffer();if(!this.generation.current(generation))return reply('cancelled');
      const buffer=await context.decodeAudioData(bytes);if(!this.generation.current(generation))return reply('cancelled');
      if(context.state!=='running')throw new DOMException('Audio output is suspended','NotAllowedError');
      this.speechGain=context.createGain();this.speechGain.gain.value=cloudSpeechGain(buffer,volume);this.speechGain.connect(context.destination);
      this.speechSource=context.createBufferSource();this.speechSource.buffer=buffer;this.speechSource.connect(this.speechGain);
      this.speechSource.onended=()=>{if(this.generation.current(generation))this.stop();};
      this.speechSource.start();
      this.speechState('speaking');return reply('ok','朗读已开始。',this.state());
    }catch(error){if(!this.generation.current(generation))return reply('cancelled');this.stop();return reply(error.name==='AbortError'?'cancelled':'error',error.name==='NotAllowedError'?'声音尚未启用，请轻点语音或朗读按钮后重试。':error.message);}
  }
  async music(action,track,volume) {
    if(action==='play') {
      playbackAudioSession();
      if(!['tea','rest','sleep'].includes(track))return reply('error','未找到音景。');
      if(this.track!==track||!this.musicPlayer){this.musicPlayer?.pause();this.track=track;this.musicPlayer=new Audio(endpoint(`runtime/audio/${track}.wav`));this.musicPlayer.loop=true;}
      this.musicVolume=volume;this.musicPlayer.volume=volume;
      try{await this.musicPlayer.play();this.musicState='playing';}catch{return reply('error','播放未开始，请点击后重试。');}
    } else {
      this.musicPlayer?.pause();if(action==='stop'&&this.musicPlayer)this.musicPlayer.currentTime=0;
      this.musicState=action==='stop'?'stopped':'paused';
    }
    this.event('music_status',this.musicState);return reply('ok','',this.state());
  }
}

function cloudSpeechGain(buffer,volume) {
  let peak=0;
  for(let channel=0;channel<buffer.numberOfChannels;channel++) {
    for(const sample of buffer.getChannelData(channel))peak=Math.max(peak,Math.abs(sample));
  }
  return volume*(peak===0?1:Math.min(3,0.9/peak));
}
