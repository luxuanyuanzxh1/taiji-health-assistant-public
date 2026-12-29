export function exportText(format,payload) {
  if(format==='json')return JSON.stringify(payload,null,2);
  const cell=v=>`"${String(v??'').replaceAll('"','""')}"`;
  if(format==='daily_csv') {
    const keys=['date','sleep_minutes','exercise_minutes','steps','workout_minutes','steps_source','workout_source','sleep_midpoint_minutes','nap_minutes','sleep_reason','source','zone','data_mode','computation_version','record_kind','revision_status','confirmed_at','source_description','export_rule_version'];
    return [keys.join(','),...(payload.state?.days??[]).map(day=>{
      const values={...day,computation_version:day.computation_version??'legacy-unknown',revision_status:day.revision_status??'not_reconciled',export_rule_version:payload.rule_version??'legacy-unknown',nap_minutes:day.naps?.length?day.naps.reduce((n,x)=>n+(x.minutes??0),0):null};
      return keys.map(k=>{let s=String(values[k]??'');if(/^[=+\-@\t\r\n]/.test(s))s="'"+s;return cell(s);}).join(',');
    })].join('\r\n')+'\r\n';
  }
  const rows=['path,type,value_json'];
  function visit(value,path) {
    const type=value===null?'null':Array.isArray(value)?'array':typeof value;
    rows.push([path,type,JSON.stringify(type==='object'?{}:type==='array'?[]:value)].map(cell).join(','));
    if(type==='object')for(const key of Object.keys(value).sort())visit(value[key],path+'/'+key.replaceAll('~','~0').replaceAll('/','~1'));
    if(type==='array')value.forEach((v,i)=>visit(v,path+'/'+i));
  }
  visit(payload,'');return rows.join('\r\n')+'\r\n';
}
