import {test} from 'node:test';
import assert from 'node:assert/strict';
import {buildSeasonStats,compareSelectedGrades,compareSeasonGrades,statsOvers,resolveSelectionStatsTeams,defaultStatsView} from '../season-stats.js';
import {renderStatsRows,renderGradeComparison} from '../season-stats-panel.js';
import {createSeasonStatsDemo} from '../season-stats-demo.js';
import {buildSelectionEvidence} from '../selection-evidence.js';

const clone = x => structuredClone(x);
const batter = (id='p1',runs=50,not_out=false,extra={}) => ({player_id:id,name:id,status:'played',runs,not_out,balls:40,fours:4,sixes:1,importable:true,...extra});
const bowler = (id='p2',extra={}) => ({player_id:id,name:id,team_id:'us',wickets:3,runs:30,balls:41,maidens:1,importable:true,...extra});
const card = (id='m1',extra={}) => ({snapshot_id:id,our_team:'us',fetched_at:'2026-10-11T00:00:00Z',scorecard:{provider:'playcricket_au',match_id:id,status:'completed',dates:['2026-10-10'],grade:'1st Grade',competition:'District',format_key:'long_form',teams:[{id:'us',lineup_available:true,players:[{player_id:'p1',name:'Alex'},{player_id:'p2',name:'Jamie'}]},{id:'them',name:'Visitors'}],innings:[{id:id+'i1',number:1,team_id:'us',complete:true,batters:[batter()]},{id:id+'i2',number:1,team_id:'them',complete:true,bowling_available:true,bowlers:[bowler()]}],...extra}});
const fixture = (id='f1',extra={}) => ({id,grade:'1st Grade',competition:'District',format:'long_form',opposition:'Visitors',days:[{date:'2026-10-10'}],match_id:'m1',...extra});
const context = (cards=[card()],extra={}) => ({season:{start:'2026-07-01',end:'2027-06-30',label:'2026/27',revision:0},today:'2026-10-17',cards,fixtures:[],identities:[{source_id:'p1',roster_id:'r1',name:'Alex'},{source_id:'p2',roster_id:'r2',name:'Jamie'}],...extra});
const player = (summary,id='r1') => summary.rows.find(p=>p.roster_id===id);

test('linked PlayHQ rounds with an omitted competition form one grade and recalculate every innings',()=>{
 const source={grade_group_id:'club-first',playhq_season_id:'season-a',playhq_grade_id:'source-first'};
 const cards=[50,25,62,52].map((runs,i)=>{const c=card('m'+i,{competition:''});c.scorecard.innings[0].batters[0].runs=runs;return c;});
 const fixtures=cards.map((c,i)=>fixture('f'+i,{...source,match_id:c.scorecard.match_id,competition:i<3?'District':''}));
 fixtures.push(fixture('future',{...source,competition:'',format:'t20',match_id:null,days:[{date:'2026-11-21'}]}));
 const c=context(cards,{fixtures}),before=JSON.stringify(c),result=buildSeasonStats(c,{format:'long_form'});
 assert.equal(result.groups.length,1);assert.equal(result.groups[0].competition,'District');assert.equal(result.included,4);
 assert.equal(player(result).runs,189);assert.equal(player(result).average,47.25);assert.equal(player(result).strike_rate,118.125);
 assert.equal(player(result).innings,4);assert.equal(player(result).history.length,4);assert.equal(JSON.stringify(c),before);
 const projected=resolveSelectionStatsTeams(fixtures,c.season);assert.equal(projected.at(-1).competition,'District');
 assert.equal(projected.at(-1).format,'t20','Source metadata can span formats, figures cannot');
 assert.equal(buildSeasonStats(c,{format:'t20'}).included,0);
});

test('manual fixtures resolve by saved grade identity, never the shared grade name',()=>{
 const c=context([card('m1'),card('m2',{competition:''})],{fixtures:[fixture('f1',{grade_group_id:'club-first'}),fixture('f2',{grade_group_id:'club-first',competition:'',match_id:'m2'})]});
 assert.equal(buildSeasonStats(c).groups.length,1);assert.equal(player(buildSeasonStats(c)).innings,2);
 c.fixtures[1].grade_group_id='other-first';assert.equal(buildSeasonStats(c).groups.length,2);
});

