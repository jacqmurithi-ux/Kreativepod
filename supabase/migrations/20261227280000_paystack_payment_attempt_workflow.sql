-- KREATIVE POD: server-owned Paystack payment attempts and verified payment evidence.
-- The integration is test-mode-only and disabled unless explicitly enabled in Edge Function secrets.
-- No live key is accepted; no fulfilment, ledger, earnings, commission or payout is triggered.

begin;

alter table public.kp_payment_attempts
  add column authorization_url text null,
  add column provider_transaction_id numeric(20,0) null
    check (provider_transaction_id is null or provider_transaction_id >= 0),
  add column verified_at timestamptz null;

alter table public.kp_payment_attempts
  add constraint kp_payment_attempts_authorization_url_check
  check (authorization_url is null or authorization_url like 'https://checkout.paystack.com/%');

create or replace function public.kp_payment_order_authorize(
  p_order_id uuid default null,
  p_order_number text default null,
  p_order_access_secret text default null,
  p_user_id uuid default null
)
returns table(order_id uuid, order_number text, amount_minor bigint, currency char(3), customer_email text)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_order public.kp_orders%rowtype;
  v_order_id uuid;
  v_secret_hash bytea;
begin
  if p_user_id is not null then
    if p_order_id is null or p_order_number is not null or p_order_access_secret is not null then
      raise exception 'Invalid authenticated order identity' using errcode = '22023';
    end if;
    select * into v_order from public.kp_orders
      where id = p_order_id and customer_user_id = p_user_id;
  else
    if p_order_id is not null or p_order_number is null
       or p_order_access_secret is null or p_order_access_secret !~ '^[0-9a-f]{64}$' then
      raise exception 'Invalid guest order identity' using errcode = '22023';
    end if;
    v_secret_hash := extensions.digest(convert_to(p_order_access_secret, 'UTF8'), 'sha256');
    select * into v_order from public.kp_orders
      where order_number = p_order_number and customer_user_id is null
        and guest_access_secret_hash = v_secret_hash;
  end if;

  if not found then
    raise exception 'Order was not found or access was denied' using errcode = 'P0002';
  end if;

  -- Match the reservation worker's lock order: reservations first, then the order row.
  -- This avoids a payment/expiry deadlock and prevents payment against released stock.
  v_order_id := v_order.id;
  perform r.id from public.kp_inventory_reservations r
   where r.order_id = v_order_id and r.status = 'reserved'
   order by r.id for update;
  select * into v_order from public.kp_orders where id = v_order_id for update;
  if not found then
    raise exception 'Order was not found or access was denied' using errcode = 'P0002';
  end if;
  if (p_user_id is not null and v_order.customer_user_id is distinct from p_user_id)
     or (p_user_id is null and (
       v_order.customer_user_id is not null
       or v_order.guest_access_secret_hash is distinct from v_secret_hash
     )) then
    raise exception 'Order was not found or access was denied' using errcode = 'P0002';
  end if;

  if v_order.status <> 'pending_payment'
     or v_order.payment_status not in ('unpaid','failed')
     or v_order.currency <> 'KES'
     or v_order.total_minor <= 0 then
    raise exception 'Order is not eligible for payment' using errcode = '23514';
  end if;
  if not exists (
    select 1 from public.kp_inventory_reservations r
     where r.order_id = v_order.id and r.status = 'reserved' and r.expires_at > now()
  ) or exists (
    select 1 from public.kp_inventory_reservations r
     where r.order_id = v_order.id and r.status = 'reserved' and r.expires_at <= now()
  ) then
    raise exception 'Order inventory reservation is no longer active' using errcode = '23514';
  end if;

  return query select v_order.id, v_order.order_number, v_order.total_minor,
    v_order.currency, v_order.guest_email;
end;
$$;

create or replace function public.kp_payment_attempt_create(
  p_order_id uuid,
  p_idempotency_hash text
)
returns table(attempt_id uuid, provider_reference text, amount_minor bigint,
  currency char(3), attempt_status text, authorization_url text)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_order public.kp_orders%rowtype;
  v_order_id uuid;
  v_attempt public.kp_payment_attempts%rowtype;
  v_fingerprint text;
  v_reference text;
  v_request_id uuid := gen_random_uuid();
