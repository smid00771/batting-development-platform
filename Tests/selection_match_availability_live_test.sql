-- Public RPC as authenticated users. All synthetic calendars, teams and messages roll back.
do $test$
declare c uuid:=gen_random_uuid();a uuid:=gen_random_uuid();h uuid:=gen_random_uuid();u uuid:=gen_random_uuid();
 g uuid:=gen_random_uuid();sg uuid:=gen_random_uuid();fid uuid:=gen_random_uuid();v uuid;
 players uuid[]:=array(select gen_random_uuid() from generate_series(1,13));
 day text:=(current_date+30)::text;next_day text:=(current_date+44)::text;other_day text:=(current_date+60)::text;
 req jsonb;res jsonb;before_state jsonb;details jsonb;slots jsonb;rev int;rejected boolean;invalid jsonb;
begin
 begin
  foreach v in array array[a,h,u] loop
   insert into auth.users(id,email) values(v,'match371-'||v||'@example.invalid');
   insert into public.user_profiles(user_id,display_name) values(v,'Synthetic match371');
  end loop;
  insert into public.clubs(id,name,slug,created_by) values(c,'Synthetic match371','match371-'||c,a);
  insert into public.club_memberships(club_id,user_id,role,permission_role,involvement) values(c,a,'admin','admin',null),(c,h,'player','none','player'),(c,u,'player','none','player');
  insert into club_selection_private.access(club_id,mode,status,head_selector_id) values(c,'standalone','active',h);
  insert into public.playing_groups(id,club_id,name,active,created_by) values(g,c,'Synthetic XI',true,a);
  insert into club_selection_private.selection_groups(id,club_id,name,batting_enabled,normal_player_limit) values(sg,c,'Synthetic seniors',false,11);
  insert into club_selection_private.selection_group_grades(club_id,grade_id,selection_group_id) values(c,g,sg);
  for i in 1..13 loop
   insert into club_selection_private.roster(id,club_id,name,active,batting,bowling,bowling_load) values(players[i],c,'Test player '||i,true,'top','pace','frontline');
   insert into club_selection_private.availability(roster_id,available_dates,unavailable_dates) values(players[i],jsonb_build_array(other_day),case i when 1 then jsonb_build_array(next_day) when 2 then jsonb_build_array(day,next_day) else '[]'::jsonb end);
  end loop;
  select roster_revision into rev from club_selection_private.access where club_id=c;
  select to_jsonb(av) into before_state from club_selection_private.availability av where roster_id=players[4];
  req:=jsonb_build_object('request_id',gen_random_uuid(),'date',day,'dates',jsonb_build_array(day,next_day),'make_all_available',true,'scope_ids',to_jsonb(players[1:3]),
   'roster_revision',rev,'revisions',(select jsonb_object_agg(roster_id,revision) from club_selection_private.availability where roster_id=any(players[1:3])),'unavailable_ids','[]'::jsonb,'available_ids','[]'::jsonb);
  perform set_config('request.jwt.claim.sub',a::text,true);set local role authenticated;
  res:=public.club_selections_api(c,'availability_batch',req);assert res->>'players'='3' and res->'dates'=jsonb_build_array(day,next_day);
  assert public.club_selections_api(c,'availability_batch',req)=res,'Identical retry returns the receipt for both days';reset role;
  assert (select available_dates ? day and available_dates ? other_day and unavailable_dates ? next_day and revision=2 from club_selection_private.availability where roster_id=players[1]),'One-week exception remains date-specific';
  assert (select unavailable_dates ? day and unavailable_dates ? next_day and revision=2 from club_selection_private.availability where roster_id=players[2]),'Both-day exception stays';
  assert (select available_dates ? day and available_dates ? next_day and available_dates ? other_day and revision=2 from club_selection_private.availability where roster_id=players[3]),'Both days saved with one revision';
  assert (select to_jsonb(av)=before_state from club_selection_private.availability av where roster_id=players[4]),'Outside-scope calendar unchanged';
  assert (select count(*)=2 from club_selection_private.availability_date_setups where club_id=c),'Both date setup records saved';
  select jsonb_agg(to_jsonb(av) order by roster_id) into before_state from club_selection_private.availability av where roster_id=any(players);
  set local role authenticated;
  rejected:=false;begin perform public.club_selections_api(c,'availability_batch',req||jsonb_build_object('request_id',gen_random_uuid()));exception when raise_exception then rejected:=sqlerrm like 'A player updated their calendar.%';end;assert rejected,'Stale calendar rejects whole match';reset role;
  req:=req||jsonb_build_object('request_id',gen_random_uuid(),'revisions',(select jsonb_object_agg(roster_id,revision) from club_selection_private.availability where roster_id=any(players[1:3])));
  set local role authenticated;
  for invalid in select value from jsonb_array_elements(jsonb_build_array('[]'::jsonb,jsonb_build_array(day,day),jsonb_build_array(day,next_day,other_day),jsonb_build_array(day,'2100-02-30'))) loop
   rejected:=false;begin perform public.club_selections_api(c,'availability_batch',req||jsonb_build_object('request_id',gen_random_uuid(),'dates',invalid));exception when others then rejected:=true;end;assert rejected,'Invalid dates cannot partially save';
  end loop;reset role;
  assert (select jsonb_agg(to_jsonb(av) order by roster_id)=before_state from club_selection_private.availability av where roster_id=any(players)),'Failed batches are atomic';
  perform set_config('request.jwt.claim.sub',u::text,true);set local role authenticated;
  rejected:=false;begin perform public.club_selections_api(c,'availability_batch',req);exception when raise_exception then rejected:=true;end;assert rejected,'Ordinary players cannot set club availability';reset role;
  perform set_config('request.jwt.claim.sub',a::text,true);set local role authenticated;
  res:=public.club_selections_api(c,'availability_batch',(req-'dates')||jsonb_build_object('scope_ids',jsonb_build_array(players[3]),'unavailable_ids',jsonb_build_array(players[3])));reset role;
  assert (select unavailable_dates ? day and available_dates ? next_day from club_selection_private.availability where roster_id=players[3]),'A later single-week change leaves the other week available';
  -- Existing saved blanks must also pass server publication validation.
  update club_selection_private.availability set available_dates=jsonb_build_array(day,next_day),unavailable_dates='[]' where roster_id=any(players);
  details:=jsonb_build_object('grade','Synthetic XI','grade_group_id',g,'competition','Test','format','long_form','opposition','Visitors','ground','Ground',
   'days',jsonb_build_array(jsonb_build_object('date',day),jsonb_build_object('date',next_day)),'min_quicks',0,'min_batters',0,'brackets',true,
   'match_roles',jsonb_build_object('d1',jsonb_build_object('captain_id',players[1],'captain_manual',true,'keeper_id',players[2],'keeper_manual',true),'d2',jsonb_build_object('captain_id',players[1],'captain_manual',true,'keeper_id',players[2],'keeper_manual',true)));
  slots:=(select jsonb_agg(case when i=4 then jsonb_build_object('d1',null,'d2',null) else jsonb_build_object('d1',players[case when i>4 then i-1 else i end],'d2',players[case when i>4 then i-1 else i end]) end order by i) from generate_series(1,12) i);
  insert into club_selection_private.fixtures(id,club_id,details,slots) values(fid,c,details,slots);
  perform set_config('request.jwt.claim.sub',h::text,true);set local role authenticated;
  res:=public.club_selections_api(c,'publication_check',jsonb_build_object('ids',jsonb_build_array(fid)));
  assert not exists(select 1 from jsonb_array_elements(res#>'{fixtures,0,issues}') i where i->>'level'='error' or i->>'code'='twelve_team'),'Eleven players with an empty row are not twelve';
  res:=public.club_selections_api(c,'publish',jsonb_build_object('request_id',gen_random_uuid(),'ids',jsonb_build_array(fid),'revisions',jsonb_build_object(fid::text,1),'acknowledge_balance',true));assert res->>'published'='true';reset role;
  assert (select count(*)=11 from club_selection_private.fixtures f,jsonb_array_elements(f.published->'slots') slot where f.id=fid and nullif(slot->>'d1','') is not null),'All eleven players published';
  raise exception using errcode='P0371',message='Rollback synthetic match371';
 exception when sqlstate 'P0371' then null;end;
 assert not exists(select 1 from public.clubs where id=c),'Synthetic data removed';
end $test$;
select 'Authenticated match availability and eleven-player publication passed; synthetic data rolled back.' result;
