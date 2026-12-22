-- Exercise actual public APIs as authenticated roles, then roll back ALL synthetic data.
do $test$
declare c uuid:=gen_random_uuid();a uuid:=gen_random_uuid();sel uuid:=gen_random_uuid();soc uuid:=gen_random_uuid();ordinary uuid:=gen_random_uuid();u uuid;
 g uuid:=gen_random_uuid();g2 uuid:=gen_random_uuid();sg uuid:=gen_random_uuid();sg2 uuid:=gen_random_uuid();f uuid:=gen_random_uuid();f2 uuid:=gen_random_uuid();
 people uuid[]:=array(select gen_random_uuid() from generate_series(1,11));source uuid:=gen_random_uuid();mid uuid:=gen_random_uuid();sid uuid:=gen_random_uuid();
 day1 date:=(now() at time zone 'Australia/Sydney')::date-1;day2 date:=(now() at time zone 'Australia/Sydney')::date+6;ending date:=(now() at time zone 'Australia/Sydney')::date;
 d jsonb;ctx jsonb;req jsonb;res jsonb;perf jsonb;rows jsonb;candidate jsonb;image_req jsonb;card jsonb;eid uuid;path text;before jsonb;bad boolean;scope jsonb;
begin
 begin
  foreach u in array array[a,sel,soc,ordinary] loop
   insert into auth.users(id,email) values(u,'week1374-'||u||'@example.invalid');
   insert into public.user_profiles(user_id,display_name) values(u,'Synthetic Week 1 test');
  end loop;
  insert into public.clubs(id,name,slug,created_by) values(c,'Week 1 Test Club','week1374-'||c,a);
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
  perf:=(select jsonb_agg(jsonb_build_object('roster_id',people[i],'innings',1,'batting',jsonb_build_object('runs',case when i=1 then 105 else 30+i end,'not_out',i=1))||case when i=1 then jsonb_build_object('bowling',jsonb_build_object('wickets',5,'runs',37,'overs','12.3')) else '{}'::jsonb end) from generate_series(1,11) i);
  req:=jsonb_build_object('week_end',ending,'fixture_id',f,'fixture_revision',1,'dates',jsonb_build_array(day1,day2),'revision',0,'request_id',gen_random_uuid(),'performances',perf);
  perform set_config('request.jwt.claim.sub',sel::text,true);set local role authenticated;
  ctx:=public.club_week1_awards_api(c,'context',jsonb_build_object('week_end',ending));
  assert jsonb_array_length(ctx->'fixtures')=1 and ctx#>>'{fixtures,0,id}'=f::text,'Selector sees only assigned group';assert ctx#>'{fixtures,0,selected_ids}'=jsonb_build_array(people[1]),'Selector can use their own draft';
  res:=public.club_week1_awards_api(c,'save',req);assert res->>'saved'='true';assert public.club_week1_awards_api(c,'save',req)=res,'Retry is identical';
  bad:=false;begin perform public.club_week1_awards_api(c,'save',req||jsonb_build_object('request_id',gen_random_uuid(),'fixture_id',f2));exception when raise_exception then bad:=true;end;assert bad,'Other group denied';reset role;
  assert not exists(select 1 from public.match_review_scorecards where club_id=c),'Manual save creates no downloaded scorecard';
  assert not exists(select 1 from public.player_match_entries where club_id=c),'Manual save creates no official innings';
  perform set_config('request.jwt.claim.sub',ordinary::text,true);set local role authenticated;
  assert public.club_week1_awards_api(c,'context',jsonb_build_object('week_end',ending))->'fixtures'='[]'::jsonb;
  bad:=false;begin perform public.club_week1_awards_api(c,'save',req);exception when raise_exception then bad:=true;end;assert bad,'Ordinary player cannot save or retry a staff request';reset role;
  perform set_config('request.jwt.claim.sub',soc::text,true);set local role authenticated;
  ctx:=public.club_week1_awards_api(c,'context',jsonb_build_object('week_end',ending));assert jsonb_array_length(ctx->'fixtures')=2,'Socials manager sees both groups';assert (select x->'selected_ids'='[]'::jsonb from jsonb_array_elements(ctx->'fixtures') x where x->>'id'=f::text),'Socials role does not gain unpublished draft access';
  ctx:=public.team_of_week_api(c,'context',jsonb_build_object('week_end',ending));assert jsonb_array_length(ctx->'candidates')=11,'Manual figures automatically feed TOTW';assert ctx->>'provisional_available'='false','No second inclusion checkbox';
  select x into candidate from jsonb_array_elements(ctx->'candidates') x where x->>'player_id'=source::text;assert candidate->>'runs'='105' and candidate->>'wickets'='5';
  select jsonb_agg(jsonb_build_object('key',x->>'key','display','batting')) into rows from jsonb_array_elements(ctx->'candidates') x;
  eid:=gen_random_uuid();res:=public.team_of_week_api(c,'reserve_image',jsonb_build_object('id',eid,'week_end',ending,'title','Week 1','rows',rows,'sha256',repeat('a',64),'bytes',1000));path:=res->>'path';reset role;
  insert into storage.objects(bucket_id,name,metadata) values('club-team-week',path,'{"size":1000,"mimetype":"image/png"}');set local role authenticated;
  perform public.team_of_week_api(c,'finish_image',jsonb_build_object('id',eid));reset role;
  assert club_selection_private.social_award_scores_current(c,eid),'Fresh manual TOTW is usable';
  set local role authenticated;
  ctx:=public.player_of_week_api(c,'context',jsonb_build_object('week_end',ending));select x into candidate from jsonb_array_elements(ctx->'candidates') x where x->>'player_id'=source::text;
  res:=public.player_of_week_api(c,'reserve_image',jsonb_build_object('id',gen_random_uuid(),'week_end',ending,'title','Week 1','key',candidate->>'key','batting',candidate->'batting','bowling',candidate->'bowling','sha256',repeat('b',64),'bytes',1000));assert res->>'path' is not null,'POTW image can be generated';
  ctx:=public.club_social_awards_api(c,'context',jsonb_build_object('week_end',ending));assert jsonb_array_length(ctx->'candidates')=2,'Century and five wickets are available, no invented match result';
  assert not exists(select 1 from jsonb_array_elements(ctx->'candidates') x where x->>'kind'='results');
  scope:=jsonb_build_object('mode','grades','ids',jsonb_build_array(g2));ctx:=public.team_of_week_api(c,'context',jsonb_build_object('week_end',ending,'award_scope',scope));assert ctx->'candidates'='[]'::jsonb,'Award scopes exclude unrelated manual performances';
  bad:=false;begin perform public.club_week1_awards_api(c,'save',req||jsonb_build_object('request_id',gen_random_uuid()));exception when raise_exception then bad:=true;end;assert bad,'Stale revision rejected';
  perf:=jsonb_set(perf,'{0,batting,runs}','106');res:=public.club_week1_awards_api(c,'save',req||jsonb_build_object('request_id',gen_random_uuid(),'revision',1,'performances',perf));reset role;
  assert not club_selection_private.social_award_scores_current(c,eid),'Corrected figures invalidate the old saved image';
  card:=jsonb_build_object('schema_version',2,'provider','playcricket_au','status','completed','match_id',mid,'url','https://play.cricket.com.au/match/'||mid,'format_key','long_form','grade','1st Grade','dates',jsonb_build_array(day1,day2),
   'teams',jsonb_build_array(jsonb_build_object('id',c,'name','Week 1 Test Club'),jsonb_build_object('id',gen_random_uuid(),'name','Visitors')),
   'innings',jsonb_build_array(jsonb_build_object('id',gen_random_uuid(),'number',1,'team_id',c,'complete',true,'batters',jsonb_build_array(jsonb_build_object('player_id',source,'name','Test player 1','runs',130,'not_out',false,'status','played','importable',true)),'bowlers','[]'::jsonb)));
  insert into public.match_review_scorecards(id,club_id,source_match_id,fetched_by,scorecard) values(sid,c,mid,a,card);
  update club_selection_private.fixtures set scorecard_sync=jsonb_build_object('match_id',mid) where id=f;
  set local role authenticated;
  ctx:=public.team_of_week_api(c,'context',jsonb_build_object('week_end',day2));assert jsonb_array_length(ctx->'candidates')=1 and ctx#>>'{candidates,0,runs}'='130','Final week uses downloaded result exactly once';
  ctx:=public.club_week1_awards_api(c,'context',jsonb_build_object('week_end',ending));assert (select x->>'editable'='false' from jsonb_array_elements(ctx->'fixtures') x where x->>'id'=f::text),'Final result closes entry';reset role;
  assert not has_table_privilege('authenticated','club_selection_private.week1_award_entries','INSERT') and not has_table_privilege('authenticated','club_selection_private.week1_award_entries','SELECT');
  assert not has_function_privilege('anon','public.club_week1_awards_api(uuid,text,jsonb)','EXECUTE');
  raise exception using errcode='P0374',message='Rollback synthetic Week 1 test';
 exception when sqlstate 'P0374' then null;end;
 assert not exists(select 1 from public.clubs where id=c),'Synthetic data removed';
end $test$;
