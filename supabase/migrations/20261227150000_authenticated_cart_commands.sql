-- KREATIVE POD authenticated cart commands.
-- Cart mutation is exposed only through narrowly scoped SECURITY DEFINER RPCs.
-- This migration does not create orders, reserve inventory, charge payments or enable checkout.

begin;

create or replace function public.kp_cart_add_item(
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
  v_user_id uuid := auth.uid();
  v_cart_id uuid;
  v_cart_item_id uuid;
  v_quantity integer;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '42501';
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

  insert into public.kp_carts(customer_user_id, currency, status, expires_at)
  values (v_user_id, 'KES', 'active', now() + interval '30 days')
  on conflict (customer_user_id) where customer_user_id is not null and status = 'active'
  do update set updated_at = now()
  returning id into v_cart_id;

  insert into public.kp_cart_items(cart_id, product_id, variant_id, quantity)
  values (v_cart_id, p_product_id, p_variant_id, p_quantity)
  on conflict (cart_id, variant_id)
  do update set quantity = public.kp_cart_items.quantity + excluded.quantity,
                updated_at = now()
  where public.kp_cart_items.quantity + excluded.quantity <= 100
  returning id, public.kp_cart_items.quantity into v_cart_item_id, v_quantity;

  if v_cart_item_id is null then
    raise exception 'Cart quantity cannot exceed 100 for one option' using errcode = '22023';
  end if;

  update public.kp_carts set updated_at = now() where id = v_cart_id;
  return query select v_cart_id, v_cart_item_id, v_quantity;
end;
$$;

create or replace function public.kp_cart_set_quantity(
  p_cart_item_id uuid,
  p_quantity integer
)
returns integer
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_quantity integer;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if p_quantity is null or p_quantity < 1 or p_quantity > 100 then
    raise exception 'Quantity must be between 1 and 100' using errcode = '22023';
  end if;

  update public.kp_cart_items ci
     set quantity = p_quantity, updated_at = now()
    from public.kp_carts c
   where ci.id = p_cart_item_id
     and c.id = ci.cart_id
     and c.customer_user_id = auth.uid()
     and c.status = 'active'
  returning ci.quantity into v_quantity;

  if v_quantity is null then
    raise exception 'Cart item not found' using errcode = 'P0002';
  end if;
  return v_quantity;
end;
$$;

create or replace function public.kp_cart_remove_item(p_cart_item_id uuid)
returns boolean
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_deleted integer;
begin
  if auth.uid() is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  delete from public.kp_cart_items ci
   using public.kp_carts c
   where ci.id = p_cart_item_id
     and c.id = ci.cart_id
     and c.customer_user_id = auth.uid()
     and c.status = 'active';

  get diagnostics v_deleted = row_count;
  if v_deleted = 0 then
    raise exception 'Cart item not found' using errcode = 'P0002';
  end if;
  return true;
end;
$$;

revoke all on function public.kp_cart_add_item(uuid, uuid, integer) from public, anon;
revoke all on function public.kp_cart_set_quantity(uuid, integer) from public, anon;
revoke all on function public.kp_cart_remove_item(uuid) from public, anon;
grant execute on function public.kp_cart_add_item(uuid, uuid, integer) to authenticated;
grant execute on function public.kp_cart_set_quantity(uuid, integer) to authenticated;
grant execute on function public.kp_cart_remove_item(uuid) to authenticated;

comment on function public.kp_cart_add_item(uuid, uuid, integer) is
  'Adds a currently published KES product option to the caller active cart. Does not reserve stock or create an order.';
comment on function public.kp_cart_set_quantity(uuid, integer) is
  'Changes quantity only for a cart item belonging to the authenticated caller.';
comment on function public.kp_cart_remove_item(uuid) is
  'Removes only a cart item belonging to the authenticated caller.';

commit;
