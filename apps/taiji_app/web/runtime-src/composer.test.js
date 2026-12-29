import test from 'node:test';
import assert from 'node:assert/strict';
import {mountComposer} from './composer.js';

class Element extends EventTarget {
  constructor(tag){super();this.tagName=tag;this.style={};this.children=[];this.value='';this.attributes={};}
  append(...children){this.children.push(...children);}
  replaceChildren(...children){this.children=children;}
  setAttribute(name,value){this.attributes[name]=value;}
  setSelectionRange(start,end){this.selectionStart=start;this.selectionEnd=end;}
  blur(){this.blurred=true;}
}
function fixture(t){
  const old=globalThis.document;
  globalThis.document={createElement:tag=>new Element(tag),createElementNS:(_,tag)=>new Element(tag)};
  t.after(()=>{if(old===undefined)delete globalThis.document;else globalThis.document=old;});
  const host=new Element('div'),events=[];
  const handle=mountComposer(host,'',false,text=>events.push(['text',text]),()=>events.push(['send']),()=>events.push(['dictate']),()=>events.push(['conversation']));
  const [dictate,input,action]=host.children[0].children;
  return {host,handle,dictate,input,action,events};
}
function click(element){element.dispatchEvent(new Event('click',{bubbles:true}));}

test('native input edits Chinese text and routes send and microphone actions',t=>{
  const {input,action,dictate,events,handle}=fixture(t);
  click(dictate);click(action);
  input.value='你好';input.dispatchEvent(new Event('input'));
  assert.equal(action.attributes['aria-label'],'发送');
  assert.equal(dictate.hidden,true);click(action);
  assert.deepEqual(events,[['dictate'],['conversation'],['text','你好'],['send']]);
  input.setSelectionRange(1,1);handle.update('你好',false);
  assert.equal(input.selectionStart,1);
  handle.update('语音填入',false);assert.equal(input.value,'语音填入');
  assert.equal(input.selectionStart,4);
});

test('processing keeps editing available and does not submit uncommitted composition',t=>{
  const {input,action,dictate,events,handle}=fixture(t);
  input.dispatchEvent(new Event('compositionstart'));input.value='拼音';
  input.dispatchEvent(new Event('input'));click(action);
  assert.deepEqual(events,[['text','拼音']]);
  input.dispatchEvent(new Event('compositionend'));click(action);
  assert.deepEqual(events.at(-1),['send']);
  handle.update('拼音',true);click(action);click(dictate);
  assert.equal(action.disabled,true);assert.equal(input.disabled,undefined);
  input.value+='输入';input.dispatchEvent(new Event('input'));
  assert.deepEqual(events.at(-1),['text','拼音输入']);
  handle.dispose();click(action);click(dictate);input.dispatchEvent(new Event('input'));
  assert.deepEqual(events.at(-1),['text','拼音输入']);
});
