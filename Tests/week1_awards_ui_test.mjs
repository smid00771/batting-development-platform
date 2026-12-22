import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {createWeek1Awards,week1Performance} from '../week1-awards.js';
import {createWeek1AwardsDemo} from '../week1-awards-demo.js';
import {createSharedResultsDemo} from '../shared-match-results-demo.js';
import {teamWeekRank} from '../team-of-week.js';
const require=createRequire(import.meta.url),{JSDOM}=require('jsdom');
const tick=()=>new Promise(r=>setImmediate(r));
async function setup(){
 const dom=new JSDOM('<div id="host"></div>'),host=dom.window.document.getElementById('host'),today=new Date().toLocaleDateString('en-CA',{timeZone:'Australia/Sydney'}),date=new Date(today+'T12:00Z'),add=n=>new Date(+date+n*86400000).toISOString().slice(0,10);
 const state={fixtures:[{id:'fixture',details:{grade:'First XI',grade_group_id:'first',format:'long_form',opposition:'Visitors',days:[{date:add(-1)},{date:add(6)}]},revision:1,slots:[{d1:'p1'}]}],roster:[{id:'p1',name:'Alex <script>',active:true},{id:'p2',name:'Blair',active:true}]},cards={},demo=createWeek1AwardsDemo(()=>state,()=>cards),shared=createSharedResultsDemo(()=>state,()=>cards,()=>[]),calls=[];let lose=false,approve=false,changes=0;
 const ui=createWeek1Awards({escape:v=>String(v??'').replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('"','&quot;'),confirm:()=>approve,alert:()=>{},supabase:{rpc:async(name,{p_action,p_data})=>{calls.push({name,p_action,p_data:structuredClone(p_data)});try{const data=await demo.rpc(p_action,p_data);if(lose&&p_action==='save'){lose=false;return {error:{message:'Connection lost'}};}return {data};}catch(e){return {error:{message:e.message,code:'P0001'}};}}}});
 const options={club_id:'club',end:today,changed:async()=>{changes++;}};ui.mount(host,options);await tick();
 const input=(key,value,index=0)=>{const e=host.querySelector(`[data-w1-row="${index}"] [data-w1-field="${key}"]`);if(e.type==='checkbox')e.checked=value;else e.value=value;e.dispatchEvent(new dom.window.Event('input',{bubbles:true}));};
 return {dom,host,ui,demo,shared,state,cards,calls,input,today,options,lose:()=>lose=true,allow:()=>approve=true,changes:()=>changes,click:s=>host.querySelector(s).click(),submit:()=>host.querySelector('form').dispatchEvent(new dom.window.Event('submit',{bubbles:true,cancelable:true}))};
}
test('one short form saves both skills into awards with no official score writes or checkbox',async()=>{
 const h=await setup();assert.match(h.host.textContent,/1 two-day match needs Week 1 figures/);assert.equal(h.host.querySelector('script'),null);h.click('[data-w1-edit]');
 h.input('roster_id','p1');h.input('runs','105');h.input('not_out',true);h.input('wickets','5');h.input('conceded','37');h.submit();await tick();
 assert.match(h.host.textContent,/Saved for socials awards/);assert.equal(h.changes(),1);assert.equal(h.ui.hasChanges(),false);assert.deepEqual(h.cards,{});
 const awards=h.shared.awards(h.today,h.demo.cards(h.today));assert.equal(awards.candidates.length,1);const p=awards.candidates[0];assert.equal(p.runs,105);assert.equal(p.wickets,5);assert.equal(p.batting[0].balls,undefined);assert.equal(p.bowling[0].overs,undefined);assert.equal(teamWeekRank(awards.candidates,'overall',awards.cards)[0].points,205,'Only known runs/wickets earn ranking credit');assert.equal(h.shared.context(h.today).cards.length,0);
 h.click('[data-w1-edit]');h.input('runs','106');assert.equal(h.ui.canLeave(),false,'Unsaved figures kept when discard declined');h.allow();assert.equal(h.ui.canLeave(),true);
});
test('lost save response retries the identical request and blocks leaving until confirmed',async()=>{
 const h=await setup();h.click('[data-w1-edit]');h.input('roster_id','p1');h.input('runs','80');h.lose();h.submit();await tick();assert.match(h.host.textContent,/Save not confirmed/);assert.equal(h.ui.canLeave(),false);
 const original=h.calls.find(c=>c.p_action==='save').p_data;h.click('#w1Retry');await tick();assert.deepEqual(h.calls.filter(c=>c.p_action==='save')[1].p_data,original);assert.equal(h.demo.context(h.today).fixtures[0].revision,1);assert.equal(h.ui.hasChanges(),false);
});
test('stale updates preserve form values; refresh and no-performance check are deliberate',async()=>{
 const h=await setup();h.click('[data-w1-edit]');h.input('roster_id','p1');h.input('runs','70');const f=h.demo.context(h.today).fixtures[0];await h.demo.rpc('save',{week_end:h.today,fixture_id:f.id,fixture_revision:1,dates:f.dates,revision:0,request_id:'other',performances:[]});h.submit();await tick();assert.match(h.host.textContent,/Someone updated/);assert.equal(h.host.querySelector('[data-w1-field=runs]').value,'70');assert.equal(h.host.querySelector('#w1Retry'),null);h.allow();h.click('#w1Refresh');await tick();assert.match(h.host.textContent,/Checked — no noteworthy performances/);
});
test('invalid or duplicate figures cannot silently become scores',async()=>{
 const h=await setup();h.click('[data-w1-edit]');h.input('roster_id','p1');h.input('wickets','5');h.submit();await tick();assert.match(h.host.textContent,/runs conceded/);assert.equal(h.calls.filter(c=>c.p_action==='save').length,0);h.input('conceded','33');h.input('overs','12.6');h.submit();await tick();assert.match(h.host.textContent,/12.3 means/);
 assert.throws(()=>week1Performance({roster_id:'p',innings:1,runs:'',not_out:true,balls:'',wickets:'',conceded:'',overs:''}),/batting runs/);
});
