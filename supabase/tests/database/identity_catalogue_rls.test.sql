begin;
select plan(54);

select has_table('public', 'profiles', 'profiles table exists');
select has_table('public', 'platform_admins', 'platform admin registry exists');
select has_table('public', 'creator_applications', 'creator application workflow exists');
select has_table('public', 'creator_memberships', 'creator membership registry exists');
select has_table('public', 'creator_profiles', 'creator profile exists within the marketplace');
select has_table('public', 'products', 'shared product catalogue exists');
select has_table('public', 'product_variants', 'product variants exist');
select has_table('public', 'inventory', 'inventory ledger exists');
select has_table('public', 'product_media', 'product media records exist');

select ok((select relrowsecurity from pg_class where oid = 'public.profiles'::regclass), 'profiles enforce row-level security');
select ok((select relrowsecurity from pg_class where oid = 'public.creator_applications'::regclass), 'creator applications enforce row-level security');
select ok((select relrowsecurity from pg_class where oid = 'public.creator_memberships'::regclass), 'creator memberships enforce row-level security');
select ok((select relrowsecurity from pg_class where oid = 'public.products'::regclass), 'shared catalogue enforces row-level security');
select ok((select relrowsecurity from pg_class where oid = 'public.inventory'::regclass), 'inventory enforces row-level security');
select ok((select relrowsecurity from pg_class where oid = 'public.product_variants'::regclass), 'product variants enforce row-level security');
select ok((select relrowsecurity from pg_class where oid = 'public.product_media'::regclass), 'product media metadata enforces row-level security');
select ok(exists (select 1 from storage.buckets where id = 'kp-product-media' and public = false), 'product artwork is stored in a private bucket');
select ok(exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'kp_product_media_upload_own'), 'storage uploads require creator and product ownership');
select ok(exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'kp_product_media_read_own'), 'storage reads are restricted to creator-owned media or platform admins');
select ok(exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'kp_product_media_update_own'), 'storage updates are ownership scoped');
select ok(exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and policyname = 'kp_product_media_delete_own'), 'storage deletes are ownership scoped');
select ok(exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'product_variants' and policyname = 'product_variants_creator_delete'), 'creators may remove variants only on editable products');
select ok(exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'product_media' and policyname = 'product_media_creator_delete'), 'creators may remove media rows only on editable products');
select ok(not has_table_privilege('anon', 'public.product_variants', 'DELETE'), 'anonymous visitors cannot delete product variants');
select ok(not has_table_privilege('anon', 'public.product_media', 'DELETE'), 'anonymous visitors cannot delete product media');
select ok(has_table_privilege('authenticated', 'public.product_variants', 'DELETE'), 'authenticated creators have policy-scoped variant deletion');
select ok(has_table_privilege('authenticated', 'public.product_media', 'DELETE'), 'authenticated creators have policy-scoped media deletion');
select ok((select qual like '%draft%' and qual like '%rejected%' and qual not like '%pending_review%' and with_check like '%draft%' and with_check like '%rejected%' and with_check not like '%pending_review%' from pg_policies where schemaname = 'public' and tablename = 'products' and policyname = 'products_creator_update'), 'product editing is restricted to drafts and rejected products; submitted products are locked during review');
select ok((select not public from storage.buckets where id = 'kp-product-media' and file_size_limit = 5242880 and allowed_mime_types @> array['image/jpeg','image/png','image/webp','image/avif']), 'private media bucket enforces a 5 MB image-only upload limit');

select ok(not has_table_privilege('anon', 'public.creator_applications', 'INSERT'), 'anonymous visitors cannot submit creator applications');
select ok(not has_table_privilege('authenticated', 'public.creator_memberships', 'INSERT'), 'authenticated users cannot approve creator memberships');
select ok(not has_table_privilege('authenticated', 'public.platform_admins', 'INSERT'), 'authenticated users cannot grant platform-admin access');
select ok(not has_column_privilege('authenticated', 'public.products', 'status', 'UPDATE'), 'creators cannot publish products by directly changing status');
select ok(not has_column_privilege('authenticated', 'public.products', 'is_featured', 'UPDATE'), 'creators cannot feature their own products');
select ok(not has_column_privilege('authenticated', 'public.inventory', 'quantity_reserved', 'UPDATE'), 'creators cannot edit reserved stock');
select ok(not has_column_privilege('authenticated', 'public.inventory', 'quantity_reserved', 'INSERT'), 'creators cannot insert reserved stock');

select ok(exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'products' and policyname = 'products_public_read_published'), 'public catalogue has a published-product read policy');
select ok(exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'creator_profiles' and policyname = 'creator_profiles_public_read_active'), 'creator profile visibility is controlled by active membership');

select has_table('public', 'platform_admin_audit_log', 'platform administrator actions have an audit log');
select ok((select relrowsecurity from pg_class where oid = 'public.platform_admin_audit_log'::regclass), 'platform admin audit log enforces row-level security');
select ok(not has_table_privilege('authenticated', 'public.platform_admin_audit_log', 'INSERT'), 'authenticated clients cannot forge audit events');
select ok(has_function_privilege('authenticated', 'public.approve_creator_application(uuid,text)', 'EXECUTE'), 'authenticated sessions can invoke the guarded approval RPC');
select ok(has_function_privilege('authenticated', 'public.reject_creator_application(uuid,text)', 'EXECUTE'), 'authenticated sessions can invoke the guarded rejection RPC');
select ok(not has_function_privilege('anon', 'public.approve_creator_application(uuid,text)', 'EXECUTE'), 'anonymous visitors cannot invoke creator approval');
select has_function('public', 'suspend_creator_membership', array['uuid'], 'creator suspension is a guarded database function');
select has_function('public', 'reactivate_creator_membership', array['uuid'], 'creator reactivation is a guarded database function');
select ok(has_function_privilege('authenticated', 'public.suspend_creator_membership(uuid)', 'EXECUTE'), 'authenticated sessions can invoke guarded creator suspension');
select ok(has_function_privilege('authenticated', 'public.reactivate_creator_membership(uuid)', 'EXECUTE'), 'authenticated sessions can invoke guarded creator reactivation');
select ok(not has_function_privilege('anon', 'public.suspend_creator_membership(uuid)', 'EXECUTE'), 'anonymous visitors cannot suspend creators');
select ok(not has_function_privilege('anon', 'public.reactivate_creator_membership(uuid)', 'EXECUTE'), 'anonymous visitors cannot reactivate creators');

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000099', true);
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000099","role":"authenticated"}', true);
set local role authenticated;
select throws_ok(
  $query$select public.approve_creator_application('00000000-0000-0000-0000-000000000001', 'not-admin')$query$,
  '42501', 'platform administrator access required',
  'non-admin authenticated users cannot approve creator applications'
);
select throws_ok(
  $query$select public.reject_creator_application('00000000-0000-0000-0000-000000000001', 'not-admin')$query$,
  '42501', 'platform administrator access required',
  'non-admin authenticated users cannot reject creator applications'
);
select throws_ok(
  $query$select public.suspend_creator_membership('00000000-0000-0000-0000-000000000001')$query$,
  '42501', 'platform administrator access required',
  'non-admin authenticated users cannot suspend creators'
);
select throws_ok(
  $query$select public.reactivate_creator_membership('00000000-0000-0000-0000-000000000001')$query$,
  '42501', 'platform administrator access required',
  'non-admin authenticated users cannot reactivate creators'
);
reset role;
select set_config('request.jwt.claim.sub', '', true);
select set_config('request.jwt.claims', '', true);

select * from finish();
rollback;
