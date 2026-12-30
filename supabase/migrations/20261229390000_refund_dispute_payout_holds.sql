-- Keep creator payout eligibility synchronized with active refund and dispute cases.

begin;

create or replace function public.kp_sync_commerce_finance_hold()
returns trigger language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_order_id uuid; v_hold_code text; v_is_open boolean;
begin
  if tg_table_name='kp_refunds' then
    v_order_id:=new.order_id;
    v_hold_code:='refund_hold';
    v_is_open:=new.status in ('requested','approved','processing','succeeded');
    if not v_is_open and exists(select 1 from public.kp_refunds r
      where r.order_id=v_order_id and r.id<>new.id
        and r.status in ('requested','approved','processing','succeeded')) then
      v_is_open:=true;
    end if;
  else
    v_order_id:=new.order_id;
    v_hold_code:='dispute_hold';
    v_is_open:=new.status in ('open','investigating');
    if not v_is_open and exists(select 1 from public.kp_disputes d
      where d.order_id=v_order_id and d.id<>new.id and d.status in ('open','investigating')) then
      v_is_open:=true;
    end if;
  end if;

  if v_is_open then
    insert into public.kp_finance_reconciliation_holds(order_id,hold_code,details)
    values(v_order_id,v_hold_code,jsonb_build_object('source_table',tg_table_name,
      'source_id',new.id,'source_status',new.status))
    on conflict(order_id,hold_code) do update set status='open',resolved_at=null,details=excluded.details;

    update public.kp_payout_items pi set status='held'
     where pi.status in ('draft','pending_approval','approved')
       and exists(select 1 from public.kp_payout_item_earning_entries pe
         join public.kp_creator_earning_entries e on e.id=pe.earning_entry_id
         join public.kp_order_items oi on oi.id=e.order_item_id
         where pe.payout_item_id=pi.id and oi.order_id=v_order_id
           and pe.status='reserved');
    update public.kp_payout_item_earning_entries pe set status='held',updated_at=now()
     where pe.status='reserved' and exists(
       select 1 from public.kp_creator_earning_entries e
       join public.kp_order_items oi on oi.id=e.order_item_id
       where e.id=pe.earning_entry_id and oi.order_id=v_order_id);
  else
    update public.kp_finance_reconciliation_holds set status='resolved',resolved_at=now()
     where order_id=v_order_id and hold_code=v_hold_code and status='open';
  end if;
  return new;
end $$;

create trigger kp_refunds_finance_hold_sync
after insert or update of status on public.kp_refunds
for each row execute function public.kp_sync_commerce_finance_hold();

create trigger kp_disputes_finance_hold_sync
after insert or update of status on public.kp_disputes
for each row execute function public.kp_sync_commerce_finance_hold();

revoke all on function public.kp_sync_commerce_finance_hold() from public,anon,authenticated;

commit;
