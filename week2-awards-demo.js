import {week2Choice} from './week2-awards.js?v=0.8.62.375';
/* Fictional local adapter. It never changes downloaded demo results. */
export function week2ExtraRows(w,notes=[],choices=[]){
 const card=structuredClone(w.scorecard),rows=[];let bat=0,bowl=0;
 const balls=v=>/^\d+(\.[0-5])?$/.test(String(v??''))?Number(String(v).split('.')[0])*6+Number(String(v).split('.')[1]||0):null;
 for(const i of [...card.innings].sort((a,b)=>Number(a.number)-Number(b.number))){
  const batting=i.team_id===w.our_team,kind=batting?'batting':'bowling',field=batting?'batters':'bowlers',innings=batting?++bat:++bowl,out=[];
  for(const p of i[field]||[]){
   if(!p.importable||batting&&p.status!=='played'||!batting&&p.team_id!==w.our_team)continue;
   const key=kind+':'+innings+':'+p.player_id,found=notes.filter(n=>n.player_id===p.player_id&&Number(n.innings||1)===innings&&n[kind]),base=found.length===1?found[0][kind]:null;
   let delta=null,status='pending',reason='Week 1 figures were not recorded';
   if(base){const runs=p.runs-base.runs,wickets=batting?0:p.wickets-base.wickets;if(runs>=0&&wickets>=0&&(!batting||base.not_out||!runs)){
    delta=batting?{runs,not_out:p.not_out}:{runs,wickets};status='automatic';reason=null;
    const total=batting?p.balls:balls(p.overs),prior=batting?base.balls:balls(base.overs);
    if(total!=null&&prior!=null&&total>=prior&&(total>prior||!runs&&!wickets)){if(batting)delta.balls=total-prior;else delta.overs=String(Math.floor((total-prior)/6))+((total-prior)%6?'.'+(total-prior)%6:'');}
   }else reason='Week 1 and final figures differ — check Week 2 only';}
   if(!delta&&p.runs===0&&(batting||p.wickets===0)){delta=batting?{runs:0,not_out:p.not_out}:{runs:0,wickets:0};status='automatic';reason=null;}
   const choice=choices.find(x=>x.key===key);if(choice){delta={...choice.figures,...(batting?{not_out:p.not_out}:{})};status='checked';reason=null;}
   rows.push({key,player_id:p.player_id,name:p.name,innings,kind,final:structuredClone(p),...(base?{week1:base}:{}),...(delta?{week2:delta}:{}),status,...(reason?{reason}:{})});
   if(delta&&(delta.runs>0||delta.wickets>0))out.push({player_id:p.player_id,name:p.name,...(p.team_id?{team_id:p.team_id}:{}),status:'played',importable:true,...delta});
  }
  i.batters=batting?out:[];i.bowlers=batting?[]:out;
 }
 card.award_week2=true;return {rows,card:{...w,scorecard:card}};
}
export function createWeek2AwardsDemo(getState,getShared,getNotes,allowed=()=>true){
 const checks=new Map(),receipts=new Map(),snapshots=new Map(),copy=structuredClone;
 function plan(w,end){const dates=[...(w.scorecard.dates||[])].sort(),start=new Date(new Date(end+'T12:00Z').getTime()-6*86400000).toISOString().slice(0,10);
  if(w.scorecard.status!=='completed'||w.scorecard.format_key!=='long_form'||dates.length!==2||dates[0]>=start||dates[1]<start||dates[1]>end||!w.our_team)return null;
  const f=getState().fixtures.find(f=>f.id===w.fixture_id||f.scorecard_sync?.match_id===w.scorecard.match_id||getState().result_sources?.[f.id]?.match_id===w.scorecard.match_id),entry=f?getNotes()[f.id]:null,notes=entry&&JSON.stringify(entry.dates)===JSON.stringify(dates)?entry.performances:[],saved=checks.get(f?.id),token=JSON.stringify([w,f?.revision,dates,entry?.snapshot_id,notes]);
  const result=week2ExtraRows(w,notes,saved?.source_token===token?saved.choices:[]);
  if(!f){for(const r of result.rows){r.status='pending';r.reason='Link this scorecard to its fixture in Fixture details';delete r.week2;}for(const i of result.card.scorecard.innings){i.batters=[];i.bowlers=[];}}
  const fingerprint=token+':'+(saved?.revision||0);if(!snapshots.has(fingerprint))snapshots.set(fingerprint,crypto.randomUUID());result.card.snapshot_id=snapshots.get(fingerprint);
  return {id:w.scorecard.match_id,fixture_id:f?.id,grade:f?.details.grade||w.scorecard.grade,opposition:f?.details.opposition,dates,source_token:token,revision:saved?.revision||0,editable:!!f,rows:result.rows,card:result.card};
 }
 function context(end){return {fixtures:getShared().context(end).cards.map(w=>plan(w,end)).filter(p=>p&&p.fixture_id&&allowed(getState().fixtures.find(f=>f.id===p.fixture_id))).map(({card,...p})=>p)};}
 function adjust(cards,end){return cards.map(w=>plan(w,end)?.card||w);}
 async function rpc(action,data){if(action==='context')return context(data.week_end);if(action!=='save')throw Error('Unknown Week 2 action');const f=getState().fixtures.find(f=>f.id===data.fixture_id);if(!f||!allowed(f))throw Error('Choose a match in your selection groups');
  const old=receipts.get(data.request_id);if(old){if(JSON.stringify(old.request)!==JSON.stringify(data))throw Error('Retry the original Week 2 check');return copy(old.result);}
  const p=context(data.week_end).fixtures.find(x=>x.id===data.match_id&&x.fixture_id===data.fixture_id);if(!p||p.source_token!==data.source_token||p.revision!==data.revision)throw Error('Figures changed. Refresh before saving');
  if(!Array.isArray(data.choices)||new Set(data.choices.map(x=>x.key)).size!==data.choices.length)throw Error('Check each performance once');
  const choices=data.choices.map(v=>{const r=p.rows.find(x=>x.key===v.key);if(!r||r.status==='automatic')throw Error('These figures were already adjusted automatically');return week2Choice(r,v.figures);});
  const result={saved:true,revision:p.revision+1};checks.set(f.id,{choices:copy(choices),source_token:p.source_token,revision:result.revision});receipts.set(data.request_id,{request:copy(data),result:copy(result)});return result;
 }
 return {context,adjust,rpc};
}
