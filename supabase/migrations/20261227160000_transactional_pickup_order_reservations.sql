-- KREATIVE POD: atomic authenticated pickup-order creation and stock reservation.
-- This is an order-placement command only: it does not initiate payment, fulfilment,
-- digital delivery, ledger posting, earnings, payout or provider activity.
-- Only physical KES items and pickup are accepted in this first workflow.

begin;

create or replace function public.kp_order_create_pickup(
  p_idempotency_key text
)
returns table(order_id uuid, order_number text, total_minor bigint)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_user_id uuid := auth.uid();
  v_cart public.kp_carts%rowtype;
  v_item record;
  v_order_id uuid;
  v_order_number text;
  v_request_id uuid := gen_random_uuid();
  v_key_hash text;
  v_request_hash text;
  v_existing public.kp_idempotency_keys%rowtype;
  v_subtotal bigint := 0;
  v_total bigint;
  v_item_id uuid;
  v_response jsonb;
  v_line_count integer := 0;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if p_idempotency_key is null
     or length(p_idempotency_key) < 16
     or length(p_idempotency_key) > 200 then
    raise exception 'A 16-200 character idempotency key is required' using errcode = '22023';
  end if;

  v_key_hash := encode(extensions.digest(convert_to(p_idempotency_key, 'UTF8'), 'sha256'), 'hex');
  v_request_hash := encode(extensions.digest(
    convert_to('pickup:' || v_user_id::text, 'UTF8'), 'sha256'
  ), 'hex');

  insert into public.kp_idempotency_keys(
    scope, key_hash, actor_user_id, request_hash, resource_type, status, expires_at
  ) values (
    'order.create.pickup.v1', v_key_hash, v_user_id, v_request_hash,
    'kp_order', 'processing', now() + interval '24 hours'
  )
  on conflict (scope, key_hash) do nothing;

  if not found then
    select * into v_existing
      from public.kp_idempotency_keys
     where scope = 'order.create.pickup.v1' and key_hash = v_key_hash
     for update;
    if v_existing.actor_user_id is distinct from v_user_id
       or v_existing.request_hash <> v_request_hash then
      raise exception 'Idempotency key was already used for a different request'
        using errcode = '22023';
    end if;
    if v_existing.status = 'completed' then
      return query
      select (v_existing.response_snapshot->>'order_id')::uuid,
             v_existing.response_snapshot->>'order_number',
             (v_existing.response_snapshot->>'total_minor')::bigint;
      return;
    end if;
    raise exception 'An order request with this key is already being processed'
      using errcode = '55P03';
  end if;

  select * into v_cart
    from public.kp_carts
   where customer_user_id = v_user_id
     and status = 'active'
     and expires_at > now()
   for update;

  if not found then
    raise exception 'No active cart is available' using errcode = 'P0002';
  end if;
  if v_cart.currency <> 'KES' then
    raise exception 'Only KES carts are supported' using errcode = '22023';
  end if;

  -- Lock cart lines in deterministic order. Cart edits contend on these rows.
  perform ci.id
    from public.kp_cart_items ci
   where ci.cart_id = v_cart.id
   order by ci.variant_id, ci.id
   for update;

  select count(*) into v_line_count
    from public.kp_cart_items ci
   where ci.cart_id = v_cart.id;
  if v_line_count = 0 then
    raise exception 'Cart is empty' using errcode = '22023';
  end if;

  -- Reject unsupported products before creating any order evidence.
  if exists (
    select 1
      from public.kp_cart_items ci
      join public.products p on p.id = ci.product_id
      join public.product_variants v on v.id = ci.variant_id and v.product_id = p.id
     where ci.cart_id = v_cart.id
       and (p.status <> 'published' or not v.is_active or p.currency <> 'KES'
            or p.product_type <> 'physical'
            or not private.is_active_creator(p.creator_id))
  ) then
    raise exception 'Cart contains an unavailable or unsupported item'
      using errcode = '22023';
  end if;

  select coalesce(sum(v.price_minor * ci.quantity), 0)::bigint
    into v_subtotal
    from public.kp_cart_items ci
    join public.products p on p.id = ci.product_id
    join public.product_variants v on v.id = ci.variant_id and v.product_id = p.id
   where ci.cart_id = v_cart.id;

  if v_subtotal <= 0 then
    raise exception 'Order total must be greater than zero' using errcode = '22023';
  end if;

  v_order_id := gen_random_uuid();
  v_order_number := 'KP-' || to_char(clock_timestamp() at time zone 'UTC', 'YYYYMMDDHH24MISSMS')
                    || '-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));

  insert into public.kp_orders(
    id, order_number, customer_user_id, currency, merchandise_subtotal_minor,
    discount_total_minor, delivery_method, delivery_location_snapshot,
    status, payment_status, placed_at
  ) values (
    v_order_id, v_order_number, v_user_id, 'KES', v_subtotal,
    0, 'pickup', null, 'pending_payment', 'unpaid', now()
  );

  for v_item in
    select ci.id as cart_item_id, ci.product_id, ci.variant_id, ci.quantity,
           p.creator_id, p.name as product_name, p.product_type,
           v.name as variant_name, v.sku, v.price_minor
      from public.kp_cart_items ci
      join public.products p on p.id = ci.product_id
      join public.product_variants v on v.id = ci.variant_id and v.product_id = p.id
     where ci.cart_id = v_cart.id
     order by ci.variant_id, ci.id
  loop
    -- Conditional update is the final stock guard. Concurrent orders serialize
    -- on this inventory row; failure aborts the entire transaction.
    update public.inventory
       set quantity_reserved = quantity_reserved + v_item.quantity,
           updated_at = now()
     where variant_id = v_item.variant_id
       and quantity_on_hand - quantity_reserved >= v_item.quantity;

    if not found then
      raise exception 'Insufficient stock for variant %', v_item.variant_id
        using errcode = '23514';
    end if;

    insert into public.kp_order_items(
      order_id, creator_id, product_id, variant_id, product_name_snapshot,
      product_type_snapshot, sku_snapshot, variant_name_snapshot, quantity,
      unit_price_minor, list_subtotal_minor, discount_minor, currency
    ) values (
      v_order_id, v_item.creator_id, v_item.product_id, v_item.variant_id,
      v_item.product_name, v_item.product_type, v_item.sku, v_item.variant_name,
      v_item.quantity, v_item.price_minor, v_item.price_minor * v_item.quantity,
      0, 'KES'
    ) returning id into v_item_id;

    insert into public.kp_inventory_reservations(
      order_id, order_item_id, variant_id, quantity, status, expires_at
    ) values (
      v_order_id, v_item_id, v_item.variant_id, v_item.quantity,
      'reserved', now() + interval '20 minutes'
    );
  end loop;

  update public.kp_carts
     set status = 'converted', updated_at = now()
   where id = v_cart.id and status = 'active';

  if not found then
    raise exception 'Cart changed while placing the order' using errcode = '40001';
  end if;

  v_total := v_subtotal;
  insert into public.kp_commerce_audit_events(
    actor_user_id, actor_type, action, resource_type, resource_id,
    request_id, after_snapshot, reason
  ) values (
    v_user_id, 'customer', 'pickup_order_created', 'kp_order', v_order_id,
    v_request_id,
    jsonb_build_object('order_number', v_order_number, 'total_minor', v_total,
                       'currency', 'KES', 'delivery_method', 'pickup',
                       'reservation_count', v_line_count),
    'Customer placed a pickup order; payment remains unpaid and disabled'
  );

  insert into public.kp_outbox_events(
    aggregate_type, aggregate_id, event_type, payload, dedupe_key
  ) values (
    'kp_order', v_order_id, 'commerce.pickup_order.created',
    jsonb_build_object('order_id', v_order_id, 'order_number', v_order_number,
                       'customer_user_id', v_user_id, 'total_minor', v_total,
                       'currency', 'KES', 'payment_status', 'unpaid'),
    'pickup-order-created:' || v_order_id::text
  );

  v_response := jsonb_build_object(
    'order_id', v_order_id, 'order_number', v_order_number, 'total_minor', v_total
  );
  update public.kp_idempotency_keys
     set status = 'completed', resource_id = v_order_id,
         response_snapshot = v_response, updated_at = now()
   where scope = 'order.create.pickup.v1' and key_hash = v_key_hash;

  return query select v_order_id, v_order_number, v_total;
end;
$$;

revoke all on function public.kp_order_create_pickup(text) from public, anon;
grant execute on function public.kp_order_create_pickup(text) to authenticated;

comment on function public.kp_order_create_pickup(text) is
  'Creates a pickup-only physical KES order and reserves stock atomically. No payment, fulfilment, digital delivery, ledger or payout is initiated.';

commit;