test('source seasons, grades and conflicting competition labels cannot be silently merged',()=>{
 const c=context(),known=fixture('known',{grade_group_id:'club-first',playhq_season_id:'season-a',playhq_grade_id:'source-first'});
 const blank={...known,id:'blank',competition:''};
 for (const change of [{playhq_grade_id:'another-source'},{playhq_season_id:'another-season'}]) {
  const result=resolveSelectionStatsTeams([{...blank,...change}],c.season,[known]);assert.equal(result[0].competition,'');
 }
 const conflict={...known,id:'conflict',competition:'Other district'};
 assert.equal(resolveSelectionStatsTeams([blank],c.season,[known,conflict])[0].competition,'');
 assert.equal(resolveSelectionStatsTeams([{...blank,playhq_grade_id:null,playhq_season_id:null}],c.season,[known,{...conflict,playhq_grade_id:'other'}])[0].competition,'');
 assert.equal(resolveSelectionStatsTeams([blank],c.season,[{...known,days:[{date:'2025-10-10'}]}])[0].competition,'');
 assert.equal(resolveSelectionStatsTeams([blank],c.season,[{...known,cancelled:true}])[0].competition,'');
});

test('comparison drafts reuse the scoped source link without replacing published lineups',()=>{
 const known=fixture('known',{grade_group_id:'club-first',playhq_season_id:'season-a',playhq_grade_id:'source-first'});
 const source={...known,id:'target',competition:'',format:'t20'};
 const target={...source,playhq_season_id:undefined,playhq_grade_id:undefined,slots:[{d1:'draft'}],published:{details:{...source},slots:[{d1:'published'}]}};
 const before=JSON.stringify(target),result=resolveSelectionStatsTeams([target],context().season,[known,source,target])[0];
 assert.equal(result.competition,'District');assert.equal(result.published.details.competition,'District');
 assert.equal(result.slots[0].d1,'draft');assert.equal(result.published.slots[0].d1,'published');assert.equal(JSON.stringify(target),before);
});

test('withheld PlayHQ details are distinguished from repeated or malformed player IDs',()=>{
 const c=card();c.scorecard.provider='playhq_au';
 c.scorecard.innings[0].batters.push(batter(null,0,false,{name:null,importable:false}));
 let messages=buildSeasonStats(context([c])).issues.flatMap(i=>i.messages);
 assert.ok(messages.some(m=>m.startsWith('PlayCricket has withheld some player details')));
 assert.equal(buildSeasonStats(context([c])).issues[0].requires_attention,false);
 assert.ok(!messages.includes('Check repeated or missing player IDs'));
 c.scorecard.innings[0].batters.push(batter());
 messages=buildSeasonStats(context([c])).issues.flatMap(i=>i.messages);
 assert.ok(messages.includes('Check repeated or missing player IDs'));
 assert.equal(buildSeasonStats(context([c])).issues[0].requires_attention,true);
 assert.equal(player(buildSeasonStats(context([c]))).runs,50);
});

