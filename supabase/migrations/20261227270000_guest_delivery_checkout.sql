-- KREATIVE POD guest delivery checkout.
-- Quotes are server-issued, address-bound and short-lived. Rates are configured server-side;
-- no rate is assumed or seeded. No payment, fulfilment or financial posting is initiated.

begin;

alter table public.kp_orders
  add column delivery_fee_minor bigint not null default 0
    check (delivery_fee_minor >= 0);

alter table public.kp_orders drop column total_minor;
alter table public.kp_orders add column total_minor bigint
  generated always as (merchandise_subtotal_minor - discount_total_minor + delivery_fee_minor) stored;

alter table public.kp_orders drop constraint kp_orders_delivery_snapshot;
alter table public.kp_orders add constraint kp_orders_delivery_snapshot check (
  (delivery_method = 'delivery' and delivery_location_snapshot is not null
    and jsonb_typeof(delivery_location_snapshot) = 'object' and delivery_fee_minor >= 0)
  or (delivery_method = 'pickup' and delivery_location_snapshot is null and delivery_fee_minor = 0)
);

create table public.kp_delivery_rate_cards (
  id uuid primary key default gen_random_uuid(),
  county text not null check (char_length(btrim(county)) between 2 and 120),
  town text not null check (char_length(btrim(town)) between 2 and 120),
  currency char(3) not null default 'KES' check (currency = 'KES'),
  fee_minor bigint not null check (fee_minor >= 0),
  version integer not null default 1 check (version > 0),
  status text not null default 'inactive' check (status in ('active','inactive','retired')),
  valid_from timestamptz not null default now(),
  valid_until timestamptz null,
  created_at timestamptz not null default now(),
  constraint kp_delivery_rate_cards_validity check (valid_until is null or valid_until > valid_from),
  constraint kp_delivery_rate_cards_zone_version_uq unique (county, town, version)
);
create index kp_delivery_rate_cards_lookup_idx
  on public.kp_delivery_rate_cards (lower(county), lower(town), status, valid_from desc);

create table public.kp_delivery_quotes (
  id uuid primary key default gen_random_uuid(),
  cart_id uuid not null references public.kp_carts(id) on delete restrict,
  guest_token_hash bytea not null check (octet_length(guest_token_hash) = 32),
  rate_card_id uuid not null references public.kp_delivery_rate_cards(id) on delete restrict,
  address_snapshot jsonb not null check (jsonb_typeof(address_snapshot) = 'object'),
  rate_snapshot jsonb not null check (jsonb_typeof(rate_snapshot) = 'object'),
  merchandise_subtotal_minor bigint not null check (merchandise_subtotal_minor > 0),
  delivery_fee_minor bigint not null check (delivery_fee_minor >= 0),
  currency char(3) not null default 'KES' check (currency = 'KES'),
  status text not null default 'open' check (status in ('open','consumed','expired','superseded')),
  expires_at timestamptz not null,
  consumed_order_id uuid null references public.kp_orders(id) on delete restrict,
  created_at timestamptz not null default now(),
  constraint kp_delivery_quotes_expiry check (expires_at > created_at),
  constraint kp_delivery_quotes_consumption check (
    (status = 'consumed' and consumed_order_id is not null)
    or (status <> 'consumed' and consumed_order_id is null)
  )
);
create index kp_delivery_quotes_guest_cart_idx
  on public.kp_delivery_quotes (guest_token_hash, cart_id, status, expires_at);

alter table public.kp_delivery_rate_cards enable row level security;
alter table public.kp_delivery_quotes enable row level security;
revoke all on public.kp_delivery_rate_cards, public.kp_delivery_quotes from public, anon, authenticated;

create or replace function public.kp_guest_delivery_quote(
  p_guest_cart_token text,
  p_recipient_name text,
  p_phone text,
  p_address_text text,
  p_town text,
  p_county text,
  p_delivery_instructions text default null
)
returns table(quote_id uuid, delivery_fee_minor bigint, currency char(3), expires_at timestamptz)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_cart public.kp_carts%rowtype;
  v_rate public.kp_delivery_rate_cards%rowtype;
  v_hash bytea;
  v_subtotal bigint;
  v_quote_id uuid;
  v_address jsonb;
