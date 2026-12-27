-- KREATIVE POD guest cart commands.
-- Guest credentials are 256-bit random tokens supplied by the browser and stored
-- only as SHA-256 hashes. Anonymous clients never receive direct table privileges.
begin;

create or replace function public.kp_guest_cart_add_item(
  p_guest_token text,
  p_product_id uuid,
  p_variant_id uuid,
  p_quantity integer default 1
)
returns table(cart_id uuid, cart_item_id uuid, quantity integer)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_token_hash bytea;
  v_cart_id uuid;
  v_cart_item_id uuid;
  v_quantity integer;
begin
  if p_guest_token is null or p_guest_token !~ '^[0-9a-f]{64}$' then
    raise exception 'A valid guest cart credential is required' using errcode = '22023';
  end if;
  if p_quantity is null or p_quantity < 1 or p_quantity > 100 then
    raise exception 'Quantity must be between 1 and 100' using errcode = '22023';
  end if;

  perform 1
    from public.products p
    join public.product_variants v on v.product_id = p.id
   where p.id = p_product_id
     and v.id = p_variant_id
     and p.status = 'published'
     and v.is_active
     and p.currency = 'KES'
     and private.is_active_creator(p.creator_id);
  if not found then
    raise exception 'This product option is not currently available' using errcode = 'P0002';
  end if;

  v_token_hash := extensions.digest(convert_to(p_guest_token, 'UTF8'), 'sha256');

  insert into public.kp_carts(guest_token_hash, currency, status, expires_at)
  values (v_token_hash, 'KES', 'active', now() + interval '30 days')
  on conflict (guest_token_hash) where guest_token_hash is not null and status = 'active'
  do update set updated_at = now(),
                expires_at = greatest(public.kp_carts.expires_at, now() + interval '30 days')
  returning id into v_cart_id;

  insert into public.kp_cart_items as ci(cart_id, product_id, variant_id, quantity)
  values (v_cart_id, p_product_id, p_variant_id, p_quantity)
  on conflict (cart_id, variant_id)
  do update set quantity = ci.quantity + excluded.quantity,
                updated_at = now()
  where ci.quantity + excluded.quantity <= 100
  returning ci.id, ci.quantity into v_cart_item_id, v_quantity;

  if v_cart_item_id is null then
    raise exception 'Cart quantity cannot exceed 100 for one option' using errcode = '22023';
  end if;

  update public.kp_carts set updated_at = now() where id = v_cart_id;
  return query select v_cart_id, v_cart_item_id, v_quantity;
end;
$$;

create or replace function public.kp_guest_cart_get(p_guest_token text)
returns table(
  cart_item_id uuid,
  product_id uuid,
  product_name text,
  product_type text,
  variant_id uuid,
  variant_name text,
  price_minor bigint,
  currency char(3),
  quantity integer
)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_token_hash bytea;
begin
  if p_guest_token is null or p_guest_token !~ '^[0-9a-f]{64}$' then
    raise exception 'A valid guest cart credential is required' using errcode = '22023';
  end if;
  v_token_hash := extensions.digest(convert_to(p_guest_token, 'UTF8'), 'sha256');

  return query
  select ci.id, p.id, p.name, p.product_type, v.id, v.name,
         v.price_minor::bigint, p.currency::char(3), ci.quantity
    from public.kp_carts c
    join public.kp_cart_items ci on ci.cart_id = c.id
    join public.products p on p.id = ci.product_id
    join public.product_variants v on v.id = ci.variant_id and v.product_id = p.id
   where c.guest_token_hash = v_token_hash
     and c.status = 'active'
     and c.expires_at > now()
     and p.status = 'published'
     and v.is_active
     and p.currency = 'KES'
     and private.is_active_creator(p.creator_id)
   order by ci.created_at, ci.id;
end;
$$;

create or replace function public.kp_guest_cart_set_quantity(
  p_guest_token text,
  p_cart_item_id uuid,
  p_quantity integer
)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_token_hash bytea;
  v_quantity integer;
begin
  if p_guest_token is null or p_guest_token !~ '^[0-9a-f]{64}$' then
    raise exception 'A valid guest cart credential is required' using errcode = '22023';
  end if;
  if p_quantity is null or p_quantity < 1 or p_quantity > 100 then
    raise exception 'Quantity must be between 1 and 100' using errcode = '22023';
  end if;
  v_token_hash := extensions.digest(convert_to(p_guest_token, 'UTF8'), 'sha256');

  update public.kp_cart_items ci
     set quantity = p_quantity, updated_at = now()
    from public.kp_carts c
   where ci.id = p_cart_item_id
     and c.id = ci.cart_id
     and c.guest_token_hash = v_token_hash
     and c.status = 'active'
     and c.expires_at > now()
  returning ci.quantity into v_quantity;

  if v_quantity is null then
    raise exception 'Guest cart item not found' using errcode = 'P0002';
  end if;
  return v_quantity;
end;
$$;

create or replace function public.kp_guest_cart_remove_item(
  p_guest_token text,
  p_cart_item_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_token_hash bytea;
  v_deleted integer;
begin
  if p_guest_token is null or p_guest_token !~ '^[0-9a-f]{64}$' then
    raise exception 'A valid guest cart credential is required' using errcode = '22023';
  end if;
  v_token_hash := extensions.digest(convert_to(p_guest_token, 'UTF8'), 'sha256');

  delete from public.kp_cart_items ci
   using public.kp_carts c
   where ci.id = p_cart_item_id
     and c.id = ci.cart_id
     and c.guest_token_hash = v_token_hash
     and c.status = 'active'
     and c.expires_at > now();

  get diagnostics v_deleted = row_count;
  if v_deleted = 0 then
    raise exception 'Guest cart item not found' using errcode = 'P0002';
  end if;
  return true;
end;
$$;

revoke all on function public.kp_guest_cart_add_item(text, uuid, uuid, integer) from public, authenticated;
revoke all on function public.kp_guest_cart_get(text) from public, authenticated;
revoke all on function public.kp_guest_cart_set_quantity(text, uuid, integer) from public, authenticated;
revoke all on function public.kp_guest_cart_remove_item(text, uuid) from public, authenticated;
grant execute on function public.kp_guest_cart_add_item(text, uuid, uuid, integer) to anon;
grant execute on function public.kp_guest_cart_get(text) to anon;
grant execute on function public.kp_guest_cart_set_quantity(text, uuid, integer) to anon;
grant execute on function public.kp_guest_cart_remove_item(text, uuid) to anon;

comment on function public.kp_guest_cart_add_item(text, uuid, uuid, integer) is
  'Adds a published KES product to a token-authenticated guest cart. Token is SHA-256 hashed; no stock reservation or order creation.';
comment on function public.kp_guest_cart_get(text) is
  'Returns only the guest cart bound to the supplied 256-bit token. Does not expose cart headers or credentials.';
comment on function public.kp_guest_cart_set_quantity(text, uuid, integer) is
  'Changes quantity only for an item in the guest cart bound to the supplied token.';
comment on function public.kp_guest_cart_remove_item(text, uuid) is
  'Removes only an item in the guest cart bound to the supplied token.';

commit;