begin
  if p_order_id is null or p_idempotency_hash is null
     or p_idempotency_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Valid order and hashed idempotency key are required' using errcode = '22023';
  end if;

  select * into v_order from public.kp_orders where id = p_order_id;
  if not found then raise exception 'Order is not eligible for payment' using errcode = '23514'; end if;
  v_order_id := v_order.id;

  -- Serialize against the reservation-expiry worker using its reservation-first lock order.
  perform r.id from public.kp_inventory_reservations r
   where r.order_id = v_order_id and r.status = 'reserved'
   order by r.id for update;
  select * into v_order from public.kp_orders where id = v_order_id for update;
  if not found or v_order.status <> 'pending_payment'
     or v_order.payment_status not in ('unpaid','failed')
     or v_order.currency <> 'KES' or v_order.total_minor <= 0 then
    raise exception 'Order is not eligible for payment' using errcode = '23514';
  end if;
  if not exists (
    select 1 from public.kp_inventory_reservations r
     where r.order_id = v_order.id and r.status = 'reserved' and r.expires_at > now()
  ) or exists (
    select 1 from public.kp_inventory_reservations r
     where r.order_id = v_order.id and r.status = 'reserved' and r.expires_at <= now()
  ) then
    raise exception 'Order inventory reservation is no longer active' using errcode = '23514';
  end if;

  v_fingerprint := encode(extensions.digest(convert_to(
    v_order.id::text || ':' || v_order.total_minor::text || ':' || v_order.currency::text,
    'UTF8'), 'sha256'), 'hex');

  select * into v_attempt from public.kp_payment_attempts
   where idempotency_key = p_idempotency_hash for update;
  if found then
    if v_attempt.order_id <> v_order.id or v_attempt.request_fingerprint <> v_fingerprint then
      raise exception 'Payment idempotency key was reused for another request' using errcode = '22023';
    end if;
    return query select v_attempt.id, v_attempt.provider_reference, v_attempt.amount_minor,
      v_attempt.currency, v_attempt.status, v_attempt.authorization_url;
    return;
  end if;

  -- A browser reload may lose its idempotency key. Reuse the single active attempt
  -- for this order so the customer can safely resume the same hosted checkout.
  select * into v_attempt from public.kp_payment_attempts a
   where a.order_id = v_order.id and a.status in ('created','pending')
   order by a.created_at desc, a.id desc limit 1 for update;
  if found then
    if v_attempt.request_fingerprint <> v_fingerprint then
      raise exception 'Active payment attempt does not match the current order snapshot'
        using errcode = '23514';
    end if;
    return query select v_attempt.id, v_attempt.provider_reference, v_attempt.amount_minor,
      v_attempt.currency, v_attempt.status, v_attempt.authorization_url;
    return;
  end if;

  v_reference := 'KP-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 28));
  insert into public.kp_payment_attempts(
    order_id, provider, provider_reference, idempotency_key,
    amount_minor, currency, status, request_fingerprint
  ) values (
    v_order.id, 'paystack', v_reference, p_idempotency_hash,
    v_order.total_minor, v_order.currency, 'created', v_fingerprint
  ) returning * into v_attempt;

  insert into public.kp_commerce_audit_events(
    actor_user_id, actor_type, action, resource_type, resource_id,
    request_id, after_snapshot, reason
  ) values (
    v_order.customer_user_id, 'customer', 'paystack_payment_attempt_created',
    'kp_payment_attempt', v_attempt.id, v_request_id,
    jsonb_build_object('order_id', v_order.id, 'reference', v_attempt.provider_reference,
      'amount_minor', v_attempt.amount_minor, 'currency', v_attempt.currency, 'status', v_attempt.status),
    'Payment attempt prepared using the server order total; no provider call occurs unless the test-mode gate is enabled'
  );

  return query select v_attempt.id, v_attempt.provider_reference, v_attempt.amount_minor,
    v_attempt.currency, v_attempt.status, v_attempt.authorization_url;
end;
$$;

create or replace function public.kp_payment_attempt_mark_initialized(
  p_attempt_id uuid,
  p_access_code text,
  p_authorization_url text,
  p_provider_message text default null
)
returns table(attempt_id uuid, provider_reference text, amount_minor bigint,
  currency char(3), attempt_status text, authorization_url text)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_attempt public.kp_payment_attempts%rowtype;
