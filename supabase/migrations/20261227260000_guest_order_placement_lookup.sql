-- KREATIVE POD guest pickup order placement and private order lookup.
-- Guest access uses independent 256-bit cart and order secrets; only SHA-256 hashes persist.
-- This creates unpaid orders and short-lived stock reservations only. No payment or fulfilment.
begin;

create or replace function public.kp_guest_order_create_pickup(
  p_guest_cart_token text,
  p_order_access_secret text,
  p_idempotency_key text,
  p_contact_name text,
  p_email text,
  p_phone text default null
)
returns table(order_id uuid, order_number text, total_minor bigint, order_access_secret text)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_cart public.kp_carts%rowtype;
  v_item record;
  v_order_id uuid;
  v_order_number text;
  v_request_id uuid := gen_random_uuid();
  v_cart_hash bytea;
  v_secret_hash bytea;
  v_key_hash text;
  v_request_hash text;
  v_existing public.kp_idempotency_keys%rowtype;
  v_subtotal bigint := 0;
  v_item_id uuid;
  v_response jsonb;
  v_line_count integer := 0;
begin
  if p_guest_cart_token is null or p_guest_cart_token !~ '^[0-9a-f]{64}$'
     or p_order_access_secret is null or p_order_access_secret !~ '^[0-9a-f]{64}$' then
    raise exception 'Valid guest cart and order access credentials are required' using errcode = '22023';
  end if;
  if p_idempotency_key is null or length(p_idempotency_key) < 16 or length(p_idempotency_key) > 200 then
    raise exception 'A 16-200 character idempotency key is required' using errcode = '22023';
  end if;
  if p_contact_name is null or length(btrim(p_contact_name)) not between 2 and 120 then
    raise exception 'A valid contact name is required' using errcode = '22023';
  end if;
  if p_email is null or length(p_email) > 254
     or p_email !~* '^[A-Z0-9.!#$%&''*+/=?^_`{|}~-]+@[A-Z0-9](?:[A-Z0-9-]{0,61}[A-Z0-9])?(?:\.[A-Z0-9](?:[A-Z0-9-]{0,61}[A-Z0-9])?)+$' then
    raise exception 'A valid email address is required' using errcode = '22023';
  end if;
  if p_phone is not null and length(btrim(p_phone)) not between 7 and 32 then
    raise exception 'Phone number must contain 7-32 characters' using errcode = '22023';
  end if;

  v_cart_hash := extensions.digest(convert_to(p_guest_cart_token, 'UTF8'), 'sha256');
  v_secret_hash := extensions.digest(convert_to(p_order_access_secret, 'UTF8'), 'sha256');
  v_key_hash := encode(extensions.digest(convert_to(p_guest_cart_token || ':' || p_idempotency_key, 'UTF8'), 'sha256'), 'hex');
  v_request_hash := encode(extensions.digest(convert_to(
    p_guest_cart_token || ':' || p_order_access_secret || ':' ||
    lower(btrim(p_email)) || ':' || btrim(p_contact_name) || ':' || coalesce(btrim(p_phone), ''),
    'UTF8'), 'sha256'), 'hex');

  insert into public.kp_idempotency_keys(
    scope, key_hash, actor_user_id, request_hash, resource_type, status, expires_at
  ) values (
    'order.create.guest.pickup.v1', v_key_hash, null, v_request_hash,
    'kp_order', 'processing', now() + interval '24 hours'
  ) on conflict (scope, key_hash) do nothing;

  if not found then
    select * into v_existing from public.kp_idempotency_keys
     where scope = 'order.create.guest.pickup.v1' and key_hash = v_key_hash for update;
    if v_existing.actor_user_id is not null or v_existing.request_hash <> v_request_hash then
      raise exception 'Idempotency key was already used for a different request' using errcode = '22023';
    end if;
    if v_existing.status = 'completed' then
      return query select (v_existing.response_snapshot->>'order_id')::uuid,
        v_existing.response_snapshot->>'order_number',
        (v_existing.response_snapshot->>'total_minor')::bigint, p_order_access_secret;
      return;
    end if;
    raise exception 'An order request with this key is already being processed' using errcode = '55P03';
  end if;

  select * into v_cart from public.kp_carts
   where guest_token_hash = v_cart_hash and customer_user_id is null
     and status = 'active' and expires_at > now() for update;
  if not found then
    raise exception 'No active guest cart is available' using errcode = 'P0002';
  end if;
  if v_cart.currency <> 'KES' then
    raise exception 'Only KES carts are supported' using errcode = '22023';
  end if;

  perform ci.id from public.kp_cart_items ci
   where ci.cart_id = v_cart.id order by ci.variant_id, ci.id for update;
  select count(*) into v_line_count from public.kp_cart_items ci where ci.cart_id = v_cart.id;
  if v_line_count = 0 then raise exception 'Cart is empty' using errcode = '22023'; end if;

  if exists (
    select 1 from public.kp_cart_items ci
    join public.products p on p.id = ci.product_id
    join public.product_variants v on v.id = ci.variant_id and v.product_id = p.id
    where ci.cart_id = v_cart.id
      and (p.status <> 'published' or not v.is_active or p.currency <> 'KES'
        or p.product_type <> 'physical' or not private.is_active_creator(p.creator_id))
  ) then
    raise exception 'Cart contains an unavailable or unsupported item' using errcode = '22023';
  end if;

  select coalesce(sum(v.price_minor * ci.quantity), 0)::bigint into v_subtotal
    from public.kp_cart_items ci
    join public.products p on p.id = ci.product_id
    join public.product_variants v on v.id = ci.variant_id and v.product_id = p.id
   where ci.cart_id = v_cart.id;
  if v_subtotal <= 0 then raise exception 'Order total must be greater than zero' using errcode = '22023'; end if;

  v_order_id := gen_random_uuid();
  v_order_number := 'KP-' || to_char(clock_timestamp() at time zone 'UTC', 'YYYYMMDDHH24MISSMS')
    || '-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8));

  insert into public.kp_orders(
    id, order_number, customer_user_id, guest_contact_name, guest_email, guest_phone,
    guest_access_secret_hash, currency, merchandise_subtotal_minor, discount_total_minor,
    delivery_method, delivery_location_snapshot, status, payment_status, placed_at
  ) values (
    v_order_id, v_order_number, null, btrim(p_contact_name), lower(btrim(p_email)),
    nullif(btrim(coalesce(p_phone, '')), ''), v_secret_hash, 'KES', v_subtotal, 0,
    'pickup', null, 'pending_payment', 'unpaid', now()
  );

  for v_item in
    select ci.product_id, ci.variant_id, ci.quantity, p.creator_id,
      p.name as product_name, p.product_type, v.name as variant_name, v.sku, v.price_minor
    from public.kp_cart_items ci
    join public.products p on p.id = ci.product_id
    join public.product_variants v on v.id = ci.variant_id and v.product_id = p.id
    where ci.cart_id = v_cart.id order by ci.variant_id, ci.id
  loop
    update public.inventory set quantity_reserved = quantity_reserved + v_item.quantity, updated_at = now()
     where variant_id = v_item.variant_id
       and quantity_on_hand - quantity_reserved >= v_item.quantity;
    if not found then
      raise exception 'Insufficient stock for variant %', v_item.variant_id using errcode = '23514';
    end if;

    insert into public.kp_order_items(
      order_id, creator_id, product_id, variant_id, product_name_snapshot, product_type_snapshot,
      sku_snapshot, variant_name_snapshot, quantity, unit_price_minor, list_subtotal_minor,
      discount_minor, currency
    ) values (
      v_order_id, v_item.creator_id, v_item.product_id, v_item.variant_id, v_item.product_name,
      v_item.product_type, v_item.sku, v_item.variant_name, v_item.quantity, v_item.price_minor,
      v_item.price_minor * v_item.quantity, 0, 'KES'
    ) returning id into v_item_id;

    insert into public.kp_inventory_reservations(order_id, order_item_id, variant_id, quantity, status, expires_at)
    values (v_order_id, v_item_id, v_item.variant_id, v_item.quantity, 'reserved', now() + interval '20 minutes');
  end loop;

  update public.kp_carts set status = 'converted', updated_at = now()
   where id = v_cart.id and status = 'active';
  if not found then raise exception 'Guest cart changed while placing the order' using errcode = '40001'; end if;

  insert into public.kp_commerce_audit_events(
    actor_user_id, actor_type, action, resource_type, resource_id, request_id, after_snapshot, reason
  ) values (
    null, 'customer', 'guest_pickup_order_created', 'kp_order', v_order_id, v_request_id,
    jsonb_build_object('order_number', v_order_number, 'total_minor', v_subtotal,
      'currency', 'KES', 'delivery_method', 'pickup', 'reservation_count', v_line_count),
    'Guest placed a pickup order; payment remains unpaid and disabled'
  );

  insert into public.kp_outbox_events(aggregate_type, aggregate_id, event_type, payload, dedupe_key)
  values ('kp_order', v_order_id, 'commerce.guest_pickup_order.created',
    jsonb_build_object('order_id', v_order_id, 'order_number', v_order_number,
      'total_minor', v_subtotal, 'currency', 'KES', 'payment_status', 'unpaid'),
    'guest-pickup-order-created:' || v_order_id::text);

  v_response := jsonb_build_object('order_id', v_order_id, 'order_number', v_order_number,
    'total_minor', v_subtotal);
  update public.kp_idempotency_keys set status = 'completed', resource_id = v_order_id,
    response_snapshot = v_response, updated_at = now()
   where scope = 'order.create.guest.pickup.v1' and key_hash = v_key_hash;

  return query select v_order_id, v_order_number, v_subtotal, p_order_access_secret;
