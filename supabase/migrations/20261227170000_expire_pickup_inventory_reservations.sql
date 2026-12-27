-- KREATIVE POD: bounded expiry/release worker for unpaid pickup reservations.
-- The routine is callable only by service_role. Scheduling remains a separate gate.
begin;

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
       and o.delivery_method = 'pickup'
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
           release_reason = 'unpaid_pickup_reservation_expired'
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
  'Bounded service-role worker: releases expired unpaid pickup reservations atomically and expires orders when all their reservations are released. A scheduler must be separately configured and verified.';

commit;
