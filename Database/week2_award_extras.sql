-- Weekly awards only. Official scorecards and milestone/result awards stay unchanged.
create table club_selection_private.week2_award_checks (
 club_id uuid not null references public.clubs(id) on delete cascade,
 fixture_id uuid not null references club_selection_private.fixtures(id) on delete cascade,
 source_token text not null,
 choices jsonb not null default '[]',
 revision integer not null default 1,
 updated_by uuid not null references auth.users(id),
 updated_at timestamptz not null default now(),
 primary key(club_id,fixture_id)
);
alter table club_selection_private.week2_award_checks enable row level security;
revoke all on club_selection_private.week2_award_checks from public,anon,authenticated,service_role;

create function club_selection_private.week2_award_plan(c uuid,w jsonb,first_day date,last_day date) returns jsonb
language plpgsql stable set search_path='' as $$
declare card jsonb:=w->'scorecard';f record;e record;check_row record;ds jsonb;fid uuid;fids uuid[];notes jsonb:='[]';links jsonb;roster_links jsonb;
 token text;rows jsonb:='[]';innings jsonb:='[]';i jsonb;b jsonb;n jsonb;base jsonb;choice jsonb;delta jsonb;out_rows jsonb;
 kind text;field text;k text;reason text;state text;bn int:=0;wn int:=0;inum int;matches int;rids uuid[];run int;wk int;balls int;prior_balls int;
