-- KREATIVE POD guest-contact and member-notification integration hardening.
-- Enforces a reachable phone contact for every guest order and provides a
-- member-scoped notification acknowledgement RPC.
begin;
create or replace function public.kp_require_guest_order_phone()
returns trigger language plpgsql security definer
set search_path = pg_catalog, public as $$
begin
  if new.customer_user_id is null
     and (new.guest_phone is null
       or length(btrim(new.guest_phone)) not between 7 and 32
       or btrim(new.guest_phone) !~ '^\\+?[0-9][0-9 ()-]{6,30}$') then
    raise exception 'A valid guest contact phone number is required for every order'
      using errcode = '22023';
  end if;
  return new;
end;
$$;
revoke all on function public.kp_require_guest_order_phone() from public, anon, authenticated;
drop trigger if exists kp_orders_require_guest_phone on public.kp_orders;
create trigger kp_orders_require_guest_phone
before insert or update of customer_user_id, guest_phone on public.kp_orders
for each row execute function public.kp_require_guest_order_phone();

-- The legacy RPC has a different return type. PostgreSQL cannot replace a
-- function while changing its return type, so remove the exact signature
-- before recreating the member-scoped boolean contract.
drop function if exists public.mark_notification_read(bigint);
create function public.mark_notification_read(notification_id bigint)
returns boolean language plpgsql security definer
set search_path = pg_catalog, public as $$
declare
  v_user_id uuid := auth.uid();
  v_updated integer;
begin
  if v_user_id is null then
    raise exception 'Authentication is required' using errcode = '42501';
  end if;
  update public.user_notifications
     set read_at = coalesce(read_at, clock_timestamp())
   where id = notification_id and user_id = v_user_id;
  get diagnostics v_updated = row_count;
  if v_updated <> 1 then
    raise exception 'notification not found' using errcode = 'P0002';
  end if;
  return true;
end;
$$;
revoke all on function public.mark_notification_read(bigint) from public, anon;
grant execute on function public.mark_notification_read(bigint) to authenticated;
comment on function public.mark_notification_read(bigint) is
  'Marks only the authenticated member own notification as read; safe to retry.';
comment on function public.kp_require_guest_order_phone() is
  'Rejects guest orders without a valid telephone contact, regardless of checkout RPC path.';
commit;
