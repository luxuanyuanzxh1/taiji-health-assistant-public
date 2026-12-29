import {PoseLandmarker,FilesetResolver} from '@mediapipe/tasks-vision';
import {endpoint,reply} from './api.js';
import {LanCamera} from './mjpeg.js';

const detectors=new Map();
export function poseDetector(mode='VIDEO') {
  if(detectors.has(mode))return detectors.get(mode);
  const promise=FilesetResolver.forVisionTasks(endpoint('runtime/vendor/vision').toString()).then(files=>PoseLandmarker.createFromOptions(files,{
    baseOptions:{modelAssetPath:endpoint('runtime/models/pose_landmarker_lite.task').toString(),delegate:'CPU'},
    runningMode:mode,numPoses:2,
  })).catch(error=>{detectors.delete(mode);throw error;});
  detectors.set(mode,promise);return promise;
}
export class Camera {
  constructor(emit,courseVideo){this.emit=emit;this.courseVideo=courseVideo;this.video=document.createElement('video');this.video.autoplay=true;this.video.muted=true;this.video.playsInline=true;this.video.style.cssText='width:100%;height:100%;object-fit:cover;transform:scaleX(-1)';this.view=document.createElement('div');this.view.style.cssText='width:100%;height:100%;background:#151515';this.generation=0;this.sequence=0;this.source='lan';
    try{const saved=globalThis.localStorage?.getItem('taiji.camera-source.v1');if(['lan','local'].includes(saved))this.source=saved;}catch{}
  }
  selectSource(source) {
    if(source!==undefined&&!['local','lan'].includes(source))return reply('error','请选择本机或硬件摄像头。');
    if(source!==undefined&&source!==this.source){if(this.active)this.interrupt();this.source=source;}
    if(source!==undefined){try{globalThis.localStorage?.setItem('taiji.camera-source.v1',source);}catch{}}
    return reply('ok','',{source:this.source});
  }
  get frameAspect(){return this.lan?this.lan.canvas.width/this.lan.canvas.height||4/3:this.video.videoWidth/this.video.videoHeight||4/3;}
  async start(args) {
    this.stop();const generation=++this.generation;
    if(this.source==='local'&&!navigator.mediaDevices?.getUserMedia)return reply('unavailable','相机需要 HTTPS 和设备支持。');
    this.session=args.session_id;this.segment=crypto.randomUUID();this.frames=0;this.validFrames=0;this.lastTime=-1;this.lastPresentedTime=-1;this.lastPresentedAt=performance.now();this.active=true;
    try {
      if(this.source==='lan') {
        this.lan=new LanCamera(canvas=>{
          if(generation!==this.generation||!this.detector)return;
          const now=performance.now();if(this.lastTime>=0&&now-this.lastTime<100)return;
          this.lastTime=now;
          try{this.observe(this.detector.detectForVideo(canvas,now));}catch{this.observe({landmarks:[]});}
        },()=>{if(generation===this.generation)this.interrupt();});
        this.view.replaceChildren(this.lan.canvas);await this.lan.start();
      } else {
        const stream=await navigator.mediaDevices.getUserMedia({video:{facingMode:'user',width:{ideal:640},height:{ideal:480}},audio:false});
        if(generation!==this.generation){stream.getTracks().forEach(t=>t.stop());return reply('cancelled');}
        this.stream=stream;this.video.srcObject=stream;this.view.replaceChildren(this.video);await this.video.play();
        for(const track of stream.getVideoTracks()) {
          track.addEventListener('ended',()=>{if(generation===this.generation)this.interrupt();},{once:true});
          track.addEventListener('mute',()=>{if(generation===this.generation)this.interrupt();},{once:true});
        }
      }
      if(generation!==this.generation)return reply('cancelled');
      if(this.session!=='preview') {
        const detector=await poseDetector();
        if(generation!==this.generation)return reply('cancelled');
        this.detector=detector;if(this.source==='local')this.tick(generation);
      }
      return reply('ok','相机已启动，等待单人全身入镜。',{session_id:this.session,segment_id:this.segment,mirrored:true,frameAspect:this.frameAspect,camera_source:this.source});
    } catch(error){if(generation!==this.generation)return reply('cancelled');this.stop();return reply(error.name==='NotAllowedError'?'denied':'unavailable',error.name==='NotAllowedError'?'相机未获允许，可继续播放课程。':this.source==='lan'?'局域网摄像头或动作识别未启动，请确认摄像头在线后重试。':'相机或本机识别未启动，请重试。');}
  }
  stop(){this.generation++;this.active=false;cancelAnimationFrame(this.frame);this.stream?.getTracks().forEach(t=>t.stop());this.stream=null;this.lan?.stop();this.lan=null;this.detector=null;this.video.srcObject=null;this.view.replaceChildren();return reply('ok','相机已停止。');}
  interrupt() {
    if(!this.active)return;
    const event={session_id:this.session,segment_id:this.segment,status:'interrupted',phase:'unavailable',points:{},landmarks:[],
      sequence:++this.sequence,timestamp_ms:Date.now(),frameAspect:this.frameAspect,video_time:null,
      frames:this.frames,valid_frames:this.validFrames,coverage:this.frames?this.validFrames/this.frames:0};
    this.stop();this.emit('app.taiji/camera.v1',event);
  }
  tick(generation) {
    if(generation!==this.generation||!this.stream)return;
    const now=performance.now();
    if(this.stream.active===false||this.video.paused||this.stream.getVideoTracks?.().some(track=>track.readyState==='ended'||track.muted)) {this.interrupt();return;}
    const fresh=this.video.currentTime!==this.lastPresentedTime;
    if(!fresh&&now-this.lastPresentedAt>1500){this.interrupt();return;}
    if(this.video.readyState>=2&&fresh&&(this.lastTime<0||now-this.lastTime>=100)) {
      this.lastPresentedTime=this.video.currentTime;this.lastPresentedAt=now;
      this.lastTime=now;
      try{this.observe(this.detector.detectForVideo(this.video,now));}catch{this.observe({landmarks:[]});}
    }
    this.frame=requestAnimationFrame(()=>this.tick(generation));
  }
  observe(result) {
    this.frames++;const poses=result.landmarks??[],p=poses.length===1?poses[0]:[];
    const names={left_shoulder_1_joint:11,right_shoulder_1_joint:12,left_forearm_joint:13,right_forearm_joint:14,left_hand_joint:15,right_hand_joint:16,left_upLeg_joint:23,right_upLeg_joint:24,left_leg_joint:25,right_leg_joint:26,left_foot_joint:27,right_foot_joint:28,nose_joint:0};
    const usable=x=>x&&(x.visibility??0)>=0.6&&(x.presence??1)>=0.6&&x.x>0.02&&x.x<0.98&&x.y>0.02&&x.y<0.98;
    const valid=Object.values(names).filter(i=>i!==25&&i!==26).every(i=>usable(p[i]));
    const status=poses.length>1?'multiple_people':p.length===0?'no_person':valid?'tracking':'low_confidence';
    if(valid)this.validFrames++;
    const points={};for(const [name,i] of Object.entries(names))if(usable(p[i]))points[name]={x:p[i].x,y:1-p[i].y,confidence:p[i].visibility};
    let phase='moving';
    if(valid){const shoulder=(p[11].y+p[12].y)/2,hip=(p[23].y+p[24].y)/2,torso=hip-shoulder;
      if(torso>0.08){if(p[15].y>hip-torso*0.35&&p[16].y>hip-torso*0.35)phase='low';else if(p[15].y<shoulder+torso*0.25&&p[16].y<shoulder+torso*0.25&&p[15].y>shoulder-torso*0.5&&p[16].y>shoulder-torso*0.5)phase='raised';}}
    const course=this.courseVideo();
    this.emit('app.taiji/camera.v1',{
      session_id:this.session,segment_id:this.segment,status,phase,points,
      landmarks:p.map(x=>({...x,presence:x.presence??1})),sequence:++this.sequence,timestamp_ms:Date.now(),frameAspect:this.frameAspect,camera_source:this.source,
      video_time:course.src&&!course.paused&&!course.ended?course.currentTime:null,
      frames:this.frames,valid_frames:this.validFrames,coverage:this.validFrames/this.frames,recognition:'mediapipe-web-experimental-1',mirrored:true,
    });
  }
}
