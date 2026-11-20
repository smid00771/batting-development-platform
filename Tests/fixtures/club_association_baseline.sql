CREATE OR REPLACE FUNCTION club_selection_private.season_stats_api(c uuid, action text DEFAULT 'context'::text, data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare
 me uuid:=auth.uid(); adm boolean; selecting boolean; coaching boolean; coaching_fixtures jsonb:='[]'; shared_cards jsonb; selection_cards jsonb:='[]'; timezone text; today date; starts date; ends date; base_year integer; shift integer;
 settings club_selection_private.season_stats_settings%rowtype; cards jsonb; fixtures jsonb; identities jsonb; views club_selection_private.season_stats_view_settings%rowtype; view_config jsonb; view_policy jsonb; view_entry record; view_request uuid;
begin
 if me is null or not exists(select 1 from public.club_memberships m join public.clubs cl on cl.id=m.club_id and cl.archived_at is null where m.club_id=c and m.user_id=me) then
  raise exception 'Current club membership is required';
 end if;
 adm:=public.is_club_admin(c);
 selecting:=club_selection_private.enabled(c) and (adm or club_selection_private.selection_viewer(c,me) or club_selection_private.captain(c,me));
 coaching:=coalesce((club_selection_private.shared_products(c)->>'batting')::boolean,false) and club_batting_private.team_review_staff(c);
 if not (selecting or coaching) then raise exception 'Current club coaching, selection or captain access is required';end if;
 if action not in ('context','set_season','set_views') or action is null then raise exception 'Unknown season stats action';end if;
 if action='context' and data->'on_demand' is distinct from 'true'::jsonb then
  raise exception using errcode='P0285',message='Analysis runs on request. Open Season stats, Show form indicators or Compare returning players to calculate once.';
 end if;
 if jsonb_typeof(data) is distinct from 'object' or octet_length(data::text)>(case when action='set_views' then 20000 else 1500 end) then raise exception 'Invalid season stats request';end if;
 if action='set_season' then
  if not adm then raise exception 'Club Admin can change season dates';end if;
  perform pg_advisory_xact_lock(hashtextextended(c::text,20500));
 end if;
 select * into settings from club_selection_private.season_stats_settings where club_id=c;
 if action='set_season' then
  if coalesce((data->>'expected_revision')::integer,-1)<>coalesce(settings.revision,0) then raise exception 'Season dates changed. Update totals before saving again';end if;
  if coalesce(data->>'start','') !~ '^\d{4}-\d{2}-\d{2}$' or coalesce(data->>'end','') !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'Choose both season dates';end if;
  starts:=(data->>'start')::date;ends:=(data->>'end')::date;
  if ends<starts or ends-starts>366 then raise exception 'Choose season dates in order, up to one year apart';end if;
  insert into club_selection_private.season_stats_settings(club_id,starts,ends,updated_by)
   values(c,starts,ends,me)
   on conflict(club_id) do update set starts=excluded.starts,ends=excluded.ends,revision=season_stats_settings.revision+1,updated_by=me,updated_at=now()
   returning * into settings;
 end if;
 if action='set_views' then
  if not adm then raise exception 'Club Admin can change stats setup';end if;
  perform pg_advisory_xact_lock(hashtextextended(c::text,20501));
 end if;
 select * into views from club_selection_private.season_stats_view_settings where club_id=c;
 if action='set_views' then
  view_config:=data->'settings';
  if jsonb_typeof(view_config) is distinct from 'object' or octet_length(view_config::text)>16000 then raise exception 'Invalid stats setup';end if;
  if (select count(*) from jsonb_object_keys(view_config))<>2
   or jsonb_typeof(view_config->'default') is distinct from 'object'
   or jsonb_typeof(view_config->'competitions') is distinct from 'object' then raise exception 'Choose a club default and competition settings';end if;
  if (select count(*) from jsonb_object_keys(view_config->'competitions'))>50 then raise exception 'Choose up to 50 competition overrides';end if;
  for view_entry in select key,value from jsonb_each(view_config->'competitions') loop
   if length(view_entry.key) not between 1 and 160 or view_entry.key<>btrim(view_entry.key) then raise exception 'Choose a named competition';end if;
  end loop;
  for view_policy in select view_config->'default' union all select value from jsonb_each(view_config->'competitions') loop
   if jsonb_typeof(view_policy) is distinct from 'object' then raise exception 'Invalid competition setting';end if;
   if (select count(*) from jsonb_object_keys(view_policy))<>2 or jsonb_typeof(view_policy->'combine') is distinct from 'boolean'
    or coalesce(view_policy->>'default_view','') not in ('auto','competition','limited_overs','long_form','t20') then raise exception 'Choose a valid grouping and default view';end if;
   if view_policy->>'combine'='false' and view_policy->>'default_view'='competition' then raise exception 'A combined default needs combined formats';end if;
  end loop;
  view_request:=nullif(data->>'request_id','')::uuid;
  if view_request is null then raise exception 'A stats setup request ID is required';end if;
  if views.last_request=view_request then
   if views.updated_by is distinct from me or views.settings is distinct from view_config then raise exception 'Stats setup request was reused with different settings';end if;
  else
   if coalesce((data->>'expected_revision')::integer,-1)<>coalesce(views.revision,0) then raise exception 'Stats setup changed. Update totals before saving again';end if;
   insert into club_selection_private.season_stats_view_settings(club_id,settings,last_request,updated_by)
    values(c,view_config,view_request,me)
    on conflict(club_id) do update set settings=excluded.settings,revision=season_stats_view_settings.revision+1,
     last_request=excluded.last_request,updated_by=me,updated_at=now() returning * into views;
  end if;
 end if;
 select a.timezone into timezone from club_selection_private.access a where a.club_id=c;
 timezone:=coalesce(timezone,'Australia/Sydney');today:=(now() at time zone timezone)::date;
 if settings.club_id is not null then
  -- The saved season window repeats annually; the completed season remains visible
  -- through the off-season, until the next season's start date.
  shift:=greatest(0,extract(year from today)::integer-extract(year from settings.starts)::integer);
  if (settings.starts + make_interval(years=>shift))::date>today then shift:=greatest(0,shift-1);end if;
  starts:=(settings.starts + make_interval(years=>shift))::date;
  ends:=(settings.ends + make_interval(years=>shift))::date;
 else
  -- Defaults are visible and editable in-place; billing dates are never repurposed.
  base_year:=extract(year from today)::integer;
  if timezone ~ '^(Australia|Pacific)/' then
   if extract(month from today)<7 then base_year:=base_year-1;end if;
   starts:=make_date(base_year,7,1);ends:=make_date(base_year+1,6,30);
  else starts:=make_date(base_year,1,1);ends:=make_date(base_year,12,31);
  end if;
 end if;
 -- Reuse saved shared scorecards and existing role scopes. This neither enables
 -- Select nor returns its draft line-ups, availability, contacts or private notes.
 if coaching and not adm then coaching_fixtures:=club_batting_private.review_fixture_options(c);end if;
 shared_cards:=club_selection_private.shared_result_cards(c,starts,ends);
 if selecting then selection_cards:=club_selection_private.filter_result_cards(c,shared_cards,me);end if;
 select coalesce(jsonb_agg(x),'[]') into cards from jsonb_array_elements(shared_cards) x
 where adm or exists(select 1 from jsonb_array_elements(selection_cards) allowed where allowed=x)
  or exists(select 1 from jsonb_array_elements(coaching_fixtures) allowed where allowed->>'id'=x->>'fixture_id')
  or (nullif(x->>'fixture_id','') is null and exists(
   select 1 from club_selection_private.fixtures f join jsonb_array_elements(coaching_fixtures) allowed on allowed->>'id'=f.id::text
   where f.club_id=c and f.details->>'grade'=coalesce(x->>'grade_hint',x#>>'{scorecard,grade}')
    and coalesce(f.details->>'competition','')=coalesce(x#>>'{scorecard,competition}','')));
 select coalesce(jsonb_agg(jsonb_build_object(
  'id',f.id,'grade',d->>'grade','grade_group_id',d->>'grade_group_id','competition',d->>'competition','format',d->>'format','opposition',d->>'opposition','days',d->'days',
  'playhq_season_id',phq.season_id,'playhq_grade_id',phq.grade_id,
  'cancelled',coalesce((d->>'cancelled')::boolean,false),'match_id',coalesce(l.source_match_id::text,f.scorecard_sync->>'match_id'),'no_play',l.no_play
 ) order by d->'days'->0->>'date',f.id),'[]') into fixtures
 from club_selection_private.fixtures f
 cross join lateral(select coalesce(f.published->'details',f.details) d) details
 left join club_selection_private.fixture_result_sources l on l.fixture_id=f.id and l.club_id=c
 left join club_selection_private.playhq_links phq on phq.fixture_id=f.id and phq.club_id=c
 where f.club_id=c and (adm or (selecting and (not club_selection_private.scoped_selections(c) or club_selection_private.fixture_view(c,d,me)))
  or exists(select 1 from jsonb_array_elements(coaching_fixtures) allowed where allowed->>'id'=f.id::text)) and d->'days'->0->>'date' between starts::text and ends::text;

 -- Return only source identity mappings needed by these scorecards, never contact,
 -- availability, coaching, account or unpublished-selection details.
 with source_people as (
  select distinct person->>'player_id' source_id
  from jsonb_array_elements(cards) wrapped,
   lateral (select p person from jsonb_array_elements(wrapped#>'{scorecard,teams}') t,jsonb_array_elements(t->'players') p
    union all select p from jsonb_array_elements(wrapped#>'{scorecard,innings}') i,jsonb_array_elements(i->'batters') p
    union all select p from jsonb_array_elements(wrapped#>'{scorecard,innings}') i,jsonb_array_elements(i->'bowlers') p) people
  where person->>'player_id' ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
 ), mapped as (
  select s.source_id,r.id direct_roster,pr.id player_id,pr.display_name player_name,
   r.name roster_name,bridge.ids bridge_ids,bridge.roster_id bridge_roster,bridge.name bridge_name
  from source_people s
  left join club_selection_private.scorecard_roster_links sr on sr.club_id=c and sr.source_player_id=s.source_id::uuid
  left join club_selection_private.roster r on r.club_id=c and r.id=sr.roster_id
  left join public.match_review_player_links pl on pl.club_id=c and pl.source_player_id=s.source_id::uuid
  left join public.players pr on pr.club_id=c and pr.id=pl.player_id
  left join lateral (
   select count(distinct rp.roster_id) ids,min(rp.roster_id::text) roster_id,min(br.name) name
   from club_batting_private.roster_players rp join club_selection_private.roster br on br.id=rp.roster_id and br.club_id=c
   where rp.club_id=c and rp.player_id=pr.id
  ) bridge on true
 )
 select coalesce(jsonb_agg(jsonb_build_object('source_id',source_id,'roster_id',coalesce(direct_roster::text,case when bridge_ids=1 then bridge_roster end),
  'player_id',player_id,'name',coalesce(roster_name,case when bridge_ids=1 then bridge_name end,player_name),
  'conflict',bridge_ids>1 or (direct_roster is not null and bridge_roster is not null and direct_roster::text<>bridge_roster))),'[]') into identities from mapped;

 view_config:=coalesce(views.settings,'{"default":{"combine":true,"default_view":"auto"},"competitions":{}}'::jsonb);
 -- Scoped staff receive only competition names already present in their results.
 if not adm then
  view_config:=jsonb_set(view_config,'{competitions}',coalesce((
   select jsonb_object_agg(v.key,v.value) from jsonb_each(view_config->'competitions') v
   where exists(select 1 from jsonb_array_elements(fixtures) f where btrim(coalesce(f->>'competition',''))=v.key)
    or exists(select 1 from jsonb_array_elements(cards) x where btrim(coalesce(x#>>'{scorecard,competition}',''))=v.key)
  ),'{}'::jsonb));
 end if;
 return jsonb_build_object('stats_views',jsonb_build_object('settings',view_config,'revision',coalesce(views.revision,0)),
  'can_set_stats_views',adm,'season',jsonb_build_object('start',starts,'end',ends,'revision',coalesce(settings.revision,0),
  'label',case when extract(year from starts)=extract(year from ends) then to_char(starts,'YYYY') else to_char(starts,'YYYY')||'/'||to_char(ends,'YY') end),
  'today',today,'can_set_season',adm,'cards',cards,'fixtures',fixtures,'identities',identities);
end $function$;

CREATE OR REPLACE FUNCTION public.playhq_sync_api(p_club_id uuid, p_action text, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare me uuid:=auth.uid();adm boolean;conn club_selection_private.playhq_connections%rowtype;
 preview club_selection_private.playhq_previews%rowtype;row jsonb;choice jsonb;d jsonb;f club_selection_private.fixtures%rowtype;
 sid uuid;fid uuid;gid uuid;group_name text;created jsonb:='[]';result jsonb;src jsonb;
begin
 if me is null or not club_selection_private.member(p_club_id,me) or not club_selection_private.fixtures_enabled(p_club_id) then raise exception 'Current club access required';end if;
 adm:=exists(select 1 from public.club_memberships where club_id=p_club_id and user_id=me and permission_role='admin');
 if not adm and (not club_selection_private.enabled(p_club_id) or not club_selection_private.selection_viewer(p_club_id,me)) then raise exception 'Club Admin or selector access required';end if;
 if octet_length(p_data::text)>100000 then raise exception 'Request too large';end if;
 perform pg_advisory_xact_lock(hashtextextended(p_club_id::text,9200));
 select * into conn from club_selection_private.playhq_connections where club_id=p_club_id for update;
 if p_action='status' then
  return jsonb_build_object('configured',conn.club_id is not null,'active_season_id',conn.active_season_id,
   'fixture_count',(select count(*) from club_selection_private.playhq_links where club_id=p_club_id and season_id=conn.active_season_id),
   'fixture_through',(select max(day->>'date') from club_selection_private.playhq_links l join club_selection_private.fixtures fx on fx.id=l.fixture_id cross join lateral jsonb_array_elements(fx.details->'days') day where l.club_id=p_club_id and l.season_id=conn.active_season_id),
   'last_checked_at',(select max(checked_at) from club_selection_private.playhq_jobs where club_id=p_club_id and kind='fixtures'),
   'fixture_reports',coalesce((select jsonb_agg(jsonb_build_object('grade',g.name,'deferred',j.last_result->'deferred','error',j.last_error)) from club_selection_private.playhq_jobs j
     join club_selection_private.playhq_grade_mappings m on m.club_id=j.club_id and m.source_grade_id=j.source_id and m.team_id=j.team_id and m.season_id=conn.active_season_id
     join public.playing_groups g on g.id=m.grade_id and g.club_id=p_club_id where j.club_id=p_club_id and j.kind='fixtures' and (j.last_error is not null or jsonb_array_length(coalesce(j.last_result->'deferred','[]'))>0)),'[]'),
   'admin',adm,'organisation_id',conn.organisation_id,'association_id',conn.association_id,'verified',conn.verified_at is not null,'polling_enabled',coalesce(conn.polling_enabled,false),'error',conn.last_error,'pending_changes',(select count(*) from club_selection_private.playhq_links where club_id=p_club_id and pending_fixture is not null));
 elsif p_action='configure' then
  if not adm then raise exception 'Club Admin must configure the API connection';end if;
  if length(btrim(coalesce(p_data->>'api_key',''))) not between 16 and 500 then raise exception 'Enter the club API key';end if;
  -- A fresh secret/version prevents an in-flight response using old credentials from committing.
  sid:=vault.create_secret(p_data->>'api_key');
  insert into club_selection_private.playhq_connections(club_id,organisation_id,association_id,secret_id,updated_by)
   values(p_club_id,(p_data->>'organisation_id')::uuid,(p_data->>'association_id')::uuid,sid,me)
   on conflict(club_id) do update set organisation_id=excluded.organisation_id,association_id=excluded.association_id,secret_id=excluded.secret_id,generation=gen_random_uuid(),verified_at=null,polling_enabled=false,last_error=null,updated_by=me,updated_at=now();
  if conn.secret_id is not null then delete from vault.secrets where id=conn.secret_id;end if;
  return jsonb_build_object('saved',true);
 elsif p_action='pause' then
  if not adm then raise exception 'Club Admin manages automatic fixture checks';end if;
  update club_selection_private.playhq_connections set polling_enabled=false where club_id=p_club_id;
  return jsonb_build_object('saved',true);
 elsif p_action='enable' then
  if not adm then raise exception 'Club Admin manages automatic fixture checks';end if;
  if conn.verified_at is null then raise exception 'Verify the PlayHQ connection first';end if;
  -- Activation remains a deliberate action after provider access and live coverage checks.
  update club_selection_private.playhq_connections set polling_enabled=true where club_id=p_club_id;
  return jsonb_build_object('saved',true);
 elsif p_action='fixture_status' then
  if not adm and not exists(select 1 from club_selection_private.fixtures fx where fx.club_id=p_club_id and fx.id=(p_data->>'fixture_id')::uuid and club_selection_private.fixture_view(p_club_id,fx.details,me)) then raise exception 'View access to this Selection Group is required';end if;
  select to_jsonb(l)-'club_id' into result from club_selection_private.playhq_links l where l.club_id=p_club_id and l.fixture_id=(p_data->>'fixture_id')::uuid;
  return coalesce(result,'{}');
 elsif p_action='import_all' then
  select * into preview from club_selection_private.playhq_previews where id=(p_data->>'preview_id')::uuid and club_id=p_club_id and generation=conn.generation and created_at>now()-interval '30 minutes';
  if preview.id is null then raise exception 'Season download expired. Check fixtures again';end if;
  if not adm and not exists(select 1 from club_selection_private.playhq_grade_mappings gm join club_selection_private.selection_group_grades sg on sg.club_id=gm.club_id and sg.grade_id=gm.grade_id where gm.club_id=p_club_id and gm.season_id=preview.season_id and gm.team_id=preview.team_id and club_selection_private.selection_group_level(p_club_id,sg.selection_group_id,me)=2) then raise exception 'Edit access to this Selection Group is required';end if;
  update club_selection_private.playhq_grade_mappings set source_grade_id=preview.grade_id where club_id=p_club_id and season_id=preview.season_id and team_id=preview.team_id and source_grade_id is distinct from preview.grade_id;
  insert into club_selection_private.playhq_jobs(club_id,kind,source_id,team_id) values(p_club_id,'fixtures',preview.grade_id,preview.team_id) on conflict do nothing;
  result:=club_selection_private.playhq_import_all(p_club_id,preview.season_id,preview.grade_id,preview.team_id,preview.fixtures);
  update club_selection_private.playhq_jobs set last_result=result,checked_at=now(),last_error=null,due_at=now()+interval '4 hours' where club_id=p_club_id and kind='fixtures' and source_id=preview.grade_id and team_id=preview.team_id;
  return result;
 elsif p_action='import' then
   if not club_selection_private.enabled(p_club_id) then raise exception 'Use season fixture import for Club Batting';end if;
  select * into preview from club_selection_private.playhq_previews where id=(p_data->>'preview_id')::uuid and club_id=p_club_id and generation=conn.generation and created_at>now()-interval '30 minutes';
  if preview.id is null then raise exception 'Preview expired. Load the fixtures again';end if;
  if jsonb_typeof(p_data->'choices') is distinct from 'array' or jsonb_array_length(p_data->'choices') not between 1 and 100 then raise exception 'Choose 1 to 100 fixtures';end if;
  gid:=(p_data->>'group_id')::uuid;
  select name into group_name from public.playing_groups where id=gid and club_id=p_club_id and active;
  if group_name is null then raise exception 'Choose an active club grade';end if;
  if club_selection_private.scoped_selections(p_club_id) and not club_selection_private.selection_edit(p_club_id,jsonb_build_object('grade_group_id',gid,'grade',group_name),me) then raise exception 'Edit access to this Selection Group is required';end if;
  for choice in select * from jsonb_array_elements(p_data->'choices') loop
   select value into row from jsonb_array_elements(preview.fixtures) where value->>'source_match_id'=choice->>'match_id';
   if row is null or coalesce((row->>'requires_review')::boolean,true) then raise exception 'Check this fixture before importing';end if;
   select fixture_id into fid from club_selection_private.playhq_links where club_id=p_club_id and match_id=(choice->>'match_id')::uuid and team_id=preview.team_id;
   if fid is not null then created:=created||jsonb_build_array(fid);continue;end if;
   fid:=coalesce(nullif(choice->>'fixture_id','')::uuid,gen_random_uuid());
   select * into f from club_selection_private.fixtures where id=fid;
   if f.id is not null then
    if f.club_id<>p_club_id or f.revision<>coalesce((choice->>'revision')::int,-1) then raise exception 'Fixture changed. Refresh before linking';end if;
    if f.details->>'grade_group_id' is distinct from gid::text or f.details->>'format' is distinct from row->>'format' or f.details->'days'->0->>'date' is distinct from row->'days'->0->>'date' then raise exception 'Existing fixture grade, format or date differs';end if;
    if exists(select 1 from club_selection_private.playhq_links where fixture_id=fid) then raise exception 'Fixture already linked to another match';end if;
   else
    d:=jsonb_build_object('grade',group_name,'grade_group_id',gid,'competition',coalesce(p_data->>'competition',''),'opposition',row->>'opposition','format',row->>'format','ground',coalesce(row->'days'->0->>'ground',''),'days',(select jsonb_agg(jsonb_build_object('date',x->>'date','start',x->>'time','ground',x->>'ground') order by ord) from jsonb_array_elements(row->'days') with ordinality a(x,ord)), 'brackets',false,'overs',null,'overs_source','default','min_quicks',3,'min_batters',5,'staff','[]'::jsonb,'meeting','','cancelled',coalesce((row->>'cancelled')::boolean,false));
    result:=club_selection_private.api(p_club_id,'save_fixture',jsonb_build_object('id',fid,'revision',0,'details',d,'request_id',gen_random_uuid()));
   end if;
   insert into club_selection_private.playhq_links(fixture_id,club_id,match_id,season_id,grade_id,team_id,source_fixture,pending_fixture) values(fid,p_club_id,(row->>'source_match_id')::uuid,preview.season_id,preview.grade_id,preview.team_id,
    case when f.id is null then row else row||jsonb_build_object('opposition',f.details->>'opposition','cancelled',coalesce((f.details->>'cancelled')::boolean,false),
     'days',(select jsonb_agg(x||jsonb_build_object('date',fd->>'date','time',fd->>'start','ground',coalesce(fd->>'ground',f.details->>'ground')) order by ord) from jsonb_array_elements(row->'days') with ordinality a(x,ord) cross join lateral (select f.details->'days'->(ord::int-1) fd) saved_day)) end,
    case when f.id is not null and (f.details->>'opposition' is distinct from row->>'opposition' or coalesce((f.details->>'cancelled')::boolean,false) is distinct from coalesce((row->>'cancelled')::boolean,false)
     or f.details->'days' is distinct from (select jsonb_agg(jsonb_build_object('date',x->>'date','start',x->>'time','ground',x->>'ground') order by ord) from jsonb_array_elements(row->'days') with ordinality a(x,ord))) then row end);
   insert into club_selection_private.playhq_jobs(club_id,kind,source_id,team_id) values(p_club_id,'fixtures',preview.grade_id,preview.team_id) on conflict do nothing;
   insert into club_selection_private.playhq_jobs(club_id,kind,source_id,team_id,due_at) values(p_club_id,'results',(row->>'source_match_id')::uuid,preview.team_id,club_selection_private.playhq_results_due(fid)) on conflict do nothing;
   created:=created||jsonb_build_array(fid);
  end loop;
  return jsonb_build_object('saved',true,'fixture_ids',created);
 end if;
 raise exception 'Unknown PlayHQ action';
end $function$;

CREATE OR REPLACE FUNCTION club_selection_private.playhq_import_all(c uuid, s uuid, source_grade uuid, team uuid, fixtures_data jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare conn club_selection_private.playhq_connections%rowtype;g public.playing_groups%rowtype;f club_selection_private.fixtures%rowtype;l club_selection_private.playhq_links%rowtype;
 src jsonb;incoming jsonb;previous jsonb;d jsonb;day jsonb;days jsonb;k text;i int;fid uuid;mid uuid;matches uuid[];same_day int;result_due timestamptz;tz text;
 created int:=0;linked int:=0;updated int:=0;unchanged int:=0;attention int:=0;deferred jsonb:='[]';has_picks boolean;first_link boolean;created_in_import boolean;
begin
 if not club_selection_private.fixtures_enabled(c) then raise exception 'Club Selections access required';end if;
 if jsonb_typeof(fixtures_data) is distinct from 'array' or jsonb_array_length(fixtures_data)>1000 or octet_length(fixtures_data::text)>2000000 then raise exception 'Invalid season fixtures';end if;
 perform pg_advisory_xact_lock(hashtextextended(c::text,9200));
 select * into conn from club_selection_private.playhq_connections where club_id=c for update;
 if conn.active_season_id is distinct from s then raise exception 'The selected season changed. Reload season setup';end if;
 select pg.* into g from club_selection_private.playhq_grade_mappings m join public.playing_groups pg on pg.id=m.grade_id and pg.club_id=c and pg.active
 where m.club_id=c and m.season_id=s and m.team_id=team and m.source_grade_id=source_grade;
 if g.id is null then raise exception 'Save this season team in a Selection Group first';end if;
 select timezone into tz from club_selection_private.access where club_id=c;
 for src in select value from jsonb_array_elements(fixtures_data) loop
  -- Date/format are necessary for a board fixture; venue, opponent and provider status are not.
  begin
   mid:=(src->>'source_match_id')::uuid;
   if mid is null or coalesce(src->>'source_team_id',team::text)<>team::text or coalesce(src->>'source_grade_id',source_grade::text)<>source_grade::text then raise exception 'Wrong source team';end if;
   incoming:=club_selection_private.playhq_fixture_details(src);
   if incoming->>'format' is null then raise exception 'Match format is not available yet';end if;
   perform club_selection_private.validate_details(incoming||jsonb_build_object('grade',g.name));
  exception when others then
   deferred:=deferred||jsonb_build_array(jsonb_build_object('match_id',src->>'source_match_id','opposition',src->>'opposition','reason','Waiting for a supported match date and format'));continue;
  end;
  src:=src||jsonb_build_object('requires_review',false);
  select * into l from club_selection_private.playhq_links where club_id=c and match_id=mid and team_id=team for update;
  first_link:=l.fixture_id is null;fid:=l.fixture_id;created_in_import:=false;
  if first_link then
   -- An exact single grade/date/format match reuses a manual fixture. For double
   -- headers, require a unique opponent too; ambiguity never creates a duplicate.
   select count(*) into same_day from jsonb_array_elements(fixtures_data) x where x#>>'{days,0,date}'=src#>>'{days,0,date}' and x->>'format'=src->>'format';
   select array_agg(x.id order by x.id) into matches from club_selection_private.fixtures x
    where x.club_id=c and club_selection_private.fixture_group_id(c,x.details)=g.id and x.details->>'format'=incoming->>'format'
    and x.details#>>'{days,0,date}'=incoming#>>'{days,0,date}'
    and not exists(select 1 from club_selection_private.playhq_links q where q.fixture_id=x.id)
    and (same_day=1 or regexp_replace(lower(x.details->>'opposition'),'[^a-z0-9]','','g')=regexp_replace(lower(incoming->>'opposition'),'[^a-z0-9]','','g'));
   if cardinality(matches)=1 then fid:=matches[1];linked:=linked+1;
   elsif cardinality(matches)>1 or exists(select 1 from club_selection_private.fixtures x where x.club_id=c and club_selection_private.fixture_group_id(c,x.details)=g.id
    and x.details->>'format'=incoming->>'format' and x.details#>>'{days,0,date}'=incoming#>>'{days,0,date}'
    and not exists(select 1 from club_selection_private.playhq_links q where q.fixture_id=x.id)) then
    deferred:=deferred||jsonb_build_array(jsonb_build_object('match_id',mid,'opposition',src->>'opposition','reason','More than one possible existing fixture. Check fixture details'));continue;
   else
    d:=incoming||jsonb_build_object('grade',g.name,'grade_group_id',g.id,'competition','', 'brackets',false,'overs',null,'overs_source','default','min_quicks',3,'min_batters',5,'staff','[]'::jsonb,'meeting','');
    insert into club_selection_private.fixtures(club_id,details,slots,updated_by) values(c,d,(select jsonb_agg(jsonb_build_object('d1',null,'d2',null)) from generate_series(1,11)),conn.updated_by) returning id into fid;
    created:=created+1;created_in_import:=true;
   end if;
  end if;
  select * into f from club_selection_private.fixtures where id=fid and club_id=c for update;
  -- Once a person changes this fixture, a later automatic update must never
  -- make it eligible for deletion or restoration by disconnecting the import.
  if not first_link and f.revision is distinct from l.last_applied_revision then
   update club_selection_private.playhq_links set import_touched=true where fixture_id=fid;
  end if;
  if not first_link and club_selection_private.fixture_group_id(c,f.details) is distinct from g.id then raise exception 'The linked fixture belongs to another grade';end if;
  previous:=case when first_link then f.details else club_selection_private.playhq_fixture_details(l.source_fixture) end;
  d:=f.details;
  -- Preserve later manual overrides. An empty source venue never erases a known venue.
  foreach k in array array['opposition','format','ground','cancelled'] loop
   if (d->k is not distinct from previous->k or nullif(d->>k,'') is null) and not (k in ('opposition','ground') and nullif(incoming->>k,'') is null) then d:=jsonb_set(d,array[k],incoming->k);end if;
  end loop;
  days:='[]';
  for i in 0..jsonb_array_length(incoming->'days')-1 loop
   day:=coalesce(d->'days'->i,'{}');
   foreach k in array array['date','start','ground'] loop
    if (day->k is not distinct from previous->'days'->i->k or nullif(day->>k,'') is null) and not (k in ('start','ground') and nullif(incoming->'days'->i->>k,'') is null) then day:=jsonb_set(day,array[k],incoming->'days'->i->k);end if;
   end loop;
   days:=days||jsonb_build_array(day);
  end loop;
  d:=jsonb_set(d,'{days}',days);
  select exists(select 1 from jsonb_array_elements(f.slots) slot where nullif(slot->>'d1','') is not null or nullif(slot->>'d2','') is not null) into has_picks;
  if first_link then insert into club_selection_private.playhq_links(fixture_id,club_id,match_id,season_id,grade_id,team_id,source_fixture,import_created,original_details,last_applied_revision) values(fid,c,mid,s,source_grade,team,src,created_in_import,f.details,f.revision);end if;
  if d is distinct from f.details and not club_selection_private.fixture_completed(f.details,tz) then
   if f.published is not null or (has_picks and (d->>'format' is distinct from f.details->>'format' or
      (select jsonb_agg(x->>'date') from jsonb_array_elements(d->'days') x) is distinct from (select jsonb_agg(x->>'date') from jsonb_array_elements(f.details->'days') x)))
     or f.scorecard_sync is not null or exists(select 1 from club_selection_private.fixture_result_sources where fixture_id=fid and source_match_id is not null) then
    update club_selection_private.playhq_links set pending_fixture=src where fixture_id=fid;attention:=attention+1;
   else
    perform club_selection_private.validate_details(d);
    update club_selection_private.fixtures set details=d,revision=revision+1,updated_by=conn.updated_by,updated_at=now() where id=fid;
    update club_selection_private.playhq_links set source_fixture=src,pending_fixture=null,last_applied_revision=f.revision+1 where fixture_id=fid;updated:=updated+1;
   end if;
  else
   update club_selection_private.playhq_links set source_fixture=src,pending_fixture=null where fixture_id=fid;unchanged:=unchanged+1;
  end if;
  result_due:=club_selection_private.playhq_results_due(fid);
  insert into club_selection_private.playhq_jobs(club_id,kind,source_id,team_id,due_at) values(c,'results',mid,team,result_due)
   on conflict(club_id,kind,source_id,team_id) do update set due_at=least(club_selection_private.playhq_jobs.due_at,excluded.due_at)
   where src->>'source_status'='FINAL' and club_selection_private.playhq_jobs.checked_at is null and club_selection_private.playhq_jobs.last_error is null
    and coalesce(club_selection_private.playhq_jobs.leased_until,'-infinity')<now();
 end loop;
 insert into club_selection_private.audit(club_id,actor_id,action,detail) values(c,conn.updated_by,'playhq_season_fixtures',jsonb_build_object('grade_id',g.id,'team_id',team,'created',created,'linked',linked,'updated',updated,'attention',attention,'deferred',jsonb_array_length(deferred)));
 return jsonb_build_object('saved',true,'created',created,'linked',linked,'updated',updated,'unchanged',unchanged,'attention',attention,'deferred',deferred);
end $function$;

CREATE OR REPLACE FUNCTION public.playhq_onboarding(p_club_id uuid, p_action text DEFAULT 'context'::text, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare me uuid:=auth.uid();r club_selection_private.playhq_access_requests%rowtype;
 conn club_selection_private.playhq_connections%rowtype;details jsonb;rid uuid;receipt club_selection_private.requests%rowtype;
begin
 if me is null or not club_selection_private.member(p_club_id,me) or not public.is_club_admin(p_club_id) then
  raise exception using errcode='42501',message='Club Admin manages the PlayCricket connection';
 end if;
 perform club_batting_private.ensure_fixture_access(p_club_id);
 if jsonb_typeof(p_data) is distinct from 'object' or octet_length(p_data::text)>5000 then raise exception 'Invalid access request';end if;
 perform pg_advisory_xact_lock(hashtextextended(p_club_id::text,9200));
 select * into r from club_selection_private.playhq_access_requests where club_id=p_club_id;
 select * into conn from club_selection_private.playhq_connections where club_id=p_club_id;
 if p_action='context' then
  return jsonb_build_object('club_name',(select name from public.clubs where id=p_club_id),
   'revision',coalesce(r.revision,0),'requested_at',r.requested_at,
   'request',jsonb_build_object('association',coalesce(r.association,''),'club_url',coalesce(r.club_url,''),
    'contact_name',coalesce(r.contact_name,(select display_name from public.user_profiles where user_id=me),''),
    'contact_email',coalesce(r.contact_email,(select email from auth.users where id=me),''),'contact_role',coalesce(r.contact_role,'')),
   'configured',conn.club_id is not null,'verified',conn.verified_at is not null,
   'connection_version',conn.generation,'organisation_id',conn.organisation_id,'association_id',conn.association_id,
   'polling_enabled',coalesce(conn.polling_enabled,false),'error',conn.last_error,
   'state',case when conn.verified_at is not null then 'connected' when conn.club_id is not null then 'needs_check' when r.requested_at is not null then 'awaiting_key' else 'not_requested' end);
 elsif p_action='configure' then
  rid:=nullif(p_data->>'request_id','')::uuid;if rid is null then raise exception 'Connection request ID required';end if;
  details:=jsonb_build_object('organisation_id',p_data->>'organisation_id','association_id',p_data->>'association_id','authorised',p_data->'authorised');
  select * into receipt from club_selection_private.requests where club_id=p_club_id and user_id=me and request_id=rid;
  if found then
   if receipt.action<>'playhq_connect' or receipt.payload<>details then raise exception 'Connection request ID already used';end if;
   if receipt.result->>'connection_version' is distinct from conn.generation::text then raise exception 'Another connection was saved. Reload before continuing';end if;
   return public.playhq_onboarding(p_club_id);
  end if;
  if p_data->>'connection_version' is distinct from conn.generation::text then raise exception 'The connection changed. Reload before replacing its credentials';end if;
  if p_data->'authorised' is distinct from 'true'::jsonb then raise exception 'Confirm these credentials were issued for your club';end if;
  perform public.playhq_sync_api(p_club_id,'configure',jsonb_build_object(
   'organisation_id',p_data->>'organisation_id','association_id',p_data->>'association_id','api_key',p_data->>'api_key'));
  select * into conn from club_selection_private.playhq_connections where club_id=p_club_id;
  insert into club_selection_private.requests(club_id,user_id,request_id,action,payload,result,created_at)
   values(p_club_id,me,rid,'playhq_connect',details,jsonb_build_object('connection_version',conn.generation),now());
 elsif p_action in ('save_request','mark_requested','clear_requested') then
  -- Repeating the confirmation after an uncertain response does not change its date.
  if p_action='mark_requested' and r.requested_at is not null then return public.playhq_onboarding(p_club_id);end if;
  if coalesce((p_data->>'revision')::integer,-1)<>coalesce(r.revision,0) then raise exception 'The request changed. Reload before saving';end if;
  if p_action='save_request' then
   if r.requested_at is not null then raise exception 'Clear the sent status before changing this request';end if;
   details:=p_data->'request';
   if jsonb_typeof(details) is distinct from 'object' then raise exception 'Enter the club contact details';end if;
   if exists(select 1 from jsonb_object_keys(details) k where k not in ('association','club_url','contact_name','contact_email','contact_role')) then raise exception 'Unexpected request field';end if;
   if length(btrim(coalesce(details->>'association',''))) not between 1 and 160
    or length(btrim(coalesce(details->>'contact_name',''))) not between 1 and 100
    or length(btrim(coalesce(details->>'contact_role',''))) not between 1 and 100
    or length(btrim(coalesce(details->>'contact_email',''))) not between 3 and 254
    or btrim(details->>'contact_email')!~'^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'Enter your association, name, role and email';end if;
   if length(coalesce(details->>'club_url',''))>500 or (coalesce(details->>'club_url','')<>'' and (details->>'club_url')!~'^https://(www\.)?(playhq\.com|play\.cricket\.com\.au)/[^[:space:]]*$') then raise exception 'Use the club’s public PlayHQ or PlayCricket link';end if;
   insert into club_selection_private.playhq_access_requests(club_id,association,club_url,contact_name,contact_email,contact_role,updated_by)
    values(p_club_id,btrim(details->>'association'),coalesce(details->>'club_url',''),btrim(details->>'contact_name'),btrim(details->>'contact_email'),btrim(details->>'contact_role'),me)
    on conflict(club_id) do update set association=excluded.association,club_url=excluded.club_url,contact_name=excluded.contact_name,
     contact_email=excluded.contact_email,contact_role=excluded.contact_role,revision=playhq_access_requests.revision+1,updated_at=now(),updated_by=me;
  elsif p_action='mark_requested' then
   if r.club_id is null then raise exception 'Prepare the request first';end if;
   if p_data->'authorised' is distinct from 'true'::jsonb then raise exception 'Confirm you sent this request on behalf of the club';end if;
   update club_selection_private.playhq_access_requests set requested_at=now(),requested_by=me,revision=revision+1,updated_at=now(),updated_by=me where club_id=p_club_id;
  else
   update club_selection_private.playhq_access_requests set requested_at=null,requested_by=null,revision=revision+1,updated_at=now(),updated_by=me where club_id=p_club_id;
  end if;
 else raise exception 'Unknown access request action';end if;
 return public.playhq_onboarding(p_club_id);
end $function$;
