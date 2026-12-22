-- Entry access does not grant access to unpublished team selections.
create or replace function club_selection_private.week1_award_fixtures(c uuid,last_day date) returns jsonb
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
