-- Security contract tests for creator product review and publishing.
begin;
select plan(20);

select ok((select relrowsecurity from pg_class where oid='public.product_review_events'::regclass),
  'review history has row-level security enabled');
select ok(has_table_privilege('authenticated', 'public.product_review_events', 'select'),
  'authenticated role has review-history read grant for RLS-scoped admins');
select ok(not has_table_privilege('authenticated', 'public.product_review_events', 'insert,update,delete'),
  'clients cannot mutate review history directly');
select ok(not has_table_privilege('anon', 'public.product_review_events', 'select,insert,update,delete'),
  'anonymous visitors cannot access review history');
select ok(has_function_privilege('authenticated', 'public.submit_product_for_review(uuid)', 'execute'),
  'authenticated creators can call the submission RPC');
select ok(not has_function_privilege('anon', 'public.submit_product_for_review(uuid)', 'execute'),
  'anonymous visitors cannot submit products');
select ok(has_function_privilege('authenticated', 'public.admin_review_product(uuid,boolean,text)', 'execute'),
  'authenticated sessions can invoke the admin RPC, which enforces platform-admin identity internally');
select ok(not has_function_privilege('anon', 'public.admin_review_product(uuid,boolean,text)', 'execute'),
  'anonymous visitors cannot invoke the admin review RPC');
select ok((
  select position('draft' in pg_get_expr(polqual, polrelid)) > 0
    and position('rejected' in pg_get_expr(polqual, polrelid)) > 0
    and position('published' in pg_get_expr(polqual, polrelid)) > 0
    and position('pending_review' in pg_get_expr(polqual, polrelid)) = 0
  from pg_policy where polrelid='public.products'::regclass and polname='products_creator_update'
), 'creators can edit draft, rejected and published products, but not pending-review products');

select ok((
  select position('draft' in pg_get_expr(polwithcheck, polrelid)) > 0
    and position('pending_review' in pg_get_expr(polwithcheck, polrelid)) = 0
  from pg_policy where polrelid='public.products'::regclass and polname='products_creator_insert'
), 'creators can only insert draft products; direct insertion into the review queue is blocked');


select is(
  (select proargnames[1] from pg_proc where oid = 'public.submit_product_for_review(uuid)'::regprocedure),
  'p_product_id',
  'submission RPC uses an explicitly named product argument'
);
select is(
  (select proargnames[1] from pg_proc where oid = 'public.admin_review_product(uuid,boolean,text)'::regprocedure),
  'p_product_id',
  'admin review RPC uses an explicitly named product argument'
);

-- Exercise the full submission and approval path with isolated transactional fixtures.
insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) values
  ('51000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated',
   'review-creator@example.test', '', now(),
   '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb, now(), now()),
  ('51000000-0000-0000-0000-000000000002', 'authenticated', 'authenticated',
   'review-admin@example.test', '', now(),
   '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb, now(), now())
on conflict (id) do nothing;

insert into public.creator_memberships (user_id, status)
values ('51000000-0000-0000-0000-000000000001', 'active')
on conflict (user_id) do update set status = 'active';

insert into public.platform_admins (user_id)
values ('51000000-0000-0000-0000-000000000002')
on conflict do nothing;

insert into public.products (
  id, creator_id, slug, name, description, product_type, status, currency, base_price_minor
) values (
  '52000000-0000-0000-0000-000000000001',
  '51000000-0000-0000-0000-000000000001',
  'review-rpc-regression-product',
  'Review RPC Regression Product',
  'A complete product description long enough to satisfy review validation.',
  'physical', 'draft', 'KES', 50000
);

insert into public.product_variants (id, product_id, name, price_minor, is_active)
values (
  '53000000-0000-0000-0000-000000000001',
  '52000000-0000-0000-0000-000000000001',
  'Default', 50000, true
);

insert into public.product_media (
  id, product_id, storage_path, alt_text, is_primary
) values (
  '54000000-0000-0000-0000-000000000001',
  '52000000-0000-0000-0000-000000000001',
  '51000000-0000-0000-0000-000000000001/52000000-0000-0000-0000-000000000001/review.jpg',
  'Regression test image', true
);

insert into storage.objects (bucket_id, name)
values ('kp-product-media-public', '51000000-0000-0000-0000-000000000001/52000000-0000-0000-0000-000000000001/review.jpg')
on conflict (bucket_id, name) do nothing;

select set_config('request.jwt.claim.sub', '51000000-0000-0000-0000-000000000001', true);
select set_config('request.jwt.claims',
  '{"sub":"51000000-0000-0000-0000-000000000001","role":"authenticated"}', true);
set local role authenticated;
select lives_ok(
  $query$select public.submit_product_for_review('52000000-0000-0000-0000-000000000001'::uuid)$query$,
  'active creator can submit a complete draft without ambiguous product_id errors'
);
reset role;
select is(
  (select status from public.products where id = '52000000-0000-0000-0000-000000000001'),
  'pending_review',
  'successful submission moves the product into pending review'
);
select is(
  (select decision from public.product_review_events
   where product_id = '52000000-0000-0000-0000-000000000001'
   order by created_at desc limit 1),
  'submitted',
  'successful submission records its review-history event'
);

select set_config('request.jwt.claim.sub', '51000000-0000-0000-0000-000000000002', true);
select set_config('request.jwt.claims',
  '{"sub":"51000000-0000-0000-0000-000000000002","role":"authenticated"}', true);
set local role authenticated;
select lives_ok(
  $query$select public.admin_review_product(
    '52000000-0000-0000-0000-000000000001'::uuid, true, null
  )$query$,
  'platform admin can approve a submitted product without ambiguous product_id errors'
);
reset role;
select is(
  (select status from public.products where id = '52000000-0000-0000-0000-000000000001'),
  'published',
  'successful admin approval publishes the product catalogue record'
);
select is(
  (select count(*)::integer from public.product_review_events
   where product_id = '52000000-0000-0000-0000-000000000001'
     and decision = 'approved'),
  1,
  'successful admin approval records one approval event'
);
select is(
  (select count(*)::integer from public.platform_admin_audit_log
   where action = 'product_approved'
     and target_user_id = '51000000-0000-0000-0000-000000000001'),
  1,
  'successful admin approval writes one audit record'
);
select is(
  (select count(*)::integer from public.user_notifications
   where user_id = '51000000-0000-0000-0000-000000000001'
     and event_type = 'product_approved'),
  1,
  'successful admin approval notifies the creator'
);

select * from finish();
rollback;
