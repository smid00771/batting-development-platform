-- Exercise actual public APIs as authenticated roles, then roll back ALL synthetic data.
do $test$
declare c uuid:=gen_random_uuid();a uuid:=gen_random_uuid();sel uuid:=gen_random_uuid();soc uuid:=gen_random_uuid();ordinary uuid:=gen_random_uuid();u uuid;
 g uuid:=gen_random_uuid();g2 uuid:=gen_random_uuid();sg uuid:=gen_random_uuid();sg2 uuid:=gen_random_uuid();f uuid:=gen_random_uuid();f2 uuid:=gen_random_uuid();
 people uuid[]:=array(select gen_random_uuid() from generate_series(1,11));source uuid:=gen_random_uuid();mid uuid:=gen_random_uuid();sid uuid:=gen_random_uuid();
 day1 date:=(now() at time zone 'Australia/Sydney')::date-8;day2 date:=(now() at time zone 'Australia/Sydney')::date-1;ending date:=(now() at time zone 'Australia/Sydney')::date;
 d jsonb;ctx jsonb;req jsonb;res jsonb;perf jsonb;rows jsonb;candidate jsonb;image_req jsonb;card jsonb;eid uuid;path text;before jsonb;bad boolean;scope jsonb;plan jsonb;choices jsonb;potw uuid;other_mid uuid:=gen_random_uuid();opponent uuid:=gen_random_uuid();