begin
  if p_guest_cart_token is null or p_guest_cart_token !~ '^[0-9a-f]{64}$' then
    raise exception 'A valid guest cart credential is required' using errcode = '22023';
  end if;
  if p_recipient_name is null or length(btrim(p_recipient_name)) not between 2 and 160
     or p_phone is null or p_phone !~ '^\+?[0-9][0-9 ()-]{6,19}$'
     or p_address_text is null or length(btrim(p_address_text)) not between 5 and 500
     or p_town is null or length(btrim(p_town)) not between 2 and 120
     or p_county is null or length(btrim(p_county)) not between 2 and 120
     or (p_delivery_instructions is not null and length(p_delivery_instructions) > 1000) then
    raise exception 'Delivery recipient, phone and complete address details are required' using errcode = '22023';
  end if;

  v_hash := extensions.digest(convert_to(p_guest_cart_token, 'UTF8'), 'sha256');
  select * into v_cart from public.kp_carts
   where guest_token_hash = v_hash and customer_user_id is null
     and status = 'active' and expires_at > now() for update;
  if not found then raise exception 'No active guest cart is available' using errcode = 'P0002'; end if;
  if v_cart.currency <> 'KES' then raise exception 'Only KES delivery is supported' using errcode = '22023'; end if;
  if not exists (
    select 1 from public.kp_cart_items ci
    join public.products p on p.id=ci.product_id
    join public.product_variants v on v.id=ci.variant_id and v.product_id=p.id
    where ci.cart_id=v_cart.id and p.status='published' and v.is_active
      and p.currency='KES' and p.product_type='physical'
      and private.is_active_creator(p.creator_id)
  ) or exists (
    select 1 from public.kp_cart_items ci
    join public.products p on p.id=ci.product_id
    join public.product_variants v on v.id=ci.variant_id and v.product_id=p.id
    where ci.cart_id=v_cart.id and (p.status<>'published' or not v.is_active
      or p.currency<>'KES' or p.product_type<>'physical'
      or not private.is_active_creator(p.creator_id))
  ) then
    raise exception 'Cart must contain only available physical KES products' using errcode = '22023';
  end if;

  select coalesce(sum(v.price_minor * ci.quantity),0)::bigint into v_subtotal
   from public.kp_cart_items ci
   join public.product_variants v on v.id=ci.variant_id and v.product_id=ci.product_id
   where ci.cart_id=v_cart.id;
  if v_subtotal <= 0 then raise exception 'Cart is empty' using errcode = '22023'; end if;

  select * into v_rate from public.kp_delivery_rate_cards r
   where lower(btrim(r.county))=lower(btrim(p_county))
     and lower(btrim(r.town))=lower(btrim(p_town))
     and r.status='active' and r.currency='KES'
     and r.valid_from <= now() and (r.valid_until is null or r.valid_until > now())
   order by r.version desc limit 1;
  if not found then
    raise exception 'Delivery is not available for this town and county' using errcode = '22023';
  end if;

  v_address := jsonb_build_object(
    'recipient_name', btrim(p_recipient_name), 'phone', btrim(p_phone),
    'address_text', btrim(p_address_text), 'town', btrim(p_town),
    'county', btrim(p_county), 'country_code', 'KE',
    'delivery_instructions', nullif(btrim(coalesce(p_delivery_instructions,'')), '')
  );
  update public.kp_delivery_quotes set status='superseded'
   where guest_token_hash=v_hash and cart_id=v_cart.id and status='open';

  insert into public.kp_delivery_quotes(
    cart_id, guest_token_hash, rate_card_id, address_snapshot, rate_snapshot,
    merchandise_subtotal_minor, delivery_fee_minor, currency, expires_at
  ) values (
    v_cart.id, v_hash, v_rate.id, v_address,
    jsonb_build_object('rate_card_id',v_rate.id,'version',v_rate.version,
      'county',v_rate.county,'town',v_rate.town,'fee_minor',v_rate.fee_minor,'currency',v_rate.currency),
    v_subtotal, v_rate.fee_minor, 'KES', now()+interval '15 minutes'
  ) returning id into v_quote_id;

  return query select v_quote_id, v_rate.fee_minor, v_rate.currency, now()+interval '15 minutes';
end;
$$;

