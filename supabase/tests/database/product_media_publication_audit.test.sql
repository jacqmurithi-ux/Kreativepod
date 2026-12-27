begin;
select plan(11);

select has_table('public', 'kp_product_media_publication_audit',
  'publication audit table exists');
select ok((select relrowsecurity from pg_class where oid='public.kp_product_media_publication_audit'::regclass),
  'publication audit ledger has RLS enabled');
select ok(not exists (
  select 1 from pg_policies
  where schemaname='public' and tablename='kp_product_media_publication_audit'
), 'publication audit ledger exposes no client policies');
select ok(not has_table_privilege('anon','public.kp_product_media_publication_audit','select'),
  'anonymous users cannot read publication audit records');
select ok(not has_table_privilege('authenticated','public.kp_product_media_publication_audit','select'),
  'authenticated users cannot read publication audit records');
select ok(has_table_privilege('service_role','public.kp_product_media_publication_audit','insert'),
  'service role can record publication audit events');
select ok(exists (
  select 1 from pg_constraint
  where conrelid='public.kp_product_media_publication_audit'::regclass
    and conname='kp_product_media_publication_audit_outcome_check'
), 'audit outcome is constrained to known states');
select ok(exists (
  select 1 from pg_constraint
  where conrelid='public.kp_product_media_publication_audit'::regclass
    and conname='kp_product_media_publication_audit_metadata_check'
), 'successful audit records require valid content metadata');
select ok((select is_nullable='YES' from information_schema.columns
  where table_schema='public' and table_name='kp_product_media_publication_audit' and column_name='sha256'),
  'failed attempts can be recorded without fabricated hashes');
select ok((select is_nullable='YES' from information_schema.columns
  where table_schema='public' and table_name='kp_product_media_publication_audit' and column_name='byte_size'),
  'failed attempts can be recorded without fabricated sizes');
select ok((select is_nullable='YES' from information_schema.columns
  where table_schema='public' and table_name='kp_product_media_publication_audit' and column_name='content_type'),
  'failed attempts can be recorded without fabricated MIME types');

select * from finish();
rollback;