begin
 begin
  foreach u in array array[a,sel,soc,ordinary] loop
   insert into auth.users(id,email) values(u,'week2375-'||u||'@example.invalid');
   insert into public.user_profiles(user_id,display_name) values(u,'Synthetic Week 2 test');
  end loop;
  insert into public.clubs(id,name,slug,created_by) values(c,'Week 2 Test Club','week2375-'||c,a);
  insert into public.club_memberships(club_id,user_id,role,permission_role) values(c,a,'admin','admin'),(c,sel,'player','none'),(c,soc,'player','none'),(c,ordinary,'player','none');
  insert into club_selection_private.access(club_id,mode,status,timezone,head_selector_id) values(c,'standalone','active','Australia/Sydney',sel);
  insert into club_selection_private.social_managers(club_id,user_id) values(c,soc);
  insert into public.playing_groups(id,club_id,name,active,created_by) values(g,c,'1st Grade',true,a),(g2,c,'2nd Grade',true,a);
  insert into club_selection_private.selection_groups(id,club_id,name) values(sg,c,'Seniors'),(sg2,c,'Other group');
  insert into club_selection_private.selection_group_grades(club_id,grade_id,selection_group_id) values(c,g,sg),(c,g2,sg2);
  perform set_config('request.jwt.claim.sub',a::text,true);set local role authenticated;
  ctx:=public.selection_group_permissions(c,'context');
  perform public.selection_group_permissions(c,'save_group',jsonb_build_object('group_id',sg,'head_id',sel,'revision',ctx->>'revision','request_id',gen_random_uuid(),'members',jsonb_build_array(jsonb_build_object('user_id',sel,'access','edit'))));
  ctx:=public.selection_group_permissions(c,'context');
  perform public.selection_group_permissions(c,'save_group',jsonb_build_object('group_id',sg2,'head_id',soc,'revision',ctx->>'revision','request_id',gen_random_uuid(),'members',jsonb_build_array(jsonb_build_object('user_id',soc,'access','edit'))));reset role;
  for i in 1..11 loop insert into club_selection_private.roster(id,club_id,name,active,batting,bowling,bowling_load) values(people[i],c,'Test player '||i,true,'top','pace','frontline');end loop;
  insert into club_selection_private.scorecard_roster_links(club_id,source_player_id,roster_id,confirmed_by) values(c,source,people[1],a);
  d:=jsonb_build_object('grade','1st Grade','grade_group_id',g,'format','long_form','opposition','Visitors','days',jsonb_build_array(jsonb_build_object('date',day1),jsonb_build_object('date',day2)));
  insert into club_selection_private.fixtures(id,club_id,details,slots) values(f,c,d,jsonb_build_array(jsonb_build_object('d1',people[1],'d2',people[1]))),(f2,c,d||jsonb_build_object('grade','2nd Grade','grade_group_id',g2),'[]');
  perf:=jsonb_build_array(jsonb_build_object('roster_id',people[1],'player_id',source,'name','Test player 1','innings',1,'batting',jsonb_build_object('runs',80,'not_out',true),'bowling',jsonb_build_object('wickets',4,'runs',30)));
  insert into club_selection_private.week1_award_entries(club_id,fixture_id,playing_date,dates,performances,updated_by) values(c,f,day1,jsonb_build_array(day1,day2),perf,a);
  card:=jsonb_build_object('schema_version',2,'provider','playcricket_au','status','completed','match_id',mid,'url','https://play.cricket.com.au/match/'||mid,'format_key','long_form','grade','1st Grade','dates',jsonb_build_array(day1,day2),
   'teams',jsonb_build_array(jsonb_build_object('id',c,'name','Week 2 Test Club'),jsonb_build_object('id',opponent,'name','Visitors')),
   'innings',jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'number',1,'team_id',c,'complete',true,'bowling_available',true,'batters',(select jsonb_agg(jsonb_build_object('player_id',case when i=1 then source else people[i] end,'name','Test player '||i,'runs',case when i=1 then 115 else 50+i end,'not_out',false,'status','played','importable',true)) from generate_series(1,11) i),'bowlers','[]'::jsonb),
    jsonb_build_object('id',gen_random_uuid(),'number',2,'team_id',opponent,'complete',true,'bowling_available',true,'batters','[]'::jsonb,'bowlers',jsonb_build_array(jsonb_build_object('player_id',source,'name','Test player 1','team_id',c,'wickets',6,'runs',55,'importable',true)))));
  insert into public.match_review_scorecards(id,club_id,source_match_id,fetched_by,scorecard) values(sid,c,mid,a,card),(gen_random_uuid(),c,other_mid,a,card||jsonb_build_object('match_id',other_mid,'grade','2nd Grade'));
  update club_selection_private.fixtures set scorecard_sync=jsonb_build_object('match_id',case when id=f then mid else other_mid end) where id in(f,f2);
  perform set_config('request.jwt.claim.sub',sel::text,true);set local role authenticated;
  ctx:=public.club_week2_awards_api(c,'context',jsonb_build_object('week_end',ending));assert jsonb_array_length(ctx->'fixtures')=1,'Selector sees assigned group only';plan:=ctx#>'{fixtures,0}';perform set_config('request.jwt.claim.sub',soc::text,true);
  ctx:=public.team_of_week_api(c,'context',jsonb_build_object('week_end',ending));assert jsonb_array_length(ctx->'candidates')=1,'Unknown contributions held out';candidate:=ctx#>'{candidates,0}';assert candidate->>'runs'='35' and candidate->>'wickets'='2' and candidate->>'conceded'='25','TOTW only uses extras';
  ctx:=public.player_of_week_api(c,'context',jsonb_build_object('week_end',ending));assert ctx#>>'{candidates,0,runs}'='35' and ctx#>>'{candidates,0,wickets}'='2','POTW matches TOTW';
  choices:=(select jsonb_agg(jsonb_build_object('key',x->>'key','figures',jsonb_build_object('runs',20))) from jsonb_array_elements(plan->'rows') x where x->>'status'='pending');
  req:=jsonb_build_object('fixture_id',f,'match_id',mid,'week_end',ending,'source_token',plan->>'source_token','revision',plan->'revision','request_id',gen_random_uuid(),'choices',choices);
  perform set_config('request.jwt.claim.sub',sel::text,true);res:=public.club_week2_awards_api(c,'save',req);assert res->>'saved'='true';assert public.club_week2_awards_api(c,'save',req)=res,'Identical retry';
  bad:=false;begin perform public.club_week2_awards_api(c,'save',req||jsonb_build_object('request_id',gen_random_uuid()));exception when raise_exception then bad:=true;end;assert bad,'Stale revision rejected';
  bad:=false;begin perform public.club_week2_awards_api(c,'save',req||jsonb_build_object('request_id',gen_random_uuid(),'fixture_id',f2));exception when raise_exception then bad:=true;end;assert bad,'Other group denied';reset role;
  perform set_config('request.jwt.claim.sub',ordinary::text,true);set local role authenticated;assert public.club_week2_awards_api(c,'context',jsonb_build_object('week_end',ending))->'fixtures'='[]'::jsonb;
  bad:=false;begin perform public.club_week2_awards_api(c,'save',req);exception when raise_exception then bad:=true;end;assert bad,'Ordinary player denied';reset role;
  perform set_config('request.jwt.claim.sub',soc::text,true);set local role authenticated;
  ctx:=public.club_week2_awards_api(c,'context',jsonb_build_object('week_end',ending));assert jsonb_array_length(ctx->'fixtures')=2,'Socials manager sees both groups';
  scope:=jsonb_build_object('mode','grades','ids',jsonb_build_array(g2));ctx:=public.club_week2_awards_api(c,'context',jsonb_build_object('week_end',ending,'award_scope',scope));assert jsonb_array_length(ctx->'fixtures')=1 and ctx#>>'{fixtures,0,fixture_id}'=f2::text,'Review respects award scope';
  ctx:=public.team_of_week_api(c,'context',jsonb_build_object('week_end',ending));assert jsonb_array_length(ctx->'candidates')=11;
  select jsonb_agg(jsonb_build_object('key',x->>'key','display','batting')) into rows from jsonb_array_elements(ctx->'candidates') x;
  eid:=gen_random_uuid();res:=public.team_of_week_api(c,'reserve_image',jsonb_build_object('id',eid,'week_end',ending,'title','Week 2','rows',rows,'sha256',repeat('a',64),'bytes',1000));path:=res->>'path';reset role;
  insert into storage.objects(bucket_id,name,metadata) values('club-team-week',path,'{"size":1000,"mimetype":"image/png"}');set local role authenticated;perform public.team_of_week_api(c,'finish_image',jsonb_build_object('id',eid));reset role;
  assert club_selection_private.social_award_scores_current(c,eid),'New TOTW with extras is fresh';
  set local role authenticated;ctx:=public.player_of_week_api(c,'context',jsonb_build_object('week_end',ending));select x into candidate from jsonb_array_elements(ctx->'candidates') x where x->>'player_id'=source::text;
  potw:=gen_random_uuid();res:=public.player_of_week_api(c,'reserve_image',jsonb_build_object('id',potw,'week_end',ending,'title','Week 2','key',candidate->>'key','batting',candidate->'batting','bowling',candidate->'bowling','sha256',repeat('b',64),'bytes',1000));path:=res->>'path';reset role;
  insert into storage.objects(bucket_id,name,metadata) values('club-player-week',path,'{"size":1000,"mimetype":"image/png"}');set local role authenticated;perform public.player_of_week_api(c,'finish_image',jsonb_build_object('id',potw));reset role;
  assert club_selection_private.social_award_scores_current(c,potw),'POTW freshness uses extras too';
  assert (select scorecard=card from public.match_review_scorecards where id=sid),'Official scorecard unchanged';assert not exists(select 1 from public.player_match_entries where club_id=c),'Checks create no official innings';
  assert exists(select 1 from jsonb_array_elements(club_selection_private.team_week_candidates(club_selection_private.team_week_cards(c,ending-6,ending))) x where x->>'runs'='115' and x->>'wickets'='6'),'Official readers retain complete figures';
  -- A correction invalidates both checks and generated graphics without altering Week 1 history.
  update public.match_review_scorecards set scorecard=jsonb_set(scorecard,'{innings,0,batters,0,runs}','118') where id=sid;
  assert not club_selection_private.social_award_scores_current(c,eid) and not club_selection_private.social_award_scores_current(c,potw),'Corrections invalidate saved graphics';
  set local role authenticated;ctx:=public.club_week2_awards_api(c,'context',jsonb_build_object('week_end',ending));assert exists(select 1 from jsonb_array_elements(ctx->'fixtures') x,jsonb_array_elements(x->'rows') r where x->>'fixture_id'=f::text and r->>'status'='pending'),'Unknown splits need recheck after correction';
  ctx:=public.team_of_week_api(c,'context',jsonb_build_object('week_end',ending));assert ctx#>>'{candidates,0,runs}'='38','Automatic extra re-computed from corrected result';reset role;
  assert (select performances=perf from club_selection_private.week1_award_entries where club_id=c and fixture_id=f),'Week 1 history unchanged';
  assert not has_table_privilege('authenticated','club_selection_private.week2_award_checks','SELECT');assert not has_function_privilege('anon','public.club_week2_awards_api(uuid,text,jsonb)','EXECUTE');
  raise exception using errcode='P0375',message='Rollback synthetic Week 2 test';
 exception when sqlstate 'P0375' then null;end;
 assert not exists(select 1 from public.clubs where id=c),'Synthetic data removed';
end $test$;
