-- Association is recorded once on the club's PlayCricket connection.
-- No fixture, scorecard, selection, publication, season or polling state is rewritten.
alter table club_selection_private.playhq_connections add column association_name text
 check(association_name is null or (association_name=btrim(association_name) and length(association_name) between 1 and 160));
comment on column club_selection_private.playhq_connections.association_name is 'Club association display name; source association_id remains authoritative.';

do $patch$
declare definition text;old_text text;new_text text;acl aclitem[];
begin
 select pg_get_functiondef(oid),proacl into definition,acl from pg_proc where oid='club_selection_private.season_stats_api(uuid,text,jsonb)'::regprocedure;
 if md5(definition)<>'1b9ee70b3838cf09a871ac6b09b4854a' then raise exception 'Unexpected club_selection_private.season_stats_api(uuid,text,jsonb); review before applying';end if;
 old_text:=$old$view_request uuid;$old$;
 new_text:=$new$view_request uuid; association jsonb; association_name text;$new$;
 if (length(definition)-length(replace(definition,old_text,'')))/length(old_text)<>1 then raise exception 'Unexpected association patch location';end if;
 definition:=replace(definition,old_text,new_text);
 old_text:=$old$ view_config:=coalesce(views.settings,$old$;
 new_text:=$new$ select jsonb_build_object('id',cn.association_id,'name',cn.association_name) into association
 from club_selection_private.playhq_connections cn where cn.club_id=c;
 association_name:=nullif(btrim(association->>'name'),'');
 -- Association is club metadata. Older/manual fixtures and saved source cards
 -- inherit it in this authorised response; original records remain untouched.
 if association_name is not null then
  select coalesce(jsonb_agg(case when nullif(btrim(x->>'competition'),'') is null then x||jsonb_build_object('competition',association_name) else x end order by ord),'[]')
  into fixtures from jsonb_array_elements(fixtures) with ordinality a(x,ord);
  select coalesce(jsonb_agg(case when nullif(btrim(x#>>'{scorecard,competition}'),'') is null then jsonb_set(x,'{scorecard,competition}',to_jsonb(association_name)) else x end order by ord),'[]')
  into cards from jsonb_array_elements(cards) with ordinality a(x,ord);
 end if;
 view_config:=coalesce(views.settings,$new$;
 if (length(definition)-length(replace(definition,old_text,'')))/length(old_text)<>1 then raise exception 'Unexpected association patch location';end if;
 definition:=replace(definition,old_text,new_text);
 old_text:=$old$ return jsonb_build_object('stats_views',$old$;
 new_text:=$new$ return jsonb_build_object('association',association,'stats_views',$new$;
 if (length(definition)-length(replace(definition,old_text,'')))/length(old_text)<>1 then raise exception 'Unexpected association patch location';end if;
 definition:=replace(definition,old_text,new_text);
 execute definition;
 assert (select proacl is not distinct from acl from pg_proc where oid='club_selection_private.season_stats_api(uuid,text,jsonb)'::regprocedure),'Existing function grants retained';
end $patch$;

do $patch$
declare definition text;old_text text;new_text text;acl aclitem[];
begin
 select pg_get_functiondef(oid),proacl into definition,acl from pg_proc where oid='playhq_sync_api(uuid,text,jsonb)'::regprocedure;
 if md5(definition)<>'c16a18e42e38fbf92d51fe7e9c84cc0a' then raise exception 'Unexpected playhq_sync_api(uuid,text,jsonb); review before applying';end if;
 old_text:=$old$'association_id',conn.association_id,'verified'$old$;
 new_text:=$new$'association_id',conn.association_id,'association_name',conn.association_name,'verified'$new$;
 if (length(definition)-length(replace(definition,old_text,'')))/length(old_text)<>1 then raise exception 'Unexpected association patch location';end if;
 definition:=replace(definition,old_text,new_text);
 old_text:=$old$  -- A fresh secret/version$old$;
 new_text:=$new$  if p_data ? 'association_name' and length(btrim(coalesce(p_data->>'association_name','')))>160 then raise exception 'Association name is too long';end if;
  -- A fresh secret/version$new$;
 if (length(definition)-length(replace(definition,old_text,'')))/length(old_text)<>1 then raise exception 'Unexpected association patch location';end if;
 definition:=replace(definition,old_text,new_text);
 old_text:=$old$playhq_connections(club_id,organisation_id,association_id,secret_id,updated_by)$old$;
 new_text:=$new$playhq_connections(club_id,organisation_id,association_id,secret_id,updated_by,association_name)$new$;
 if (length(definition)-length(replace(definition,old_text,'')))/length(old_text)<>1 then raise exception 'Unexpected association patch location';end if;
 definition:=replace(definition,old_text,new_text);
 old_text:=$old$(p_data->>'association_id')::uuid,sid,me)$old$;
 new_text:=$new$(p_data->>'association_id')::uuid,sid,me,nullif(btrim(p_data->>'association_name'),''))$new$;
 if (length(definition)-length(replace(definition,old_text,'')))/length(old_text)<>1 then raise exception 'Unexpected association patch location';end if;
 definition:=replace(definition,old_text,new_text);
 old_text:=$old$association_id=excluded.association_id,secret_id=excluded.secret_id$old$;
 new_text:=$new$association_name=case when p_data ? 'association_name' then excluded.association_name when playhq_connections.association_id=excluded.association_id then playhq_connections.association_name else null end,association_id=excluded.association_id,secret_id=excluded.secret_id$new$;
 if (length(definition)-length(replace(definition,old_text,'')))/length(old_text)<>1 then raise exception 'Unexpected association patch location';end if;
 definition:=replace(definition,old_text,new_text);
 old_text:=$old$'competition',coalesce(p_data->>'competition','')$old$;
 new_text:=$new$'competition',coalesce(nullif(btrim(p_data->>'competition'),''),conn.association_name,'')$new$;
 if (length(definition)-length(replace(definition,old_text,'')))/length(old_text)<>1 then raise exception 'Unexpected association patch location';end if;
 definition:=replace(definition,old_text,new_text);
 execute definition;
 assert (select proacl is not distinct from acl from pg_proc where oid='playhq_sync_api(uuid,text,jsonb)'::regprocedure),'Existing function grants retained';
end $patch$;

do $patch$
declare definition text;old_text text;new_text text;acl aclitem[];
begin
 select pg_get_functiondef(oid),proacl into definition,acl from pg_proc where oid='club_selection_private.playhq_import_all(uuid,uuid,uuid,uuid,jsonb)'::regprocedure;
 if md5(definition)<>'810c69638aa5a6480ef451a9607d1b64' then raise exception 'Unexpected club_selection_private.playhq_import_all(uuid,uuid,uuid,uuid,jsonb); review before applying';end if;
 old_text:=$old$'grade_group_id',g.id,'competition','',$old$;
 new_text:=$new$'grade_group_id',g.id,'competition',coalesce(conn.association_name,''),$new$;
 if (length(definition)-length(replace(definition,old_text,'')))/length(old_text)<>1 then raise exception 'Unexpected association patch location';end if;
 definition:=replace(definition,old_text,new_text);
 execute definition;
 assert (select proacl is not distinct from acl from pg_proc where oid='club_selection_private.playhq_import_all(uuid,uuid,uuid,uuid,jsonb)'::regprocedure),'Existing function grants retained';
end $patch$;

do $patch$
declare definition text;old_text text;new_text text;acl aclitem[];
begin
 select pg_get_functiondef(oid),proacl into definition,acl from pg_proc where oid='public.playhq_onboarding(uuid,text,jsonb)'::regprocedure;
 if md5(definition)<>'0b183158137a129b57d74263fe03b347' then raise exception 'Unexpected public.playhq_onboarding(uuid,text,jsonb); review before applying';end if;
 old_text:=$old$'association_id',conn.association_id,$old$;
 new_text:=$new$'association_id',conn.association_id,'association_name',conn.association_name,$new$;
 if (length(definition)-length(replace(definition,old_text,'')))/length(old_text)<>1 then raise exception 'Unexpected association patch location';end if;
 definition:=replace(definition,old_text,new_text);
 old_text:=$old$  select * into receipt from club_selection_private.requests$old$;
 new_text:=$new$  if p_data ? 'association_name' then details:=details||jsonb_build_object('association_name',nullif(btrim(p_data->>'association_name'),''));end if;
  select * into receipt from club_selection_private.requests$new$;
 if (length(definition)-length(replace(definition,old_text,'')))/length(old_text)<>1 then raise exception 'Unexpected association patch location';end if;
 definition:=replace(definition,old_text,new_text);
 old_text:=$old$'association_id',p_data->>'association_id','api_key',p_data->>'api_key'));$old$;
 new_text:=$new$'association_id',p_data->>'association_id','api_key',p_data->>'api_key')||case when p_data ? 'association_name' then jsonb_build_object('association_name',p_data->>'association_name') else '{}'::jsonb end);$new$;
 if (length(definition)-length(replace(definition,old_text,'')))/length(old_text)<>1 then raise exception 'Unexpected association patch location';end if;
 definition:=replace(definition,old_text,new_text);
 execute definition;
 assert (select proacl is not distinct from acl from pg_proc where oid='public.playhq_onboarding(uuid,text,jsonb)'::regprocedure),'Existing function grants retained';
end $patch$;
