-- Read-only structural export for the intended hosted baseline.
-- Run with psql -X -v ON_ERROR_STOP=1 -At -f this-file.sql > hosted-baseline.json
-- No table rows, credentials, auth secrets, or provider payloads are selected.
-- Capture against the intended Supabase project only after verifying current_database()
-- and server_version() in the psql session.

with relation_rows as (
  select c.oid, n.nspname, c.relname, c.relkind, c.relpersistence,
         pg_get_userbyid(c.relowner) as owner,
         c.relrowsecurity, c.relforcerowsecurity, c.relacl
  from pg_class c
  join pg_namespace n on n.oid = c.relnamespace
  where n.nspname in ('public','private')
    and c.relkind in ('r','p','v','m','f','S')
),
snapshot as (
 select jsonb_build_object(
  'identity', jsonb_build_object(
    'project_ref', 'owvvimydkjsjlrmnzvdi',
    'database', current_database(),
    'server_version', current_setting('server_version'),
    'captured_at_utc', to_char(clock_timestamp() at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
  ),
  'relations', (select coalesce(jsonb_agg(jsonb_build_object(
    'schema',nspname,'name',relname,'kind',relkind,'persistence',relpersistence,
    'owner',owner,'rls_enabled',relrowsecurity,'rls_forced',relforcerowsecurity,
    'acl',relacl::text
  ) order by nspname,relname),'[]'::jsonb) from relation_rows),
  'columns', (select coalesce(jsonb_agg(jsonb_build_object(
    'schema',table_schema,'table',table_name,'position',ordinal_position,
    'name',column_name,'data_type',data_type,'udt_schema',udt_schema,'udt_name',udt_name,
    'nullable',is_nullable,'default',column_default,'identity',identity_generation,
    'generated',is_generated,'collation_schema',collation_schema,'collation_name',collation_name
  ) order by table_schema,table_name,ordinal_position),'[]'::jsonb)
   from information_schema.columns where table_schema in ('public','private')),
  'constraints', (select coalesce(jsonb_agg(jsonb_build_object(
    'schema',n.nspname,'table',c.relname,'name',con.conname,'type',con.contype,
    'definition',pg_get_constraintdef(con.oid,true),'validated',con.convalidated,
    'deferrable',con.condeferrable,'initially_deferred',con.condeferred
  ) order by n.nspname,c.relname,con.conname),'[]'::jsonb)
   from pg_constraint con join pg_class c on c.oid=con.conrelid
   join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','private')),
  'indexes', (select coalesce(jsonb_agg(jsonb_build_object(
    'schema',schemaname,'table',tablename,'name',indexname,'definition',indexdef
  ) order by schemaname,tablename,indexname),'[]'::jsonb)
   from pg_indexes where schemaname in ('public','private')),
  'policies', (select coalesce(jsonb_agg(jsonb_build_object(
    'schema',schemaname,'table',tablename,'name',policyname,'permissive',permissive,
    'roles',roles,'command',cmd,'using',qual,'check',with_check
  ) order by schemaname,tablename,policyname),'[]'::jsonb)
   from pg_policies where schemaname in ('public','private')),
  'triggers', (select coalesce(jsonb_agg(jsonb_build_object(
    'schema',n.nspname,'table',c.relname,'name',t.tgname,
    'definition',pg_get_triggerdef(t.oid,true),'enabled',t.tgenabled
  ) order by n.nspname,c.relname,t.tgname),'[]'::jsonb)
   from pg_trigger t join pg_class c on c.oid=t.tgrelid
   join pg_namespace n on n.oid=c.relnamespace
   where not t.tgisinternal and n.nspname in ('public','private')),
  'routines', (select coalesce(jsonb_agg(jsonb_build_object(
    'schema',n.nspname,'name',p.proname,
    'identity_arguments',pg_get_function_identity_arguments(p.oid),
    'result',pg_get_function_result(p.oid),'kind',p.prokind,
    'language',l.lanname,'security_definer',p.prosecdef,
    'volatility',p.provolatile,'parallel',p.proparallel,
    'owner',pg_get_userbyid(p.proowner),'acl',p.proacl::text,
    'config',p.proconfig,'definition',pg_get_functiondef(p.oid)
  ) order by n.nspname,p.proname,pg_get_function_identity_arguments(p.oid)),'[]'::jsonb)
   from pg_proc p join pg_namespace n on n.oid=p.pronamespace
   join pg_language l on l.oid=p.prolang where n.nspname in ('public','private')),
  'sequences', (select coalesce(jsonb_agg(jsonb_build_object(
    'schema',n.nspname,'name',c.relname,'owner',pg_get_userbyid(c.relowner),'acl',c.relacl::text
  ) order by n.nspname,c.relname),'[]'::jsonb)
   from pg_class c join pg_namespace n on n.oid=c.relnamespace
   where n.nspname in ('public','private') and c.relkind='S'),
  'extensions', (select coalesce(jsonb_agg(jsonb_build_object(
    'name',e.extname,'version',e.extversion,'schema',n.nspname
  ) order by e.extname),'[]'::jsonb) from pg_extension e
   join pg_namespace n on n.oid=e.extnamespace),
  'object_privileges', (select coalesce(jsonb_agg(jsonb_build_object(
    'schema',table_schema,'table',table_name,'grantee',grantee,'privilege',privilege_type,'grantable',is_grantable
  ) order by table_schema,table_name,grantee,privilege_type),'[]'::jsonb)
   from information_schema.role_table_grants where table_schema in ('public','private')),
  'column_privileges', (select coalesce(jsonb_agg(jsonb_build_object(
    'schema',table_schema,'table',table_name,'column',column_name,'grantee',grantee,'privilege',privilege_type,'grantable',is_grantable
  ) order by table_schema,table_name,column_name,grantee,privilege_type),'[]'::jsonb)
   from information_schema.column_privileges where table_schema in ('public','private')),
  'default_privileges', (select coalesce(jsonb_agg(jsonb_build_object(
    'owner',pg_get_userbyid(d.defaclrole),'schema',n.nspname,'object_type',d.defaclobjtype,
    'acl',d.defaclacl::text
  ) order by pg_get_userbyid(d.defaclrole),n.nspname,d.defaclobjtype),'[]'::jsonb)
   from pg_default_acl d left join pg_namespace n on n.oid=d.defaclnamespace),
  'migration_history', (select coalesce(jsonb_agg(jsonb_build_object(
    'version',version,'name',name) order by version),'[]'::jsonb)
    from supabase_migrations.schema_migrations)
 ) as document
)
select jsonb_pretty(document) from snapshot;
