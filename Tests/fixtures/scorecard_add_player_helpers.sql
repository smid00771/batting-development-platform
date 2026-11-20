CREATE OR REPLACE FUNCTION club_selection_private.player_name_key(value text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
AS $function$
 select lower(regexp_replace(regexp_replace(btrim(coalesce(value,'')),'[''’‘]','','g'),'[[:space:]]+',' ','g'))
$function$;
CREATE OR REPLACE FUNCTION club_selection_private.remember_source_name(c uuid, sid uuid, tid uuid, source uuid, rid uuid, actor uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare card jsonb;name text;
begin
 select scorecard into card from public.match_review_scorecards where club_id=c and id=sid;
 select p->>'name' into name from jsonb_array_elements(card->'teams') t cross join lateral jsonb_array_elements(t->'players') p
  where t->>'id'=tid::text and p->>'player_id'=source::text;
 if nullif(btrim(name),'') is null or not exists(select 1 from club_selection_private.roster where id=rid and club_id=c and active) then return;end if;
 insert into club_selection_private.player_source_names(club_id,provider,name_key,roster_id,source_name,confirmed_by)
 values(c,coalesce(card->>'provider','playcricket_au'),club_selection_private.player_name_key(name),rid,name,actor)
 on conflict(club_id,provider,name_key,roster_id) do update set source_name=excluded.source_name,updated_at=now();
 delete from club_selection_private.scorecard_identity_reviews where club_id=c and source_player_id=source;
end $function$;

