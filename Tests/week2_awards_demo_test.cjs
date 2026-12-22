const {test}=require('node:test'),assert=require('node:assert/strict');const {openDemo}=require('./helpers/demo_harness.cjs');
test('delivered demo: subtraction and short check reach both awards without changing official figures',{timeout:20000},async t=>{
 const h=await openDemo({product:'select',role:'admin',journey:'social_awards',week2:'1'});t.after(h.close);const el=s=>h.document.querySelector(s),original=h.window.eval('JSON.stringify(demoScorecards)');
 assert.match(el('#socialWeek2').textContent,/Check Week 2 figures · 1/);await h.click('[data-w2-edit]');assert.equal(el('#socialWeek2').querySelectorAll('[data-w2-row]').length,1);
 const e=el('[data-w2-field=runs]');e.value='28';e.dispatchEvent(new h.window.Event('input',{bubbles:true}));await h.click('#w2Save');assert.match(el('#socialWeek2').textContent,/Week 2 checks saved/);
 h.window.eval("socialEnsure().view='team_week'");void h.window.eval('socialOpen()');await h.settle();let state=h.window.eval('socialEnsure().week'),rows=state.context.candidates.filter(p=>p.match_id==='00000000-0000-4000-8000-000000000375');assert.equal(rows.length,2);assert.ok(rows.some(p=>p.runs===35&&p.wickets===2&&p.conceded===25));assert.ok(rows.some(p=>p.runs===28));assert.match(el('#socialContent').textContent,/extra Week 2 runs and wickets/);
 h.window.eval("socialEnsure().view='player_week'");void h.window.eval('socialOpen()');await h.settle();state=h.window.eval('socialEnsure().playerWeek');assert.ok(state.context.candidates.some(p=>p.match_id==='00000000-0000-4000-8000-000000000375'&&p.runs===35&&p.wickets===2));
 assert.equal(h.window.eval('JSON.stringify(demoScorecards)'),original);assert.deepEqual(h.errors.map(e=>e.message),[]);assert.deepEqual(h.requests,[]);
});
