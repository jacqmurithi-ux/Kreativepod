-- KREATIVE POD: order-item snapshots are append-only evidence.
-- Corrections must be represented by explicit adjustment/refund records, never by
-- rewriting the product, creator, quantity or price captured at order placement.
begin;

create or replace function private.kp_reject_order_item_mutation()
returns trigger
language plpgsql
security invoker
set search_path = pg_catalog, public, private
as $$
begin
  raise exception 'Order item snapshots are immutable; record a compensating adjustment instead'
    using errcode = '55000';
end;
$$;

revoke all on function private.kp_reject_order_item_mutation() from public, anon, authenticated;

drop trigger if exists kp_order_items_immutable on public.kp_order_items;
create trigger kp_order_items_immutable
before update or delete on public.kp_order_items
for each row execute function private.kp_reject_order_item_mutation();

comment on function private.kp_reject_order_item_mutation() is
  'Rejects mutation of order-item snapshots. Corrections use separate auditable adjustment records.';

commit;