begin
  if p_attempt_id is null or p_access_code is null
     or length(p_access_code) not between 1 and 160
     or p_authorization_url is null
     or p_authorization_url not like 'https://checkout.paystack.com/%' then
    raise exception 'Invalid Paystack initialization response' using errcode = '22023';
  end if;

  select * into v_attempt from public.kp_payment_attempts
   where id = p_attempt_id and provider = 'paystack' for update;
  if not found then raise exception 'Payment attempt not found' using errcode = 'P0002'; end if;
  if v_attempt.status = 'created' then
    update public.kp_payment_attempts set
      status = 'pending',
      authorization_url = p_authorization_url,
      provider_response = jsonb_build_object(
        'message', left(coalesce(p_provider_message, ''), 240),
        'initialized', true
      )
    where id = v_attempt.id returning * into v_attempt;
  elsif v_attempt.status <> 'pending' or v_attempt.authorization_url is distinct from p_authorization_url then
    raise exception 'Payment attempt is no longer initializable' using errcode = '23514';
  end if;

  return query select v_attempt.id, v_attempt.provider_reference, v_attempt.amount_minor,
    v_attempt.currency, v_attempt.status, v_attempt.authorization_url;
end;
$$;

create or replace function public.kp_payment_attempt_apply_verification(
  p_provider_reference text,
  p_provider_status text,
  p_amount_minor bigint,
  p_currency text,
  p_provider_transaction_id numeric default null
)
returns table(attempt_id uuid, order_id uuid, attempt_status text, payment_status text)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_attempt public.kp_payment_attempts%rowtype;
  v_order public.kp_orders%rowtype;
  v_new_status text;
  v_payment_status text;
  v_already_succeeded boolean;
  v_request_id uuid := gen_random_uuid();
begin
  if p_provider_reference is null or p_provider_status is null or p_provider_status not in
     ('success','failed','abandoned','pending','ongoing','processing','reversed')
     or p_amount_minor is null or p_currency is null then
    raise exception 'Invalid provider verification evidence' using errcode = '22023';
  end if;

  select * into v_attempt from public.kp_payment_attempts
   where provider = 'paystack' and provider_reference = p_provider_reference for update;
  if not found then raise exception 'Payment reference is not recognized' using errcode = 'P0002'; end if;
  -- Reservation-first lock ordering matches the expiry worker and serializes payment
  -- acceptance against stock release.
  perform r.id from public.kp_inventory_reservations r
   where r.order_id = v_attempt.order_id and r.status = 'reserved'
   order by r.id for update;
  select * into v_order from public.kp_orders where id = v_attempt.order_id for update;
  v_already_succeeded := v_attempt.status = 'succeeded';

  if p_amount_minor <> v_attempt.amount_minor or upper(p_currency) <> v_attempt.currency
     or v_order.total_minor <> v_attempt.amount_minor then
    raise exception 'Provider amount or currency does not match the order snapshot'
      using errcode = '23514';
  end if;

  v_new_status := case
    when p_provider_status = 'success' then 'succeeded'
    when p_provider_status = 'reversed' then 'reversed'
    when p_provider_status in ('failed','abandoned') then 'failed'
    else 'pending'
  end;
  if v_attempt.status = 'succeeded' and v_new_status <> 'succeeded' then
    raise exception 'A successful payment cannot be downgraded by stale evidence' using errcode = '23514';
  end if;
  if v_attempt.status = 'reversed' and v_new_status <> 'reversed' then
    raise exception 'A reversed payment cannot be restored by stale evidence' using errcode = '23514';
  end if;
  if v_new_status = 'succeeded' and not v_already_succeeded then
    if v_order.status <> 'pending_payment' or v_order.payment_status in ('paid','reversed') then
      raise exception 'Order is no longer eligible to accept this payment' using errcode = '23514';
    end if;
    if not exists (
      select 1 from public.kp_inventory_reservations r
       where r.order_id = v_order.id and r.status = 'reserved' and r.expires_at > now()
    ) or exists (
      select 1 from public.kp_inventory_reservations r
       where r.order_id = v_order.id and r.status = 'reserved' and r.expires_at <= now()
    ) then
      raise exception 'Payment succeeded after inventory reservation expiry; manual reconciliation is required'
        using errcode = '23514';
    end if;
  end if;

  update public.kp_payment_attempts set
    status = v_new_status,
    completed_at = case when v_new_status in ('succeeded','failed','expired','reversed') then coalesce(completed_at, now()) else null end,
    provider_transaction_id = coalesce(p_provider_transaction_id, provider_transaction_id),
    verified_at = now()
  where id = v_attempt.id returning * into v_attempt;

  v_payment_status := case
    when v_new_status = 'succeeded' then 'paid'
    when v_new_status = 'reversed' then 'reversed'
    when v_new_status = 'failed' and v_order.payment_status <> 'paid' then 'failed'
    else v_order.payment_status
  end;

  if v_new_status in ('succeeded','reversed','failed') then
    update public.kp_orders set payment_status = v_payment_status,
      status = case when v_new_status = 'succeeded' then 'paid' else status end,
      updated_at = now()
    where id = v_order.id;
  end if;

  if v_new_status = 'succeeded' and not v_already_succeeded then
    insert into public.kp_commerce_audit_events(
      actor_user_id, actor_type, action, resource_type, resource_id,
      request_id, after_snapshot, reason
    ) values (
      null, 'system', 'paystack_payment_verified', 'kp_order', v_order.id,
      v_request_id,
      jsonb_build_object('attempt_id', v_attempt.id, 'reference', v_attempt.provider_reference,
        'amount_minor', v_attempt.amount_minor, 'currency', v_attempt.currency),
      'Payment verified server-side; no fulfilment, ledger, earnings or payout action was triggered'
    );

    insert into public.kp_outbox_events(
      aggregate_type, aggregate_id, event_type, payload, dedupe_key
    ) values (
      'kp_order', v_order.id, 'commerce.payment.succeeded',
      jsonb_build_object('order_id', v_order.id, 'payment_attempt_id', v_attempt.id,
        'provider', 'paystack', 'reference', v_attempt.provider_reference,
        'amount_minor', v_attempt.amount_minor, 'currency', v_attempt.currency),
      'payment-succeeded:' || v_attempt.id::text
    ) on conflict (dedupe_key) where dedupe_key is not null do nothing;
  end if;

  return query select v_attempt.id, v_order.id, v_attempt.status, v_payment_status;
