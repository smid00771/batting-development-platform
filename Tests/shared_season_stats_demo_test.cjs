const {test}=require('node:test'),assert=require('node:assert/strict');
const {openDemo}=require('./helpers/demo_harness.cjs');
const statsCalls=h=>h.window.__statsCalls||[];
function trackStats(h){h.window.eval("(()=>{window.__statsCalls=[];const original=supabase.rpc;supabase.rpc=async(name,args)=>{if(name==='club_season_stats_api')window.__statsCalls.push({name,args});return original(name,args);};})()");}
test('Select and linked clubs expose one working Season stats entry under More, with quiet startup and return',async()=>{
 for(const product of ['select','both']){
  const h=await openDemo({product,role:'admin',journey:'products'},{traceRpc:true});
  try{
   trackStats(h);
   assert.equal(h.document.querySelector('[data-tab="season_stats"]'),null);
   assert.equal(statsCalls(h).length,0);
   await h.click('[data-tab="teams"]');
   assert.equal(h.document.querySelectorAll('#seSeasonStats').length,1);
   assert.ok(h.document.querySelector('#seMore #seSeasonStats'));
   assert.equal(h.document.querySelector('#seSeasonStats').disabled,false);
   assert.equal(statsCalls(h).length,0);
   await h.click('#seSeasonStats');
   assert.ok(h.document.querySelector('[aria-label="Season stats"]'));
   assert.equal(h.document.querySelector('[data-stats-competition]'),null,'One club association needs no repeated filter');
   assert.equal(statsCalls(h).length,1);assert.equal(statsCalls(h)[0].args.p_data.on_demand,true);
   await h.click('[data-stats-mode="bowling"]');assert.equal(statsCalls(h).length,1);
   await h.click('[data-stats-close]');assert.ok(h.document.querySelector('#seMore').open);
   assert.equal(statsCalls(h).length,1);assert.equal(h.document.querySelector('.season-stats'),null);
   assert.deepEqual(h.errors.map(e=>e.message),[]);
  }finally{h.close();}
 }
});
test('Club Batting-only staff use the same view without enabling or fetching Select',async()=>{
 for(const role of ['admin','coach']){
  const h=await openDemo({product:'batting',role,journey:'products'},{traceRpc:true});
  try{
   trackStats(h);
   assert.ok(h.document.querySelector('[data-tab="season_stats"]'));
   assert.equal(h.document.querySelector('[data-tab="teams"]'),null);
   assert.equal(statsCalls(h).length,0);
   await h.click('[data-tab="season_stats"]');
   assert.ok(h.document.querySelector('[data-stats-mode="batting"]'));
   assert.equal(statsCalls(h).length,1);assert.equal(h.window.eval('selectionsEnabled()'),false);
   assert.equal(h.rpcCalls.filter(c=>c.name==='club_selections_api'&&c.args.p_action==='context').length,0);
   if(role==='coach')assert.equal(h.document.querySelector('[data-stats-season]'),null);
   await h.click('[data-stats-mode="bowling"]');
   assert.equal(h.document.querySelector('[data-stats-mode="bowling"]').getAttribute('aria-pressed'),'true');
   await h.click('[data-stats-compare]');
   assert.equal(h.document.querySelector('[data-stats-date]').value,'season');
   assert.doesNotMatch(h.document.querySelector('[data-stats-date]').textContent,/Current|Last published/);
   assert.ok(h.document.querySelector('[data-stats-team="secondTeam"]').options.length);
   assert.deepEqual(h.errors.map(e=>e.message),[]);
  }finally{h.close();}
 }
});
test('ordinary players can open standings without private stats or selection context in any product',async()=>{
 for(const product of ['batting','select','both']){
  const h=await openDemo({product,role:'player',journey:'player_home'},{traceRpc:true});
  try{
   assert.equal(h.window.eval('canUseSeasonStats()'),false);assert.equal(h.document.querySelector('[data-tab="season_stats"]'),null);
   assert.ok(h.document.querySelector('.player-home-links #playerHomeStandings'));
   assert.equal(h.rpcCalls.filter(c=>c.name==='club_standings_api').length,0,'No startup standings request');
   const start=h.rpcCalls.length;await h.click('#playerHomeStandings');
   assert.ok(h.document.querySelector('.club-standings'));assert.equal(h.document.querySelector('[data-season-section="players"]'),null);
   assert.equal(h.document.querySelector('#csSettings'),null);
   assert.equal(h.rpcCalls.slice(start).filter(c=>c.name==='club_season_stats_api'||c.name==='club_selections_api'&&c.args.p_action==='context').length,0);
   const count=h.rpcCalls.filter(c=>c.name==='club_standings_api').length;const grade=h.document.querySelector('#csGrade');await h.choose('#csGrade',grade.options[1].value);
   assert.equal(h.rpcCalls.filter(c=>c.name==='club_standings_api').length,count,'Changing competitions stays local');
   await h.click('#csBack');assert.ok(h.document.querySelector('#playerHomeTitle'));assert.deepEqual(h.errors.map(e=>e.message),[]);
  }finally{h.close();}
 }
});
test('season-date edits block navigation and Back/Forward retains stats filters',async()=>{
 const h=await openDemo({product:'batting',role:'admin',journey:'products'},{traceRpc:true});
 try{
   trackStats(h);
  await h.click('[data-tab="season_stats"]');await h.choose('[data-stats-filter="format"]','t20');await h.click('[data-stats-mode="bowling"]');
  const marker=h.window.history.state.clubBattingNavigation,route=h.window.eval('clubNavigationRoute()');assert.equal(route.seasonStats.filters.format,'t20');assert.equal(route.seasonStats.filters.mode,'bowling');
  const el=h.document.querySelector('[name="start"]');el.value='2026-08-01';el.dispatchEvent(new h.window.Event('input',{bubbles:true}));h.window.confirm=()=>false;
  await h.click('[data-tab="batting_fixtures"]');assert.ok(h.document.querySelector('.season-stats'));assert.equal(h.document.querySelector('[name="start"]').value,'2026-08-01');
  h.window.confirm=()=>true;await h.click('[data-tab="batting_fixtures"]');assert.equal(h.document.querySelector('.season-stats'),null);
  h.window.history.go(marker.index-h.window.history.state.clubBattingNavigation.index);await new Promise(resolve=>setTimeout(resolve,70));await h.settle();
  assert.equal(h.document.querySelector('[data-stats-filter="format"]').value,'t20');
  assert.equal(h.document.querySelector('[data-stats-mode="bowling"]').getAttribute('aria-pressed'),'true');
 }finally{h.close();}
});

