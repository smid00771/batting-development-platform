-- Pre-.371 issue validator captured for migration regression tests.
CREATE OR REPLACE FUNCTION club_selection_private.issues(f uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare m club_selection_private.fixtures%rowtype;s jsonb;d jsonb;p club_selection_private.roster%rowtype;
 i int:=0;key text;pid uuid;seen uuid[];q int;b int;k int;st text;notes jsonb:='[]';n int;normal_limit int;
begin
 select * into m from club_selection_private.fixtures where id=f;
 if club_selection_private.fixture_no_play(m.club_id,m.id) is not null then return '[]'::jsonb;end if;
 normal_limit:=club_selection_private.normal_player_limit(m.club_id,m.details);
 if jsonb_array_length(m.details->'days')=2 then
  for s,n in select slot,position::int from jsonb_array_elements(m.slots) with ordinality a(slot,position)
   where (slot->>'d1') is distinct from (slot->>'d2') loop
   if not coalesce((m.details->>'brackets')::boolean,false) or m.details->>'format'<>'long_form' then
    notes:=notes||jsonb_build_array(jsonb_build_object('level','error','code','bracket_not_permitted','text','Slot '||n||': this grade needs the same player on both days'));
   elsif m.details->>'bracket_basis'='representative' and not club_selection_private.rep_bracket_valid(m.details,s) then
    notes:=notes||jsonb_build_array(jsonb_build_object('level','error','code','rep_bracket_required','text','Slot '||n||': choose the player away on rep in the player picker, or use the same player on both days'));
   end if;
  end loop;
 end if;

 for d in select * from jsonb_array_elements(m.details->'days') loop
 i:=i+1;key:='d'||i::text;seen:='{}';q:=0;b:=0;k:=0;n:=0;
 for s in select * from jsonb_array_elements(m.slots) loop
 pid:=nullif(s->>key,'')::uuid;if pid is null then continue;end if;n:=n+1;
 select * into p from club_selection_private.roster where id=pid and club_id=m.club_id and active;
 if not found then notes:=notes||jsonb_build_array(jsonb_build_object('level','error','text','An inactive or unknown player is selected'));continue;end if;
 if pid=any(seen) then notes:=notes||jsonb_build_array(jsonb_build_object('level','error','text',p.name||' is selected twice on Day '||i));end if;seen:=array_append(seen,pid);
 st:=club_selection_private.day_status(pid,d);
 if st<>'available' then notes:=notes||jsonb_build_array(jsonb_build_object('level','error','text',p.name||': '||st||' on '||(d->>'date')));end if;
 if p.bowling='pace' and p.bowling_load='frontline' then q:=q+1;end if;
 if p.batting in ('top','middle') then b:=b+1;end if;if p.keeper then k:=k+1;end if;
 if p.batting='unknown' or p.bowling='unknown' then notes:=notes||jsonb_build_array(jsonb_build_object('level','warning','text',p.name||': role details incomplete'));end if;
 if exists(select 1 from club_selection_private.fixtures other,jsonb_array_elements(other.details->'days') with ordinality od(day,j),jsonb_array_elements(other.slots) os
  where other.club_id=m.club_id and other.id<>m.id and club_selection_private.fixture_no_play(m.club_id,other.id) is null and not coalesce((other.details->>'cancelled')::boolean,false) and os->>('d'||od.j::text)=pid::text
  and club_selection_private.fixture_day_conflict(m.details,d,other.details,od.day)) then
 notes:=notes||jsonb_build_array(jsonb_build_object('level','error','text',p.name||' is also selected in an overlapping game on '||(d->>'date')));end if;
 end loop;
 if n=12 and normal_limit=11 then
 notes:=notes||jsonb_build_array(jsonb_build_object('level','warning','code','twelve_team','day',i,'count',n,'text','Day '||i||': 12 players selected; Head of Selections must confirm this competition permits 12'));
 elsif n>greatest(normal_limit,12) then
 notes:=notes||jsonb_build_array(jsonb_build_object('level','error','code','over_team','day',i,'count',n,'text','Day '||i||': '||n||' players selected ('||(n-normal_limit)||' too many)'));
 elsif n<11 then
 notes:=notes||jsonb_build_array(jsonb_build_object('level',case when n between 1 and 10 then 'warning' else 'error' end,'code','short_team','text','Day '||i||': '||n||' of 11 places filled'));end if;
 if q<coalesce((m.details->>'min_quicks')::int,3) then notes:=notes||jsonb_build_array(jsonb_build_object('level','warning','text','Day '||i||': only '||q||' frontline quicks'));end if;
 if b<coalesce((m.details->>'min_batters')::int,5) then notes:=notes||jsonb_build_array(jsonb_build_object('level','warning','text','Day '||i||': only '||b||' top/middle-order batters'));end if;
 if k=0 and not (m.details ? 'match_roles') then notes:=notes||jsonb_build_array(jsonb_build_object('level','warning','code','missing_keeper','text','Day '||i||': Wicketkeeper not named'));end if;
 end loop;
 if jsonb_array_length(m.slots)>normal_limit
  and not (jsonb_array_length(m.slots)=12 and exists(select 1 from jsonb_array_elements(notes) issue where issue->>'code'='twelve_team'))
  and not exists(select 1 from jsonb_array_elements(notes) issue where issue->>'code'='over_team') then
  notes:=notes||jsonb_build_array(jsonb_build_object('level','error','code','over_slots','text','Arrange the selected players into '||normal_limit||' slots before sharing the team'));end if;
 if not (m.details ? 'match_roles') then return notes;end if;
 for i in 1..jsonb_array_length(m.details->'days') loop
  foreach key in array array['captain','keeper'] loop
   if key='keeper' and nullif(m.details->'match_roles'->('d'||i)->>'keeper_id','') is null then
    notes:=notes||jsonb_build_array(jsonb_build_object('level','warning','code','missing_keeper','match_role',true,'text','Day '||i||': Wicketkeeper not named'));
    continue;
   end if;
   if (not coalesce((m.details->'match_roles'->('d'||i)->>(key||'_manual'))::boolean,false) and
    (m.details->'match_roles'->('d'||i)->>(key||'_id')) is distinct from (club_selection_private.match_details(m.club_id,m.details-'match_roles',m.slots)->'match_roles'->('d'||i)->>(key||'_id')))
   or not exists(select 1 from club_selection_private.roster r,jsonb_array_elements(m.slots) slot
    where r.club_id=m.club_id and r.active and r.id::text=m.details->'match_roles'->('d'||i)->>(key||'_id') and slot->>('d'||i)=r.id::text)
   then notes:=notes||jsonb_build_array(jsonb_build_object('level','error','match_role',true,'text','Day '||i||': choose '||case when key='captain' then 'a captain' else 'who is keeping' end));end if;
  end loop;
 end loop;
 return notes;
end $function$
;
