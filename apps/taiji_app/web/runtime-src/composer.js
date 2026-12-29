export function mountComposer(host,text,processing,onText,onSend,onDictate,onConversation) {
  const row=document.createElement('div'),input=document.createElement('textarea');
  const dictate=button('语音输入','M12 14a3 3 0 0 0 3-3V5a3 3 0 0 0-6 0v6a3 3 0 0 0 3 3Zm-7-3h2a5 5 0 0 0 10 0h2a7 7 0 0 1-6 6.93V21h3v2H8v-2h3v-3.07A7 7 0 0 1 5 11Z');
  const action=button('语音聊天','M4 9h2v6H4zm4-4h2v14H8zm4-3h2v20h-2zm4 3h2v14h-2zm4 4h2v6h-2z');
  host.style.cssText='width:100%;height:100%;pointer-events:auto';
  row.style.cssText='box-sizing:border-box;display:flex;align-items:center;gap:6px;width:100%;height:100%;padding:6px;background:#fff;border-radius:22px;font:18px TaijiSans,system-ui;color:#171717';
  input.placeholder='输入想说的话…';input.setAttribute('aria-label','输入想说的话…');
  input.rows=2;input.value=text;
  input.style.cssText='box-sizing:border-box;flex:1;min-width:0;height:100%;padding:10px 6px;border:0;outline:0;resize:none;background:transparent;color:inherit;font:inherit;line-height:24px';
  action.style.background='#171717';action.style.color='#fff';
  row.append(dictate,input,action);host.replaceChildren(row);
  let composing=false,disposed=false;
  const listeners=[];
  const listen=(node,type,callback)=>{node.addEventListener(type,callback);listeners.push(()=>node.removeEventListener(type,callback));};
  // Keep native editing and taps out of Flutter's gesture recognizers on WebKit.
  for(const type of ['pointerdown','pointermove','pointerup','touchstart','touchend','click'])listen(row,type,event=>event.stopPropagation());
  const refresh=()=>{
    const sending=input.value.trim().length>0;
    dictate.hidden=sending;dictate.disabled=processing;action.disabled=processing;
    action.setAttribute('aria-label',sending?'发送':'语音聊天');action.title=sending?'发送':'语音聊天';
    action.replaceChildren(icon(sending?'M4 12l1.4 1.4L11 7.8V21h2V7.8l5.6 5.6L20 12l-8-8z':'M4 9h2v6H4zm4-4h2v14H8zm4-3h2v20h-2zm4 3h2v14h-2zm4 4h2v6h-2z'));
    action.style.opacity=dictate.style.opacity=processing?'.45':'1';
  };
  listen(input,'input',()=>{if(disposed)return;refresh();onText(input.value);});
  listen(input,'compositionstart',()=>{composing=true;});
  listen(input,'compositionend',()=>{composing=false;});
  listen(dictate,'click',()=>{if(!disposed&&!processing){input.blur();onDictate();}});
  listen(action,'click',()=>{
    if(disposed||processing||composing)return;
    if(input.value.trim())onSend();else{input.blur();onConversation();}
  });
  refresh();
  return {
    update(value,busy){
      if(disposed)return;
      if(input.value!==value){input.value=value;input.setSelectionRange(value.length,value.length);}
      processing=busy;refresh();
    },
    dispose(){disposed=true;for(const remove of listeners)remove();host.replaceChildren();},
  };
}

function button(label,path) {
  const node=document.createElement('button');node.type='button';node.title=label;node.setAttribute('aria-label',label);
  node.style.cssText='flex:0 0 44px;width:44px;height:44px;padding:10px;border:0;border-radius:50%;background:transparent;color:#171717;cursor:pointer;touch-action:manipulation';
  node.append(icon(path));return node;
}
function icon(path) {
  const node=document.createElementNS('http://www.w3.org/2000/svg','svg');node.setAttribute('viewBox','0 0 24 24');node.setAttribute('aria-hidden','true');node.style.cssText='display:block;width:24px;height:24px;fill:currentColor;pointer-events:none';
  const shape=document.createElementNS('http://www.w3.org/2000/svg','path');shape.setAttribute('d',path);node.append(shape);return node;
}