end;
$$;

create or replace function public.kp_guard_payment_attempt_transition()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $$
begin
  if new.order_id is distinct from old.order_id
     or new.provider is distinct from old.provider
     or new.provider_reference is distinct from old.provider_reference
     or new.idempotency_key is distinct from old.idempotency_key
     or new.amount_minor is distinct from old.amount_minor
     or new.currency is distinct from old.currency
     or new.request_fingerprint is distinct from old.request_fingerprint then
    raise exception 'Payment attempt identity and amount are immutable' using errcode = '23514';
  end if;

  if old.authorization_url is not null and new.authorization_url is distinct from old.authorization_url then
    raise exception 'Payment checkout URL is immutable once issued' using errcode = '23514';
  end if;

  if not (
    new.status = old.status
    or (old.status = 'created' and new.status in ('pending','succeeded','failed','expired','reversed'))
    or (old.status = 'pending' and new.status in ('succeeded','failed','expired','reversed'))
    or (old.status = 'failed' and new.status in ('succeeded','reversed'))
    or (old.status = 'succeeded' and new.status = 'reversed')
  ) then
    raise exception 'Invalid payment attempt state transition' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger kp_payment_attempt_transition_guard
before update on public.kp_payment_attempts
for each row execute function public.kp_guard_payment_attempt_transition();
revoke all on function public.kp_guard_payment_attempt_transition() from public, anon, authenticated;

revoke all on function public.kp_payment_order_authorize(uuid,text,text,uuid) from public, anon, authenticated;
revoke all on function public.kp_payment_attempt_create(uuid,text) from public, anon, authenticated;
revoke all on function public.kp_payment_attempt_mark_initialized(uuid,text,text,text) from public, anon, authenticated;
revoke all on function public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric) from public, anon, authenticated;
grant execute on function public.kp_payment_order_authorize(uuid,text,text,uuid) to service_role;
grant execute on function public.kp_payment_attempt_create(uuid,text) to service_role;
grant execute on function public.kp_payment_attempt_mark_initialized(uuid,text,text,text) to service_role;
grant execute on function public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric) to service_role;

grant select on public.kp_payment_attempts to service_role;
grant select, insert, update on public.kp_payment_webhook_events to service_role;

comment on function public.kp_payment_order_authorize(uuid,text,text,uuid) is
  'Internal service-role order ownership and guest-secret check for payment actions. Never exposed to browser roles.';
comment on function public.kp_payment_attempt_create(uuid,text) is
  'Creates or replays a hash-idempotent Paystack attempt using the locked server order total and active inventory reservations.';
comment on function public.kp_payment_attempt_apply_verification(text,text,bigint,text,numeric) is
  'Applies only server-verified provider status after exact reference, amount and KES currency reconciliation. Emits an audit/outbox event only; no fulfilment or financial distribution.';

commit;
