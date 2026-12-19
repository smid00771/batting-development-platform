const {test}=require('node:test'),assert=require('node:assert/strict');
const {openDemo}=require('./helpers/demo_harness.cjs');
const plain=x=>JSON.parse(JSON.stringify(x));
const days=['2099-12-26','2100-01-09'],key=days.join('|');
async function setup(t){
 const h=await openDemo({product:'select',role:'head',journey:'availability'});t.after(h.close);h.window.matchDays=days;
 h.window.eval(`{
  const f=demoSelections.fixtures.find(f=>f.id==='selection-first');f.details.days=matchDays.map(date=>({date,start:'12:00'}));f.details.cancelled=false;f.published=null;f.details.format='long_form';demoSelections.fixtures=[f];
  window.matchGrade=f.details.grade;window.matchGradeId=f.details.grade_group_id;
  window.matchPlayers=demoSelections.roster.filter(p=>p.active&&seUsualGrades(p).includes(f.details.grade)).slice(0,4).map(p=>p.id);
  for(const p of demoSelections.roster){p.availability.available_dates=(p.availability.available_dates||[]).filter(day=>!matchDays.includes(day));p.availability.unavailable_dates=(p.availability.unavailable_dates||[]).filter(day=>!matchDays.includes(day));}
  demoSelections.roster.find(p=>p.id===matchPlayers[0]).availability.unavailable_dates.push(matchDays[1]);
  demoSelections.roster.find(p=>p.id===matchPlayers[1]).availability.unavailable_dates.push(...matchDays);
  selectionState.date=matchDays[0];selectionState.bulkAvailabilityDate=matchDays[0];window.matchCalls=[];const original=supabase.rpc;
  supabase.rpc=(name,args)=>{if(args.p_action==='availability_batch')matchCalls.push(structuredClone(args.p_data));return original(name,args);};
 }`);
 await h.window.seReload();h.window.drawSelections();await h.settle();await h.click('#seSetAvailabilityDate');
 return {...h,calendar:id=>plain(h.window.eval(`demoSelections.roster.find(p=>p.id===${JSON.stringify(id)}).availability`))};
}
async function usualTeam(h){await h.choose('#seBulkSource','usual');await h.click(`[name="team"][value="group:${h.window.matchGradeId}"]`);}
const box=(h,id)=>h.document.querySelector(`[name="unavailable"][value="${id}"]`);
test('one match save preserves day-specific exceptions, the chosen team scope and later single-week edits',async t=>{
 const h=await setup(t),[partial,both,newException,oneWeek]=h.window.matchPlayers;assert.equal(h.window.matchPlayers.length,4);
 await usualTeam(h);await h.choose('#seBulkDays',key);
 assert.equal(box(h,partial).checked,false);assert.equal(box(h,both).checked,true);assert.match(box(h,partial).closest('label').textContent,/09\/01\/2100: Unavailable/);
 const outside=plain(h.window.eval(`demoSelections.roster.filter(p=>!seUsualGrades(p).includes(matchGrade)).map(p=>({id:p.id,availability:p.availability}))`));
 box(h,newException).click();await h.click('#seSaveDate');assert.equal(h.window.matchCalls.length,1);assert.deepEqual(plain(h.window.matchCalls[0].dates),days);
 assert.ok(h.calendar(partial).available_dates.includes(days[0]));assert.ok(h.calendar(partial).unavailable_dates.includes(days[1]));
 for(const id of [both,newException])for(const day of days)assert.ok(h.calendar(id).unavailable_dates.includes(day));
 assert.deepEqual(plain(h.window.eval(`demoSelections.roster.filter(p=>!seUsualGrades(p).includes(matchGrade)).map(p=>({id:p.id,availability:p.availability}))`)),outside);
 for(const day of days)assert.ok(h.calendar(oneWeek).available_dates.includes(day));
 h.window.seAvailability(oneWeek);await h.settle();await h.choose('#seMonth',days[0].slice(0,7));await h.click(`[data-se-date="${days[0]}"]`);await h.click('#seSaveAvailability');
 assert.ok(h.calendar(oneWeek).unavailable_dates.includes(days[0]));assert.ok(h.calendar(oneWeek).available_dates.includes(days[1]));assert.deepEqual(h.errors.map(e=>e.message),[]);
});
test('an interrupted match save retries both dates in one identical request and advances each calendar once',async t=>{
 const h=await setup(t);await h.choose('#seBulkDays',key);const id=h.window.matchPlayers[3],before=h.calendar(id).revision;
 h.window.eval(`{const original=supabase.rpc;let lose=true;supabase.rpc=async(n,a)=>{const result=await original(n,a);if(a.p_action==='availability_batch'&&lose){lose=false;return {data:null,error:{message:'Connection interrupted after saving'}};}return result;};}`);
 await h.click('#seSaveDate');assert.ok(h.document.getElementById('seRetrySave'));await h.click('#seRetrySave');
 assert.deepEqual(plain(h.window.matchCalls[0]),plain(h.window.matchCalls[1]));assert.equal(h.calendar(id).revision,before+1);for(const day of days)assert.ok(h.calendar(id).available_dates.includes(day));assert.deepEqual(h.errors.map(e=>e.message),[]);
});
test('date-only remains explicit and selecting a different date removes the old match choice',async t=>{
 const h=await setup(t);assert.equal(h.document.getElementById('seBulkDays').value,'');assert.equal(h.window.matchCalls.length,0);
 await h.choose('#seBulkDays',key);await h.choose('#seBulkDate','2100-02-06');assert.equal(h.document.getElementById('seBulkDaysRow').hidden,true);
 await h.click('#seSaveDate');assert.equal(h.window.matchCalls[0].dates,undefined);assert.equal(h.window.matchCalls[0].date,'2100-02-06');assert.deepEqual(h.errors.map(e=>e.message),[]);
});
test('different fixture pairs require an explicit choice; cancelled and no-play games are excluded',async t=>{
 const h=await setup(t);h.window.eval(`{
  const f=selectionState.data.fixtures[0],other=structuredClone(f);other.id='other-pair';other.details.grade='Other grade';other.details.grade_group_id='other-grade';other.details.days[1].date='2100-01-16';
  const cancelled=structuredClone(other);cancelled.id='cancelled';cancelled.details.cancelled=true;cancelled.details.days[1].date='2100-01-23';
  const bye=structuredClone(other);bye.id='bye';bye.no_play='bye';bye.details.days[1].date='2100-01-30';selectionState.data.fixtures.push(other,cancelled,bye);seAvailabilityDateSetup();
 }`);
 assert.equal(h.document.getElementById('seBulkDays').options.length,3);assert.equal(h.document.getElementById('seBulkDays').value,'');
 await usualTeam(h);assert.equal(h.document.getElementById('seBulkDays').options.length,2);assert.equal(h.window.matchCalls.length,0);assert.deepEqual(h.errors.map(e=>e.message),[]);
});
