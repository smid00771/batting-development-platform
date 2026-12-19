-- Count occupied batting places, preserving empty rows and either bracket partner.
do $migration$
declare definition text:=pg_get_functiondef('club_selection_private.issues(uuid)'::regprocedure);
 before_fragment text:=$before$ if jsonb_array_length(m.slots)>normal_limit
  and not (jsonb_array_length(m.slots)=12 and exists(select 1 from jsonb_array_elements(notes) issue where issue->>'code'='twelve_team'))$before$;
 after_fragment text:=$after$ select count(*) into n from jsonb_array_elements(m.slots) slot
  where nullif(slot->>'d1','') is not null or nullif(slot->>'d2','') is not null;
 if n>normal_limit
  and not (n=12 and exists(select 1 from jsonb_array_elements(notes) issue where issue->>'code'='twelve_team'))$after$;
begin
 if position(after_fragment in definition)>0 then return;end if;
 if (length(definition)-length(replace(definition,before_fragment,'')))/length(before_fragment)<>1 then
  raise exception 'Unexpected selection issue validator; review before migrating';
 end if;
 execute replace(definition,before_fragment,after_fragment);
end $migration$;
