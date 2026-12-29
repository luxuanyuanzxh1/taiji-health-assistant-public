import {endpoint} from './api.js';

export class MjpegParser {
  constructor(contentType) {
    const boundary=/boundary=(?:"([^"]+)"|([^;\s]+))/i.exec(contentType??'');
    this.boundary=boundary?.[1]??boundary?.[2];
    if(!this.boundary||this.boundary.length>70)throw new Error('Unsupported camera stream');
    this.buffer=new Uint8Array();this.length=null;
  }
  push(chunk) {
    if(this.buffer.length+chunk.length>2097152)throw new Error('Camera frame too large');
    const buffer=new Uint8Array(this.buffer.length+chunk.length);buffer.set(this.buffer);buffer.set(chunk,this.buffer.length);this.buffer=buffer;
    const frames=[];
    while(this.buffer.length) {
      if(this.length===null) {
        const end=headerEnd(this.buffer);
        if(end<0){if(this.buffer.length>4096)throw new Error('Camera header too large');break;}
        if(end>4096)throw new Error('Camera header too large');
        const header=new TextDecoder().decode(this.buffer.subarray(0,end)).replace(/^\r\n/,'');
        const length=/^Content-Length:\s*(\d+)\s*$/im.exec(header);
        this.length=Number(length?.[1]);
        if(header.split('\r\n')[0]!==`--${this.boundary}`||!/^Content-Type:\s*image\/jpeg\s*$/im.test(header)||!Number.isInteger(this.length)||this.length<4||this.length>1048576)throw new Error('Invalid camera frame');
        this.buffer=this.buffer.subarray(end+4);
      }
      if(this.buffer.length<this.length)break;
      const frame=this.buffer.slice(0,this.length);
      if(frame[0]!==255||frame[1]!==216||frame.at(-2)!==255||frame.at(-1)!==217)throw new Error('Incomplete camera JPEG');
      frames.push(frame);this.buffer=this.buffer.subarray(this.length);this.length=null;
    }
    return frames;
  }
}

function headerEnd(bytes) {
  for(let i=0;i<bytes.length-3;i++)if(bytes[i]===13&&bytes[i+1]===10&&bytes[i+2]===13&&bytes[i+3]===10)return i;
  return -1;
}

export class LanCamera {
  constructor(onFrame,onInterrupt,{frameTimeout=1500,startTimeout=5000}={}) {
    this.canvas=document.createElement('canvas');this.canvas.style.cssText='width:100%;height:100%;object-fit:cover;transform:scaleX(-1)';
    this.onFrame=onFrame;this.onInterrupt=onInterrupt;this.frameTimeout=frameTimeout;this.startTimeout=startTimeout;this.stopped=true;
  }
  start() {
    this.stopped=false;this.ready=false;this.abort=new AbortController();
    const first=new Promise((resolve,reject)=>{this.resolveFirst=resolve;this.rejectFirst=reject;});
    this.deadline(this.startTimeout);
    this.reading=this.readFrames().catch(error=>this.fail(error));
    return first;
  }
  async readFrames() {
    const response=await fetch(endpoint('api/v1/camera/stream'),{signal:this.abort.signal,cache:'no-store'});
    if(!response.ok||!response.body)throw new Error('Camera connection failed');
    const parser=new MjpegParser(response.headers.get('x-taiji-camera-content-type')??response.headers.get('content-type'));
    const reader=response.body.getReader();this.reader=reader;
    if(this.stopped){await reader.cancel();return;}
    while(!this.stopped) {
      const {value,done}=await reader.read();if(done)throw new Error('Camera disconnected');
      const jpeg=parser.push(value).at(-1);if(!jpeg)continue;
      const frame=await createImageBitmap(new Blob([jpeg],{type:'image/jpeg'}));
      try {
        if(this.stopped)return;
        this.canvas.width=frame.width;this.canvas.height=frame.height;this.canvas.getContext('2d').drawImage(frame,0,0);
        this.ready=true;this.deadline(this.frameTimeout);this.onFrame(this.canvas);this.resolveFirst();
      } finally {frame.close();}
    }
  }
  deadline(ms) {clearTimeout(this.timer);this.timer=setTimeout(()=>this.fail(new Error('Camera frame timeout')),ms);}
  fail(error) {
    if(this.stopped)return;
    const ready=this.ready;this.stop(error);
    if(ready)this.onInterrupt();
  }
  stop(error=new DOMException('Camera cancelled','AbortError')) {
    this.stopped=true;clearTimeout(this.timer);this.abort?.abort();void this.reader?.cancel().catch(()=>{});this.rejectFirst?.(error);
  }
}