begin
 select jsonb_agg(d order by d) into ds from jsonb_array_elements_text(card->'dates') d;
 if card->>'award_week2'='true' then return null;end if;
 if card->>'status' is distinct from 'completed' or card->>'format_key' is distinct from 'long_form'
  or jsonb_array_length(ds)<>2 or not ((ds->>0)::date<first_day and (ds->>1)::date between first_day and last_day)
  or w->>'our_team' is null then return null;end if;
 select array_agg(distinct x.id) into fids from club_selection_private.fixtures x where x.club_id=c and
  (x.id::text=w->>'fixture_id' or x.scorecard_sync->>'match_id'=card->>'match_id'
   or exists(select 1 from club_selection_private.fixture_result_sources l where l.club_id=c and l.fixture_id=x.id and l.source_match_id::text=card->>'match_id')
   or exists(select 1 from club_selection_private.playhq_links l where l.club_id=c and l.fixture_id=x.id and l.match_id::text=card->>'match_id'));
 if cardinality(fids)=1 then fid:=fids[1];end if;
 select x.*,coalesce(x.published->'details',x.details) d into f from club_selection_private.fixtures x where x.id=fid and x.club_id=c;
 select * into e from club_selection_private.week1_award_entries where club_id=c and fixture_id=fid and dates=ds;
 notes:=coalesce(e.performances,'[]');
 -- Identity links are included in freshness, so relinking cannot reuse an old check.
 select coalesce(jsonb_agg(jsonb_build_array(l.source_player_id,l.roster_id) order by l.source_player_id,l.roster_id),'[]') into links
 from club_selection_private.scorecard_roster_links l where l.club_id=c and exists(select 1 from jsonb_array_elements(card->'innings') x,
  jsonb_array_elements(coalesce(x->'batters','[]')||coalesce(x->'bowlers','[]')) p where p->>'player_id'=l.source_player_id::text);
 select coalesce(jsonb_agg(jsonb_build_array(r.id,r.external_id) order by r.id),'[]') into roster_links from club_selection_private.roster r where r.club_id=c and (exists(select 1 from jsonb_array_elements(notes) note_item where note_item->>'roster_id'=r.id::text) or exists(select 1 from jsonb_array_elements(card->'innings') x,jsonb_array_elements(coalesce(x->'batters','[]')||coalesce(x->'bowlers','[]')) p where p->>'player_id' in (r.id::text,r.external_id)));
 token:=md5(jsonb_build_array(w-'provisional_available',ds,fid,f.revision,f.d,e.snapshot_id,notes,links,roster_links)::text);
 select * into check_row from club_selection_private.week2_award_checks where club_id=c and fixture_id=fid;
 for i in select value from jsonb_array_elements(card->'innings') with ordinality a(value,ord) order by coalesce((value->>'number')::int,ord::int),ord loop
  if i->>'team_id'=w->>'our_team' then kind:='batting';field:='batters';bn:=bn+1;inum:=bn;else kind:='bowling';field:='bowlers';wn:=wn+1;inum:=wn;end if;
  out_rows:='[]';
  for b in select * from jsonb_array_elements(coalesce(i->field,'[]')) loop
   if b->>'importable' is distinct from 'true' or (kind='batting' and b->>'status' is distinct from 'played')
    or (kind='bowling' and b->>'team_id' is distinct from w->>'our_team') then continue;end if;
   k:=kind||':'||inum||':'||coalesce(b->>'player_id','');base:=null;delta:=null;choice:=null;reason:='Week 1 figures were not recorded';state:='pending';
   select array_agg(distinct roster_id) into rids from club_selection_private.scorecard_roster_links where club_id=c and source_player_id::text=b->>'player_id';
   if cardinality(rids) is null then
    select array_agg(distinct id) into rids from club_selection_private.roster where club_id=c and (id::text=b->>'player_id' or external_id=b->>'player_id');
   end if;
   select count(*),jsonb_agg(x) into matches,n from jsonb_array_elements(notes) x where coalesce((x->>'innings')::int,1)=inum and x ? kind
    and (cardinality(rids)=1 and x->>'roster_id'=rids[1]::text or cardinality(rids) is null and x->>'player_id'=b->>'player_id');
   if matches=1 then base:=n->0->kind;end if;
   if base is not null then
    run:=(b->>'runs')::int-(base->>'runs')::int;wk:=case when kind='bowling' then (b->>'wickets')::int-(base->>'wickets')::int else 0 end;
    if run>=0 and wk>=0 and (kind='bowling' or base->>'not_out'='true' or run=0) then
     delta:=jsonb_build_object('runs',run);state:='automatic';reason:=null;
     if kind='batting' then delta:=delta||jsonb_build_object('not_out',b->'not_out');else delta:=delta||jsonb_build_object('wickets',wk);end if;
     balls:=null;prior_balls:=null;
     if kind='batting' then
      if b->>'balls'~'^\d+$' and base->>'balls'~'^\d+$' then balls:=(b->>'balls')::int;prior_balls:=(base->>'balls')::int;end if;
     else
      if b->>'overs'~'^\d+(\.[0-5])?$' and base->>'overs'~'^\d+(\.[0-5])?$' then
       balls:=split_part(b->>'overs','.',1)::int*6+coalesce(nullif(split_part(b->>'overs','.',2),'')::int,0);
       prior_balls:=split_part(base->>'overs','.',1)::int*6+coalesce(nullif(split_part(base->>'overs','.',2),'')::int,0);
      end if;
     end if;
     if balls>=prior_balls and (balls>prior_balls or run=0 and wk=0) then
      if kind='batting' then delta:=delta||jsonb_build_object('balls',balls-prior_balls);
      else delta:=delta||jsonb_build_object('overs',((balls-prior_balls)/6)::text||case when (balls-prior_balls)%6>0 then '.'||((balls-prior_balls)%6)::text else '' end);end if;
     end if;
    else reason:='Week 1 and final figures differ — check Week 2 only';end if;
   end if;
   if delta is null and coalesce((b->>'runs')::int,0)=0 and (kind='batting' or coalesce((b->>'wickets')::int,0)=0) then
    delta:=jsonb_build_object('runs',0)||case when kind='bowling' then '{"wickets":0}'::jsonb else jsonb_build_object('not_out',b->'not_out') end;state:='automatic';reason:=null;
   end if;
   if fid is null then delta:=null;state:='pending';reason:='Link this scorecard to its fixture in Fixture details';end if;
   if check_row.source_token=token then select x into choice from jsonb_array_elements(check_row.choices) x where x->>'key'=k;end if;
   if choice is not null then delta:=choice->'figures';state:='checked';reason:=null;end if;
   rows:=rows||jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('key',k,'player_id',b->>'player_id','name',b->>'name','innings',inum,'kind',kind,
    'final',b,'week1',base,'week2',delta,'status',state,'reason',reason)));
   -- Never include an unchecked whole-match figure, even with provisional awards enabled.
   if delta is not null and ((delta->>'runs')::int>0 or coalesce((delta->>'wickets')::int,0)>0) then
    out_rows:=out_rows||jsonb_build_array(jsonb_strip_nulls(jsonb_build_object('player_id',b->>'player_id','name',b->>'name','team_id',b->>'team_id','status','played','importable',true))||delta);
   end if;
  end loop;
  innings:=innings||jsonb_build_array(i||jsonb_build_object('batters',case when kind='batting' then out_rows else '[]'::jsonb end,'bowlers',case when kind='bowling' then out_rows else '[]'::jsonb end));
 end loop;
 return jsonb_build_object('id',card->>'match_id','fixture_id',fid,'grade',coalesce(f.d->>'grade',card->>'grade'),'opposition',f.d->>'opposition','dates',ds,
  'source_token',token,'revision',coalesce(check_row.revision,0),'editable',fid is not null,'rows',rows,
  'card',w||jsonb_build_object('snapshot_id',md5(token||coalesce(check_row.revision,0)::text)::uuid,'scorecard',card||jsonb_build_object('award_week2',true,'innings',innings)));
