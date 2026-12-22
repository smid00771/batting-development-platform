-- Minimal isolated Postgres schema; no network or customer records.
create schema auth;
create schema club_selection_private;
create schema club_batting_private;
create role anon;create role authenticated;create role service_role;
create function auth.uid() returns uuid language sql as $$select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
create table auth.users(id uuid primary key);
create table public.clubs(id uuid primary key,name text);
create table public.test_members(club_id uuid,user_id uuid,role text,grade uuid);
create table club_selection_private.access(club_id uuid primary key,timezone text);
create table club_selection_private.fixtures(id uuid primary key,club_id uuid,details jsonb,slots jsonb default '[]',published jsonb,revision int default 1,scorecard_sync jsonb);
create table club_selection_private.roster(id uuid primary key,club_id uuid,name text,external_id text,active boolean default true);
create table club_selection_private.audit(club_id uuid,actor_id uuid,action text,detail jsonb);
create table club_selection_private.playhq_links(club_id uuid,fixture_id uuid,match_id uuid,summary jsonb,source_fixture jsonb);
create table club_selection_private.fixture_result_sources(club_id uuid,fixture_id uuid,source_match_id uuid,no_play text);
create table public.match_review_scorecards(id uuid primary key,club_id uuid,source_match_id uuid,created_at timestamptz default now(),scorecard jsonb);
create table public.match_review_score_links(club_id uuid,snapshot_id uuid,source_match_id uuid,source_innings_id uuid);
create table club_selection_private.team_week_sources(club_id uuid,source_match_id uuid,team_id uuid);
create table club_selection_private.scorecard_roster_links(club_id uuid,roster_id uuid,source_player_id uuid);
create function club_selection_private.member(c uuid,u uuid) returns boolean language sql as $$select exists(select 1 from public.test_members where club_id=c and user_id=u)$$;
create function club_selection_private.enabled(c uuid) returns boolean language sql as $$select exists(select 1 from club_selection_private.access where club_id=c)$$;
create function public.is_club_admin(c uuid) returns boolean language sql as $$select exists(select 1 from public.test_members where club_id=c and user_id=auth.uid() and role='admin')$$;
create function club_selection_private.social_preparer_allowed(c uuid,u uuid) returns boolean language sql as $$select exists(select 1 from public.test_members where club_id=c and user_id=u and role in ('admin','social'))$$;
create function club_selection_private.selection_view(c uuid,d jsonb,u uuid) returns boolean language sql as $$select exists(select 1 from public.test_members where club_id=c and user_id=u and role='selector' and grade::text=d->>'grade_group_id')$$;
create function club_selection_private.fixture_no_play(c uuid,f uuid) returns text language sql as $$select no_play from club_selection_private.fixture_result_sources where club_id=c and fixture_id=f$$;
create function club_selection_private.fixture_group_id(c uuid,d jsonb) returns uuid language sql as $$select (d->>'grade_group_id')::uuid$$;
create function club_selection_private.award_card_grade(c uuid,x jsonb) returns uuid language sql as $$select (details->>'grade_group_id')::uuid from club_selection_private.fixtures where club_id=c and id::text=x->>'fixture_id'$$;
create function club_selection_private.award_scope(c uuid,v jsonb) returns jsonb language sql as $$select coalesce(v,'{"mode":"all"}'::jsonb)$$;
create function club_selection_private.award_scope_includes(s jsonb,g uuid) returns boolean language sql as $$select s->>'mode'='all' or s->'grade_ids' ? g::text$$;
create function club_batting_private.scorecard_club_team(c uuid,s jsonb) returns text language sql as $$select s#>>'{teams,0,id}'$$;
grant usage on schema club_selection_private to authenticated;

