const {test}=require('node:test'),assert=require('node:assert/strict');
const {openDemo}=require('./helpers/demo_harness.cjs');
const plain=x=>JSON.parse(JSON.stringify(x));
test('delivered demo: selector entry reaches TOTW/POTW without changing season results',{timeout:20000},async t=>{
 const h=await openDemo({product:'select',role:'admin',journey:'selections',week1:'1'});t.after(h.close);
 const el=s=>h.document.querySelector(s),input=async(s,value)=>{const e=el(s);e.value=value;e.dispatchEvent(new h.window.Event('input',{bubbles:true}));await h.settle();};
 assert.ok(el('#seWeek1Prompt'),'In-progress games are visibly flagged on the Selection Board');
 const original=h.window.eval('JSON.stringify(demoScorecards)');
 await h.click('#seWeek1Prompt');assert.ok(el('[data-w1-edit]'));await h.click('[data-w1-edit]');
 const player=el('[data-w1-field=roster_id] option:nth-child(2)').value;await input('[data-w1-field=roster_id]',player);await input('[data-w1-field=runs]','125');await input('[data-w1-field=wickets]','5');await input('[data-w1-field=conceded]','32');await h.click('#w1Save');
 assert.match(el('#selectionWeek1').textContent,/Saved for socials awards/);assert.equal(h.window.eval('JSON.stringify(demoScorecards)'),original);
 const end=el('#w1End').value;await h.window.seChangeView('socials');await h.settle();await h.click('[data-social-view=awards]');await h.settle();
 assert.match(el('#socialWeek1').textContent,/performance.*saved/);assert.equal(el('#socialWeek1').querySelectorAll('[data-w1-edit]').length,2);
 h.window.eval(`socialEnsure().view='team_week';socialEnsure().resultsWeek=${JSON.stringify(end)};`);void h.window.eval('socialOpen()');await h.settle();
 let state=h.window.eval('socialEnsure().week');assert.ok(state.context.candidates.some(p=>p.runs===125&&p.wickets===5));assert.ok(plain([...state.selectedSources]).includes(state.context.cards.find(c=>c.scorecard.award_manual).snapshot_id));assert.equal(el('#twDay1'),null,'Manual save needs no extra inclusion checkbox');
 h.window.eval("socialEnsure().view='player_week'");void h.window.eval('socialOpen()');await h.settle();state=h.window.eval('socialEnsure().playerWeek');assert.ok(state.context.candidates.some(p=>p.runs===125&&p.wickets===5));assert.match(el('#socialContent').textContent,/125/);
 assert.deepEqual(h.errors.map(e=>e.message),[]);assert.deepEqual(h.requests,[]);
});
