-- Optional shared opening grade view. Existing clients retain this preference
-- when saving only the original format settings.
do $patch$
declare definition text;acl aclitem[];old_text text;new_text text;
begin
 select pg_get_functiondef(oid),proacl into definition,acl from pg_proc
 where oid='club_selection_private.season_stats_api(uuid,text,jsonb)'::regprocedure;
 old_text:=$old$  if (select count(*) from jsonb_object_keys(view_config))<>2
   or jsonb_typeof(view_config->'default') is distinct from 'object'
   or jsonb_typeof(view_config->'competitions') is distinct from 'object' then raise exception 'Choose a club default and competition settings';end if;$old$;
 new_text:=$new$  if exists(select 1 from jsonb_object_keys(view_config) k where k not in ('default','competitions','default_grade'))
   or jsonb_typeof(view_config->'default') is distinct from 'object'
   or jsonb_typeof(view_config->'competitions') is distinct from 'object' then raise exception 'Choose a club default and competition settings';end if;
  if view_config ? 'default_grade' and (jsonb_typeof(view_config->'default_grade') is distinct from 'string'
   or view_config->>'default_grade' not in ('','senior_totals')) then raise exception 'Choose a valid default grade view';end if;
  if not (view_config ? 'default_grade') and views.settings ? 'default_grade' then
   view_config:=view_config||jsonb_build_object('default_grade',views.settings->'default_grade');
  end if;$new$;
 if (length(definition)-length(replace(definition,old_text,'')))/length(old_text)<>1 then raise exception 'Unexpected stats grade setup insertion point';end if;
 execute replace(definition,old_text,new_text);
 assert (select proacl is not distinct from acl from pg_proc where oid='club_selection_private.season_stats_api(uuid,text,jsonb)'::regprocedure),'Stats API grants retained';
end $patch$;