CREATE OR REPLACE FUNCTION club_selection_private.team_week_cards(c uuid, first_day date, last_day date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select coalesce(jsonb_agg(jsonb_build_object('snapshot_id',s.id,'scorecard',s.scorecard,'our_team',coalesce(t.team_id::text,confirmed.team_id,club_batting_private.scorecard_club_team(c,s.scorecard))) order by s.scorecard->>'grade',s.source_match_id),'[]')
 from (select distinct on(source_match_id) * from public.match_review_scorecards where club_id=c order by source_match_id,created_at desc,id desc) s
 left join club_selection_private.team_week_sources t on t.club_id=c and t.source_match_id=s.source_match_id
 left join lateral (
  select case when count(distinct i->>'team_id')=1 then min(i->>'team_id') end team_id
  from public.match_review_score_links l join public.match_review_scorecards original on original.id=l.snapshot_id and original.club_id=c
  cross join lateral jsonb_array_elements(original.scorecard->'innings') i
  where l.club_id=c and l.source_match_id=s.source_match_id and i->>'id'=l.source_innings_id::text
 ) confirmed on true
 where (select max(d) from jsonb_array_elements_text(s.scorecard->'dates') d) between first_day::text and last_day::text
 or (s.scorecard->>'status'='in_progress' and s.scorecard->>'format_key'='long_form' and jsonb_array_length(s.scorecard->'dates')=2 and s.scorecard#>>'{dates,0}' between first_day::text and last_day::text)
$function$
;

CREATE OR REPLACE FUNCTION club_selection_private.award_scorecards(c uuid, cards jsonb, include_provisional boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare wrapped jsonb;card jsonb;inning jsonb;person jsonb;out_cards jsonb:='[]';innings jsonb;batters jsonb;bowlers jsonb;eligible boolean;today date;tz text;
begin
 select coalesce(timezone,'Australia/Sydney') into tz from club_selection_private.access where club_id=c;
 today:=(now() at time zone coalesce(tz,'Australia/Sydney'))::date;
 for wrapped in select * from jsonb_array_elements(coalesce(cards,'[]')) loop
  card:=wrapped->'scorecard';
  eligible:=coalesce(card->>'status'='in_progress' and card->>'format_key'='long_form' and jsonb_array_length(card->'dates')=2
   and (card->'dates'->>0)::date<=today and ((card->'dates'->>0)::date<today or card->>'source_status'='STUMPS')
   and exists(select 1 from jsonb_array_elements(card->'innings') i where jsonb_array_length(coalesce(i->'batters','[]'))>0 or jsonb_array_length(coalesce(i->'bowlers','[]'))>0),false);
  if include_provisional and eligible then
   innings:='[]';
   for inning in select * from jsonb_array_elements(card->'innings') loop
    batters:='[]';bowlers:='[]';
    for person in select * from jsonb_array_elements(coalesce(inning->'batters','[]')) loop
     person:=person||jsonb_build_object('importable',coalesce(nullif(person->>'player_id','') is not null and nullif(person->>'name','') is not null and
      (person->>'status'='did_not_bat' or person->>'status'='played' and coalesce(person->>'runs','')~'^\d{1,4}$' and jsonb_typeof(person->'not_out')='boolean' and coalesce((person->>'figures_valid')::boolean,person->>'importable'='true' or lower(regexp_replace(coalesce(person->>'dismissal',''),'[^a-zA-Z]','','g')) in ('notout','retirednotout','retiredhurt','out','bowled','caught','caughtandbowled','lbw','runout','stumped','hitwicket','retiredout','obstructingthefield','timedout','hittheballtwice','handledtheball'))),false));
     batters:=batters||jsonb_build_array(person);
    end loop;
    for person in select * from jsonb_array_elements(coalesce(inning->'bowlers','[]')) loop
     person:=person||jsonb_build_object('importable',coalesce(nullif(person->>'player_id','') is not null and nullif(person->>'name','') is not null and coalesce(person->>'runs','')~'^\d{1,4}$' and coalesce(person->>'wickets','')~'^([0-9]|10)$',false));
     bowlers:=bowlers||jsonb_build_array(person);
    end loop;
    innings:=innings||jsonb_build_array(inning||jsonb_build_object('batters',batters,'bowlers',bowlers));
   end loop;
   card:=card||jsonb_build_object('innings',innings,'award_provisional',true);
  else card:=card-'award_provisional';end if;
  out_cards:=out_cards||jsonb_build_array(wrapped||jsonb_build_object('scorecard',card,'provisional_available',eligible));
 end loop;
 return out_cards;
end $function$
;

CREATE OR REPLACE FUNCTION club_selection_private.team_week_candidates(cards jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
 with source as (
  select x->>'snapshot_id' snapshot_id,x->>'our_team' team_id,x->'scorecard' card from jsonb_array_elements(cards) x
  where x->>'our_team' is not null and (x->'scorecard'->>'status'='completed' or x#>>'{scorecard,award_provisional}'='true') and x->'scorecard'->>'schema_version'='2'
   and (x#>>'{scorecard,award_provisional}'='true' or not exists(select 1 from jsonb_array_elements(x->'scorecard'->'innings') i where i->>'complete' is distinct from 'true'))
 ), stats as (
  select s.*,b->>'player_id' player_id,b->>'name' name,'bat' kind,i->>'number' innings,b stat
  from source s cross join lateral jsonb_array_elements(card->'innings') i cross join lateral jsonb_array_elements(i->'batters') b
  where i->>'team_id'=s.team_id and b->>'importable'='true' and b->>'status'='played'
  union all
  select s.*,b->>'player_id',b->>'name','bowl',i->>'number',b
  from source s cross join lateral jsonb_array_elements(card->'innings') i cross join lateral jsonb_array_elements(coalesce(i->'bowlers','[]')) b
  where i->>'team_id'<>s.team_id and b->>'team_id'=s.team_id and b->>'importable'='true'
 ), players as (
  select bool_or(coalesce(card->>'award_provisional'='true',false)) provisional,snapshot_id,team_id,card->>'match_id' match_id,card->>'grade' grade,card->>'url' url,player_id,min(name) name,
   coalesce(jsonb_agg(stat order by innings::integer) filter(where kind='bat'),'[]') batting,
   coalesce(jsonb_agg(stat order by innings::integer) filter(where kind='bowl'),'[]') bowling,
   coalesce(sum((stat->>'runs')::integer) filter(where kind='bat'),0) runs,
   coalesce(sum((stat->>'wickets')::integer) filter(where kind='bowl'),0) wickets,
   coalesce(sum((stat->>'runs')::integer) filter(where kind='bowl'),0) conceded
  from stats group by snapshot_id,team_id,card->>'match_id',card->>'grade',card->>'url',player_id
 ) select coalesce(jsonb_agg((to_jsonb(p)-'provisional')||case when p.provisional then jsonb_build_object('provisional',true) else '{}'::jsonb end||jsonb_build_object('key',snapshot_id||':'||team_id||':'||player_id) order by grade,name,player_id),'[]') from players p where runs>0 or wickets>0 or jsonb_array_length(bowling)>0
$function$
;

CREATE OR REPLACE FUNCTION club_selection_private.player_week_performances(cards jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
 with source as (
  select x->>'snapshot_id' snapshot_id,x->>'our_team' team_id,x->'scorecard' card from jsonb_array_elements(cards) x
  where x->>'our_team' is not null and (x->'scorecard'->>'status'='completed' or x#>>'{scorecard,award_provisional}'='true') and x->'scorecard'->>'schema_version'='2'
   and (x#>>'{scorecard,award_provisional}'='true' or not exists(select 1 from jsonb_array_elements(x->'scorecard'->'innings') i where i->>'complete' is distinct from 'true'))
 ), stats as (
  select s.*,b->>'player_id' player_id,b->>'name' name,'bat' kind,i->>'number' innings,b stat
  from source s cross join lateral jsonb_array_elements(card->'innings') i cross join lateral jsonb_array_elements(i->'batters') b
  where i->>'team_id'=s.team_id and b->>'importable'='true' and b->>'status'='played'
  union all
  select s.*,b->>'player_id',b->>'name','bowl',i->>'number',b
  from source s cross join lateral jsonb_array_elements(card->'innings') i cross join lateral jsonb_array_elements(coalesce(i->'bowlers','[]')) b
  where i->>'team_id'<>s.team_id and b->>'team_id'=s.team_id and b->>'importable'='true'
 ), players as (
  select bool_or(coalesce(card->>'award_provisional'='true',false)) provisional,snapshot_id,team_id,card->>'match_id' match_id,card->>'grade' grade,card->>'url' url,player_id,min(name) name,
   coalesce(jsonb_agg(stat order by innings::integer) filter(where kind='bat'),'[]') batting,
   coalesce(jsonb_agg(stat order by innings::integer) filter(where kind='bowl'),'[]') bowling,
   coalesce(sum((stat->>'runs')::integer) filter(where kind='bat'),0) runs,
   coalesce(sum((stat->>'wickets')::integer) filter(where kind='bowl'),0) wickets,
   coalesce(sum((stat->>'runs')::integer) filter(where kind='bowl'),0) conceded
  from stats group by snapshot_id,team_id,card->>'match_id',card->>'grade',card->>'url',player_id
 ) select coalesce(jsonb_agg((to_jsonb(p)-'provisional')||case when p.provisional then jsonb_build_object('provisional',true) else '{}'::jsonb end||jsonb_build_object('key',snapshot_id||':'||team_id||':'||player_id) order by grade,name,player_id),'[]') from players p where jsonb_array_length(batting)>0 or jsonb_array_length(bowling)>0
$function$
;

CREATE OR REPLACE FUNCTION club_selection_private.social_award_candidates(cards jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
 with matches as (
  select x->>'snapshot_id' snapshot_id,x->>'our_team' our_team,x->'scorecard' card
  from jsonb_array_elements(cards) x where x->>'our_team' is not null and x#>>'{scorecard,schema_version}'='2'
   and (x#>>'{scorecard,status}'='completed' or x#>>'{scorecard,award_provisional}'='true')
   and (x#>>'{scorecard,award_provisional}'='true' or not exists(select 1 from jsonb_array_elements(x#>'{scorecard,innings}') i where i->>'complete' is distinct from 'true'))
 ), performances as (
  select m.*, 'century' kind,i->>'id' innings_id,i->>'number' innings_number,b stat
  from matches m cross join lateral jsonb_array_elements(card->'innings') i cross join lateral jsonb_array_elements(i->'batters') b
  where i->>'team_id'=our_team and b->>'importable'='true' and b->>'status'='played' and (b->>'runs')::integer>=100
  union all
  select m.*,'five_wickets',i->>'id',i->>'number',b
  from matches m cross join lateral jsonb_array_elements(card->'innings') i cross join lateral jsonb_array_elements(coalesce(i->'bowlers','[]')) b
  where i->>'team_id'<>our_team and b->>'team_id'=our_team and b->>'importable'='true' and (b->>'wickets')::integer>=5
 ), items as (
  select (case when card->>'award_provisional'='true' then jsonb_build_object('provisional',true) else '{}'::jsonb end)||jsonb_build_object('key',(card->>'match_id')||':results','kind','results','snapshot_id',snapshot_id,'match_id',card->>'match_id',
   'grade',card->>'grade','dates',card->'dates','result',card->>'result','our_team',our_team,'teams',card->'teams','innings',card->'innings') item from matches
  union all
  select (case when card->>'award_provisional'='true' then jsonb_build_object('provisional',true) else '{}'::jsonb end)||jsonb_build_object('key',(card->>'match_id')||':'||kind||':'||innings_id||':'||(stat->>'player_id'),'kind',kind,'snapshot_id',snapshot_id,
   'match_id',card->>'match_id','grade',card->>'grade','dates',card->'dates','player_id',stat->>'player_id','name',stat->>'name',
   'innings_id',innings_id,'innings_number',innings_number,'stat',stat,'opposition',(select t->>'name' from jsonb_array_elements(card->'teams') t where t->>'id'<>our_team limit 1)) from performances
 ) select coalesce(jsonb_agg(item||jsonb_build_object('signature',md5((item-'snapshot_id')::text)) order by item->>'grade',item->>'name',item->>'key'),'[]') from items
$function$
;

CREATE OR REPLACE FUNCTION club_selection_private.award_scope_cards(c uuid, cards jsonb, scope jsonb)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select case when coalesce(scope->>'mode','all')='all' then cards else
 coalesce((select jsonb_agg(x order by n) from jsonb_array_elements(cards) with ordinality a(x,n)
  where club_selection_private.award_scope_includes(scope,club_selection_private.award_card_grade(c,x))),'[]') end
$function$
;
create function club_selection_private.team_week_api(c uuid,a text,d jsonb) returns jsonb language sql as $$select club_selection_private.team_week_cards(c,(d->>'week_end')::date-6,(d->>'week_end')::date)$$;
create function club_selection_private.player_week_api(c uuid,a text,d jsonb) returns jsonb language sql as $$select club_selection_private.team_week_cards(c,(d->>'week_end')::date-6,(d->>'week_end')::date)$$;
create function club_selection_private.social_awards_api(c uuid,a text,d jsonb) returns jsonb language sql as $$select club_selection_private.team_week_cards(c,(d->>'week_end')::date-6,(d->>'week_end')::date)$$;
create function club_selection_private.social_award_scores_current(c uuid,eid uuid,cards jsonb) returns boolean language sql as $$select club_selection_private.team_week_cards(c,current_date-6,current_date) is not null$$;
