const {test}=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),{randomUUID:uuid}=require('node:crypto');
const {PGlite}=require('@electric-sql/pglite');
const read=p=>fs.readFileSync(p,'utf8');
async function setup(t){
 const db=new PGlite();t.after(()=>db.close());
 await db.exec(read('Tests/fixtures/fielding_test_schema.sql'));
 await db.exec(`
  alter table club_selection_private.roster alter column id set default gen_random_uuid(),add column preferred_name boolean default false,add column usual_grades text[] default '{}';
  alter table club_selection_private.fixtures add column scorecard_sync jsonb;
  create table public.players(id uuid primary key,club_id uuid,user_id uuid,display_name text,active boolean default true);
  create table club_batting_private.roster_players(roster_id uuid primary key,club_id uuid,player_id uuid,claimed_user_id uuid,claimed_at timestamptz);
  create table public.match_review_player_links(club_id uuid,source_player_id uuid,player_id uuid,confirmed_by uuid,updated_at timestamptz default now(),primary key(club_id,source_player_id));
  create table public.match_review_scorecards(id uuid primary key,club_id uuid,source_match_id uuid,scorecard jsonb,created_at timestamptz default now());
  create table club_selection_private.scorecard_roster_links(club_id uuid,source_player_id uuid,roster_id uuid,confirmed_by uuid,updated_at timestamptz default now(),primary key(club_id,source_player_id));
  create table club_selection_private.fixture_result_sources(club_id uuid,fixture_id uuid,source_match_id uuid,team_id uuid,no_play text);
  create table club_selection_private.player_source_names(club_id uuid,provider text,name_key text,roster_id uuid,source_name text,confirmed_by uuid,updated_at timestamptz default now(),primary key(club_id,provider,name_key,roster_id));
  create table club_selection_private.scorecard_identity_reviews(club_id uuid,source_player_id uuid);
  create table club_batting_private.fixture_review_rosters(club_id uuid,fixture_id uuid,player_ids uuid[],revision int default 1,updated_at timestamptz,updated_by uuid);
  create function public.is_club_admin(c uuid) returns boolean language sql as $$select exists(select 1 from public.club_memberships where club_id=c and user_id=auth.uid() and permission_role='admin')$$;
  create function club_batting_private.team_review_staff(c uuid) returns boolean language sql as $$select exists(select 1 from public.club_memberships where club_id=c and user_id=auth.uid() and permission_role in ('admin','coach'))$$;
  create function club_selection_private.social_allowed_at(uuid,uuid,timestamptz) returns boolean language sql as $$select false$$;
  create function club_batting_private.verified_roster_user(uuid,uuid) returns boolean language sql as $$select false$$;
  create function public.can_edit_player(uuid) returns boolean language sql as $$select true$$;
  create function public.can_read_coaching_action_player(uuid) returns boolean language sql as $$select true$$;
  create function club_batting_private.group_uses_batting(uuid,uuid) returns boolean language sql as $$select false$$;
  create function club_selection_private.fixture_identity(uuid,d jsonb) returns jsonb language sql as $$select d$$;
  create function club_selection_private.recover_completed_scorecard_team(uuid,uuid,uuid,uuid,uuid) returns boolean language plpgsql as $$begin raise exception 'Adding a player must not rewrite a team';end$$;
  create function club_selection_private.is_playhq_appearance(uuid,source uuid) returns boolean language sql as $$select substr(source::text,15,1)='8'$$;
  create function club_selection_private.selection_scorecard_view(uuid,jsonb,uuid) returns boolean language sql as $$select false$$;
  create function club_batting_private.scorecard_club_team(uuid,card jsonb) returns text language sql as $$select card#>>'{teams,0,id}'$$;
  create function club_selection_private.fixture_view(uuid,jsonb,uuid) returns boolean language sql as $$select true$$;
  create function club_selection_private.result_editor(uuid,uuid) returns boolean language sql as $$select true$$;
 `);
 await db.exec(read('Tests/fixtures/scorecard_add_player_helpers.sql'));
 await db.exec(read('Tests/fixtures/scorecard_add_player_baseline.sql'));
 await db.exec(`revoke all on function club_batting_private.confirm_scorecard_player(uuid,uuid,jsonb) from public,anon,authenticated;revoke all on function public.confirm_scorecard_player(uuid,uuid,jsonb) from public,anon;grant execute on function public.confirm_scorecard_player(uuid,uuid,jsonb) to authenticated;`);
 await db.exec(read('Database/scorecard_add_player.sql'));
 const c=uuid(),admin=uuid(),member=uuid(),coach=uuid(),sid=uuid(),mid=uuid(),tid=uuid(),fid=uuid(),source=uuid();
 await db.query('insert into public.clubs(id,name) values($1,$2)',[c,'Synthetic add-player club']);
 await db.query("insert into public.club_memberships(club_id,user_id,permission_role) values($1,$2,'admin'),($1,$3,'player'),($1,$4,'coach')",[c,admin,member,coach]);
 await db.query("insert into club_selection_private.access(club_id,status,head_selector_id) values($1,'active',$2)",[c,admin]);
 const details={grade:'Synthetic XI',format:'t20',days:[{date:'2026-11-11'}]},card={provider:'playhq_au',status:'completed',match_id:mid,format_key:'t20',dates:['2026-11-11'],teams:[{id:tid,lineup_available:false,players:[{player_id:source,name:'Casey Newcombe'}]}],innings:[]};
 await db.query('insert into club_selection_private.fixtures(id,club_id,details,slots) values($1,$2,$3,$4)',[fid,c,details,[]]);
 await db.query('insert into public.match_review_scorecards(id,club_id,source_match_id,scorecard) values($1,$2,$3,$4)',[sid,c,mid,card]);
 await db.query('insert into club_selection_private.fixture_result_sources(club_id,fixture_id,source_match_id,team_id) values($1,$2,$3,$4)',[c,fid,mid,tid]);
 await db.query('insert into club_selection_private.scorecard_identity_reviews values($1,$2)',[c,source]);
 const values={snapshot_id:sid,team_id:tid,source_player_id:source,fixture_id:fid,expected_name:'Casey Newcombe',create_new:true};
 async function confirm(v=values,request=uuid(),who=admin,club=c){
  await db.query("select set_config('request.jwt.claim.sub',$1,false)",[who]);await db.exec('set role authenticated');
  try{return (await db.query('select public.confirm_scorecard_player($1,$2,$3) result',[club,request,v])).rows[0].result;}finally{await db.exec('reset role');}
 }
 const row=async()=> (await db.query('select * from club_selection_private.roster where club_id=$1',[c])).rows;
 return {db,c,admin,member,coach,sid,mid,tid,fid,source,card,values,confirm,row};
}
test('add and link atomically; lost-response retry and a second request cannot duplicate a player',async t=>{
 const h=await setup(t),request=uuid(),before=(await h.db.query('select * from club_selection_private.fixtures')).rows;
 const result=await h.confirm(h.values,request);assert.equal(result.added,true);assert.equal(result.confirmed,true);
 assert.deepEqual(await h.confirm(h.values,request),result);
 const rows=await h.row();assert.equal(rows.length,1);assert.equal(rows[0].name,'Casey Newcombe');assert.equal(rows[0].external_id,null);assert.equal(rows[0].grade,'Synthetic XI');assert.equal(rows[0].active,true);
 assert.equal((await h.db.query('select * from club_selection_private.scorecard_roster_links')).rows[0].roster_id,rows[0].id);
 assert.equal((await h.db.query('select * from club_selection_private.player_source_names')).rows[0].roster_id,rows[0].id);
 assert.equal((await h.db.query('select * from club_selection_private.scorecard_identity_reviews')).rows.length,0);
 assert.equal((await h.db.query('select roster_revision from club_selection_private.access')).rows[0].roster_revision,1);
 await assert.rejects(h.confirm(),/already on the Playing List/);
 await assert.rejects(h.confirm({...h.values,expected_name:'Changed'},request),/Request ID already used/);
 assert.deepEqual((await h.db.query('select * from club_selection_private.fixtures')).rows,before);
 assert.equal((await h.db.query('select * from public.players')).rows.length,0,'No account or coaching profile is invented');
});
test('stable PlayCricket identity and a source placeholder retain their canonical identity',async t=>{
 for(const placeholder of [false,true]){
  const h=await setup(t);h.card.provider='playcricket_au';await h.db.query('update public.match_review_scorecards set scorecard=$1',[h.card]);
  let id;if(placeholder){id=(await h.db.query("select md5('playcricket-roster:'||$1::text||$2::text)::uuid id",[h.c,h.source])).rows[0].id;await h.db.query('insert into club_selection_private.roster(id,club_id,name,external_id) values($1,$2,$3,$4)',[id,h.c,'CASEY NEWCOMBE',h.source]);}
  const result=await h.confirm(),rows=await h.row();assert.equal(rows.length,1);assert.equal(rows[0].external_id,h.source);assert.equal(rows[0].name,'Casey Newcombe');if(id)assert.equal(result.roster_id,id);
  const context=(await h.db.query("select club_selection_private.scorecard_team_api($1,'context',$2) result",[h.c,{snapshot_id:h.sid}])).rows[0].result;
  assert.equal(context.can_add_player,true);assert.equal(context.roster[0].imported_stub,false);
 }
});
test('existing names, stale names and invalid source scope never create a player',async t=>{
 const h=await setup(t);
 for(const change of [{expected_name:'Renamed'}, {team_id:uuid()}, {fixture_id:uuid()}, {snapshot_id:uuid()}, {roster_id:uuid()}])await assert.rejects(h.confirm({...h.values,...change}));
 assert.equal((await h.row()).length,0);
 h.card.status='in_progress';await h.db.query('update public.match_review_scorecards set scorecard=$1',[h.card]);await assert.rejects(h.confirm(),/completed scorecard/);
 h.card.status='completed';await h.db.query('update public.match_review_scorecards set scorecard=$1',[h.card]);
 await h.db.query('insert into club_selection_private.roster(club_id,name) values($1,$2)',[h.c,'casey  newcombe']);
 await assert.rejects(h.confirm(),/already on the Playing List/);assert.equal((await h.row()).length,1);
 assert.equal((await h.db.query('select * from club_selection_private.scorecard_roster_links')).rows.length,0);
});
test('member, coach, anonymous and other-club creation stay denied',async t=>{
 const h=await setup(t);
 await assert.rejects(h.confirm(h.values,uuid(),h.member),/access is required/);
 await assert.rejects(h.confirm(h.values,uuid(),h.coach),/Selector or Club Admin/);
 await assert.rejects(h.confirm(h.values,uuid(),h.admin,uuid()),/membership is required/);
 await h.db.exec('set role anon');await assert.rejects(h.db.query('select public.confirm_scorecard_player($1,$2,$3)',[h.c,uuid(),h.values]),/permission denied/);await h.db.exec('reset role');
 assert.equal((await h.row()).length,0);
 assert.equal((await h.db.query("select has_function_privilege('authenticated','club_batting_private.confirm_scorecard_player(uuid,uuid,jsonb)','execute') permitted")).rows[0].permitted,false);
});
