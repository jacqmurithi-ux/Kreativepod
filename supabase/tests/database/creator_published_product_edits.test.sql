-- Immediate published-product edit security and audit regression tests.
begin;
select plan(25);

select has_table('public', 'creator_product_change_events',
  'creator product change audit table exists');
select ok((select relrowsecurity from pg_class where oid='public.creator_product_change_events'::regclass),
  'creator product change audit table has RLS enabled');
select ok(has_table_privilege('authenticated','public.creator_product_change_events','select'),
  'authenticated users have read grant for owner/admin RLS filtering');
select ok(not has_table_privilege('authenticated','public.creator_product_change_events','insert,update,delete'),
  'authenticated clients cannot mutate the audit ledger directly');
select ok(exists (
  select 1 from pg_policy where polrelid='public.products'::regclass
    and polname='products_creator_update'
    and position('published' in pg_get_expr(polqual,polrelid)) > 0
    and position('published' in pg_get_expr(polwithcheck,polrelid)) > 0
), 'creator product update policy admits published products');
select ok(exists (
  select 1 from pg_policy where polrelid='public.product_variants'::regclass
    and polname='product_variants_creator_update'
    and position('published' in pg_get_expr(polqual,polrelid)) > 0
), 'creator variant update policy admits published products');
select ok(exists (
  select 1 from pg_policy where polrelid='public.inventory'::regclass
    and polname='inventory_creator_published_update'
    and polcmd='w'
), 'published inventory access is a separate UPDATE-only policy');
select ok(exists (
  select 1 from pg_policy where polrelid='public.inventory'::regclass
    and polname='inventory_creator_published_insert'
    and polcmd='a'
), 'published variant stock initialization is a separate INSERT-only policy');

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) values
  ('61000000-0000-0000-0000-000000000001','authenticated','authenticated',
   'live-edit-owner@example.test','',now(),
   '{"provider":"email","providers":["email"]}'::jsonb,'{}'::jsonb,now(),now()),
  ('61000000-0000-0000-0000-000000000002','authenticated','authenticated',
   'live-edit-other@example.test','',now(),
   '{"provider":"email","providers":["email"]}'::jsonb,'{}'::jsonb,now(),now())
on conflict (id) do nothing;

insert into public.creator_memberships (user_id,status) values
  ('61000000-0000-0000-0000-000000000001','active'),
  ('61000000-0000-0000-0000-000000000002','active')
on conflict (user_id) do update set status='active';

insert into public.products (
  id,creator_id,slug,name,description,product_type,status,currency,
  base_price_minor,published_at
) values
  ('62000000-0000-0000-0000-000000000001',
   '61000000-0000-0000-0000-000000000001',
   'live-edit-owner-product','Owner Published Product',
   'A published product used to verify immediate creator edits.',
   'physical','draft','KES',25000,null);

insert into public.product_media (id, product_id, storage_path, alt_text, is_primary)
values ('64000000-0000-0000-0000-000000000001',
  '62000000-0000-0000-0000-000000000001', '61000000-0000-0000-0000-000000000001/62000000-0000-0000-0000-000000000001/live-edit.jpg',
  'Published product test photo', true);

insert into storage.objects (bucket_id, name)
values ('kp-product-media-public',
  '61000000-0000-0000-0000-000000000001/62000000-0000-0000-0000-000000000001/live-edit.jpg');

update public.products set status='published', published_at=now()
where id='62000000-0000-0000-0000-000000000001';

insert into public.product_variants (id,product_id,name,price_minor,is_active)
values ('63000000-0000-0000-0000-000000000001',
  '62000000-0000-0000-0000-000000000001','Default',25000,true);

insert into public.inventory (variant_id,quantity_on_hand,quantity_reserved)
values ('63000000-0000-0000-0000-000000000001',10,2);

select set_config('request.jwt.claim.sub','61000000-0000-0000-0000-000000000001',true);
select set_config('request.jwt.claims',
  '{"sub":"61000000-0000-0000-0000-000000000001","role":"authenticated"}',true);
set local role authenticated;