create or replace function public.kp_guest_order_create_delivery(
  p_guest_cart_token text,
  p_delivery_quote_id uuid,
  p_order_access_secret text,
  p_idempotency_key text,
  p_contact_name text,
  p_email text,
  p_phone text default null
)
returns table(order_id uuid, order_number text, merchandise_subtotal_minor bigint,
  delivery_fee_minor bigint, total_minor bigint, order_access_secret text)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_cart public.kp_carts%rowtype;
  v_quote public.kp_delivery_quotes%rowtype;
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
     or p_order_access_secret is null or p_order_access_secret !~ '^[0-9a-f]{64}$'
     or p_delivery_quote_id is null then
    raise exception 'Valid cart, order and delivery quote credentials are required' using errcode = '22023';
  end if;
  if p_idempotency_key is null or length(p_idempotency_key) not between 16 and 200
     or p_contact_name is null or length(btrim(p_contact_name)) not between 2 and 120
     or p_email is null or length(p_email)>254
     or p_email !~* '^[A-Z0-9.!#$%&''*+/=?^_`{|}~-]+@[A-Z0-9](?:[A-Z0-9-]{0,61}[A-Z0-9])?(?:\.[A-Z0-9](?:[A-Z0-9-]{0,61}[A-Z0-9])?)+$' then
    raise exception 'Valid contact and idempotency details are required' using errcode = '22023';
  end if;

  v_cart_hash := extensions.digest(convert_to(p_guest_cart_token,'UTF8'),'sha256');
  v_secret_hash := extensions.digest(convert_to(p_order_access_secret,'UTF8'),'sha256');
  v_key_hash := encode(extensions.digest(convert_to(p_guest_cart_token||':delivery:'||p_idempotency_key,'UTF8'),'sha256'),'hex');
  v_request_hash := encode(extensions.digest(convert_to(
    p_guest_cart_token||':'||p_delivery_quote_id::text||':'||p_order_access_secret||':'||
    lower(btrim(p_email))||':'||btrim(p_contact_name)||':'||coalesce(btrim(p_phone),''),'UTF8'),'sha256'),'hex');

  insert into public.kp_idempotency_keys(scope,key_hash,actor_user_id,request_hash,resource_type,status,expires_at)
  values ('order.create.guest.delivery.v1',v_key_hash,null,v_request_hash,'kp_order','processing',now()+interval '24 hours')
  on conflict(scope,key_hash) do nothing;
  if not found then
    select * into v_existing from public.kp_idempotency_keys
     where scope='order.create.guest.delivery.v1' and key_hash=v_key_hash for update;
    if v_existing.actor_user_id is not null or v_existing.request_hash<>v_request_hash then
      raise exception 'Idempotency key was already used for a different request' using errcode='22023';
    end if;
    if v_existing.status='completed' then
      return query select (v_existing.response_snapshot->>'order_id')::uuid,
        v_existing.response_snapshot->>'order_number',
        (v_existing.response_snapshot->>'merchandise_subtotal_minor')::bigint,
        (v_existing.response_snapshot->>'delivery_fee_minor')::bigint,
        (v_existing.response_snapshot->>'total_minor')::bigint,p_order_access_secret;
      return;
    end if;
    raise exception 'An order request with this key is already being processed' using errcode='55P03';
  end if;

  select * into v_cart from public.kp_carts
   where guest_token_hash=v_cart_hash and customer_user_id is null
     and status='active' and expires_at>now() for update;
  if not found then raise exception 'No active guest cart is available' using errcode='P0002'; end if;

  select * into v_quote from public.kp_delivery_quotes
   where id=p_delivery_quote_id and cart_id=v_cart.id and guest_token_hash=v_cart_hash
     and status='open' and expires_at>now() for update;
  if not found then raise exception 'Delivery quote is invalid, expired or belongs to another cart' using errcode='22023'; end if;

  perform ci.id from public.kp_cart_items ci
   where ci.cart_id=v_cart.id order by ci.variant_id,ci.id for update;
  select count(*) into v_line_count from public.kp_cart_items ci where ci.cart_id=v_cart.id;
  if v_line_count=0 then raise exception 'Cart is empty' using errcode='22023'; end if;
  if exists (
    select 1 from public.kp_cart_items ci
    join public.products p on p.id=ci.product_id
    join public.product_variants v on v.id=ci.variant_id and v.product_id=p.id
    where ci.cart_id=v_cart.id and (p.status<>'published' or not v.is_active
      or p.currency<>'KES' or p.product_type<>'physical'
      or not private.is_active_creator(p.creator_id))
  ) then raise exception 'Cart contains an unavailable or unsupported item' using errcode='22023'; end if;

  select coalesce(sum(v.price_minor*ci.quantity),0)::bigint into v_subtotal
   from public.kp_cart_items ci
   join public.product_variants v on v.id=ci.variant_id and v.product_id=ci.product_id
   where ci.cart_id=v_cart.id;
  if v_subtotal<=0 or v_subtotal<>v_quote.merchandise_subtotal_minor then
    raise exception 'Cart changed after the delivery quote; request a new quote' using errcode='40001';
  end if;

  v_order_id:=gen_random_uuid();
  v_order_number:='KP-'||to_char(clock_timestamp() at time zone 'UTC','YYYYMMDDHH24MISSMS')
    ||'-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,8));
  insert into public.kp_orders(
    id,order_number,guest_contact_name,guest_email,guest_phone,guest_access_secret_hash,
    currency,merchandise_subtotal_minor,discount_total_minor,delivery_fee_minor,
    delivery_method,delivery_location_snapshot,status,payment_status,placed_at
  ) values (
    v_order_id,v_order_number,btrim(p_contact_name),lower(btrim(p_email)),
    nullif(btrim(coalesce(p_phone,'')),''),v_secret_hash,'KES',v_subtotal,0,
    v_quote.delivery_fee_minor,'delivery',
    jsonb_build_object('address',v_quote.address_snapshot,'pricing',v_quote.rate_snapshot,
      'quoted_at',v_quote.created_at,'quote_id',v_quote.id,'quote_expires_at',v_quote.expires_at),
    'pending_payment','unpaid',now()
  );

  for v_item in
    select ci.product_id,ci.variant_id,ci.quantity,p.creator_id,p.name as product_name,
      p.product_type,v.name as variant_name,v.sku,v.price_minor
    from public.kp_cart_items ci
    join public.products p on p.id=ci.product_id
    join public.product_variants v on v.id=ci.variant_id and v.product_id=p.id
    where ci.cart_id=v_cart.id order by ci.variant_id,ci.id
  loop
    update public.inventory set quantity_reserved=quantity_reserved+v_item.quantity,updated_at=now()
     where variant_id=v_item.variant_id
       and quantity_on_hand-quantity_reserved>=v_item.quantity;
    if not found then raise exception 'Insufficient stock for variant %',v_item.variant_id using errcode='23514'; end if;
    insert into public.kp_order_items(
      order_id,creator_id,product_id,variant_id,product_name_snapshot,product_type_snapshot,
      sku_snapshot,variant_name_snapshot,quantity,unit_price_minor,list_subtotal_minor,discount_minor,currency
    ) values (
      v_order_id,v_item.creator_id,v_item.product_id,v_item.variant_id,v_item.product_name,
      v_item.product_type,v_item.sku,v_item.variant_name,v_item.quantity,v_item.price_minor,
      v_item.price_minor*v_item.quantity,0,'KES'
    ) returning id into v_item_id;
    insert into public.kp_inventory_reservations(order_id,order_item_id,variant_id,quantity,status,expires_at)
    values(v_order_id,v_item_id,v_item.variant_id,v_item.quantity,'reserved',now()+interval '20 minutes');
  end loop;

  update public.kp_carts set status='converted',updated_at=now() where id=v_cart.id and status='active';
  if not found then raise exception 'Guest cart changed while placing the order' using errcode='40001'; end if;
  update public.kp_delivery_quotes set status='consumed',consumed_order_id=v_order_id
   where id=v_quote.id and status='open';
  if not found then raise exception 'Delivery quote was already consumed' using errcode='40001'; end if;

  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    request_id,after_snapshot,reason)
  values(null,'customer','guest_delivery_order_created','kp_order',v_order_id,v_request_id,
    jsonb_build_object('order_number',v_order_number,'merchandise_subtotal_minor',v_subtotal,
      'delivery_fee_minor',v_quote.delivery_fee_minor,'total_minor',v_subtotal+v_quote.delivery_fee_minor,
      'currency','KES','delivery_method','delivery','reservation_count',v_line_count),
    'Guest placed an unpaid delivery order; payment and fulfilment remain inactive');

  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_order',v_order_id,'commerce.guest_delivery_order.created',
    jsonb_build_object('order_id',v_order_id,'order_number',v_order_number,
      'total_minor',v_subtotal+v_quote.delivery_fee_minor,'currency','KES','payment_status','unpaid'),
    'guest-delivery-order-created:'||v_order_id::text);

  v_response:=jsonb_build_object('order_id',v_order_id,'order_number',v_order_number,
    'merchandise_subtotal_minor',v_subtotal,'delivery_fee_minor',v_quote.delivery_fee_minor,
    'total_minor',v_subtotal+v_quote.delivery_fee_minor);
  update public.kp_idempotency_keys set status='completed',resource_id=v_order_id,
    response_snapshot=v_response,updated_at=now()
   where scope='order.create.guest.delivery.v1' and key_hash=v_key_hash;

  return query select v_order_id,v_order_number,v_subtotal,v_quote.delivery_fee_minor,
    v_subtotal+v_quote.delivery_fee_minor,p_order_access_secret;
