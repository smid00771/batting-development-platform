-- Deliberately separate from match_review_scorecards, batting records and season totals.
create table club_selection_private.week1_award_entries (
 id uuid primary key default gen_random_uuid(),
 club_id uuid not null references public.clubs(id) on delete cascade,
 fixture_id uuid not null references club_selection_private.fixtures(id) on delete cascade,
 playing_date date not null,
 snapshot_id uuid not null default gen_random_uuid(),
 dates jsonb not null,
 performances jsonb not null default '[]',
 revision integer not null default 1,
 updated_by uuid not null references auth.users(id),
 updated_at timestamptz not null default now(),
 unique(club_id,fixture_id,playing_date)
);
create table club_selection_private.week1_award_requests (
 club_id uuid not null references public.clubs(id) on delete cascade,
 request_id uuid not null,
 actor_id uuid not null references auth.users(id),
 request jsonb not null,
 response jsonb not null,
 created_at timestamptz not null default now(),
 primary key(club_id,request_id)
);
alter table club_selection_private.week1_award_entries enable row level security;
alter table club_selection_private.week1_award_requests enable row level security;
revoke all on club_selection_private.week1_award_entries,club_selection_private.week1_award_requests from public,anon,authenticated,service_role;

create function club_selection_private.week1_award_allowed(c uuid,d jsonb,u uuid) returns boolean
language sql stable set search_path='' as $$
 select u is not null and club_selection_private.member(c,u) and club_selection_private.enabled(c)
 and (public.is_club_admin(c) or club_selection_private.social_preparer_allowed(c,u) or club_selection_private.selection_view(c,d,u))
$$;

