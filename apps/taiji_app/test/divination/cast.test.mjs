import {test} from 'node:test';
import assert from 'node:assert/strict';
import {castFromCoins} from '../../web/divination/cast.js';

test('六个少阳为乾卦，六个少阴为坤卦',()=>{
  assert.match(castFromCoins([7,7,7,7,7,7],new Date(2026,10,7,12)).guaName,/乾/);
  assert.match(castFromCoins([8,8,8,8,8,8],new Date(2026,10,7,12)).guaName,/坤/);
});
test('老阳和老阴会产生变卦，六爻必须有效',()=>{
  const result=castFromCoins([9,7,7,7,7,7],new Date(2026,10,7,12));
  assert.ok(result.bianGuaName);assert.equal(result.lines[0].是否动爻,true);
  assert.throws(()=>castFromCoins([7,7,7],new Date()));
});