end;
$$;

create or replace function public.kp_guest_order_lookup(
  p_order_number text,
  p_order_access_secret text
)
returns table(
  order_number text, currency char(3), merchandise_subtotal_minor bigint,
  total_minor bigint, status text, payment_status text, delivery_method text,
  placed_at timestamptz, items jsonb
)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_secret_hash bytea;
begin
  if p_order_number is null or length(p_order_number) not between 12 and 64
     or p_order_access_secret is null or p_order_access_secret !~ '^[0-9a-f]{64}$' then
    raise exception 'Order reference or access credential is invalid' using errcode = '22023';
  end if;
  v_secret_hash := extensions.digest(convert_to(p_order_access_secret, 'UTF8'), 'sha256');
  return query
  select o.order_number, o.currency, o.merchandise_subtotal_minor, o.total_minor,
    o.status, o.payment_status, o.delivery_method, o.placed_at,
    coalesce((select jsonb_agg(jsonb_build_object(
      'product_name', oi.product_name_snapshot, 'variant_name', oi.variant_name_snapshot,
      'quantity', oi.quantity, 'unit_price_minor', oi.unit_price_minor,
      'line_total_minor', oi.merchandise_total_minor, 'currency', oi.currency
    ) order by oi.created_at, oi.id) from public.kp_order_items oi where oi.order_id = o.id), '[]'::jsonb)
  from public.kp_orders o
  where o.order_number = p_order_number and o.customer_user_id is null
    and o.guest_access_secret_hash = v_secret_hash;
end;
$$;

revoke all on function public.kp_guest_order_create_pickup(text,text,text,text,text,text) from public, authenticated;
revoke all on function public.kp_guest_order_lookup(text,text) from public, authenticated;
grant execute on function public.kp_guest_order_create_pickup(text,text,text,text,text,text) to anon;
grant execute on function public.kp_guest_order_lookup(text,text) to anon;

comment on function public.kp_guest_order_create_pickup(text,text,text,text,text,text) is
  'Places an unpaid guest pickup order, stores only a hash of the separate 256-bit order access secret, and reserves stock atomically. No payment or fulfilment.';
comment on function public.kp_guest_order_lookup(text,text) is
  'Returns a guest order summary only when both order number and the 256-bit access secret match. Does not return guest contact details or secret hashes.';

commit;