-- Known provider results/no-play outcomes always take precedence over scheduled dates.
create function club_selection_private.week1_award_final(c uuid,fid uuid) returns boolean
language sql stable set search_path='' as $$
 select coalesce((f.details->>'cancelled')::boolean,false)
 or coalesce((f.published#>>'{details,cancelled}')::boolean,false)
 or club_selection_private.fixture_no_play(c,fid) is not null
 or exists(select 1 from club_selection_private.playhq_links h where h.club_id=c and h.fixture_id=fid
   and upper(coalesce(h.summary->>'source_status',h.source_fixture->>'source_status','')) in ('COMPLETED','FINAL','FINALISED','FINALIZED','ABANDONED','CANCELLED','CANCELED','BYE','FORFEIT'))
 or exists(select 1 from (
  select distinct on(s.source_match_id) s.scorecard from public.match_review_scorecards s
  where s.club_id=c and (s.source_match_id::text=f.scorecard_sync->>'match_id'
   or exists(select 1 from club_selection_private.fixture_result_sources l where l.club_id=c and l.fixture_id=fid and l.source_match_id=s.source_match_id)
   or exists(select 1 from club_selection_private.playhq_links h where h.club_id=c and h.fixture_id=fid and h.match_id=s.source_match_id))
  order by s.source_match_id,s.created_at desc,s.id desc
 ) latest where latest.scorecard->>'status' in ('completed','abandoned','cancelled','no_play'))
 from club_selection_private.fixtures f where f.club_id=c and f.id=fid
$$;

create function club_selection_private.week1_award_fixtures(c uuid,last_day date) returns jsonb
language sql stable set search_path='' as $$
 with rows as (
  select f.*,coalesce(f.published->'details',f.details) d,a.timezone
  from club_selection_private.fixtures f join club_selection_private.access a on a.club_id=f.club_id where f.club_id=c
 ), eligible as (
  select r.*,ds.dates,ds.first_day,ds.final_day,club_selection_private.week1_award_final(c,r.id) final
  from rows r cross join lateral (
   select jsonb_agg(x->>'date' order by x->>'date') dates,min((x->>'date')::date) first_day,max((x->>'date')::date) final_day
   from jsonb_array_elements(r.d->'days') x
  ) ds
  where r.d->>'format'='long_form' and jsonb_array_length(r.d->'days')=2 and ds.first_day<ds.final_day
   and ds.first_day between last_day-6 and last_day and ds.final_day>last_day
   and ds.first_day<=(now() at time zone coalesce(r.timezone,'Australia/Sydney'))::date
   and club_selection_private.week1_award_allowed(c,r.d,auth.uid())
 )
 select coalesce(jsonb_agg(jsonb_build_object('id',f.id,'grade',f.d->>'grade','grade_id',club_selection_private.fixture_group_id(c,f.d),
  'opposition',f.d->>'opposition','dates',f.dates,'playing_date',f.first_day,'fixture_revision',f.revision,
  'editable',not f.final and (now() at time zone coalesce(f.timezone,'Australia/Sydney'))::date<f.final_day,
  'checked',e.id is not null,'revision',coalesce(e.revision,0),'performances',coalesce(e.performances,'[]'),
  'updated_at',e.updated_at,'selected_ids',coalesce((select jsonb_agg(distinct x->>'d1') from jsonb_array_elements(coalesce(f.published->'slots',case when club_selection_private.selection_view(c,f.d,auth.uid()) then f.slots else '[]'::jsonb end)) x where x->>'d1' is not null),'[]'))
  order by f.d->>'grade',f.id),'[]')
 from eligible f left join club_selection_private.week1_award_entries e on e.club_id=c and e.fixture_id=f.id and e.playing_date=f.first_day and e.dates=f.dates
 where not f.final and (now() at time zone coalesce(f.timezone,'Australia/Sydney'))::date<f.final_day or e.id is not null
$$;

create function club_selection_private.week1_awards_api(c uuid,action text,data jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare me uuid:=auth.uid();last_day date;fid uuid;rid uuid;entry club_selection_private.week1_award_entries%rowtype;
 receipt club_selection_private.week1_award_requests%rowtype;f jsonb;p jsonb;bat jsonb;bowl jsonb;rows jsonb:='[]';r club_selection_private.roster%rowtype;
 player_id uuid;response jsonb;key text;
begin
 if me is null or not club_selection_private.member(c,me) or not club_selection_private.enabled(c) then raise exception 'Current club staff access is required';end if;
 if jsonb_typeof(data) is distinct from 'object' or octet_length(data::text)>50000 then raise exception 'Invalid Week 1 performance request';end if;
 last_day:=(data->>'week_end')::date;if last_day is null then raise exception 'Choose the awards week';end if;
 if action='context' then
  rows:=coalesce((select jsonb_agg(x) from jsonb_array_elements(club_selection_private.week1_award_fixtures(c,last_day)) x where club_selection_private.award_scope_includes(club_selection_private.award_scope(c,data->'award_scope'),(x->>'grade_id')::uuid)),'[]');
  return jsonb_build_object('week_end',last_day,'fixtures',rows,'players',case when jsonb_array_length(rows)=0 then '[]'::jsonb else
   coalesce((select jsonb_agg(jsonb_build_object('id',rp.id,'name',rp.name) order by rp.name,rp.id) from club_selection_private.roster rp where rp.club_id=c and rp.active),'[]') end);
 end if;
 if action<>'save' then raise exception 'Unknown Week 1 performance action';end if;
 fid:=(data->>'fixture_id')::uuid;rid:=(data->>'request_id')::uuid;
 if rid is null or fid is null then raise exception 'Choose a match and save identity';end if;
 if not exists(select 1 from club_selection_private.fixtures f where f.id=fid and f.club_id=c and club_selection_private.week1_award_allowed(c,coalesce(f.published->'details',f.details),me)) then raise exception 'Choose a match in your selection groups';end if;
 perform pg_advisory_xact_lock(hashtextextended(c::text||fid::text,374));
 select * into receipt from club_selection_private.week1_award_requests where club_id=c and request_id=rid;
 if found then
  if receipt.actor_id<>me or receipt.request<>data then raise exception 'Retry the original Week 1 save';end if;
  return receipt.response;
 end if;
 -- Share a row lock with fixture/result reconciliation; never save against changed dates.
 perform 1 from club_selection_private.fixtures where id=fid and club_id=c for update;
 select x into f from jsonb_array_elements(club_selection_private.week1_award_fixtures(c,last_day)) x where x->>'id'=fid::text;
 if f is null or f->>'editable' is distinct from 'true' then raise exception 'This match is no longer awaiting Week 1 figures. Refresh the list';end if;
 if f->'fixture_revision' is distinct from data->'fixture_revision' or f->'dates' is distinct from data->'dates' then raise exception 'Match dates or details changed. Refresh before saving';end if;
 if f->'revision' is distinct from data->'revision' then raise exception 'Someone updated these performances. Refresh before saving';end if;
 if jsonb_typeof(data->'performances') is distinct from 'array' or jsonb_array_length(data->'performances')>30 then raise exception 'Enter up to 30 performances';end if;
 if (select count(distinct (x->>'roster_id',coalesce(x->>'innings','1'))) from jsonb_array_elements(data->'performances') x)<>jsonb_array_length(data->'performances') then raise exception 'Enter each player once per innings, with both figures if needed';end if;
 for p in select * from jsonb_array_elements(data->'performances') loop
  if jsonb_typeof(p) is distinct from 'object' then raise exception 'Check the performance entry';end if;
  select * into r from club_selection_private.roster where id=(p->>'roster_id')::uuid and club_id=c and active;
  if r.id is null then raise exception 'Choose a player from this club’s Playing List';end if;
  if coalesce(p->>'innings','1') not in ('1','2') then raise exception 'Choose innings 1 or 2';end if;
  bat:=null;bowl:=null;
  if p ? 'batting' then
   bat:=p->'batting';
   if jsonb_typeof(bat) is distinct from 'object' or jsonb_typeof(bat->'runs') is distinct from 'number'
    or coalesce(bat->>'runs','')!~'^\d{1,3}$' or jsonb_typeof(bat->'not_out') is distinct from 'boolean' then raise exception 'Enter batting runs and whether the player was not out';end if;
   if bat ? 'balls' and (jsonb_typeof(bat->'balls') is distinct from 'number' or coalesce(bat->>'balls','')!~'^\d{1,4}$' or (bat->>'balls')::int=0 and (bat->>'runs')::int>0) then raise exception 'Check balls faced, or leave it blank';end if;
   bat:=jsonb_build_object('runs',(bat->>'runs')::int,'not_out',(bat->>'not_out')::boolean)||case when bat ? 'balls' then jsonb_build_object('balls',(bat->>'balls')::int) else '{}'::jsonb end;
  end if;
  if p ? 'bowling' then
   bowl:=p->'bowling';
   if jsonb_typeof(bowl) is distinct from 'object' or jsonb_typeof(bowl->'wickets') is distinct from 'number' or coalesce(bowl->>'wickets','')!~'^([0-9]|10)$'
    or jsonb_typeof(bowl->'runs') is distinct from 'number' or coalesce(bowl->>'runs','')!~'^\d{1,3}$' then raise exception 'Enter wickets and runs conceded';end if;
   if bowl ? 'overs' and (jsonb_typeof(bowl->'overs') is distinct from 'string' or coalesce(bowl->>'overs','')!~'^\d{1,3}(\.[0-5])?$' or (bowl->>'overs')::numeric=0 and ((bowl->>'wickets')::int>0 or (bowl->>'runs')::int>0)) then raise exception 'Check overs: for example 12.3 means 12 overs and 3 balls';end if;
   bowl:=jsonb_build_object('wickets',(bowl->>'wickets')::int,'runs',(bowl->>'runs')::int)||case when bowl ? 'overs' then jsonb_build_object('overs',bowl->>'overs') else '{}'::jsonb end;
  end if;
  if bat is null and bowl is null then raise exception 'Enter batting or bowling figures for each player';end if;
  -- Confirmed identity only; never join players by name.
  select case when count(distinct source_player_id)=1 then (array_agg(distinct source_player_id))[1] end into player_id
   from club_selection_private.scorecard_roster_links where club_id=c and roster_id=r.id;
  player_id:=coalesce(player_id,case when r.external_id~'^[0-9a-fA-F]{8}-[0-9a-fA-F-]{27}$' then r.external_id::uuid end,r.id);
  rows:=rows||jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('innings',coalesce(p->>'innings','1')::int,'roster_id',r.id,'player_id',player_id,'name',r.name,'batting',bat,'bowling',bowl)));
 end loop;
 insert into club_selection_private.week1_award_entries(club_id,fixture_id,playing_date,dates,performances,updated_by)
 values(c,fid,(f->>'playing_date')::date,f->'dates',rows,me)
 on conflict(club_id,fixture_id,playing_date) do update set performances=excluded.performances,dates=excluded.dates,snapshot_id=gen_random_uuid(),revision=week1_award_entries.revision+1,updated_by=me,updated_at=now()
 returning * into entry;
 response:=jsonb_build_object('saved',true,'revision',entry.revision,'performances',entry.performances,'updated_at',entry.updated_at);
 insert into club_selection_private.week1_award_requests values(c,rid,me,data,response,now());
 insert into club_selection_private.audit(club_id,actor_id,action,detail) values(c,me,'week1_social_awards',jsonb_build_object('fixture_id',fid,'revision',entry.revision,'performances',rows));
 return response;
end $$;
create function public.club_week1_awards_api(p_club_id uuid,p_action text,p_data jsonb default '{}') returns jsonb
language sql security invoker set search_path='' as $$select club_selection_private.week1_awards_api(p_club_id,p_action,p_data)$$;
revoke all on function public.club_week1_awards_api(uuid,text,jsonb) from public,anon,service_role;
grant execute on function public.club_week1_awards_api(uuid,text,jsonb) to authenticated;

-- Ephemeral awards adapter. No insert into official scorecard/innings tables.
-- A saved first-week snapshot stays in its own week after the final game arrives.
-- The final week uses the downloaded result, never the manual figures as well.
create function club_selection_private.awards_week_cards(c uuid,first_day date,last_day date) returns jsonb
language plpgsql stable set search_path='' as $$
declare cards jsonb:=club_selection_private.team_week_cards(c,first_day,last_day);e record;p jsonb;batters jsonb;bowlers jsonb;our text;their text;card jsonb;innings jsonb;n integer;
begin
 for e in select a.*,coalesce(f.published->'details',f.details) details from club_selection_private.week1_award_entries a
  join club_selection_private.fixtures f on f.id=a.fixture_id and f.club_id=a.club_id
  where a.club_id=c and a.playing_date between first_day and last_day and (a.dates->>1)::date>last_day
   and jsonb_array_length(a.performances)>0 and coalesce(f.published->'details',f.details)->>'format'='long_form'
   and not coalesce((f.details->>'cancelled')::boolean,false) and not coalesce((f.published#>>'{details,cancelled}')::boolean,false)
   and club_selection_private.fixture_no_play(c,f.id) is null
   and a.dates=(select jsonb_agg(x->>'date' order by x->>'date') from jsonb_array_elements(coalesce(f.published->'details',f.details)->'days') x)
 loop
  our:=c::text;their:='opposition';innings:='[]';
  for n in 1..2 loop
  batters:='[]';bowlers:='[]';
  for p in select * from jsonb_array_elements(e.performances) x where coalesce((x->>'innings')::int,1)=n loop
   if p ? 'batting' then batters:=batters||jsonb_build_array(p->'batting'||jsonb_build_object('player_id',p->>'player_id','roster_id',p->>'roster_id','name',p->>'name','status','played','importable',true));end if;
   if p ? 'bowling' then bowlers:=bowlers||jsonb_build_array(p->'bowling'||jsonb_build_object('player_id',p->>'player_id','roster_id',p->>'roster_id','name',p->>'name','team_id',our,'importable',true));end if;
  end loop;
  if jsonb_array_length(batters)>0 or jsonb_array_length(bowlers)>0 then
   innings:=innings||jsonb_build_array(jsonb_build_object('id',e.id::text||':bat:'||n,'number',n,'team_id',our,'complete',false,'batters',batters,'bowlers','[]'::jsonb),jsonb_build_object('id',e.id::text||':bowl:'||n,'number',n,'team_id',their,'complete',false,'batters','[]'::jsonb,'bowlers',bowlers,'bowling_available',true));
  end if;
  end loop;
  card:=jsonb_build_object('schema_version',2,'provider','manual_social_awards','status','in_progress','award_provisional',true,'award_manual',true,
   'match_id',e.fixture_id,'format_key','long_form','grade',e.details->>'grade','dates',e.dates,
   'teams',jsonb_build_array(jsonb_build_object('id',our,'name',(select name from public.clubs where id=c)),jsonb_build_object('id',their,'name',e.details->>'opposition')),
   'innings',innings);
  -- Never confuse different fixtures in the same grade/day.
  cards:=coalesce((select jsonb_agg(x) from jsonb_array_elements(cards) x where not coalesce((x->>'fixture_id'=e.fixture_id::text
   or x#>>'{scorecard,match_id}' in (select l.source_match_id::text from club_selection_private.fixture_result_sources l where l.club_id=c and l.fixture_id=e.fixture_id union all select h.match_id::text from club_selection_private.playhq_links h where h.club_id=c and h.fixture_id=e.fixture_id union all select f.scorecard_sync->>'match_id' from club_selection_private.fixtures f where f.club_id=c and f.id=e.fixture_id)),false)),'[]');
  cards:=cards||jsonb_build_array(jsonb_build_object('snapshot_id',e.snapshot_id,'fixture_id',e.fixture_id,'our_team',our,'scorecard',card));
 end loop;
 return cards;
end $$;

-- Patch only the awards consumers, keeping shared/official result readers untouched.
do $patch$
declare target regprocedure;definition text;original text;acl aclitem[];old_text text;new_text text;
begin
 foreach target in array array['club_selection_private.team_week_api(uuid,text,jsonb)'::regprocedure,
  'club_selection_private.player_week_api(uuid,text,jsonb)'::regprocedure,'club_selection_private.social_awards_api(uuid,text,jsonb)'::regprocedure,
  'club_selection_private.social_award_scores_current(uuid,uuid,jsonb)'::regprocedure] loop
  select pg_get_functiondef(target),proacl into definition,acl from pg_proc where oid=target;
  if position('club_selection_private.team_week_cards(' in definition)=0 then raise exception 'Expected award score source missing: %',target;end if;
  execute replace(definition,'club_selection_private.team_week_cards(','club_selection_private.awards_week_cards(');
  assert (select proacl is not distinct from acl from pg_proc where oid=target),'Award grants retained';
 end loop;
 target:='club_selection_private.award_scorecards(uuid,jsonb,boolean)'::regprocedure;
 definition:=pg_get_functiondef(target);
 old_text:=$o$card:=wrapped->'scorecard';$o$;
 new_text:=$n$card:=wrapped->'scorecard';
  if card->>'award_manual'='true' then
   out_cards:=out_cards||jsonb_build_array(wrapped||jsonb_build_object('provisional_available',false));continue;
  end if;$n$;
 if position(old_text in definition)=0 then raise exception 'Expected Day 1 adapter missing';end if;
 execute replace(definition,old_text,new_text);
 target:='club_selection_private.social_award_candidates(jsonb)'::regprocedure;
 definition:=pg_get_functiondef(target);
 definition:=replace(definition,'jsonb_build_object(''provisional'',true)','(jsonb_build_object(''provisional'',true)||case when card->>''award_manual''=''true'' then ''{"manual":true}''::jsonb else ''{}''::jsonb end)');
 old_text:=$o$'innings',card->'innings') item from matches$o$;
 if position(old_text in definition)=0 then raise exception 'Expected results candidate missing';end if;
 execute replace(definition,old_text,old_text||' where card->>''award_manual'' is distinct from ''true''');
end $patch$;
revoke all on function club_selection_private.week1_award_allowed(uuid,jsonb,uuid),club_selection_private.week1_award_final(uuid,uuid),club_selection_private.week1_award_fixtures(uuid,date),club_selection_private.awards_week_cards(uuid,date,date),club_selection_private.week1_awards_api(uuid,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function club_selection_private.week1_awards_api(uuid,text,jsonb) to authenticated;
