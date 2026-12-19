const {test}=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),{randomUUID:uuid}=require('node:crypto');
const {PGlite}=require('@electric-sql/pglite');
const read=p=>fs.readFileSync(p,'utf8'),slotsMigration='supabase/migrations/20261219113408_selection_empty_slots.sql',batchMigration='supabase/migrations/20261219113423_match_availability_batch.sql';
async function database(t){const db=new PGlite();t.after(()=>db.close());await db.exec(read('Tests/fixtures/fielding_test_schema.sql'));return db;}
test('Postgres counts occupied places, keeps bracket partners and respects normal team limits',async t=>{
 const db=await database(t),c=uuid(),f=uuid(),players=Array.from({length:14},uuid),days=['2099-12-26','2100-01-09'];
 await db.exec(`create function club_selection_private.fixture_no_play(uuid,uuid) returns text language sql as $$select null::text$$;
 create function club_selection_private.normal_player_limit(uuid,d jsonb) returns int language sql as $$select coalesce((d->>'normal_limit')::int,11)$$;
 create function club_selection_private.rep_bracket_valid(jsonb,jsonb) returns boolean language sql as $$select true$$;
 create function club_selection_private.fixture_day_conflict(jsonb,jsonb,jsonb,jsonb) returns boolean language sql as $$select false$$;`);
 await db.exec(read('Tests/fixtures/selection_empty_slots_baseline.sql'));await db.exec(read(slotsMigration));await db.exec(read(slotsMigration));
 for(const p of players){await db.query("insert into club_selection_private.roster(id,club_id,name,batting,bowling,bowling_load,keeper) values($1,$2,'Test','top','pace','frontline',true)",[p,c]);await db.query('insert into club_selection_private.availability(roster_id,available_dates) values($1,$2)',[p,days]);}
 const details={days:days.map(date=>({date})),format:'long_form',brackets:true,min_quicks:0,min_batters:0};
 await db.query('insert into club_selection_private.fixtures(id,club_id,details) values($1,$2,$3)',[f,c,details]);
 async function issues(slots,limit=11){await db.query('update club_selection_private.fixtures set slots=$1,details=$2 where id=$3',[slots,{...details,normal_limit:limit},f]);return (await db.query('select club_selection_private.issues($1) issues',[f])).rows[0].issues;}
 const team=n=>players.slice(0,n).map(p=>({d1:p,d2:p})),blank={d1:null,d2:null};let slots=team(11);slots.splice(3,0,blank);
 assert.deepEqual(await issues(slots),[]);
 slots=team(12);slots.splice(3,0,blank);let result=await issues(slots);assert.ok(result.some(i=>i.code==='twelve_team'));assert.ok(!result.some(i=>i.level==='error'));
 assert.ok((await issues([...team(13),blank])).some(i=>i.code==='over_team'));
 assert.deepEqual(await issues([...team(13),blank],13),[]);assert.ok((await issues([...team(14),blank],13)).some(i=>i.code==='over_team'));
 slots=team(11);slots[0].d2=players[11];slots.splice(3,0,blank);assert.deepEqual(await issues(slots),[],'Twelve distinct bracketed players can fill eleven places per day');
 slots=team(11);slots.push(blank,{d1:null,d2:players[11]});assert.ok((await issues(slots)).some(i=>i.code==='twelve_team'&&i.day===2));
 slots[0].d2=null;assert.ok((await issues(slots)).some(i=>i.code==='over_slots'),'Separated bracket positions still require arranging');
});
test('Postgres saves two dates atomically, preserving exceptions and rejecting malformed or stale batches',async t=>{
 const db=await database(t),c=uuid(),p=Array.from({length:4},uuid),days=['2099-12-26','2100-01-09'],other='2099-11-12';
 await db.exec(`create table club_selection_private.availability_date_setups(club_id uuid,match_date date,bulk_saved_at timestamptz,updated_at timestamptz,primary key(club_id,match_date));
 create function club_selection_private.availability_affected(uuid,uuid,jsonb,jsonb) returns uuid[] language sql as $$select '{}'::uuid[]$$;
 create function club_selection_private.notify_availability(uuid) returns int language sql as $$select 0$$;`);
 await db.exec(read('Tests/fixtures/match_availability_baseline.sql'));await db.exec(read(batchMigration));await db.exec(read(batchMigration));
 await db.query('insert into club_selection_private.access(club_id,roster_revision) values($1,4)',[c]);
 for(let i=0;i<4;i++){await db.query("insert into club_selection_private.roster(id,club_id,name) values($1,$2,'Test')",[p[i],c]);await db.query('insert into club_selection_private.availability(roster_id,available_dates,unavailable_dates) values($1,$2,$3)',[p[i],[other],i===0?[days[1]]:i===1?days:[]]);}
 const state=async()=> (await db.query('select * from club_selection_private.availability order by roster_id')).rows;
 const before=await state(),req={date:days[0],dates:days,scope_ids:p.slice(0,3),roster_revision:4,revisions:Object.fromEntries(p.slice(0,3).map(id=>[id,1])),make_all_available:true,unavailable_ids:[],available_ids:[]};
 const save=async data=>(await db.query("select club_selection_private.api($1,'availability_batch',$2) result",[c,data])).rows[0].result;
 const res=await save(req);assert.deepEqual(res.dates,days);assert.equal(res.players,3);let after=await state(),row=id=>after.find(r=>r.roster_id===id);
 assert.deepEqual(row(p[0]).available_dates,[other,days[0]]);assert.deepEqual(row(p[0]).unavailable_dates,[days[1]]);assert.deepEqual(row(p[1]).unavailable_dates,days);assert.deepEqual(row(p[2]).available_dates,[other,...days]);assert.deepEqual(row(p[3]),before.find(r=>r.roster_id===p[3]));for(const id of p.slice(0,3))assert.equal(row(id).revision,2);
 assert.equal((await db.query('select count(*)::int n from club_selection_private.availability_date_setups')).rows[0].n,2);
 await assert.rejects(save(req),/calendar/);assert.deepEqual(await state(),after);
 const current={...req,revisions:Object.fromEntries(p.slice(0,3).map(id=>[id,2]))};
 for(const dates of [[],[days[0],days[0]],[...days,'2100-01-16'],[days[0],'2100-02-30'],[days[0],null],{},'bad'])await assert.rejects(save({...current,dates}));
 await assert.rejects(save({...current,date:'2100-02-06'}));assert.deepEqual(await state(),after,'Every rejected request rolls back both dates');
 await save({...current,dates:undefined,date:days[0],scope_ids:[p[2]],unavailable_ids:[p[2]]});after=await state();assert.ok(row(p[2]).unavailable_dates.includes(days[0]));assert.ok(row(p[2]).available_dates.includes(days[1]));
 await save({...current,scope_ids:[p[0]],available_ids:[p[0]]});after=await state();assert.deepEqual(row(p[0]).unavailable_dates,[]);assert.deepEqual(row(p[0]).available_dates,[other,...days]);
});