select lives_ok(
  $q$update public.products set name='Owner Updated Published Product',
       base_price_minor=27500 where id='62000000-0000-0000-0000-000000000001'$q$,
  'owning active creator can immediately edit published product details'
);
select lives_ok(
  $q$update public.product_variants set name='Updated Default',price_minor=27500
     where id='63000000-0000-0000-0000-000000000001'$q$,
  'owning active creator can immediately edit a published product variant'
);
select lives_ok(
  $q$update public.inventory set quantity_on_hand=12
     where variant_id='63000000-0000-0000-0000-000000000001'$q$,
  'owning active creator can update published product on-hand stock'
);
select lives_ok(
  $q$insert into public.product_variants(id,product_id,name,price_minor,is_active)
     values ('63000000-0000-0000-0000-000000000002',
       '62000000-0000-0000-0000-000000000001','New Size',27500,true)$q$,
  'owning active creator can add a variant to a published product'
);
select lives_ok(
  $q$insert into public.inventory(variant_id,quantity_on_hand)
     values ('63000000-0000-0000-0000-000000000002',0)$q$,
  'owning active creator can initialize stock for a new published variant'
);
select is(
  (select count(*)::integer from public.creator_product_change_events
   where product_id='62000000-0000-0000-0000-000000000001'
     and creator_id='61000000-0000-0000-0000-000000000001'
),
  9,
  'product fixture publication and creator product, variant and inventory mutations each create an audit event'
);
select ok((select count(*) > 0 from public.creator_product_change_events
  where product_id='62000000-0000-0000-0000-000000000001'),
  'owning creator can read their product change audit history');
select lives_ok(
  $q$delete from public.product_variants
     where id='63000000-0000-0000-0000-000000000002'$q$,
  'owning creator can delete a published product variant'
);
select is(
  (select count(*)::integer from public.inventory
   where variant_id='63000000-0000-0000-0000-000000000002'),
  0,
  'deleting a variant cascades its inventory row'
);
select is(
  (select count(*)::integer from public.creator_product_change_events
   where product_id='62000000-0000-0000-0000-000000000001'
     and table_name='product_variants' and record_id='63000000-0000-0000-0000-000000000002'
     and operation='DELETE' and before_data->>'name'='New Size' and after_data is null),
  1,
  'variant deletion writes one complete before-image audit event'
);
select is(
  (select count(*)::integer from public.creator_product_change_events
   where product_id='62000000-0000-0000-0000-000000000001'
     and table_name='inventory' and record_id='63000000-0000-0000-0000-000000000002'
     and operation='DELETE' and before_data->>'quantity_on_hand'='0' and after_data is null),
  1,
  'cascaded inventory deletion writes one complete before-image audit event'
);
select ok(not exists (
  select 1 from public.creator_product_change_events
  where product_id='62000000-0000-0000-0000-000000000001'
    and table_name='inventory' and record_id='63000000-0000-0000-0000-000000000002'
    and operation='DELETE' and (before_data is null or after_data is not null)
), 'inventory cascade audit snapshot is complete and unambiguous');

reset role;
select set_config('request.jwt.claim.sub','61000000-0000-0000-0000-000000000002',true);
select set_config('request.jwt.claims',
  '{"sub":"61000000-0000-0000-0000-000000000002","role":"authenticated"}',true);
set local role authenticated;

select lives_ok(
  $q$update public.products set name='Unauthorized Change'
     where id='62000000-0000-0000-0000-000000000001'$q$,
  'a different creator update is safely filtered by row-level security'
);
select is(
  (select count(*)::integer from public.products
   where id='62000000-0000-0000-0000-000000000001' and name='Unauthorized Change'),
  0,
  'a different creator cannot change another creator published product'
);
select is(
  (select count(*)::integer from public.creator_product_change_events
   where product_id='62000000-0000-0000-0000-000000000001'),
  0,
  'a different creator cannot read another creator audit history'
);
select throws_ok(
  $q$update public.products set status='draft'
     where id='62000000-0000-0000-0000-000000000001'$q$,
  '42501',
  'permission denied for table products',
  'creator cannot unpublish or otherwise change moderation status'
);

reset role;
select is(
  (select status from public.products where id='62000000-0000-0000-0000-000000000001'),
  'published',
  'blocked status mutation leaves the product published'
);

select * from finish();
rollback;
