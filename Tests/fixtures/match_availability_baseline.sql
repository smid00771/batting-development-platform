-- The actual pre-.371 batch branch, in a minimal local test wrapper.
-- Authentication, public RPC permissions and retry receipts are covered live.
create or replace function club_selection_private.api(p_club_id uuid,p_action text,p_data jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $function$
declare me uuid:=auth.uid();c uuid:=p_club_id;adm boolean:=true;acc club_selection_private.access%rowtype;
 r club_selection_private.roster%rowtype;a club_selection_private.availability%rowtype;v text;uid uuid;fid uuid;
 ids uuid[];old jsonb;notes jsonb;changed int:=0;data_limit int;res jsonb;publication_changes jsonb:='[]'::jsonb;
begin
 select * into acc from club_selection_private.access where club_id=c;
 if p_action='noop' then return '{}';
 elsif p_action='availability_batch' then
  if not (adm or club_selection_private.selection_editor(c,me)) then raise exception 'Selector access required';end if;
  if not coalesce((p_data->>'make_all_available')::boolean,false) then raise exception 'Confirm Make all players available for this date';end if;
  v:=p_data->>'date';
  if coalesce(v,'') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or v::date::text<>v then raise exception 'Choose a valid date';end if;
  if acc.roster_revision<>coalesce((p_data->>'roster_revision')::int,-1) then raise exception 'Playing list changed. Reload before setting this date';end if;
  if jsonb_typeof(p_data->'unavailable_ids') is distinct from 'array' or jsonb_typeof(p_data->'revisions') is distinct from 'object' then raise exception 'Review the playing list before setting this date';end if;
  if jsonb_typeof(coalesce(p_data->'available_ids','[]')) is distinct from 'array' then raise exception 'Review the players being marked available';end if;
  if p_data ? 'reset_unavailable' and jsonb_typeof(p_data->'reset_unavailable') is distinct from 'boolean' then raise exception 'Choose whether to clear saved unavailability';end if;
  if exists(select 1 from jsonb_array_elements_text(coalesce(p_data->'available_ids','[]')) p where p_data->'unavailable_ids' ? p.value) then raise exception 'A player cannot be both available and unavailable';end if;
  for uid in select jsonb_array_elements_text((p_data->'unavailable_ids')||coalesce(p_data->'available_ids','[]'))::uuid loop
   if uid is null or not exists(select 1 from club_selection_private.roster where id=uid and club_id=c and active) then raise exception 'Choose unavailable players from this club playing list';end if;
  end loop;
  -- Omitted scope retains old clients' whole-club workflow. A supplied scope is exact.
  if p_data ? 'scope_ids' then
   if jsonb_typeof(p_data->'scope_ids') is distinct from 'array' then raise exception 'Choose players for this date';end if;
   ids:=array(select jsonb_array_elements_text(p_data->'scope_ids')::uuid);
   if cardinality(ids) not between 1 and 2000 or cardinality(ids)<>(select count(distinct id) from unnest(ids) id)
    or cardinality(ids)<>(select count(*) from club_selection_private.roster where club_id=c and active and id=any(ids)) then
    raise exception 'Choose active players from this club playing list';end if;
   if exists(select 1 from jsonb_array_elements_text((p_data->'unavailable_ids')||coalesce(p_data->'available_ids','[]')) p where not p_data->'scope_ids' ? p.value) then
    raise exception 'Availability choices must belong to the selected players';end if;
  end if;
  ids:='{}';data_limit:=0;
  for r in select * from club_selection_private.roster where club_id=c and active
   and (not p_data ? 'scope_ids' or p_data->'scope_ids' ? id::text) order by id loop
   select * into a from club_selection_private.availability where roster_id=r.id;
   if coalesce(a.revision,0)<>coalesce((p_data->'revisions'->>r.id::text)::int,-1) then raise exception 'A player updated their calendar. Reload before setting this date';end if;
   select coalesce(jsonb_agg(d order by d),'[]') into old from (
    select value d from jsonb_array_elements_text(coalesce(a.unavailable_dates,'[]')) where value<>v
    union select v where (p_data->'unavailable_ids') ? r.id::text
     or (coalesce(a.unavailable_dates,'[]') ? v and not coalesce((p_data->>'reset_unavailable')::boolean,false)
         and not coalesce(p_data->'available_ids','[]') ? r.id::text)
   ) dates;
   select coalesce(jsonb_agg(d order by d),'[]') into notes from (
    select distinct value as d from jsonb_array_elements_text(coalesce(a.available_dates,'[]')) where value<>v
    union select v where not old ? v
   ) dates;
   ids:=ids||club_selection_private.availability_affected(c,r.id,a.available_dates,notes);
   insert into club_selection_private.availability(roster_id,usual_available,blocks,available_dates,unavailable_dates,checked_by) values(r.id,false,'[]',notes,old,me)
   on conflict(roster_id) do update set usual_available=false,blocks='[]',available_dates=excluded.available_dates,unavailable_dates=excluded.unavailable_dates,revision=club_selection_private.availability.revision+1,checked_at=now(),checked_by=me;
   data_limit:=data_limit+1;
  end loop;
  if data_limit=0 then raise exception 'Add players before setting availability';end if;
  insert into club_selection_private.availability_date_setups(club_id,match_date,bulk_saved_at,updated_at) values(c,v::date,now(),now())
  on conflict(club_id,match_date) do update set bulk_saved_at=excluded.bulk_saved_at,updated_at=excluded.updated_at;
  for fid in select distinct unnest(ids) loop changed:=changed+club_selection_private.notify_availability(fid);end loop;
  res:=jsonb_build_object('saved',true,'date',v,'players',data_limit,'saved_at',now(),'alert_recipients',changed);
 else raise exception 'Unsupported local test action';end if;
 return res;
end $function$;
