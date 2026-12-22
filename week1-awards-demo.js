import {week1Performance} from './week1-awards.js?v=0.8.62.375';
/* Fictional in-memory awards notes, separate from demo scorecards and season stats. */
export function createWeek1AwardsDemo(getState,getCards,allowed=()=>true,canViewDraft=()=>true){
 const stores=new WeakMap(),copy=structuredClone;
 const store=()=>{const s=getState();if(!stores.has(s))stores.set(s,{entries:{},requests:new Map()});return stores.get(s);};
 function context(end){const start=new Date(new Date(end+'T12:00:00Z').getTime()-6*86400000).toISOString().slice(0,10),today=new Date().toLocaleDateString('en-CA',{timeZone:'Australia/Sydney'}),s=getState();
  const fixtures=s.fixtures.flatMap(f=>{const d=f.published?.details||f.details,dates=d.days.map(d=>d.date).sort(),entry=store().entries[f.id];if(!allowed(f)||d.format!=='long_form'||dates.length!==2||dates[0]<start||dates[0]>end||dates[0]>today||dates[1]<=end)return [];
   const final=d.cancelled||s.result_sources?.[f.id]?.no_play||Object.values(getCards()).some(c=>c.match_id===f.scorecard_sync?.match_id&&c.status==='completed'),editable=!final&&dates[1]>today;if(!editable&&!entry)return [];
   return [{id:f.id,grade:d.grade,grade_id:d.grade_group_id,opposition:d.opposition,dates,playing_date:dates[0],fixture_revision:f.revision,editable,checked:!!entry,revision:entry?.revision||0,performances:copy(entry?.performances||[]),selected_ids:[...new Set((f.published?.slots||(canViewDraft(f)?f.slots:[])).map(x=>x.d1).filter(Boolean))]}];});
  return {week_end:end,fixtures,players:fixtures.length?s.roster.filter(p=>p.active).map(p=>({id:p.id,name:p.name})):[]};
 }
 async function rpc(action,d){if(action==='context')return context(d.week_end);if(action!=='save')throw Error('Unknown Week 1 action');const f=context(d.week_end).fixtures.find(f=>f.id===d.fixture_id),s=store();if(!f)throw Error('Choose a match in your selection groups');
  if(s.requests.has(d.request_id)){const old=s.requests.get(d.request_id);if(JSON.stringify(old.request)!==JSON.stringify(d))throw Error('Retry the original save');return copy(old.result);}
  if(!f.editable)throw Error('This match is no longer awaiting Week 1 figures. Refresh the list');if(f.revision!==d.revision)throw Error('Someone updated these performances. Refresh before saving');if(f.fixture_revision!==d.fixture_revision||JSON.stringify(f.dates)!==JSON.stringify(d.dates))throw Error('Match details changed. Refresh before saving');
  if(!Array.isArray(d.performances)||d.performances.length>30)throw Error('Check the performances');const seen=new Set();
  const performances=d.performances.map(p=>{const player=getState().roster.find(r=>r.active&&r.id===p.roster_id);if(!player)throw Error('Choose a club player');const key=p.roster_id+':'+(p.innings||1);if(seen.has(key))throw Error('Enter each player once per innings');seen.add(key);
   const row=week1Performance({roster_id:p.roster_id,innings:p.innings||1,runs:p.batting?.runs??'',not_out:p.batting?.not_out||false,balls:p.batting?.balls??'',wickets:p.bowling?.wickets??'',conceded:p.bowling?.runs??'',overs:p.bowling?.overs??''});return {...row,player_id:'demo-'+player.id,name:player.name};});
  const result={saved:true,snapshot_id:crypto.randomUUID(),revision:f.revision+1,performances,updated_at:new Date().toISOString()};s.entries[f.id]={...copy(result),dates:f.dates};s.requests.set(d.request_id,{request:copy(d),result:copy(result)});return result;
 }
 function cards(end){return context(end).fixtures.filter(f=>f.performances.length).map(f=>{const team='manual-club',innings=[];for(const n of [1,2]){const rows=f.performances.filter(p=>p.innings===n);if(!rows.length)continue;
   innings.push({id:f.id+':bat:'+n,number:n,team_id:team,complete:false,batters:rows.filter(p=>p.batting).map(p=>({...p.batting,player_id:p.player_id,roster_id:p.roster_id,name:p.name,status:'played',importable:true})),bowlers:[]},{id:f.id+':bowl:'+n,number:n,team_id:'visitors',complete:false,batters:[],bowling_available:true,bowlers:rows.filter(p=>p.bowling).map(p=>({...p.bowling,player_id:p.player_id,roster_id:p.roster_id,name:p.name,team_id:team,importable:true}))});}
   return {snapshot_id:store().entries[f.id].snapshot_id,fixture_id:f.id,our_team:team,scorecard:{schema_version:2,provider:'manual_social_awards',status:'in_progress',award_manual:true,award_provisional:true,match_id:f.id,grade:f.grade,format_key:'long_form',dates:f.dates,teams:[{id:team,name:'Example CC'},{id:'visitors',name:f.opposition}],innings}};});}
 return {context,rpc,cards,entries:()=>copy(store().entries),seed:(id,entry)=>{store().entries[id]=copy(entry);}};
}
