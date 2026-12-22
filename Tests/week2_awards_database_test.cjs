const {test}=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),{randomUUID:uuid}=require('node:crypto');
const {PGlite}=require(process.env.PGLITE_MODULE||'@electric-sql/pglite');
const read=p=>fs.readFileSync(p,'utf8');
test('Week 2 subtracts each skill and innings, holds unknowns, scopes checks and invalidates corrections',async t=>{
 const db=new PGlite();t.after(()=>db.close());await db.exec(read('Tests/fixtures/week1_awards_baseline.sql'));await db.exec(read('Database/week1_social_awards.sql'));
 // Isolate the new store and adapters; the actual API patches are tested on the live schema with rolled-back synthetic data.
 await db.exec(read('Database/week2_award_extras.sql').split('do $patch$')[0]);
 const c=uuid(),a=uuid(),social=uuid(),sel=uuid(),plain=uuid(),g=uuid(),g2=uuid(),f=uuid(),f2=uuid(),r=uuid(),src=uuid(),unknown=uuid(),dismissed=uuid(),bad=uuid(),mid=uuid(),sid=uuid(),opp=uuid();
 const first='2026-11-07',last='2026-11-14',ending='2026-11-15';
 for(const id of [a,social,sel,plain])await db.query('insert into auth.users values($1)',[id]);await db.query("insert into public.clubs values($1,'Test')",[c]);await db.query("insert into club_selection_private.access values($1,'Australia/Sydney')",[c]);
 for(const [u,role,grade]of [[a,'admin',null],[social,'social',null],[sel,'selector',g],[plain,'player',null]])await db.query('insert into public.test_members values($1,$2,$3,$4)',[c,u,role,grade]);
 for(const [id,grade]of [[f,g],[f2,g2]])await db.query('insert into club_selection_private.fixtures(id,club_id,details) values($1,$2,$3)',[id,c,{grade:'First XI',grade_group_id:grade,format:'long_form',opposition:'Visitors',days:[{date:first},{date:last}]}]);
 await db.query("insert into club_selection_private.roster values($1,$2,'Same name',null,true)",[r,c]);await db.query('insert into club_selection_private.scorecard_roster_links values($1,$2,$3)',[c,r,src]);
 const perf=[{roster_id:r,player_id:uuid(),innings:1,batting:{runs:80,not_out:true,balls:110},bowling:{wickets:4,runs:30,overs:'12.3'}},{roster_id:dismissed,player_id:dismissed,innings:1,batting:{runs:105,not_out:false}},{roster_id:bad,player_id:bad,innings:1,batting:{runs:100,not_out:true}}];
 await db.query('insert into club_selection_private.week1_award_entries(club_id,fixture_id,playing_date,dates,performances,updated_by) values($1,$2,$3,$4,$5,$6)',[c,f,first,[first,last],perf,a]);
 const bat=(id,runs,not_out=false)=>({player_id:id,name:'Same name',runs,not_out,status:'played',importable:true});
 const card={schema_version:2,status:'completed',match_id:mid,format_key:'long_form',dates:[first,last],grade:'First XI',teams:[{id:c,name:'Test'},{id:opp,name:'Visitors'}],innings:[
  {id:uuid(),number:1,team_id:c,complete:true,runs:425,batters:[{...bat(src,115),balls:140},bat(unknown,60),bat(dismissed,105),bat(bad,90)],bowlers:[]},
  {id:uuid(),number:2,team_id:opp,complete:true,batters:[],bowlers:[{player_id:src,name:'Same name',team_id:c,wickets:6,runs:55,overs:'18.2',importable:true}]},
  {id:uuid(),number:3,team_id:c,complete:true,batters:[bat(src,25,true)],bowlers:[]}]};
 await db.query('insert into public.match_review_scorecards(id,club_id,source_match_id,scorecard) values($1,$2,$3,$4)',[sid,c,mid,card]);await db.query('insert into club_selection_private.fixture_result_sources values($1,$2,$3,null)',[c,f,mid]);
 const user=async u=>db.query("select set_config('request.jwt.claim.sub',$1,false)",[u]);
 const rpc=async(action,data)=>{await db.exec('set role authenticated');try{return (await db.query('select public.club_week2_awards_api($1,$2,$3) value',[c,action,data])).rows[0].value;}finally{await db.exec('reset role');}};
 const context=()=>rpc('context',{week_end:ending});
 const awards=async()=>(await db.query('select club_selection_private.team_week_candidates(club_selection_private.weekly_extra_week_cards($1,$2::date-6,$2::date)) value',[c,ending])).rows[0].value;
 await user(sel);let ctx=await context(),plan=ctx.fixtures[0];assert.equal(ctx.fixtures.length,1);assert.equal(plan.rows.filter(r=>r.status==='pending').length,3);
 let people=await awards();assert.equal(people.length,1);assert.equal(people[0].runs,35);assert.equal(people[0].wickets,2);assert.equal(people[0].conceded,25);assert.equal(people[0].batting[0].balls,30);assert.equal(people[0].bowling[0].overs,'5.5');
 assert.equal(plan.rows.find(x=>x.player_id===dismissed).week2.runs,0);assert.equal(plan.rows.find(x=>x.player_id===bad).status,'pending');assert.equal(plan.rows.find(x=>x.player_id===unknown).status,'pending','Never match by name');
 const rows=plan.rows.filter(x=>x.status==='pending');const req={fixture_id:f,match_id:mid,week_end:ending,source_token:plan.source_token,revision:0,request_id:uuid(),choices:rows.map(x=>({key:x.key,figures:{runs:x.player_id===unknown?20:0}}))};
 let saved=await rpc('save',req);assert.equal(saved.revision,1);assert.deepEqual(await rpc('save',req),saved);assert.equal((await context()).fixtures[0].rows.filter(x=>x.status==='pending').length,0);
 people=await awards();assert.equal(people.find(p=>p.player_id===src).runs,35);assert.equal(people.find(p=>p.player_id===unknown).runs,20);assert.equal(people.length,2);
 await assert.rejects(rpc('save',{...req,choices:[]}),/Retry the original/);await assert.rejects(rpc('save',{...req,request_id:uuid()}),/Figures changed/);
 await assert.rejects(rpc('save',{...req,request_id:uuid(),fixture_id:f2}),/selection groups/);
 const current=(await context()).fixtures[0],auto=current.rows.find(x=>x.status==='automatic');await assert.rejects(rpc('save',{...req,request_id:uuid(),revision:1,choices:[{key:auto.key,figures:{runs:115}}]}),/already adjusted/);
 await assert.rejects(rpc('save',{...req,request_id:uuid(),revision:1,choices:[{key:rows[0].key,figures:{runs:999}}]}),/final total/);
 await user(plain);assert.equal((await context()).fixtures.length,0);await assert.rejects(rpc('save',{...req,request_id:uuid()}),/selection groups/);
 await user(social);assert.equal((await context()).fixtures.length,1);await assert.rejects(rpc('save',req),/Retry the original/);
 assert.deepEqual((await db.query('select scorecard from public.match_review_scorecards where id=$1',[sid])).rows[0].scorecard,card,'Official result stays untouched');
 const full=(await db.query('select club_selection_private.team_week_candidates(club_selection_private.team_week_cards($1,$2::date-6,$2::date)) value',[c,ending])).rows[0].value;
 assert.equal(full.find(p=>p.player_id===src).runs,140);assert.equal(full.find(p=>p.player_id===src).wickets,6);
 const oldKey=people[0].key;card.innings[0].batters[0].runs=118;await db.query('update public.match_review_scorecards set scorecard=$1 where id=$2',[card,sid]);
 const corrected=(await context()).fixtures[0];assert.notEqual(corrected.source_token,plan.source_token);assert.equal(corrected.rows.filter(x=>x.status==='pending').length,3);assert.notEqual((await awards())[0].key,oldKey);assert.equal((await awards())[0].runs,38);
 await assert.rejects(rpc('save',{...req,request_id:uuid(),revision:1}),/Figures changed/);
 const unchanged=(await db.query('select club_selection_private.weekly_extra_cards($1,$2,$3,$4) value',[c,[{snapshot_id:sid,our_team:c,scorecard:{...card,format_key:'limited_overs'}}],'2026-11-09',ending])).rows[0].value;
 assert.equal(unchanged[0].scorecard.innings[0].batters[0].runs,118,'One-day matches are unaffected');
 assert.equal((await db.query("select has_table_privilege('authenticated','club_selection_private.week2_award_checks','SELECT') ok")).rows[0].ok,false);
});