test('delivered demo senior totals keep grade scope through batting, bowling, refresh and browser history',async()=>{
 const h=await openDemo({product:'select',role:'admin',journey:'selections'},{traceRpc:true});
 try{
  trackStats(h);await h.click('#seSeasonStats');
  await h.choose('[data-stats-filter="grade"]','senior_totals');
  assert.equal(h.document.querySelector('[data-stats-filter="grade"]').selectedOptions[0].textContent,'All senior grades — totals');
  assert.match(h.document.querySelector('.ss-head-figures').textContent,/^Runs ↓/);
  assert.ok(h.document.querySelectorAll('.ss-row').length>0);
  const grades=[...h.document.querySelectorAll('.ss-grade-totals dt')].map(x=>x.textContent);
  assert.ok(grades.every(x=>['1st Grade','2nd Grade','3rd Grade','4th Grade'].includes(x)));
  assert.equal(h.document.querySelector('.ss-row [data-evidence-open]'),null);
  await h.click('[data-stats-mode="bowling"]');assert.match(h.document.querySelector('.ss-head-figures').textContent,/^Wickets ↓/);
  assert.equal(statsCalls(h).length,1);await h.click('[data-stats-refresh]');assert.equal(statsCalls(h).length,2);
  assert.equal(h.document.querySelector('[data-stats-filter="grade"]').value,'senior_totals');
  const marker=h.window.history.state.clubBattingNavigation;
  await h.click('[data-stats-close]');
  h.window.history.go(marker.index-h.window.history.state.clubBattingNavigation.index);await new Promise(resolve=>setTimeout(resolve,70));await h.settle();
  assert.equal(h.document.querySelector('[data-stats-filter="grade"]').value,'senior_totals');assert.equal(h.document.querySelector('[data-stats-mode="bowling"]').getAttribute('aria-pressed'),'true');
  await h.choose('[data-stats-filter="format"]','t20');assert.equal(h.document.querySelector('[data-stats-filter="grade"]').value,'senior_totals');
  assert.equal(h.document.querySelector('[data-stats-filter="format"]').value,'t20');
  assert.deepEqual(h.errors.map(e=>e.message),[]);
 }finally{h.close();}
});

test('delivered demo reopens the saved grade default and keeps individual choices until fresh entry',async()=>{
 const h=await openDemo({product:'select',role:'admin',journey:'selections'},{traceRpc:true});
 try{
  await h.click('#seSeasonStats');assert.equal(h.document.querySelector('[data-stats-filter="grade"]').value,'');
  await h.click('[data-stats-setup-toggle]');await h.choose('[data-stats-setup-grade]','senior_totals');
  await h.click('[data-stats-view-setup] button[type=submit]');
  assert.equal(h.document.querySelector('[data-stats-filter="grade"]').value,'senior_totals');
  const grade=[...h.document.querySelector('[data-stats-filter="grade"]').options].find(o=>o.textContent==='2nd Grade').value;
  await h.choose('[data-stats-filter="grade"]',grade);await h.click('[data-stats-refresh]');
  assert.equal(h.document.querySelector('[data-stats-filter="grade"]').value,grade);
  const marker=h.window.history.state.clubBattingNavigation;
  await h.click('[data-stats-close]');
  h.window.history.go(marker.index-h.window.history.state.clubBattingNavigation.index);await new Promise(resolve=>setTimeout(resolve,70));await h.settle();
  assert.equal(h.document.querySelector('[data-stats-filter="grade"]').value,grade);
  await h.click('[data-stats-close]');await h.click('#seSeasonStats');
  assert.equal(h.document.querySelector('[data-stats-filter="grade"]').value,'senior_totals');
  assert.equal(h.document.querySelector('[data-stats-filter="format"]').value,'competition');
  assert.deepEqual(h.errors.map(e=>e.message),[]);
 }finally{h.close();}
});
