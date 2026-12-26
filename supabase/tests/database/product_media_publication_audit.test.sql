begin;
select plan(8);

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
    and conname='kp_product_media_publication_audit_sha256_check'
), 'audit record requires a SHA-256 digest');

select * from finish();
rollback;
