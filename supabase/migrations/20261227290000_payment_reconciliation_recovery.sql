-- KREATIVE POD: payment reconciliation visibility and concurrency-safe webhook recovery.
-- Provider polling remains request-driven; no scheduler or hosted configuration is enabled.
begin;

alter table public.kp_payment_webhook_events
  add column processing_started_at timestamptz null;

create index kp_payment_webhook_recovery_idx
  on public.kp_payment_webhook_events(processing_started_at, received_at)
  where processing_status in ('received','failed','processing');

create or replace function public.kp_payment_webhook_claim(
  p_provider_event_id text,
  p_stale_after interval default interval '2 minutes'
)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_claimed uuid;
begin
  if p_provider_event_id is null or length(p_provider_event_id) not between 1 and 300
     or p_stale_after is null or p_stale_after < interval '30 seconds'
     or p_stale_after > interval '30 minutes' then
    raise exception 'Invalid webhook claim parameters' using errcode = '22023';
  end if;

  update public.kp_payment_webhook_events e
     set processing_status = 'processing',
         processing_started_at = clock_timestamp(),
         failure_code = null,
         processed_at = null
   where e.provider = 'paystack'
     and e.provider_event_id = p_provider_event_id
     and (
       e.processing_status in ('received','failed')
       or (e.processing_status = 'processing'
           and coalesce(e.processing_started_at, e.received_at) < clock_timestamp() - p_stale_after)
     )
  returning e.id into v_claimed;

  return v_claimed is not null;
end;
$$;

create or replace function public.kp_payment_customer_status(
  p_order_id uuid default null,
  p_order_number text default null,
  p_order_access_secret text default null,
  p_user_id uuid default null
)
returns table(
  order_id uuid,
  order_number text,
  order_status text,
  payment_status text,
  total_minor bigint,
  currency char(3),
  delivery_method text,
  reservation_expires_at timestamptz,
  reservation_active boolean,
  attempts jsonb
)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_order public.kp_orders%rowtype;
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

  return query
  select v_order.id, v_order.order_number, v_order.status, v_order.payment_status,
    v_order.total_minor, v_order.currency, v_order.delivery_method::text,
    (select min(r.expires_at) from public.kp_inventory_reservations r
      where r.order_id = v_order.id and r.status = 'reserved'),
    exists(select 1 from public.kp_inventory_reservations r
      where r.order_id = v_order.id and r.status = 'reserved' and r.expires_at > clock_timestamp())
      and not exists(select 1 from public.kp_inventory_reservations r
      where r.order_id = v_order.id and r.status = 'reserved' and r.expires_at <= clock_timestamp()),
    coalesce((select jsonb_agg(jsonb_build_object(
      'status', a.status,
      'provider_reference', a.provider_reference,
      'amount_minor', a.amount_minor,
      'currency', a.currency,
      'created_at', a.created_at,
      'verified_at', a.verified_at
    ) order by a.created_at desc)
      from public.kp_payment_attempts a
      where a.order_id = v_order.id and a.provider = 'paystack'), '[]'::jsonb);
end;
$$;

revoke all on function public.kp_payment_webhook_claim(text,interval) from public, anon, authenticated;
revoke all on function public.kp_payment_customer_status(uuid,text,text,uuid) from public, anon, authenticated;
grant execute on function public.kp_payment_webhook_claim(text,interval) to service_role;
grant execute on function public.kp_payment_customer_status(uuid,text,text,uuid) to service_role;
grant select, update on public.kp_payment_webhook_events to service_role;

comment on function public.kp_payment_webhook_claim(text,interval) is
  'Atomic compare-and-set claim for received/failed webhook events and expired processing leases; concurrent deliveries cannot both own the same lease.';
comment on function public.kp_payment_customer_status(uuid,text,text,uuid) is
  'Returns order payment state and a redacted Paystack attempt timeline only after signed-in ownership or guest access-secret verification.';


create or replace function public.kp_inventory_expire_pickup_reservations(
  p_batch_size integer default 100
)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_reservation record;
  v_processed integer := 0;
  v_expired_order_ids uuid[] := array[]::uuid[];
begin
  if p_batch_size is null or p_batch_size < 1 or p_batch_size > 500 then
    raise exception 'Batch size must be between 1 and 500'
      using errcode = '22023';
  end if;

  for v_reservation in
    select r.id, r.order_id, r.variant_id, r.quantity
      from public.kp_inventory_reservations r
      join public.kp_orders o on o.id = r.order_id
     where r.status = 'reserved'
       and r.expires_at <= clock_timestamp()
       and o.status = 'pending_payment'
       and o.payment_status in ('unpaid','failed')
     order by r.expires_at, r.id
     limit p_batch_size
     for update of r skip locked
  loop
    -- Serialize expiry work by order. Concurrent workers may have locked
    -- different reservation rows for the same order; without this transaction
    -- lock, each can observe the other's still-reserved row and neither will
    -- mark the now-fully-released order expired.
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended(v_reservation.order_id::text, 0)
    );

    update public.inventory
       set quantity_reserved = quantity_reserved - v_reservation.quantity,
           updated_at = clock_timestamp()
     where variant_id = v_reservation.variant_id
       and quantity_reserved >= v_reservation.quantity;

    if not found then
      raise exception 'Reserved inventory counter is inconsistent for reservation %',
        v_reservation.id using errcode = '23514';
    end if;

    update public.kp_inventory_reservations
       set status = 'expired',
           released_at = clock_timestamp(),
           release_reason = 'unpaid_order_reservation_expired'
     where id = v_reservation.id
       and status = 'reserved';

    if found then
      v_processed := v_processed + 1;
      v_expired_order_ids := array_append(v_expired_order_ids, v_reservation.order_id);
    end if;
  end loop;

  update public.kp_orders o
     set status = 'expired', updated_at = clock_timestamp()
   where o.id = any(v_expired_order_ids)
     and o.status = 'pending_payment'
     and o.payment_status in ('unpaid','failed')
     and not exists (
       select 1 from public.kp_inventory_reservations r
        where r.order_id = o.id and r.status = 'reserved'
     );

  return v_processed;
end;
$$;

revoke all on function public.kp_inventory_expire_pickup_reservations(integer)
  from public, anon, authenticated;
grant execute on function public.kp_inventory_expire_pickup_reservations(integer)
  to service_role;

comment on function public.kp_inventory_expire_pickup_reservations(integer) is
  'Bounded service-role worker: releases expired unpaid pickup and delivery reservations atomically and expires orders when all their reservations are released. A scheduler must be separately configured and verified.';


commit;
