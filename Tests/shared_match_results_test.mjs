import {createPlayerOfWeek} from '../player-of-week.js';
import assert from 'node:assert/strict';
import test from 'node:test';
import fs from 'node:fs';
import vm from 'node:vm';
import {createRequire} from 'node:module';
import {weeklyResultCoverage,createSharedMatchResults,resultRefreshable,resultWeekEnd} from '../shared-match-results.js';
import {createSharedResultsDemo} from '../shared-match-results-demo.js';
import {createTeamWeekDemo} from '../team-of-week-demo.js';
import {createPlayerWeekDemo} from '../player-of-week-demo.js';
const require=createRequire(import.meta.url),{JSDOM}=require('jsdom');
const fixture=(id,grade,extra={})=>({id,grade,opposition:'Visitors',format:'limited_overs',days:[{date:'2026-10-17'}],...extra});
const card=(id,grade,extra={})=>({snapshot_id:'snapshot-'+id,our_team:'our',scorecard:{schema_version:2,match_id:id,url:'https://play.cricket.com.au/match/'+id,dates:['2026-10-17'],format_key:'limited_overs',grade,status:'completed',teams:[{id:'our',name:'Example Club'},{id:'their',name:'Visitors'}],innings:[{team_id:'our',complete:true,bowling_available:true},{team_id:'their',complete:true,bowling_available:true}]},...extra});
test('one expected-match checklist handles missing, no play, ongoing and partial scorecards',()=>{
 const c1=card('match-1','1st Grade'),partial=card('match-2','2nd Grade');partial.scorecard.innings[1].bowling_available=false;
 const c={week_end:'2026-10-18',fixtures:[fixture('f1','1st Grade'),fixture('f2','2nd Grade'),fixture('f3','3rd Grade'),fixture('f4','4th Grade',{no_play:'washed_out'}),fixture('f5','5th Grade',{days:[{date:'2026-10-17'},{date:'2026-10-24'}]})],cards:[c1,partial]};
 const result=weeklyResultCoverage(c);assert.equal(result.ready,1);assert.equal(result.total,3);assert.deepEqual(result.missing.map(r=>r.grade),['2nd Grade','3rd Grade']);assert.equal(result.playing.length,1);
 c.cards.push(card('match-3','3rd Grade'));c.cards[1].scorecard.innings[1].bowling_available=true;assert.equal(weeklyResultCoverage(c).complete,true);
});
test('ambiguous scorecards are not silently matched or double counted',()=>{
 const c={week_end:'2026-10-18',fixtures:[fixture('a','First XI'),fixture('b','Second XI')],cards:[card('m','Official Division One')]};
 let r=weeklyResultCoverage(c);assert.equal(r.total,2);assert.equal(r.ready,0);assert.equal(r.rows.at(-1).status,'match');
 c.cards[0].grade_hint='First XI';r=weeklyResultCoverage(c);assert.equal(r.ready,1);assert.equal(r.rows.length,2);
 c.cards[0].fixture_id='b';r=weeklyResultCoverage(c);assert.equal(r.rows.find(x=>x.id==='b').card.snapshot_id,'snapshot-m');
});
test('Sunday week boundaries are stable across time zones',()=>{assert.equal(resultWeekEnd('2026-10-17'),'2026-10-18');assert.equal(resultWeekEnd('2026-10-18'),'2026-10-18');assert.equal(resultWeekEnd('2026-10-19'),'2026-10-25');});
test('fictional demo imports are shared by both weekly awards and Match Review',async()=>{
 const state={fixtures:[{id:'f1',details:fixture('f1','First XI'),slots:Array.from({length:11},(_,n)=>({d1:'p'+n,d2:null}))}],roster:Array.from({length:11},(_,n)=>({id:'p'+n,name:'Player '+n}))},cards={};
 const shared=createSharedResultsDemo(()=>state,()=>cards,()=>[]),s={results:{end:'2026-10-18'}};
 const imported=await shared.fetchCard(s,'https://play.cricket.com.au/match/example','f1');await shared.rpc('link',{fixture_id:'f1',snapshot_id:imported.snapshot_id});
 const review=await shared.rpc('review',{fixture_id:'f1',match_date:'2026-10-17',format_key:'limited_overs'});assert.equal(review.preview.snapshot_id,imported.snapshot_id);
 for(const [name,api] of [['team_of_week_api',createTeamWeekDemo(()=> 'Example',end=>shared.awards(end))],['player_of_week_api',createPlayerWeekDemo(()=> 'Example',end=>shared.awards(end))]]){const response=await api.rpc(name,{p_action:'context',p_data:{week_end:'2026-10-18'}});assert.equal(response.data.cards[0].snapshot_id,imported.snapshot_id);assert.equal(response.data.candidates.length,11);assert.equal(response.data.candidates[0].runs,112);}
});
test('the current Player of the Week module renders its ranking dependencies',async()=>{
 const dom=new JSDOM('<main id="socialContent"></main>');dom.window.scrollTo=()=>{};const {createCanvas}=require('@napi-rs/canvas');
 dom.window.HTMLCanvasElement.prototype.getContext=function(){this.backing||=createCanvas(this.width,this.height);this.backing.width=this.width;this.backing.height=this.height;const c=this.backing.getContext('2d'),draw=c.drawImage.bind(c);c.drawImage=(image,...args)=>draw(image.backing||image,...args);return c;};
 globalThis.document=dom.window.document;globalThis.window=dom.window;globalThis.localStorage={getItem:()=>null,setItem:()=>{}};
 const s={scope:'user:club',view:'player_week',data:{brand:{name:'Example'},timezone:'Australia/Sydney'},design:{primary:'#073554',accent:'#128fd2'},urls:new Map()};
 const ui=createPlayerOfWeek({sharedResults:true,supabase:createPlayerWeekDemo(()=> 'Example'),here:()=>true,escape:v=>String(v??''),fontReady:async()=>{},text:(c,t,x,y)=>c.fillText(String(t),x,y),savedPhotos:()=>[]});ui.state(s).end='2026-10-18';await ui.load(s);
 assert.ok(dom.window.document.querySelectorAll('[data-pw-choose]').length>0,'Imported contenders appear');assert.equal(dom.window.document.getElementById('pwEnd'),null,'The common checklist owns the week control');assert.doesNotMatch(dom.window.document.body.textContent,/not defined/);
});
test('awards show only compact missing-score alerts and open the existing fixture',async()=>{
 const dom=new JSDOM('<main id="socialResults"></main>');globalThis.document=dom.window.document;globalThis.window=dom.window;dom.window.HTMLElement.prototype.scrollIntoView=()=>{};
 const context={week_end:'2026-10-18',fixtures:[fixture('f1','1st Grade'),fixture('f2','2nd Grade')],cards:[card('m1','1st Grade')]};
 const s={scope:'user:club',view:'awards'},opened=[];let approval=false;
 const ui=createSharedMatchResults({supabase:{rpc:async(name)=>({data:name==='club_week1_awards_api'?{fixtures:[],players:[]}:name==='club_week2_awards_api'?{fixtures:[]}:structuredClone(context)})},escape:String,here:()=>true,canLeave:()=>true,openFixture:(_,id)=>opened.push(id),confirm:()=>approval});
 ui.mount(s,'2026-10-18');for(let n=0;n<10&&s.results.busy;n++)await new Promise(r=>setTimeout(r,0));
 assert.match(document.body.textContent,/1 match needs scores checked/);assert.doesNotMatch(document.body.textContent,/1st Grade/);assert.equal(document.querySelector('input[type=url]'),null);assert.equal(document.querySelector('details').open,false);
 document.querySelector('[data-result-open="f2"]').click();assert.deepEqual(opened,['f2']);
 assert.equal(await ui.check(s,'2026-10-18'),false);approval=true;assert.equal(await ui.check(s,'2026-10-18'),true);
 context.cards.push(card('m2','2nd Grade'));await ui.load(s);assert.equal(document.querySelector('.shared-results'),null);assert.equal(document.querySelectorAll('[data-result-open]').length,0);assert.equal(await ui.check(s,'2026-10-18'),true);
});
test('Match Review loads an existing shared snapshot without another external import or subjective edits',async()=>{
 const app=fs.readFileSync(new URL('../app.js',import.meta.url),'utf8');
 const start=app.indexOf('function matchReviewSharedKey('),end=app.indexOf('async function matchReviewShareSource(',start);
 const s={scope:'user:club',loaded:{match_date:'2026-10-17',format_key:'limited_overs'},group:'group',fixtureId:'fixture',drafts:{player:{batting_to_plan:'yes'}}},i={dirty:false};let calls=0,rendered=0;
 const preview={snapshot_id:'shared-snapshot',our_team_id:'our',scorecard:card('m1','1st Grade').scorecard};
 const ctx={JSON,Array,String,Error,club:{id:'club'},currentTab:'team_review',ensureTeamReviewState:()=>s,matchReviewImportState:()=>i,matchReviewClubTeam:(_,id)=>id,matchReviewMapScores:flag=>assert.equal(flag,false),renderTeamReviewContent:()=>rendered++,supabase:{rpc:async(name,args)=>{calls++;assert.equal(name,'club_match_results_api');assert.equal(args.p_action,'review');return {data:{preview,choices:[]}};}}};
 vm.createContext(ctx);vm.runInContext(app.slice(start,end),ctx);await ctx.matchReviewLoadShared();assert.equal(i.preview.snapshot_id,'shared-snapshot');assert.equal(calls,1);assert.equal(s.drafts.player.batting_to_plan,'yes');assert.ok(rendered);await ctx.matchReviewLoadShared();assert.equal(calls,1,'Rendering again does not repeatedly fetch');
 i.dirty=true;s.sharedResultsChecked=null;await ctx.matchReviewLoadShared();assert.equal(calls,1,'Unsaved score confirmations are preserved');
});
test('new shared scores refresh the visible award and mark other awards for refresh',async()=>{
 const app=fs.readFileSync(new URL('../social-workspace.js',import.meta.url),'utf8'),start=app.indexOf('async function socialResultsChanged('),end=app.indexOf('function socialSetResultsWeek(',start);
 for(const view of ['team_week','player_week','results','century','five_wickets','award_collection']){
  const s={view},shown=[],make=key=>({state:()=>s[key]||=( {sharedStale:true}),load:async()=>{shown.push('loaded '+key);},render:()=>shown.push('rendered '+key)});
  const ctx={socialWeek:make('week'),socialPlayerWeek:make('playerWeek'),socialAwards:make('awards'),socialHere:()=>true};vm.createContext(ctx);vm.runInContext(app.slice(start,end),ctx);await ctx.socialResultsChanged(s);
  const current=view==='team_week'?'week':view==='player_week'?'playerWeek':'awards';assert.equal(shown[0],'loaded awards');if(current==='awards')assert.equal(shown[1],'rendered awards','A loaded milestone or result must appear without another click');else assert.equal(shown[1],'loaded '+current,'Weekly award also refreshes the post collection');
  assert.equal(s[current].sharedStale,false);for(const key of ['week','playerWeek'])if(key!==current)assert.equal(s[key].sharedStale,true);assert.equal(s.awards.sharedStale,false);
 }
});

test('manual refresh skips the two-day gap but can obtain the final result',()=>{const c={scorecard:{format_key:'long_form',status:'in_progress',dates:['2026-12-19','2026-12-26']}};assert.equal(resultRefreshable(c,'2026-12-20'),false);assert.equal(resultRefreshable(c,'2026-12-26'),true);assert.equal(resultRefreshable(c,'2026-12-27'),true);c.scorecard.status='completed';assert.equal(resultRefreshable(c,'2026-12-20'),true);c.scorecard.status='in_progress';c.scorecard.format_key='t20';assert.equal(resultRefreshable(c,'2026-12-20'),true);});
