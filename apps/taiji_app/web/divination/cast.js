import {calculateCast} from './core/casting.js';
import {JIAZI60} from './core/constants.js';
import {getTodayJiaziIndex,buildYearMonthHourPillars,buildDateDisplayText} from './core/ganzhi.js';

export function castFromCoins(sums,now=new Date()) {
  const lines=sums.map(sum=>({sum,yang:sum===7||sum===9,moving:sum===6||sum===9}));
  const day=JIAZI60[getTodayJiaziIndex(now)];
  return calculateCast(lines,'system',{now,day,ymh:buildYearMonthHourPillars(day.stem,now),dateText:buildDateDisplayText(now)},'auto').cast;
}
export function randomCast() {
  const bits=new Uint8Array(18);crypto.getRandomValues(bits);
  return castFromCoins(Array.from({length:6},(_,i)=>6+(bits[i*3]&1)+(bits[i*3+1]&1)+(bits[i*3+2]&1)));
}
