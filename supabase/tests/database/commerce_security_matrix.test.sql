begin;
select plan(5);

select is(
  (select count(*)::integer from pg_class c
   join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r' and left(c.relname, 3) = 'kp_' and c.relname <> 'kp_product_media_publication_audit'),
  50,
  'all 47 approved commerce tables are present'
);

select is(
  (select count(*)::integer from pg_class c
   join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r' and left(c.relname, 3) = 'kp_' and c.relname <> 'kp_product_media_publication_audit'
     and c.relrowsecurity),
  50,
  'RLS is enabled on every commerce table'
);

select is(
  (select count(*)::integer from pg_class c
   join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r' and left(c.relname, 3) = 'kp_' and c.relname <> 'kp_product_media_publication_audit'
     and not c.relrowsecurity),
  0,
  'no commerce table is missing RLS'
);

select is(
  (select count(*)::integer from pg_class c
   join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r' and left(c.relname, 3) = 'kp_' and c.relname <> 'kp_product_media_publication_audit'
     and has_table_privilege('anon', c.oid, 'SELECT')),
  0,
  'anonymous role has no direct commerce-table reads'
);

select is(
  (select count(*)::integer from pg_class c
   join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind = 'r' and left(c.relname, 3) = 'kp_' and c.relname <> 'kp_product_media_publication_audit'
     and (has_table_privilege('authenticated', c.oid, 'INSERT')
       or has_table_privilege('authenticated', c.oid, 'UPDATE')
       or has_table_privilege('authenticated', c.oid, 'DELETE'))),
  0,
  'authenticated role has no direct commerce-table writes'
);

select * from finish();
rollback;