end $$;

create function club_selection_private.weekly_extra_cards(c uuid,cards jsonb,first_day date,last_day date) returns jsonb
language plpgsql stable set search_path='' as $$
declare w jsonb;p jsonb;result jsonb:='[]';begin
 for w in select * from jsonb_array_elements(cards) loop
  p:=club_selection_private.week2_award_plan(c,w,first_day,last_day);
  result:=result||jsonb_build_array(coalesce(p->'card',w));
 end loop;return result;end $$;
create function club_selection_private.weekly_extra_week_cards(c uuid,first_day date,last_day date) returns jsonb
language sql stable set search_path='' as $$select club_selection_private.weekly_extra_cards(c,club_selection_private.awards_week_cards(c,first_day,last_day),first_day,last_day)$$;

create function club_selection_private.week2_awards_api(c uuid,action text,data jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare me uuid:=auth.uid();last_day date;cards jsonb;w jsonb;p jsonb;plans jsonb:='[]';r jsonb;v jsonb;fig jsonb;choices jsonb:='[]';fid uuid;rid uuid;
 receipt club_selection_private.week1_award_requests%rowtype;saved club_selection_private.week2_award_checks%rowtype;response jsonb;
begin
 if me is null or not club_selection_private.member(c,me) or not club_selection_private.enabled(c) then raise exception 'Current club staff access is required';end if;
 if jsonb_typeof(data) is distinct from 'object' or octet_length(data::text)>50000 then raise exception 'Invalid Week 2 check';end if;
 last_day:=(data->>'week_end')::date;if last_day is null then raise exception 'Choose the awards week';end if;
 if action='save' then
  fid:=(data->>'fixture_id')::uuid;rid:=(data->>'request_id')::uuid;
  if rid is null or fid is null or not exists(select 1 from club_selection_private.fixtures f where f.club_id=c and f.id=fid and club_selection_private.week1_award_allowed(c,coalesce(f.published->'details',f.details),me)) then raise exception 'Choose a match in your selection groups';end if;
  perform pg_advisory_xact_lock(hashtextextended(c::text||fid::text,375));
  select * into receipt from club_selection_private.week1_award_requests where club_id=c and request_id=rid;
  if found then if receipt.actor_id<>me or receipt.request<>(data||'{"action":"week2_save"}'::jsonb) then raise exception 'Retry the original Week 2 check';end if;return receipt.response;end if;
  perform 1 from club_selection_private.fixtures where club_id=c and id=fid for update;
 end if;
 cards:=club_selection_private.award_scope_cards(c,club_selection_private.awards_week_cards(c,last_day-6,last_day),club_selection_private.award_scope(c,data->'award_scope'));
 for w in select * from jsonb_array_elements(cards) loop
  p:=club_selection_private.week2_award_plan(c,w,last_day-6,last_day);if p is null then continue;end if;
  if not (p->>'fixture_id' is not null and exists(select 1 from club_selection_private.fixtures f where f.club_id=c and f.id::text=p->>'fixture_id' and club_selection_private.week1_award_allowed(c,coalesce(f.published->'details',f.details),me))
   or p->>'fixture_id' is null and (public.is_club_admin(c) or club_selection_private.social_preparer_allowed(c,me))) then continue;end if;
  plans:=plans||jsonb_build_array(p-'card');
 end loop;
 if action='context' then return jsonb_build_object('fixtures',plans);end if;
 if action<>'save' then raise exception 'Unknown Week 2 action';end if;
 select x into p from jsonb_array_elements(plans) x where x->>'fixture_id'=fid::text and x->>'id'=data->>'match_id';
 if p is null or p->>'editable'<>'true' then raise exception 'This match changed. Refresh the checks';end if;
 if p->'revision' is distinct from data->'revision' or p->'source_token' is distinct from data->'source_token' then raise exception 'Figures changed. Refresh before saving';end if;
 if jsonb_typeof(data->'choices') is distinct from 'array' or jsonb_array_length(data->'choices')>60 then raise exception 'Check the Week 2 figures';end if;
 if (select count(distinct x->>'key') from jsonb_array_elements(data->'choices') x)<>jsonb_array_length(data->'choices') then raise exception 'Check each performance once';end if;
 for v in select * from jsonb_array_elements(data->'choices') loop
  select x into r from jsonb_array_elements(p->'rows') x where x->>'key'=v->>'key';fig:=v->'figures';
  if r->>'status'='automatic' then raise exception 'These figures were already adjusted automatically';end if;
  if r is null or jsonb_typeof(fig) is distinct from 'object' or jsonb_typeof(fig->'runs') is distinct from 'number' or coalesce(fig->>'runs','')!~'^\d{1,4}$'
   or (fig->>'runs')::int>(r#>>'{final,runs}')::int then raise exception 'Enter Week 2 runs between zero and the final total';end if;
  if r->>'kind'='bowling' then
   if jsonb_typeof(fig->'wickets') is distinct from 'number' or coalesce(fig->>'wickets','')!~'^([0-9]|10)$' or (fig->>'wickets')::int>(r#>>'{final,wickets}')::int then raise exception 'Enter Week 2 wickets between zero and the final total';end if;
   fig:=jsonb_build_object('runs',(fig->>'runs')::int,'wickets',(fig->>'wickets')::int);
  else fig:=jsonb_build_object('runs',(fig->>'runs')::int,'not_out',r#>'{final,not_out}');end if;
  choices:=choices||jsonb_build_array(jsonb_build_object('key',r->>'key','figures',fig));
 end loop;
 insert into club_selection_private.week2_award_checks(club_id,fixture_id,source_token,choices,updated_by) values(c,fid,p->>'source_token',choices,me)
 on conflict(club_id,fixture_id) do update set source_token=excluded.source_token,choices=excluded.choices,updated_by=me,updated_at=now(),revision=week2_award_checks.revision+1 returning * into saved;
 response:=jsonb_build_object('saved',true,'revision',saved.revision);
 insert into club_selection_private.week1_award_requests values(c,rid,me,data||'{"action":"week2_save"}'::jsonb,response,now());
 insert into club_selection_private.audit(club_id,actor_id,action,detail) values(c,me,'week2_award_check',jsonb_build_object('fixture_id',fid,'revision',saved.revision,'choices',choices));
 return response;
end $$;
create function public.club_week2_awards_api(p_club_id uuid,p_action text,p_data jsonb default '{}') returns jsonb
language sql security invoker set search_path='' as $$select club_selection_private.week2_awards_api(p_club_id,p_action,p_data)$$;
revoke all on function public.club_week2_awards_api(uuid,text,jsonb) from public,anon,service_role;
grant execute on function public.club_week2_awards_api(uuid,text,jsonb) to authenticated;
revoke all on function club_selection_private.week2_award_plan(uuid,jsonb,date,date),club_selection_private.weekly_extra_cards(uuid,jsonb,date,date),club_selection_private.weekly_extra_week_cards(uuid,date,date),club_selection_private.week2_awards_api(uuid,text,jsonb) from public,anon,authenticated,service_role;
grant execute on function club_selection_private.week2_awards_api(uuid,text,jsonb) to authenticated;

do $patch$
declare target regprocedure;definition text;old text;begin
 foreach target in array array['club_selection_private.team_week_api(uuid,text,jsonb)'::regprocedure,'club_selection_private.player_week_api(uuid,text,jsonb)'::regprocedure] loop
  definition:=pg_get_functiondef(target);
  if position('club_selection_private.awards_week_cards(' in definition)=0 then raise exception 'Expected weekly source missing';end if;
  definition:=replace(definition,'club_selection_private.awards_week_cards(','club_selection_private.weekly_extra_week_cards(');
  -- Historical form remains based on official complete matches, not partial weekly contributions.
  definition:=replace(definition,'club_selection_private.weekly_extra_week_cards(c,last_day-90,last_day-7)','club_selection_private.awards_week_cards(c,last_day-90,last_day-7)');execute definition;
 end loop;
 target:='club_selection_private.social_award_scores_current(uuid,uuid,jsonb)'::regprocedure;definition:=pg_get_functiondef(target);
 old:='current_rows:=club_selection_private.player_week_performances(';
 if position(old in definition)=0 then raise exception 'Expected weekly freshness check missing';end if;
 execute replace(definition,old,'cards:=club_selection_private.weekly_extra_cards(c,cards,e.week_end-6,e.week_end);'||chr(10)||old);
end $patch$;
