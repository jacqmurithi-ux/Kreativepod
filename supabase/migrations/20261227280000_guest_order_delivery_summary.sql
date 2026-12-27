-- Guest order history exposes the immutable delivery charge and method.
-- Address, recipient and contact snapshots remain private. No commerce activation.

begin;

-- PostgreSQL cannot change a function's OUT/RETURNS TABLE row type with
-- CREATE OR REPLACE. Drop the prior signature inside this migration transaction
-- before recreating it with the delivery-fee column.
drop function public.kp_guest_order_lookup(text, text);

create function public.kp_guest_order_lookup(
  p_order_number text,
  p_order_access_secret text
)
returns table(
  order_number text,
  currency char(3),
  merchandise_subtotal_minor bigint,
  delivery_fee_minor bigint,
  total_minor bigint,
  status text,
  payment_status text,
  delivery_method text,
  placed_at timestamptz,
  items jsonb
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
  select o.order_number, o.currency, o.merchandise_subtotal_minor,
    o.delivery_fee_minor, o.total_minor, o.status, o.payment_status,
    o.delivery_method, o.placed_at,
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

revoke all on function public.kp_guest_order_lookup(text,text) from public, authenticated;
grant execute on function public.kp_guest_order_lookup(text,text) to anon;

comment on function public.kp_guest_order_lookup(text,text) is
  'Returns guest order item, merchandise, delivery-fee and delivery-method snapshots only when order number and 256-bit access secret match. Never returns delivery address or guest contact details.';

commit;