end;
$$;

revoke all on function public.kp_guest_delivery_quote(text,text,text,text,text,text,text) from public, authenticated;
revoke all on function public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text) from public, authenticated;
grant execute on function public.kp_guest_delivery_quote(text,text,text,text,text,text,text) to anon;
grant execute on function public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text) to anon;


-- Accepted delivery address and tariff evidence cannot be rewritten after placement.
create or replace function public.kp_guard_order_delivery_snapshot_immutable()
returns trigger language plpgsql security definer
set search_path = pg_catalog, public as $$
begin
  if new.delivery_method is distinct from old.delivery_method
     or new.delivery_fee_minor is distinct from old.delivery_fee_minor
     or new.delivery_location_snapshot is distinct from old.delivery_location_snapshot then
    raise exception 'Order delivery terms and address snapshot are immutable' using errcode = '23514';
  end if;
  return new;
end;
$$;
revoke all on function public.kp_guard_order_delivery_snapshot_immutable() from public, anon, authenticated;
create trigger kp_orders_delivery_snapshot_immutable
before update on public.kp_orders for each row
execute function public.kp_guard_order_delivery_snapshot_immutable();

create or replace function public.kp_guard_delivery_quote_snapshot_immutable()
returns trigger language plpgsql security definer
set search_path = pg_catalog, public as $$
begin
  if new.cart_id is distinct from old.cart_id
     or new.guest_token_hash is distinct from old.guest_token_hash
     or new.rate_card_id is distinct from old.rate_card_id
     or new.address_snapshot is distinct from old.address_snapshot
     or new.rate_snapshot is distinct from old.rate_snapshot
     or new.merchandise_subtotal_minor is distinct from old.merchandise_subtotal_minor
     or new.delivery_fee_minor is distinct from old.delivery_fee_minor
     or new.currency is distinct from old.currency
     or new.expires_at is distinct from old.expires_at then
    raise exception 'Delivery quote terms are immutable' using errcode = '23514';
  end if;
  return new;
end;
$$;
revoke all on function public.kp_guard_delivery_quote_snapshot_immutable() from public, anon, authenticated;
create trigger kp_delivery_quotes_snapshot_immutable
before update on public.kp_delivery_quotes for each row
execute function public.kp_guard_delivery_quote_snapshot_immutable();

comment on table public.kp_delivery_rate_cards is
  'Server-managed KES county/town flat delivery tariffs. No tariff is active until explicitly configured.';
comment on table public.kp_delivery_quotes is
  'Short-lived guest-cart-bound delivery quotes with immutable address and rate snapshots.';
comment on function public.kp_guest_delivery_quote(text,text,text,text,text,text,text) is
  'Validates required Kenyan delivery address fields and active county/town coverage, then issues a 15-minute server-priced quote.';
comment on function public.kp_guest_order_create_delivery(text,uuid,text,text,text,text,text) is
  'Creates an unpaid guest delivery order from a valid quote, immutable address/rate snapshot and atomic inventory reservations. No payment or fulfilment.';

commit;
