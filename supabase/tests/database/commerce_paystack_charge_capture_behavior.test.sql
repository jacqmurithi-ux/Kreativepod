-- Behavioral PostgreSQL coverage for verified Paystack processing-charge capture.
-- All records are synthetic and rolled back; no provider or hosted service is contacted.
begin;
select plan(19);

insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) values (
  '71000000-0000-0000-0000-000000000001','authenticated','authenticated',
  'paystack-charge-fixture@example.test','',now(),
  '{"provider":"email","providers":["email"]}'::jsonb,'{}'::jsonb,now(),now()
) on conflict (id) do nothing;

insert into public.creator_memberships(user_id,status)
values ('71000000-0000-0000-0000-000000000001','active')
on conflict (user_id) do update set status='active';

insert into public.products (
  id,creator_id,slug,name,description,product_type,status,currency,
  base_price_minor,published_at
) values (
  '72000000-0000-0000-0000-000000000001',
  '71000000-0000-0000-0000-000000000001',
  'paystack-charge-fixture','Paystack Charge Fixture',
  'Synthetic product used only by the local database test.',
  'physical','draft','KES',1000,null
);

insert into public.product_variants(id,product_id,name,price_minor,is_active)
values (
  '73000000-0000-0000-0000-000000000001',
  '72000000-0000-0000-0000-000000000001','Default',1000,true
);

insert into public.kp_orders (
  id,order_number,customer_user_id,currency,merchandise_subtotal_minor,
  discount_total_minor,delivery_fee_minor,delivery_method,
  delivery_location_snapshot,status,payment_status
) values
  ('74000000-0000-0000-0000-000000000001','KP-CHARGE-SUCCESS-01','71000000-0000-0000-0000-000000000001','KES',1000,0,0,'pickup',null,'pending_payment','unpaid'),
  ('74000000-0000-0000-0000-000000000002','KP-CHARGE-ZERO-0001','71000000-0000-0000-0000-000000000001','KES',1000,0,0,'pickup',null,'pending_payment','unpaid'),
  ('74000000-0000-0000-0000-000000000003','KP-CHARGE-MISSING-01','71000000-0000-0000-0000-000000000001','KES',1000,0,0,'pickup',null,'pending_payment','unpaid'),
  ('74000000-0000-0000-0000-000000000004','KP-CHARGE-FAILED-01','71000000-0000-0000-0000-000000000001','KES',1000,0,0,'pickup',null,'pending_payment','unpaid');

insert into public.kp_order_items (
  id,order_id,creator_id,product_id,variant_id,product_name_snapshot,
  product_type_snapshot,variant_name_snapshot,quantity,unit_price_minor,
  list_subtotal_minor,discount_minor,currency
) values
  ('75000000-0000-0000-0000-000000000001','74000000-0000-0000-0000-000000000001','71000000-0000-0000-0000-000000000001','72000000-0000-0000-0000-000000000001','73000000-0000-0000-0000-000000000001','Charge fixture','physical','Default',1,1000,1000,0,'KES'),
  ('75000000-0000-0000-0000-000000000002','74000000-0000-0000-0000-000000000001','71000000-0000-0000-0000-000000000001','72000000-0000-0000-0000-000000000001','73000000-0000-0000-0000-000000000001','Charge fixture','physical','Default',1,1000,1000,0,'KES'),
  ('75000000-0000-0000-0000-000000000003','74000000-0000-0000-0000-000000000002','71000000-0000-0000-0000-000000000001','72000000-0000-0000-0000-000000000001','73000000-0000-0000-0000-000000000001','Charge fixture','physical','Default',1,1000,1000,0,'KES'),
  ('75000000-0000-0000-0000-000000000004','74000000-0000-0000-0000-000000000003','71000000-0000-0000-0000-000000000001','72000000-0000-0000-0000-000000000001','73000000-0000-0000-0000-000000000001','Charge fixture','physical','Default',1,1000,1000,0,'KES'),
  ('75000000-0000-0000-0000-000000000005','74000000-0000-0000-0000-000000000004','71000000-0000-0000-0000-000000000001','72000000-0000-0000-0000-000000000001','73000000-0000-0000-0000-000000000001','Charge fixture','physical','Default',1,1000,1000,0,'KES');

insert into public.kp_inventory_reservations (
  id,order_id,order_item_id,variant_id,quantity,status,expires_at
) values
  ('76000000-0000-0000-0000-000000000001','74000000-0000-0000-0000-000000000001','75000000-0000-0000-0000-000000000001','73000000-0000-0000-0000-000000000001',1,'reserved',now()+interval '20 minutes'),
  ('76000000-0000-0000-0000-000000000002','74000000-0000-0000-0000-000000000001','75000000-0000-0000-0000-000000000002','73000000-0000-0000-0000-000000000001',1,'reserved',now()+interval '20 minutes'),
  ('76000000-0000-0000-0000-000000000003','74000000-0000-0000-0000-000000000002','75000000-0000-0000-0000-000000000003','73000000-0000-0000-0000-000000000001',1,'reserved',now()+interval '20 minutes'),
  ('76000000-0000-0000-0000-000000000004','74000000-0000-0000-0000-000000000003','75000000-0000-0000-0000-000000000004','73000000-0000-0000-0000-000000000001',1,'reserved',now()+interval '20 minutes'),
  ('76000000-0000-0000-0000-000000000005','74000000-0000-0000-0000-000000000004','75000000-0000-0000-0000-000000000005','73000000-0000-0000-0000-000000000001',1,'reserved',now()+interval '20 minutes');