test('corrections replace the entire match; duplicate imports never add totals',()=>{
 const old=card(),updated=clone(old);updated.snapshot_id='new';updated.fetched_at='2026-10-12T00:00:00Z';updated.scorecard.innings[0].batters[0].runs=80;
 const result=buildSeasonStats(context([old,updated,old,updated]));
 assert.equal(result.included,1);assert.equal(player(result).runs,80);assert.equal(player(result).matches,1);
 assert.equal(player(buildSeasonStats(context([updated]))).runs,80);
});
test('batting uses runs per dismissal; DNB, not out and ducks remain distinct',()=>{
 const a=card('m1'),b=card('m2'),c=card('m3');a.scorecard.innings[0].batters=[batter('p1',60)];b.scorecard.innings[0].batters=[batter('p1',40,true)];c.scorecard.innings[0].batters=[batter('p1',0,true),batter('p2',0,false,{status:'did_not_bat'})];
 const result=buildSeasonStats(context([a,b,c])),r=player(result);
 assert.deepEqual([r.runs,r.innings,r.matches,r.not_outs,r.dismissals,r.average,r.ducks],[100,3,3,2,1,100,0]);
 assert.equal(player(result,'r2').innings,0);assert.equal(player(result,'r2').average,null);
 c.scorecard.innings[0].batters[0].not_out=false;assert.equal(player(buildSeasonStats(context([c]))).ducks,1);
});
test('all-not-out average is undefined; high score prefers not out at equal runs',()=>{
 const a=card(),b=card('m2');b.scorecard.innings[0].batters[0].not_out=true;
 assert.deepEqual(player(buildSeasonStats(context([a,b]))).high_score,{runs:50,not_out:true});
 assert.equal(player(buildSeasonStats(context([b]))).average,null);
});
test('bowling comes from the opposition innings, with base-six overs and aggregate rates',()=>{
 const a=card(),b=card('m2');b.scorecard.innings[1].bowlers=[bowler('p2',{balls:31,runs:18,wickets:2})];
 const r=player(buildSeasonStats(context([a,b])),'r2');
 assert.equal(r.wickets,5);assert.equal(r.conceded,48);assert.equal(statsOvers(r.bowling_balls),'12.0');assert.equal(r.economy,4);assert.equal(r.bowling_average,9.6);assert.equal(r.bowling_strike_rate,14.4);
 assert.deepEqual(r.best_bowling,{wickets:3,runs:30});
});
test('unknown balls do not become zero or produce false rates',()=>{
 const a=card();a.scorecard.innings[0].batters[0].balls=null;a.scorecard.innings[1].bowlers[0].balls=null;
 const r=buildSeasonStats(context([a]));assert.equal(player(r).strike_rate,null);assert.equal(player(r,'r2').economy,null);assert.equal(player(r,'r2').bowling_strike_rate,null);assert.equal(statsOvers(null),null);
});
test('unfinished, future, cancelled, no-play and superseded fixture links are excluded',()=>{
 const a=card(),b=card('m2',{status:'live',dates:['2026-10-09']}),future=card('future',{dates:['2026-10-20']});
 let r=buildSeasonStats(context([a,b,future],{fixtures:[fixture('f1',{cancelled:true})]}));assert.equal(r.included,0);assert.equal(r.playing,1);
 r=buildSeasonStats(context([a],{fixtures:[fixture('f1',{no_play:'washed_out'})]}));assert.equal(r.included,0);
 a.fixture_id='f1';r=buildSeasonStats(context([a],{fixtures:[fixture('f1',{match_id:'replacement'})]}));assert.equal(r.included,0);assert.ok(r.issues[0].messages.includes('Scorecard missing'));
});
test('season membership uses the match start and missing alerts wait until the final day',()=>{
 const previous=card('old',{dates:['2026-06-30','2026-07-07']}),current=card('new',{dates:['2027-06-30','2027-07-07']});
 const c=context([previous,current],{today:'2027-07-08',fixtures:[fixture('past',{match_id:null}),fixture('today',{match_id:null,days:[{date:'2027-07-08'}]})]});
 assert.equal(buildSeasonStats(c).included,1);
 const r=buildSeasonStats(context([],{fixtures:[fixture('past',{match_id:null}),fixture('ongoing',{match_id:null,days:[{date:'2026-10-10'},{date:'2026-10-17'}]})]}));
 assert.deepEqual(r.issues.map(x=>x.fixture_id),['past']);
});
test('names never merge identities; confirmed IDs merge across matches, conflicts exclude figures',()=>{
 const a=card(),b=card('m2');b.scorecard.teams[0].players=[{player_id:'new-id',name:'Alex'}];b.scorecard.innings[0].batters=[batter('new-id')];b.scorecard.innings[1].bowlers=[];
 let c=context([a,b]);assert.equal(buildSeasonStats(c).rows.length,3);
 c.identities.push({source_id:'new-id',roster_id:'r1',name:'Alex Official'});assert.equal(player(buildSeasonStats(c)).runs,100);
 a.scorecard.innings[0].batters.push(batter('new-id'));let r=buildSeasonStats(c);assert.equal(player(r).runs,50);assert.ok(r.issues.some(x=>x.messages.includes('Check player identity links')));
 c.identities[0].conflict=true;r=buildSeasonStats(context([card()],{identities:c.identities}));assert.equal(player(r),undefined);
});
test('grades, competitions and formats remain separate',()=>{
 const cards=[card(),card('m2',{grade:'2nd Grade'}),card('m3',{format_key:'t20'}),card('m4',{competition:'Other District'})];
 const r=buildSeasonStats(context(cards));assert.equal(r.rows.filter(x=>x.roster_id==='r1').length,4);
 const filtered=buildSeasonStats(context(cards),{format:'long_form',grade:JSON.stringify(['District','1st Grade'])});assert.equal(player(filtered).runs,50);assert.equal(filtered.included,1);
});
test('missing or invalid player figures are flagged, not displayed as DNB or a complete average',()=>{
 const a=card();a.scorecard.innings[0].batters[0].importable=false;a.scorecard.innings[1].bowlers[0].importable=false;
 const r=buildSeasonStats(context([a]));assert.equal(player(r).average,null);assert.equal(player(r).batting_complete,false);
 const html=renderStatsRows([player(r)]);assert.match(html,/Figures incomplete/);assert.doesNotMatch(html,/ss-match-score">DNB/);
 assert.match(renderStatsRows([player(r,'r2')],'bowling'),/Figures incomplete/);
});
test('unavailable bowling figures suppress complete season rates, including past valid matches',()=>{
 const a=card(),b=card('m2');b.scorecard.innings[1].bowling_available=false;b.scorecard.innings[1].bowlers=[];
 const r=player(buildSeasonStats(context([a,b])),'r2');assert.equal(r.wickets,3);assert.equal(r.economy,null);assert.equal(r.bowling_complete,false);
});
test('comparison uses current selected positions and confirmed links; brackets stay explicit',()=>{
 const c=context([card(),card('m2',{grade:'2nd Grade'})]),summary=buildSeasonStats(c);
 const one={id:'f1',competition:'District',grade:'1st Grade',format:'long_form',slots:[{d1:'r1',d2:'r2'},{d1:null}]};
 const two={...one,id:'f2',grade:'2nd Grade',slots:[{d1:'r1'}]};
 const rows=compareSelectedGrades(summary,one,two,[{id:'r1',name:'Alex'},{id:'r2',name:'Jamie'}]);
 assert.equal(rows[0].first[0].stats.runs,50);assert.equal(rows[0].first[0].day,1);assert.equal(rows[0].first[1].day,2);assert.deepEqual(rows[1].first,[]);
 assert.equal(compareSelectedGrades(summary,one,{...two,format:'t20'}).length,0);assert.equal(compareSelectedGrades(summary,one,{...two,competition:'Elsewhere'}).length,0);
 assert.match(renderGradeComparison(summary,one,two,[]),/Averages are not adjusted for grade strength/);
});
test('bowling comparison uses grade-specific bowling rates and keeps bracketed players explicit',()=>{
 const first=card(),second=card('m2',{grade:'2nd Grade'});second.scorecard.innings[1].bowlers=[bowler('p2',{wickets:2,runs:18,balls:31})];
 const summary=buildSeasonStats(context([first,second]));
 const one={id:'f1',competition:'District',grade:'1st Grade',format:'long_form',slots:[{d1:'r1',d2:'r2'},{d1:'unlinked'}]},two={...one,id:'f2',grade:'2nd Grade',slots:[{d1:'r2'}]};
 const html=renderGradeComparison(summary,one,two,[],undefined,'bowling');
 assert.match(html,/season bowling figures/);assert.match(html,/Day 1<\/small><small>No bowling recorded/);assert.match(html,/Day 2<\/small><span>10 average/);
 assert.match(html,/3 wickets · 6\.5 overs · 1 inns/);assert.match(html,/4\.39 Econ · 13\.67 S\/R/);
 assert.match(html,/9 average/);assert.match(html,/2 wickets · 5\.1 overs · 1 inns/);assert.match(html,/3\.48 Econ · 15\.5 S\/R/);
 assert.match(html,/No linked season figures/);assert.match(html,/Vacant/);assert.doesNotMatch(html,/50 average|50 runs/);
 assert.match(renderGradeComparison(summary,one,{...two,competition:'Other'},[],undefined,'bowling'),/same competition and format/);
 assert.match(renderGradeComparison(summary,one,{...two,format:'t20'},[],undefined,'bowling'),/same competition and format/);
});
test('bowling comparison distinguishes zero wickets, unknown balls and incomplete figures',()=>{
 const one={id:'f1',competition:'District',grade:'1st Grade',format:'long_form',slots:[{d1:'r2'}]},two={...one,id:'f2',grade:'2nd Grade'};
 const a=card(),b=card('m2',{grade:'2nd Grade'});a.scorecard.innings[1].bowlers[0].wickets=0;b.scorecard.innings[1].bowlers[0].balls=null;
 const render=()=>renderGradeComparison(buildSeasonStats(context([a,b])),one,two,[],undefined,'bowling');
 let html=render();assert.match(html,/— average/);assert.match(html,/0 wickets · 6\.5 overs/);assert.match(html,/4\.39 Econ · — S\/R/);assert.match(html,/3 wickets · — overs/);assert.match(html,/— Econ · — S\/R/);assert.doesNotMatch(html,/No bowling recorded|NaN|Infinity/);
 a.scorecard.innings[1].bowling_available=false;a.scorecard.innings[1].bowlers=[];html=render();assert.match(html,/Figures incomplete/);assert.doesNotMatch(html,/No bowling recorded|>0 wickets|>0 average/);
});
test('player and competition text is escaped and scorecard links cannot run scripts',()=>{
 const c=card();c.scorecard.url='javascript:alert(1)';const r=buildSeasonStats(context([c],{identities:[{source_id:'p1',roster_id:'r1',name:'<img src=x onerror=alert(1)>'}]}));
 const html=renderStatsRows(r.rows);assert.doesNotMatch(html,/<img|javascript:/);assert.match(html,/&lt;img/);
});
test('demo seeds shared fictional data once, reuses corrections and enforces role/date actions',()=>{
 const state={access:{status:'pilot',head_selector_id:'u'},selectors:['u'],roster:[{id:'r1',name:'Fictional Alex'}],fixtures:[{id:'f',details:{grade:'First',competition:'Demo',format:'long_form',days:[{date:'2026-10-17'}]},slots:[{d1:'r1'}]}]},cards={};let member={user_id:'u',permission_role:'admin'};
 const rpc=createSeasonStatsDemo(()=>state,()=>cards,()=>[],()=>member,()=> 'club',()=> '2026-10-17');
 const args={p_club_id:'club',p_action:'context',p_data:{on_demand:true}};let first=rpc(args);assert.equal(first.cards.length,3);assert.equal(rpc(args).cards.length,3);assert.equal(buildSeasonStats(first).included,3);
 const key=Object.keys(cards)[0],changed=clone(cards[key]);changed.innings[0].batters[0].runs=100;cards['corrected']=changed;
 assert.equal(buildSeasonStats(rpc(args)).included,3);assert.equal(buildSeasonStats(rpc(args)).rows[0].hundreds,1);
 member={user_id:'nobody',permission_role:'none'};assert.throws(()=>rpc(args),/access/);member={user_id:'u',permission_role:'none'};
 assert.throws(()=>rpc({...args,p_action:'set_season',p_data:{}}),/Admin/);
});

test('unlinked PlayHQ appearances explain unchanged totals, then join only after confirmation',()=>{
 const a=card('today',{provider:'playhq_au'}),b=card('previous');a.scorecard.teams[0].players[0].player_id='appearance';a.scorecard.innings[0].batters[0].player_id='appearance';
 const c=context([a,b]),first=buildSeasonStats(c);
 assert.equal(player(first).runs,50);assert.ok(first.issues.some(i=>i.messages.includes('Link 1 scorecard player to update their season totals')));
 c.identities.push({source_id:'appearance',roster_id:'r1',name:'Alex'});
 const confirmed=buildSeasonStats(c);assert.equal(player(confirmed).runs,100);assert.ok(!confirmed.issues.some(i=>i.messages.some(m=>m.startsWith('Link '))));
});

test('explicit source format aliases are canonicalised without using dates or pooling unknown formats',()=>{
 const cards=[card('long',{format_key:'two_day'}),card('short',{format_key:'one day'}),card('t20',{format_key:'T20'}),card('unknown',{format_key:'unclassified'})];
 cards[0].scorecard.innings[0].batters[0].runs=10;
 cards[1].scorecard.innings[0].batters[0].runs=50;
 const c=context(cards),before=JSON.stringify(c),stats=buildSeasonStats(c);
 assert.equal(stats.rows.filter(r=>r.roster_id==='r1').length,4);
 assert.equal(player(buildSeasonStats(c,{format:'limited_overs'})).runs,50);
 assert.equal(player(buildSeasonStats(c,{format:'long_form'})).runs,10);
 assert.equal(buildSeasonStats(c,{format:'t20'}).included,1);
 assert.equal(buildSeasonStats(c,{format:'unknown'}).included,1);
 assert.equal(JSON.stringify(c),before);
});

test('competition totals pool original limited-overs and long-form innings, keeping T20, grades and competitions separate',()=>{
 const limited=card('limited',{format_key:'limited_overs'}),long=card('long');
 limited.scorecard.innings[0].batters=[batter('p1',50,false,{balls:40})];
 limited.scorecard.innings[1].bowlers=[bowler('p2',{wickets:2,runs:18,balls:31})];
 long.scorecard.innings[0].batters=[batter('p1',20,false,{balls:20})];
 long.scorecard.innings.push({id:'long-bat-2',number:2,team_id:'us',complete:true,batters:[batter('p1',30,true,{balls:30})]},
  {id:'long-bowl-2',number:2,team_id:'them',complete:true,bowling_available:true,bowlers:[bowler('p2',{wickets:1,runs:12,balls:18})]});
 const t20=card('t20',{format_key:'t20'}),other=card('other',{competition:'Another competition'}),lower=card('lower',{grade:'2nd Grade'}),unknown=card('unknown',{format_key:'unknown'});
 t20.scorecard.innings[0].batters[0].runs=999;
 const c=context([limited,long,t20,other,lower,unknown]),before=JSON.stringify(c),summary=buildSeasonStats(c,{format:'competition'});
 const rows=summary.rows.filter(r=>r.group===JSON.stringify(['District','1st Grade'])),bat=rows.find(r=>r.roster_id==='r1'),ball=rows.find(r=>r.roster_id==='r2');
 assert.equal(summary.included,4);assert.equal(rows.length,2);
 assert.deepEqual([bat.matches,bat.innings,bat.runs,bat.not_outs,bat.dismissals,bat.average],[2,3,100,1,2,50]);
 assert.equal(bat.strike_rate,10000/90);assert.equal(bat.high_score.runs,50);assert.equal(bat.fifties,1);
 assert.deepEqual([ball.wickets,ball.conceded,ball.bowling_balls,ball.bowling_average,ball.economy,ball.bowling_strike_rate],[6,60,90,10,4,15]);
 assert.equal(ball.bowling_innings,3);assert.deepEqual(ball.best_bowling,{wickets:3,runs:30});
 assert.deepEqual(new Set(bat.history.map(m=>m.format)),new Set(['limited_overs','long_form']));
 assert.equal(summary.rows.filter(r=>r.roster_id==='r1').length,3,'Other competitions and grades remain distinct');
 assert.equal(player(buildSeasonStats(c,{format:'t20'})).runs,999);
 assert.equal(player(buildSeasonStats(c,{format:'limited_overs'})).runs,50);
 assert.equal(JSON.stringify(c),before,'Projection does not change fixtures, formats or source figures');
 const only=buildSeasonStats(c,{format:'competition',grade:JSON.stringify(['District','1st Grade'])});assert.equal(only.included,2);assert.equal(only.rows.length,2);
 const html=renderStatsRows([bat]);assert.match(html,/Limited overs/);assert.match(html,/Long form/);
});

test('combined totals retain correction, missing-data and identity safeguards across formats',()=>{
 const old=card('limited',{format_key:'limited_overs'}),corrected=clone(old),long=card('long');
 corrected.snapshot_id='new';corrected.fetched_at='2026-10-12T00:00:00Z';corrected.scorecard.innings[0].batters[0].runs=80;
 long.scorecard.innings[0].batters[0].balls=null;long.scorecard.innings[1].bowling_available=false;long.scorecard.innings[1].bowlers=[];
 const c=context([old,long,corrected,corrected]);let r=buildSeasonStats(c,{format:'competition'});
 assert.equal(r.included,2);assert.equal(player(r).matches,2);assert.equal(player(r).runs,130);assert.equal(player(r).average,65);assert.equal(player(r).strike_rate,null);
 assert.equal(player(r,'r2').bowling_complete,false);assert.equal(player(r,'r2').bowling_average,null);assert.equal(r.issues.length,1);
 long.scorecard.innings[0].batters[0].importable=false;r=buildSeasonStats(c,{format:'competition'});assert.equal(player(r).average,null);assert.equal(player(r).batting_complete,false);
 const unresolved=context([card('a',{competition:'',format_key:'limited_overs'}),card('b',{competition:''})]);
 assert.equal(buildSeasonStats(unresolved,{format:'competition'}).rows.filter(x=>x.roster_id==='r1').length,2,'Unknown competition labels never establish a combined competition');
});

test('competition view counts and issues exclude T20, unknown formats and no-play matches',()=>{
 const fixtures=[fixture('lo',{format:'limited_overs',match_id:null}),fixture('long',{match_id:null}),fixture('t20',{format:'t20',match_id:null}),fixture('unknown',{format:'unknown',match_id:null}),fixture('no-play',{match_id:null,no_play:'bye'})];
 const c=context([card('live-lo',{format_key:'limited_overs',status:'live',dates:['2026-10-09']}),card('live-t20',{format_key:'t20',status:'live'})],{fixtures});
 const r=buildSeasonStats(c,{format:'competition'});assert.equal(r.included,0);assert.equal(r.playing,1);
 assert.deepEqual(new Set(r.issues.map(x=>x.fixture_id||x.id)),new Set(['live-lo','lo','long']));
});

test('the default follows continuous competitions while T20-only seasons stay standalone',()=>{
 assert.equal(defaultStatsView(context([card()])), 'competition');
 assert.equal(defaultStatsView(context([card('lo',{format_key:'limited_overs'})])), 'competition');
 assert.equal(defaultStatsView(context([card('t20',{format_key:'t20'}),card('old',{dates:['2025-10-10']})])), 't20');
 assert.equal(defaultStatsView(context([card()]),'t20'),'t20');
 assert.equal(defaultStatsView(context([])),'competition');
});

test('combined grade comparisons use pooled figures without assigning a single-format form rating',()=>{
 const c=context([card(),card('lo',{format_key:'limited_overs'}),card('lower',{grade:'2nd Grade'})]);
 const summary=buildSeasonStats(c,{format:'competition'}),roster=[{id:'r1',name:'Alex',active:true,batting:'top',bowling:'none'},{id:'r2',name:'Jamie',active:true,bowling:'pace',bowling_load:'frontline'}];
 const first={id:'f1',competition:'District',grade:'1st Grade',format:'competition',slots:[{d1:'r1',d2:'r2'}]},second={...first,id:'f2',grade:'2nd Grade',slots:[{d1:'r1'}]};
 const rows=compareSelectedGrades(summary,first,second,roster);assert.equal(rows[0].first[0].stats.runs,100);assert.equal(rows[0].first[1].day,2);
 assert.equal(compareSeasonGrades(summary,first,second,roster)[0].first[0].stats.matches,2);
 assert.equal(compareSelectedGrades(summary,first,{...second,format:'t20'},roster).length,0);
 const evidence=buildSelectionEvidence(summary,[first,second],roster);assert.equal(evidence.pairs.length,0);
 assert.match(evidence.player('f1','r1').bat.reason,/individual|format-specific/);assert.equal(evidence.player('f1','r1').bat.state,'building');
 assert.equal(evidence.player('f1','r1').stats.runs,100);
});

test('club defaults and per-competition overrides keep split competitions separate even in the combined screen',async()=>{
 const {statsViews,statsViewPolicy,validateStatsViewSettings}=await import('../season-stats.js');
 const cards=[card('lo',{format_key:'limited_overs'}),card('lf'),card('other-lo',{competition:'County',format_key:'limited_overs'}),card('other-lf',{competition:'County'}),card('t20',{format_key:'t20'})];
 const c=context(cards,{stats_views:{settings:{default:{combine:true,default_view:'auto'},competitions:{County:{combine:false,default_view:'long_form'}}}}});
 const before=JSON.stringify(c),totals=buildSeasonStats(c,{format:'competition'}),rows=totals.rows.filter(r=>r.roster_id==='r1');
 assert.deepEqual(rows.map(r=>[r.competition,r.format,r.matches]).sort(),[['County','limited_overs',1],['County','long_form',1],['District','competition',2]]);
 assert.equal(buildSeasonStats(c,{format:'competition',competition:'County'}).included,2);
 assert.equal(defaultStatsView(c,undefined,'County'),'long_form');assert.equal(statsViews(c,'County').includes('competition'),false);
 assert.equal(statsViewPolicy(c,'District').combine,true);assert.equal(defaultStatsView(c,undefined,'District'),'competition');
 assert.equal(buildSeasonStats(c,{format:'t20'}).included,1);assert.equal(JSON.stringify(c),before);
 assert.deepEqual(validateStatsViewSettings(c.stats_views.settings),c.stats_views.settings);
 assert.throws(()=>validateStatsViewSettings({default:{combine:false,default_view:'competition'},competitions:{}}));
});

test('senior totals combine only first through fourth grade and recalculate rates from counts',()=>{
 const grades=['1st Grade','2nd Grade','3rd Grade','4th Grade','Dev League Navy','Dev League Sky','Gilmour Cup Masters','U21s','U16 SG Moore Cup',"Newcastle City Women's 1st Grade"];
 const cards=grades.map((grade,i)=>{
  const c=card('senior-'+i,{grade,format_key:i%2?'limited_overs':'long_form'});
  Object.assign(c.scorecard.innings[0].batters[0],{runs:10*(i+1),balls:10*(i+1),not_out:i===1});
  Object.assign(c.scorecard.innings[1].bowlers[0],{wickets:i+1,runs:10*(i+1),balls:12*(i+1)});
  return c;
 });
 const c=context(cards),before=JSON.stringify(c),totals=buildSeasonStats(c,{grade:'senior_totals',format:'competition'});
 assert.equal(totals.included,4);assert.equal(totals.rows.length,2);
 const batting=player(totals),bowling=player(totals,'r2');
 assert.equal(batting.runs,100);assert.equal(batting.matches,4);assert.equal(batting.innings,4);assert.equal(batting.not_outs,1);assert.equal(batting.average,100/3);assert.equal(batting.strike_rate,100);
 assert.equal(bowling.wickets,10);assert.equal(bowling.conceded,100);assert.equal(bowling.bowling_balls,120);assert.equal(bowling.bowling_average,10);assert.equal(bowling.economy,5);assert.equal(bowling.bowling_strike_rate,12);
 assert.deepEqual(batting.grade_totals.map(x=>x.grade),grades.slice(0,4));assert.equal(batting.history.length,4);assert.ok(batting.history.every(x=>grades.slice(0,4).includes(x.grade)));
 assert.equal(batting.grade,'All senior grades');assert.equal(batting.senior_totals,true);assert.equal(JSON.stringify(c),before);
 const normal=buildSeasonStats(c,{format:'competition'});assert.equal(normal.rows.length,20);assert.equal(normal.rows.some(x=>x.senior_totals),false);
});

test('senior totals retain format, association and season boundaries and replace corrected imports',()=>{
 const first=card('first'),second=card('second',{grade:'2nd Grade',format_key:'limited_overs'}),t20=card('t20',{grade:'3rd Grade',format_key:'t20'}),other=card('other',{grade:'4th Grade',competition:'Other association'}),old=card('old',{grade:'1st Grade',dates:['2025-10-10']}),unknown1=card('unknown1',{competition:''}),unknown2=card('unknown2',{grade:'2nd Grade',competition:''});
 const corrected=clone(second);corrected.fetched_at='2026-10-12T00:00:00Z';corrected.scorecard.innings[0].batters[0].runs=75;
 const c=context([first,second,corrected,first,t20,other,old,unknown1,unknown2]);
 const totals=buildSeasonStats(c,{grade:'senior_totals',format:'competition'}),rows=totals.rows.filter(x=>x.roster_id==='r1');
 assert.equal(rows.find(x=>x.competition==='District').runs,125);assert.equal(rows.find(x=>x.competition==='District').matches,2);
 assert.equal(rows.find(x=>x.competition==='Other association').runs,50);assert.equal(rows.filter(x=>!x.competition).length,2);
 assert.ok(rows.every(x=>x.format!=='t20'));
 assert.equal(player(buildSeasonStats(c,{grade:'senior_totals',format:'t20'})).runs,50);
 assert.equal(player(buildSeasonStats(c,{grade:'senior_totals',format:'long_form',competition:'District'})).runs,50);
 assert.equal(buildSeasonStats(c,{grade:'senior_totals',format:'competition',competition:'District'}).rows.length,2);
 c.stats_views={settings:{default:{combine:false,default_view:'auto'},competitions:{}}};
 assert.equal(buildSeasonStats(c,{grade:'senior_totals',format:'competition',competition:'District'}).rows.filter(x=>x.roster_id==='r1').length,2,'Separate-format policies stay separate');
});

test('senior totals use confirmed identities, never same-name merging, and keep incomplete counts honest',()=>{
 const first=card('first'),second=card('second',{grade:'2nd Grade'});
 second.scorecard.teams[0].players[0].player_id='p3';second.scorecard.teams[0].players[0].name='Alex';
 Object.assign(second.scorecard.innings[0].batters[0],{player_id:'p3',name:'Alex',balls:null,not_out:true,runs:70});
 const c=context([first,second]);let result=buildSeasonStats(c,{grade:'senior_totals',format:'long_form'});
 assert.equal(result.rows.filter(x=>x.name==='Alex').length,2);
 c.identities.push({source_id:'p3',roster_id:'r1',name:'Alex'});result=buildSeasonStats(c,{grade:'senior_totals',format:'long_form'});
 assert.equal(player(result).runs,120);assert.equal(player(result).average,120);assert.equal(player(result).strike_rate,null);assert.equal(player(result).balls,null);
 second.scorecard.innings[0].batters[0].importable=false;
 result=buildSeasonStats(c,{grade:'senior_totals',format:'long_form'});
 assert.equal(player(result).runs,50);assert.equal(player(result).batting_complete,false);assert.equal(player(result).average,null);assert.ok(result.issues.some(x=>x.messages.includes('Batting figures incomplete')));
});

test('senior totals exclude cancelled, no-play, future and in-progress results',()=>{
 const cards=['completed','cancelled','no-play','future','playing','development'].map((id,i)=>card(id,{grade:i===5?'Dev League Navy':'1st Grade',dates:[i===3?'2026-10-18':'2026-10-10'],status:i===4?'in_progress':'completed'}));
 const fixtures=cards.map((c,i)=>fixture(c.scorecard.match_id,{grade:c.scorecard.grade,match_id:c.scorecard.match_id,days:c.scorecard.dates.map(date=>({date})),cancelled:i===1,no_play:i===2}));
 const totals=buildSeasonStats(context(cards,{fixtures}),{grade:'senior_totals',format:'long_form'});
 assert.equal(totals.included,1);assert.equal(totals.playing,1);assert.equal(player(totals).runs,50);assert.equal(player(totals).history.length,1);
 assert.ok(totals.issues.every(x=>x.grade==='1st Grade'));
});
