-- Authenticated public-RPC verification with synthetic data only; rolled back.
begin;
set local statement_timeout='25s';
do $test$
declare
 c uuid:=gen_random_uuid();staff uuid:=gen_random_uuid();member_id uuid:=gen_random_uuid();
 sg uuid:=gen_random_uuid();grade uuid:=gen_random_uuid();fid uuid:=gen_random_uuid();
 sid uuid:=gen_random_uuid();mid uuid:=gen_random_uuid();tid uuid:=gen_random_uuid();
 source uuid:=overlay(gen_random_uuid()::text placing '8' from 15 for 1)::uuid;
 request_id uuid:=gen_random_uuid();played date:=(now() at time zone 'Australia/Sydney')::date-1;
 details jsonb;card jsonb;command jsonb;result jsonb;retry jsonb;before_fixture jsonb;rid uuid;rejected boolean;
begin
 insert into auth.users(id,email) values(staff,'add-player-'||staff||'@example.invalid'),(member_id,'add-player-'||member_id||'@example.invalid');
 insert into public.user_profiles(user_id,display_name) values(staff,'Synthetic Admin'),(member_id,'Synthetic Member');
 insert into public.clubs(id,name,slug,created_by) values(c,'Add Player RPC Test','add-player-rpc-'||c,staff);
 insert into public.club_memberships(club_id,user_id,role,permission_role) values(c,staff,'admin','admin'),(c,member_id,'player','none');
 insert into club_selection_private.access(club_id,mode,status,head_selector_id,timezone) values(c,'standalone','active',staff,'Australia/Sydney');
 insert into club_selection_private.selection_groups(id,club_id,name,batting_enabled) values(sg,c,'Synthetic teams',false);
 insert into public.playing_groups(id,club_id,name,active) values(grade,c,'Synthetic XI',true);
 insert into club_selection_private.selection_group_grades(club_id,grade_id,selection_group_id) values(c,grade,sg);
 details:=jsonb_build_object('grade','Synthetic XI','grade_group_id',grade,'opposition','Visitors','format','t20','days',jsonb_build_array(jsonb_build_object('date',played,'start','17:00')));
 insert into club_selection_private.fixtures(id,club_id,details,slots) values(fid,c,details,'[]');
 card:=jsonb_build_object('provider','playhq_au','status','completed','match_id',mid,'dates',jsonb_build_array(played),'format_key','t20',
  'teams',jsonb_build_array(jsonb_build_object('id',tid,'name','Synthetic XI','lineup_available',false,'players',jsonb_build_array(jsonb_build_object('player_id',source,'name','Casey Newcombe')))),'innings','[]'::jsonb);
 insert into public.match_review_scorecards(id,club_id,source_match_id,scorecard,fetched_by) values(sid,c,mid,card,staff);
 insert into club_selection_private.fixture_result_sources(fixture_id,club_id,source_match_id,team_id,updated_by) values(fid,c,mid,tid,staff);
 perform club_selection_private.queue_scorecard_identities(c,sid,fid,tid);
 select to_jsonb(f) into before_fixture from club_selection_private.fixtures f where id=fid;
 perform set_config('request.jwt.claim.sub',staff::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',staff,'role','authenticated')::text,true);
 command:=jsonb_build_object('snapshot_id',sid,'team_id',tid,'source_player_id',source,'fixture_id',fid,'expected_name','Casey Newcombe','create_new',true);
 set local role authenticated;
 result:=public.confirm_scorecard_player(c,request_id,command);
 retry:=public.confirm_scorecard_player(c,request_id,command);
 reset role;
 rid:=(result->>'roster_id')::uuid;
 assert result->>'confirmed'='true' and result->>'added'='true' and rid is not null,'New player is confirmed';
 assert result=retry,'Lost responses retry exactly once';
 assert (select count(*)=1 from club_selection_private.roster where club_id=c),'Only one playing-list row exists';
 assert exists(select 1 from club_selection_private.roster where id=rid and club_id=c and name='Casey Newcombe' and active and user_id is null and external_id is null),'The imported name becomes an active player without inventing an account or stable ID';
 assert exists(select 1 from club_selection_private.scorecard_roster_links where club_id=c and source_player_id=source and roster_id=rid),'Source appearance links to that row';
 assert exists(select 1 from club_selection_private.player_source_names where club_id=c and roster_id=rid and source_name='Casey Newcombe'),'Future imports remember the confirmed name';
 assert not exists(select 1 from club_selection_private.scorecard_identity_reviews where club_id=c),'The reviewed item leaves the queue';
 assert (select to_jsonb(f)=before_fixture from club_selection_private.fixtures f where id=fid),'Adding does not change or publish selections';
 assert not exists(select 1 from public.players where club_id=c),'No separate coaching record is invented';
 rejected:=false;begin set local role authenticated;perform public.confirm_scorecard_player(c,gen_random_uuid(),command);
 exception when raise_exception then rejected:=sqlerrm like '%already on the Playing List%';end;reset role;assert rejected,'A new request cannot create a duplicate';
 rejected:=false;begin set local role authenticated;perform public.confirm_scorecard_player(c,request_id,command||'{"expected_name":"Changed"}');
 exception when raise_exception then rejected:=sqlerrm='Request ID already used';end;reset role;assert rejected,'Changed retry payload rejected';
 perform set_config('request.jwt.claim.sub',member_id::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',member_id,'role','authenticated')::text,true);
 rejected:=false;begin set local role authenticated;perform public.confirm_scorecard_player(c,gen_random_uuid(),command);
 exception when raise_exception then rejected:=sqlerrm='Coaching, selection or socials access is required';end;reset role;assert rejected,'Ordinary members cannot create other players';
 assert not has_function_privilege('authenticated','club_batting_private.confirm_scorecard_player(uuid,uuid,jsonb)','execute'),'Implementation stays private';
 assert not has_function_privilege('anon','public.confirm_scorecard_player(uuid,uuid,jsonb)','execute'),'Anonymous calls denied';
 set constraints all immediate;
end $test$;
rollback;
select 'Passed: add, identity link, remembered name, retry, duplicate prevention, unchanged selections and authenticated permissions. All synthetic data rolled back.' result;
