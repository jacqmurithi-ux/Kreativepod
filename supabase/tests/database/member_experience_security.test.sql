-- Exercise member isolation and server-side notification ownership with real JWT claims.
begin;
select plan(8);

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) values
  ('10000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'member-a@example.test', '', now(), '{"provider":"email","providers":["email"]}'::jsonb, '{"display_name":"Member A"}'::jsonb, now(), now()),
  ('10000000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'member-b@example.test', '', now(), '{"provider":"email","providers":["email"]}'::jsonb, '{"display_name":"Member B"}'::jsonb, now(), now())
on conflict (id) do nothing;

insert into public.creator_memberships (user_id, status)
values
  ('10000000-0000-0000-0000-000000000001', 'active'),
  ('10000000-0000-0000-0000-000000000002', 'active')
on conflict (user_id) do nothing;

insert into public.products (id, creator_id, slug, name, description, product_type, status, currency, base_price_minor, published_at)
values
  ('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 'member-a-public', 'Member A public product', '', 'physical', 'draft', 'KES', 1000, null),
  ('20000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000002', 'member-b-public', 'Member B public product', '', 'physical', 'draft', 'KES', 2000, null),
  ('20000000-0000-0000-0000-000000000003', '10000000-0000-0000-0000-000000000001', 'member-a-draft', 'Member A draft product', '', 'physical', 'draft', 'KES', 3000, null)
on conflict (id) do nothing;

-- Published fixture products must satisfy the public-photo publication invariant.
insert into public.product_media (id, product_id, storage_path, alt_text, is_primary)
values
  ('21000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001', 'member-a/one.jpg', 'Member A photo', true),
  ('21000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000002', 'member-b/two.jpg', 'Member B photo', true)
on conflict (id) do nothing;

insert into storage.objects (bucket_id, name)
values ('kp-product-media-public', 'member-a/one.jpg'),
       ('kp-product-media-public', 'member-b/two.jpg')
on conflict (bucket_id, name) do nothing;

update public.products set status = 'published', published_at = now()
where id in ('20000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000002');

insert into public.member_saved_products (user_id, product_id)
values
  ('10000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001'),
  ('10000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000002')
on conflict do nothing;

insert into public.user_notifications (id, user_id, event_type, title, body)
overriding system value values
  (900001, '10000000-0000-0000-0000-000000000001', 'creator_reactivated', 'Member A update', 'Private notification for member A.'),
  (900002, '10000000-0000-0000-0000-000000000002', 'creator_reactivated', 'Member B update', 'Private notification for member B.')
on conflict (id) do nothing;

set local role authenticated;
select set_config('request.jwt.claim.sub', '10000000-0000-0000-0000-000000000001', true);
select set_config('request.jwt.claims', '{"sub":"10000000-0000-0000-0000-000000000001","role":"authenticated"}', true);

select is(
  (select count(*)::integer from public.member_saved_products),
  1,
  'a member can see their own saved product'
);
select is(
  (select count(*)::integer from public.member_saved_products where user_id = '10000000-0000-0000-0000-000000000002'),
  0,
  'a member cannot read another member saved products'
);
select throws_ok(
  $query$insert into public.member_saved_products (user_id, product_id) values ('10000000-0000-0000-0000-000000000002', '20000000-0000-0000-0000-000000000001')$query$,
  '42501',
  'new row violates row-level security policy for table "member_saved_products"',
  'a member cannot save a product into another member account'
);
select throws_ok(
  $query$insert into public.member_saved_products (user_id, product_id) values ('10000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000003')$query$,
  '42501',
  'new row violates row-level security policy for table "member_saved_products"',
  'a member cannot save an unpublished product'
);
select is(
  (select count(*)::integer from public.user_notifications),
  1,
  'a member can read only their own notifications'
);
select throws_ok(
  $query$select public.mark_notification_read(900002)$query$,
  'P0002',
  'notification not found',
  'a member cannot mark another member notification as read'
);
select lives_ok(
  $query$select public.mark_notification_read(900001)$query$,
  'a member can mark their own notification as read'
);

reset role;
select ok(
  (select read_at is not null from public.user_notifications where id = 900001)
  and (select read_at is null from public.user_notifications where id = 900002),
  'notification read state changes only for its owner'
);

select * from finish();
rollback;
