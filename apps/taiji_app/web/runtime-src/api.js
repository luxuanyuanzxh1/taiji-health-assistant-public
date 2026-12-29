const revisions=new Map();
export const endpoint=path=>new URL(path,document.baseURI);
export const reply=(status='ok',message='',data={})=>({status,message,data});
export async function request(path,{body,signal,method='POST',headers={}}={}) {
  const response=await fetch(endpoint(path),{method,signal,headers:{...(typeof body==='string'?{'content-type':'application/json'}:{}),...headers},body});
  if(!response.ok) {
    let text='服务连接失败，请检查 Tailscale 后重试。';
    try{text=(await response.json()).message??text;}catch{}
    throw new Error(text);
  }
  return response;
}
export async function rpc(method,args={}) {
  if(method==='save'&&!revisions.has(args.mode))await rpc('load',{mode:args.mode});
  const result=await (await request(`api/v1/bridge/${method}`,{body:JSON.stringify({
    ...args,...(method==='save'?{revision:revisions.get(args.mode)}:{})
  })})).json();
  if(method==='load'){revisions.set(args.mode,result.revision);return result.payload;}
  if(method==='save'){revisions.set(args.mode,result.revision);return null;}
  if(method==='clearAll')revisions.clear();
  return result;
}
export async function configure(provider) {
  return new Promise(resolve=>{
    const dialog=document.createElement('dialog');
    dialog.style.cssText='font:16px system-ui;width:min(420px,85vw);border:1px solid #ddd;border-radius:20px;padding:24px;color:#222;background:#fff';
    const heading=document.createElement('h2');heading.textContent=`连接 ${provider==='minimax'?'MiniMax':'Jev'}`;
    const note=document.createElement('p');note.textContent='密钥只保存在你的服务电脑钥匙串，不保存到网页。';
    const input=document.createElement('input');input.type='password';input.autocomplete='off';input.placeholder='在这里安全输入 API 密钥';input.style.cssText='box-sizing:border-box;width:100%;padding:12px;margin:12px 0;font-size:16px';
    const status=document.createElement('p');status.setAttribute('role','status');
    const save=document.createElement('button');save.textContent='保存';save.style.cssText='padding:10px 25px;background:#111;color:#fff;border:0;border-radius:20px';
    const cancel=document.createElement('button');cancel.textContent='取消';cancel.style.cssText='padding:10px 25px;margin-left:10px;background:#eee;border:0;border-radius:20px';
    const finish=value=>{input.value='';dialog.close();dialog.remove();resolve(value);};
    save.onclick=async()=>{if(!input.value.trim()){status.textContent='请输入密钥。';return;}save.disabled=true;
      try{const result=await (await request('api/v1/credentials',{body:JSON.stringify({provider,key:input.value.trim()})})).json();if(result.status==='ok')finish(result);else status.textContent=result.message;}
      catch(error){status.textContent=error.message;}finally{save.disabled=false;}
    };
    cancel.onclick=()=>finish(reply('cancelled','已取消连接。'));
    dialog.oncancel=event=>{event.preventDefault();finish(reply('cancelled','已取消连接。'));};
    dialog.append(heading,note,input,status,save,cancel);document.body.append(dialog);dialog.showModal();input.focus();
  });
}