-- Direct fixture inserts bypass the order-placement command that normally increments
-- inventory.quantity_reserved. Seed the counter to match all five live reservations.
insert into public.inventory (variant_id, quantity_on_hand, quantity_reserved)
values ('73000000-0000-0000-0000-000000000001', 5, 5);

insert into public.kp_payment_attempts (
  id,order_id,provider,provider_reference,idempotency_key,amount_minor,
  currency,status,request_fingerprint
) values
  ('77000000-0000-0000-0000-000000000001','74000000-0000-0000-0000-000000000001','paystack','KP-CHARGE-SUCCESS-0001','8100000000000000000000000000000000000000000000000000000000000001',1000,'KES','pending',repeat('a',64)),
  ('77000000-0000-0000-0000-000000000002','74000000-0000-0000-0000-000000000002','paystack','KP-CHARGE-ZERO-000001','8100000000000000000000000000000000000000000000000000000000000002',1000,'KES','pending',repeat('b',64)),
  ('77000000-0000-0000-0000-000000000003','74000000-0000-0000-0000-000000000003','paystack','KP-CHARGE-MISSING-0001','8100000000000000000000000000000000000000000000000000000000000003',1000,'KES','pending',repeat('c',64)),
  ('77000000-0000-0000-0000-000000000004','74000000-0000-0000-0000-000000000004','paystack','KP-CHARGE-FAILED-00001','8100000000000000000000000000000000000000000000000000000000000004',1000,'KES','pending',repeat('d',64));

select lives_ok(
  $q$select * from public.kp_payment_attempt_apply_verification_with_charge(
    'KP-CHARGE-SUCCESS-0001','success',1000,'KES',900001,125
  )$q$,
  'successful verified payment captures the actual provider charge'
);
select is((select status from public.kp_payment_attempts where id='77000000-0000-0000-0000-000000000001'),
  'succeeded','successful verification advances the attempt');
select is((select provider_charge_minor from public.kp_payment_attempts where id='77000000-0000-0000-0000-000000000001'),
  125::bigint,'successful verification stores the provider charge in minor units');
select ok((select provider_charge_verified_at is not null from public.kp_payment_attempts where id='77000000-0000-0000-0000-000000000001'),
  'captured provider charge has a verification timestamp');

select lives_ok(
  $q$select * from public.kp_payment_attempt_apply_verification_with_charge(
    'KP-CHARGE-SUCCESS-0001','success',1000,'KES',900001,125
  )$q$,
  'duplicate successful evidence with the same fee is idempotent'
);
select is((select count(*)::integer from public.kp_payment_attempts
  where id='77000000-0000-0000-0000-000000000001' and provider_charge_minor=125),
  1,'duplicate evidence retains exactly one captured charge');
select is((select count(*)::integer from public.kp_outbox_events
  where dedupe_key='payment-succeeded:77000000-0000-0000-0000-000000000001'),
  1,'duplicate successful evidence does not duplicate the payment outbox event');

select throws_ok(
  $q$select * from public.kp_payment_attempt_apply_verification_with_charge(
    'KP-CHARGE-SUCCESS-0001','success',1000,'KES',900001,126
  )$q$,
  '23514','Verified provider charge conflicts with previously captured evidence',
  'conflicting provider charge evidence is rejected'
);
select is((select provider_charge_minor from public.kp_payment_attempts where id='77000000-0000-0000-0000-000000000001'),
  125::bigint,'conflicting evidence cannot overwrite the original verified charge');

select lives_ok(
  $q$select * from public.kp_payment_attempt_apply_verification_with_charge(
    'KP-CHARGE-ZERO-000001','success',1000,'KES',900002,0
  )$q$,
  'a verified zero processing charge is accepted'
);
select is((select provider_charge_minor from public.kp_payment_attempts where id='77000000-0000-0000-0000-000000000002'),
  0::bigint,'zero is stored as evidence and is not confused with a missing fee');
select ok((select provider_charge_verified_at is not null from public.kp_payment_attempts where id='77000000-0000-0000-0000-000000000002'),
  'verified zero charge receives a verification timestamp');

select lives_ok(
  $q$select * from public.kp_payment_attempt_apply_verification_with_charge(
    'KP-CHARGE-MISSING-0001','success',1000,'KES',900003,null
  )$q$,
  'successful payment without provider fee evidence remains processable but uncosted'
);
select is((select provider_charge_minor from public.kp_payment_attempts where id='77000000-0000-0000-0000-000000000003'),
  null::bigint,'missing fee evidence remains NULL for downstream accounting hold');
select ok((select provider_charge_verified_at is null from public.kp_payment_attempts where id='77000000-0000-0000-0000-000000000003'),
  'missing fee evidence has no provider-charge verification timestamp');

select throws_ok(
  $q$select * from public.kp_payment_attempt_apply_verification_with_charge(
    'KP-CHARGE-FAILED-00001','failed',1000,'KES',900004,125
  )$q$,
  '23514','Provider processing charge can only be recorded for a successful payment',
  'a failed payment cannot capture a provider processing charge'
);
select is((select status from public.kp_payment_attempts where id='77000000-0000-0000-0000-000000000004'),
  'pending','failed-payment rejection rolls back the underlying verification update');
select is((select payment_status from public.kp_orders where id='74000000-0000-0000-0000-000000000004'),
  'unpaid','failed-payment rejection leaves the order payment state unchanged');
select is((select provider_charge_minor from public.kp_payment_attempts where id='77000000-0000-0000-0000-000000000004'),
  null::bigint,'failed-payment rejection stores no provider charge');

select * from finish();
rollback;
