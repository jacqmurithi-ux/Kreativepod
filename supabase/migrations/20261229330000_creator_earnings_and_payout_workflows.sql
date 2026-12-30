-- KREATIVE POD order earnings and scheduled payout preparation/reconciliation.
-- This migration adds no provider transfers, payout scheduler, or automatic financial activation.

begin;

alter table public.kp_platform_fee_entries
  drop constraint if exists kp_platform_fee_entries_ledger_transaction_id_key;

create table public.kp_finance_reconciliation_holds (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.kp_orders(id) on delete restrict,
  hold_code text not null check (char_length(hold_code) between 1 and 80),
  status text not null default 'open' check (status in ('open','resolved')),
  details jsonb not null default '{}'::jsonb check (jsonb_typeof(details)='object'),
  created_at timestamptz not null default now(),
  resolved_at timestamptz null,
  constraint kp_finance_hold_resolution_check check (
    (status='resolved' and resolved_at is not null) or (status='open' and resolved_at is null)
  ),
  constraint kp_finance_hold_order_code_uq unique(order_id,hold_code)
);
create index kp_finance_holds_open_idx on public.kp_finance_reconciliation_holds(order_id,status);
alter table public.kp_finance_reconciliation_holds enable row level security;
create policy kp_finance_holds_admin_read on public.kp_finance_reconciliation_holds
  for select to authenticated using ((select private.is_platform_admin()));
create policy kp_finance_holds_creator_read on public.kp_finance_reconciliation_holds
  for select to authenticated using (exists(
    select 1 from public.kp_order_items oi where oi.order_id=kp_finance_reconciliation_holds.order_id
      and oi.creator_id=(select auth.uid())
  ));
revoke all on public.kp_finance_reconciliation_holds from anon,authenticated;
grant select on public.kp_finance_reconciliation_holds to authenticated;

create table public.kp_payout_item_earning_entries (
  id uuid primary key default gen_random_uuid(),
  payout_item_id uuid not null references public.kp_payout_items(id) on delete restrict,
  earning_entry_id uuid not null references public.kp_creator_earning_entries(id) on delete restrict,
  status text not null default 'reserved' check (status in ('held','reserved','paid','released')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kp_payout_item_earning_pair_uq unique(payout_item_id,earning_entry_id)
);
create unique index kp_payout_earning_one_active_uq
  on public.kp_payout_item_earning_entries(earning_entry_id)
  where status in ('reserved','paid');
alter table public.kp_payout_item_earning_entries enable row level security;
create policy kp_payout_item_earning_creator_read on public.kp_payout_item_earning_entries
  for select to authenticated using (exists(
    select 1 from public.kp_creator_earning_entries e
    where e.id=earning_entry_id and e.creator_id=(select auth.uid())
  ));
create policy kp_payout_item_earning_admin_read on public.kp_payout_item_earning_entries
  for select to authenticated using ((select private.is_platform_admin()));
revoke all on public.kp_payout_item_earning_entries from anon,authenticated;
grant select on public.kp_payout_item_earning_entries to authenticated;

create or replace function public.kp_finance_post_order_earnings(
  p_order_id uuid,p_request_id uuid
) returns table(result_status text,reason_code text,ledger_transaction_id uuid)
language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare
  v_order public.kp_orders%rowtype;
  v_attempt public.kp_payment_attempts%rowtype;
  v_policy public.kp_platform_fee_policies%rowtype;
  v_existing uuid;
  v_hold text;
  v_item record;
  v_financial_id uuid;
  v_financial_status text;
  v_creator_account uuid;
  v_system_accounts jsonb:='{}'::jsonb;
  v_entries jsonb:='[]'::jsonb;
  v_ledger_id uuid;
  v_cash_net bigint;
  v_fee_total bigint:=0;
  v_pod_total bigint:=0;
  v_entitlement_total bigint:=0;
  v_charge_total bigint:=0;
  v_total_base bigint:=0;
  v_request uuid:=coalesce(p_request_id,gen_random_uuid());
begin
  if p_order_id is null or p_request_id is null then
    raise exception 'Order and request identifiers are required' using errcode='22023';
  end if;
  select * into v_order from public.kp_orders where id=p_order_id for update;
  if not found then raise exception 'Order not found' using errcode='P0002'; end if;
  select id into v_existing from public.kp_ledger_transactions
   where idempotency_key='kp-order-earnings:'||p_order_id::text||':v1';
  if found then
    return query select 'posted'::text,null::text,v_existing;
    return;
  end if;
  if v_order.status<>'paid' or v_order.payment_status<>'paid' then
    v_hold:='payment_not_paid';
  end if;
  select * into v_attempt from public.kp_payment_attempts
   where order_id=p_order_id and provider='paystack' and status='succeeded'
     and verified_at is not null order by verified_at desc limit 1 for update;
  if not found or v_attempt.provider_charge_minor is null
     or v_attempt.provider_charge_verified_at is null then
    v_hold:=coalesce(v_hold,'verified_processor_charge_missing');
  else
    v_charge_total:=v_attempt.provider_charge_minor;
  end if;
  select * into v_policy from public.kp_platform_fee_policies p
   where p.status='approved' and p.currency='KES'
     and p.effective_from<=now() and (p.effective_to is null or p.effective_to>now())
   order by p.effective_from desc,p.version desc limit 1;
  if not found then v_hold:=coalesce(v_hold,'active_fee_policy_missing'); end if;
  if exists(select 1 from public.kp_refunds r where r.order_id=p_order_id
    and r.status in ('requested','approved','processing','succeeded')) then
    v_hold:=coalesce(v_hold,'refund_hold');
  end if;
  if exists(select 1 from public.kp_disputes d where d.order_id=p_order_id
    and d.status in ('open','investigating')) then
    v_hold:=coalesce(v_hold,'dispute_hold');
  end if;
  if exists(select 1 from public.kp_order_items oi
    join public.kp_product_fulfilment_options fo on fo.product_id=oi.product_id
      and fo.creator_id=oi.creator_id and fo.status='active' and fo.fulfilment_mode='made_to_order'
    where oi.order_id=p_order_id and oi.product_type_snapshot='physical'
      and not exists(select 1 from public.kp_production_jobs j
        join public.kp_production_quotes q on q.id=j.accepted_quote_id
        where j.order_item_id=oi.id and j.status in ('approved','in_production','quality_check','completed')
          and q.status='accepted')) then
    v_hold:=coalesce(v_hold,'approved_production_cost_missing');
  end if;
  select coalesce(sum(oi.merchandise_total_minor),0)::bigint into v_total_base
    from public.kp_order_items oi where oi.order_id=p_order_id;
  if v_total_base<>v_order.total_minor or v_total_base<=0 then
    v_hold:=coalesce(v_hold,'order_item_total_mismatch');
  end if;
  if v_charge_total>v_total_base then v_hold:=coalesce(v_hold,'processor_charge_exceeds_order'); end if;
  if exists(select 1 from public.kp_order_items oi
    where oi.order_id=p_order_id and oi.approved_pod_cost_minor>oi.merchandise_total_minor) then
    v_hold:=coalesce(v_hold,'approved_production_cost_invalid');
  end if;
  if v_hold is not null then
    insert into public.kp_finance_reconciliation_holds(order_id,hold_code,details)
    values(p_order_id,v_hold,jsonb_build_object('request_id',p_request_id))
    on conflict(order_id,hold_code) do update set status='open',resolved_at=null,
      details=excluded.details;
    return query select 'held'::text,v_hold,null::uuid;
    return;
  end if;

  for v_item in
    with item_base as (
      select oi.id,oi.creator_id,oi.merchandise_total_minor::bigint as sale_minor,
        oi.approved_pod_cost_minor::bigint as pod_minor,
        sum(oi.merchandise_total_minor::numeric) over() as total_base
      from public.kp_order_items oi where oi.order_id=p_order_id
    ), floor_alloc as (
      select b.*,
        floor(v_charge_total::numeric*b.sale_minor/nullif(b.total_base,0))::bigint as floor_charge,
        mod(v_charge_total::numeric*b.sale_minor,nullif(b.total_base,0)) as remainder
      from item_base b
    ), ranked as (
      select f.*,row_number() over(order by f.remainder desc,f.id) as remainder_rank,
        sum(f.floor_charge) over() as floor_sum
      from floor_alloc f
    )
    select r.id,r.creator_id,r.sale_minor,r.pod_minor,
      (r.floor_charge+case when r.remainder_rank<=v_charge_total-r.floor_sum then 1 else 0 end)::bigint as charge_minor,
      floor(((r.sale_minor-r.pod_minor)::numeric*v_policy.fee_basis_points+5000)/10000)::bigint as fee_minor
    from ranked r order by r.id
  loop
    if v_item.sale_minor<v_item.pod_minor+v_item.charge_minor+v_item.fee_minor then
      v_hold:='creator_entitlement_negative';
      exit;
    end if;
    insert into public.kp_creator_financial_accounts(creator_id,currency,status,opened_at)
    values(v_item.creator_id,'KES','active',now())
    on conflict(creator_id,currency) do nothing;
    select id,status into v_financial_id,v_financial_status from public.kp_creator_financial_accounts
     where creator_id=v_item.creator_id and currency='KES' for update;
    if v_financial_status='inactive' then
      update public.kp_creator_financial_accounts set status='active',opened_at=coalesce(opened_at,now())
       where id=v_financial_id;
      v_financial_status:='active';
    end if;
    if v_financial_status<>'active' then v_hold:='creator_financial_account_not_active'; exit; end if;
    v_pod_total:=v_pod_total+v_item.pod_minor;
    v_fee_total:=v_fee_total+v_item.fee_minor;
    v_entitlement_total:=v_entitlement_total+
      (v_item.sale_minor-v_item.pod_minor-v_item.charge_minor-v_item.fee_minor);
  end loop;
  if v_hold is not null then
    insert into public.kp_finance_reconciliation_holds(order_id,hold_code,details)
    values(p_order_id,v_hold,jsonb_build_object('request_id',p_request_id))
    on conflict(order_id,hold_code) do update set status='open',resolved_at=null,details=excluded.details;
    return query select 'held'::text,v_hold,null::uuid;
    return;
  end if;

  insert into public.kp_ledger_accounts(account_code,name,account_type,currency,is_system,status)
  values
    ('kp_platform_cash_settlement','Platform cash settlement','asset','KES',true,'active'),
    ('kp_processor_fee_expense','Payment processor fees','expense','KES',true,'active'),
    ('kp_creator_processor_fee_recovery','Creator processor charge recovery','revenue','KES',true,'active'),
    ('kp_provider_production_payable','Production provider payable','liability','KES',true,'active'),
    ('kp_platform_fee_revenue','Platform service fee revenue','revenue','KES',true,'active')
  on conflict(account_code) do nothing;
  select jsonb_object_agg(account_code,id) into v_system_accounts from public.kp_ledger_accounts
   where account_code in ('kp_platform_cash_settlement','kp_processor_fee_expense',
    'kp_creator_processor_fee_recovery','kp_provider_production_payable','kp_platform_fee_revenue')
    and status='active';
  if jsonb_object_length(coalesce(v_system_accounts,'{}'::jsonb))<>5 then
    raise exception 'Required KES ledger accounts are not active' using errcode='23514';
  end if;
  v_cash_net:=v_total_base-v_charge_total;
  if v_cash_net>0 then
    v_entries:=v_entries||jsonb_build_array(jsonb_build_object(
      'account_id',v_system_accounts->>'kp_platform_cash_settlement','side','debit',
      'amount_minor',v_cash_net,'memo','Net Paystack settlement for paid order'));
  end if;
  if v_charge_total>0 then
    v_entries:=v_entries||jsonb_build_array(jsonb_build_object(
      'account_id',v_system_accounts->>'kp_processor_fee_expense','side','debit',
      'amount_minor',v_charge_total,'memo','Verified Paystack processing charge'));
    v_entries:=v_entries||jsonb_build_array(jsonb_build_object(
      'account_id',v_system_accounts->>'kp_creator_processor_fee_recovery','side','credit',
      'amount_minor',v_charge_total,'memo','Processing charge allocated to creators'));
  end if;
  if v_pod_total>0 then
    v_entries:=v_entries||jsonb_build_array(jsonb_build_object(
      'account_id',v_system_accounts->>'kp_provider_production_payable','side','credit',
      'amount_minor',v_pod_total,'memo','Approved production cost payable'));
  end if;
  if v_fee_total>0 then
    v_entries:=v_entries||jsonb_build_array(jsonb_build_object(
      'account_id',v_system_accounts->>'kp_platform_fee_revenue','side','credit',
      'amount_minor',v_fee_total,'memo','Versioned platform service fee'));
  end if;
  for v_item in
    with item_base as (
      select oi.id,oi.creator_id,oi.merchandise_total_minor::bigint as sale_minor,
        oi.approved_pod_cost_minor::bigint as pod_minor,
        sum(oi.merchandise_total_minor::numeric) over() as total_base
      from public.kp_order_items oi where oi.order_id=p_order_id
    ), floor_alloc as (
      select b.*,floor(v_charge_total::numeric*b.sale_minor/nullif(b.total_base,0))::bigint as floor_charge,
        mod(v_charge_total::numeric*b.sale_minor,nullif(b.total_base,0)) as remainder
      from item_base b
    ), ranked as (
      select f.*,row_number() over(order by f.remainder desc,f.id) as remainder_rank,
        sum(f.floor_charge) over() as floor_sum from floor_alloc f
    )
    select r.id,r.creator_id,r.sale_minor,r.pod_minor,
      (r.floor_charge+case when r.remainder_rank<=v_charge_total-r.floor_sum then 1 else 0 end)::bigint as charge_minor,
      floor(((r.sale_minor-r.pod_minor)::numeric*v_policy.fee_basis_points+5000)/10000)::bigint as fee_minor
    from ranked r order by r.id
  loop
    insert into public.kp_ledger_accounts(account_code,name,account_type,currency,owner_creator_id,is_system,status)
    values('creator_payable_'||replace(v_item.creator_id::text,'-',''),
      'Creator payable','liability','KES',v_item.creator_id,false,'active')
    on conflict(account_code) do nothing;
    select id into v_creator_account from public.kp_ledger_accounts
     where account_code='creator_payable_'||replace(v_item.creator_id::text,'-','')
       and owner_creator_id=v_item.creator_id and status='active';
    if not found then raise exception 'Creator payable account is not active' using errcode='23514'; end if;
    if v_item.sale_minor-v_item.pod_minor-v_item.charge_minor-v_item.fee_minor>0 then
      v_entries:=v_entries||jsonb_build_array(jsonb_build_object(
        'account_id',v_creator_account,'creator_id',v_item.creator_id,'side','credit',
        'amount_minor',v_item.sale_minor-v_item.pod_minor-v_item.charge_minor-v_item.fee_minor,
        'memo','Creator entitlement for order item'));
    end if;
  end loop;
  v_ledger_id:=public.kp_ledger_post_balanced('paid_order_earnings','kp_order',p_order_id,
    'kp-order-earnings:'||p_order_id::text||':v1',v_entries,now(),
    jsonb_build_object('order_id',p_order_id,'payment_attempt_id',v_attempt.id,
      'fee_policy_id',v_policy.id,'fee_basis_points',v_policy.fee_basis_points,
      'provider_charge_minor',v_charge_total,'creator_bears_provider_charge',true));

  for v_item in
    with item_base as (
      select oi.id,oi.creator_id,oi.merchandise_total_minor::bigint as sale_minor,
        oi.approved_pod_cost_minor::bigint as pod_minor,
        sum(oi.merchandise_total_minor::numeric) over() as total_base
      from public.kp_order_items oi where oi.order_id=p_order_id
    ), floor_alloc as (
      select b.*,floor(v_charge_total::numeric*b.sale_minor/nullif(b.total_base,0))::bigint as floor_charge,
        mod(v_charge_total::numeric*b.sale_minor,nullif(b.total_base,0)) as remainder
      from item_base b
    ), ranked as (
      select f.*,row_number() over(order by f.remainder desc,f.id) as remainder_rank,
        sum(f.floor_charge) over() as floor_sum from floor_alloc f
    )
    select r.id,r.creator_id,r.sale_minor,r.pod_minor,
      (r.floor_charge+case when r.remainder_rank<=v_charge_total-r.floor_sum then 1 else 0 end)::bigint as charge_minor,
      floor(((r.sale_minor-r.pod_minor)::numeric*v_policy.fee_basis_points+5000)/10000)::bigint as fee_minor
    from ranked r order by r.id
  loop
    select id into v_financial_id from public.kp_creator_financial_accounts
     where creator_id=v_item.creator_id and currency='KES';
    select id into v_creator_account from public.kp_ledger_accounts
     where account_code='creator_payable_'||replace(v_item.creator_id::text,'-','')
       and owner_creator_id=v_item.creator_id;
    insert into public.kp_creator_earning_entries(
      creator_financial_account_id,creator_id,order_item_id,ledger_transaction_id,
      entry_type,source_type,source_id,source_version,currency,gross_merchandise_minor,
      discount_minor,approved_pod_cost_minor,platform_fee_minor,payment_provider_charge_minor,
      creator_entitlement_minor,status,eligible_at
    )
    select v_financial_id,v_item.creator_id,oi.id,v_ledger_id,'sale','kp_order_item',oi.id,1,'KES',
      oi.list_subtotal_minor,oi.discount_minor,v_item.pod_minor,v_item.fee_minor,v_item.charge_minor,
      v_item.sale_minor-v_item.pod_minor-v_item.fee_minor-v_item.charge_minor,'available',now()
    from public.kp_order_items oi where oi.id=v_item.id
    on conflict(source_type,source_id,source_version,entry_type) do nothing;
    insert into public.kp_creator_earning_events(earning_entry_id,from_status,to_status,actor_user_id,
      reason_code,request_id)
    select e.id,null,'available',null,'verified_order_earnings_posted',gen_random_uuid()
      from public.kp_creator_earning_entries e
     where e.source_type='kp_order_item' and e.source_id=v_item.id
       and e.source_version=1 and e.entry_type='sale'
       and not exists(select 1 from public.kp_creator_earning_events ev where ev.earning_entry_id=e.id);
    insert into public.kp_platform_fee_entries(order_item_id,creator_id,creator_financial_account_id,
      policy_id,currency,creator_sales_minor,approved_pod_cost_minor,fee_base_minor,
      fee_basis_points,fee_minor,ledger_transaction_id)
    values(v_item.id,v_item.creator_id,v_financial_id,v_policy.id,'KES',v_item.sale_minor,
      v_item.pod_minor,v_item.sale_minor-v_item.pod_minor,v_policy.fee_basis_points,v_item.fee_minor,v_ledger_id)
    on conflict(order_item_id) do nothing;
    insert into public.kp_provider_charge_allocations(payment_attempt_id,order_id,order_item_id,
      creator_id,currency,allocation_base_minor,provider_charge_total_minor,allocated_charge_minor,
      allocation_method,provider_charge_reference,ledger_transaction_id)
    values(v_attempt.id,p_order_id,v_item.id,v_item.creator_id,'KES',v_item.sale_minor,
      v_charge_total,v_item.charge_minor,'pro_rata_largest_remainder',v_attempt.provider_reference,v_ledger_id)
    on conflict(payment_attempt_id,order_item_id) do nothing;
  end loop;
  update public.kp_finance_reconciliation_holds set status='resolved',resolved_at=now()
   where order_id=p_order_id and status='open';
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    request_id,after_snapshot,reason)
  values(null,'system','creator_earnings_posted','kp_order',p_order_id,p_request_id,
    jsonb_build_object('ledger_transaction_id',v_ledger_id,'fee_policy_id',v_policy.id,
      'provider_charge_minor',v_charge_total),'Creator earnings posted from verified payment, approved costs and active fee policy');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_order',p_order_id,'commerce.creator_earnings.available',
    jsonb_build_object('order_id',p_order_id,'ledger_transaction_id',v_ledger_id),
    'creator-earnings-available:'||p_order_id::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return query select 'posted'::text,null::text,v_ledger_id;
end $$;

create or replace function public.kp_admin_prepare_payout_batch(
  p_schedule_date date,p_idempotency_key text
) returns uuid language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid(); v_batch uuid; v_existing_date date; v_account record; v_item uuid; v_dest uuid;
begin
  if v_actor is null or not private.is_platform_admin() then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  if p_schedule_date is null or p_idempotency_key is null
     or char_length(p_idempotency_key) not between 16 and 160
     or (extract(day from p_schedule_date)::integer<>15
       and p_schedule_date<>(date_trunc('month',p_schedule_date::timestamp)+interval '1 month - 1 day')::date) then
    raise exception 'Payout schedule must be the 15th or last calendar day of the month' using errcode='22023';
  end if;
  insert into public.kp_payout_batches(schedule_date,status,idempotency_key,created_by)
  values(p_schedule_date,'preparing',p_idempotency_key,v_actor)
  on conflict(idempotency_key) do nothing returning id into v_batch;
  if v_batch is null then
    select id,schedule_date into v_batch,v_existing_date from public.kp_payout_batches
     where idempotency_key=p_idempotency_key;
    if v_existing_date is distinct from p_schedule_date then
      raise exception 'Payout idempotency key was reused for a different schedule date' using errcode='22023';
    end if;
    return v_batch;
  end if;
  for v_account in
    select e.creator_financial_account_id,e.creator_id,sum(e.creator_entitlement_minor)::bigint as eligible_minor
      from public.kp_creator_earning_entries e
      join public.kp_creator_financial_accounts fa on fa.id=e.creator_financial_account_id
        and fa.creator_id=e.creator_id and fa.status='active'
     where e.status='available' and e.eligible_at<=now()
       and not exists(select 1 from public.kp_payout_item_earning_entries pe
         where pe.earning_entry_id=e.id and pe.status in ('reserved','paid'))
       and not exists(select 1 from public.kp_finance_reconciliation_holds h
         join public.kp_order_items oi on oi.order_id=h.order_id
         where oi.id=e.order_item_id and h.status='open')
     group by e.creator_financial_account_id,e.creator_id
    having sum(e.creator_entitlement_minor)>0
     order by e.creator_id
  loop
    select id into v_dest from public.kp_payout_destinations
     where creator_financial_account_id=v_account.creator_financial_account_id
       and creator_id=v_account.creator_id and status='verified' and ownership_verified
       and is_default limit 1;
    insert into public.kp_payout_items(batch_id,creator_financial_account_id,creator_id,destination_id,
      eligible_payout_minor,status,idempotency_key)
    values(v_batch,v_account.creator_financial_account_id,v_account.creator_id,v_dest,
      v_account.eligible_minor,case when v_dest is null then 'held' else 'draft' end,
      p_idempotency_key||':'||v_account.creator_financial_account_id::text)
    returning id into v_item;
    insert into public.kp_payout_item_earning_entries(payout_item_id,earning_entry_id,status)
    select v_item,e.id,case when v_dest is null then 'held' else 'reserved' end
      from public.kp_creator_earning_entries e
      join public.kp_creator_financial_accounts fa on fa.id=e.creator_financial_account_id
        and fa.creator_id=e.creator_id and fa.status='active'
     where e.creator_financial_account_id=v_account.creator_financial_account_id
       and e.creator_id=v_account.creator_id and e.status='available' and e.eligible_at<=now()
       and not exists(select 1 from public.kp_payout_item_earning_entries pe
         where pe.earning_entry_id=e.id and pe.status in ('reserved','paid'))
       and not exists(select 1 from public.kp_finance_reconciliation_holds h
         join public.kp_order_items oi on oi.order_id=h.order_id
         where oi.id=e.order_item_id and h.status='open');
    insert into public.kp_payout_events(payout_item_id,event_type,to_status,actor_user_id,request_id)
    values(v_item,'created',case when v_dest is null then 'held' else 'draft' end,v_actor,gen_random_uuid());
  end loop;
  update public.kp_payout_batches set status='pending_approval' where id=v_batch
    and exists(select 1 from public.kp_payout_items where batch_id=v_batch and status='draft');
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    request_id,after_snapshot,reason)
  values(v_actor,'platform_admin','payout_batch_prepared','kp_payout_batch',v_batch,gen_random_uuid(),
    jsonb_build_object('schedule_date',p_schedule_date,
      'payout_items',(select count(*) from public.kp_payout_items where batch_id=v_batch)),
    'Payout preparation snapshots available creator earnings; no transfer is initiated');
  return v_batch;
end $$;

create or replace function public.kp_admin_approve_payout_batch(
  p_batch_id uuid,p_request_id uuid
) returns text language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid(); v_batch public.kp_payout_batches%rowtype;
begin
  if v_actor is null or not private.is_platform_admin() then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  select * into v_batch from public.kp_payout_batches where id=p_batch_id for update;
  if not found or v_batch.status<>'pending_approval' or v_batch.created_by=v_actor
     or p_request_id is null then
    raise exception 'Payout batch requires a different approving administrator' using errcode='23514';
  end if;
  update public.kp_payout_batches set status='approved',approved_by=v_actor,approved_at=now()
   where id=p_batch_id;
  update public.kp_payout_items set status='approved'
   where batch_id=p_batch_id and status='draft';
  insert into public.kp_payout_events(payout_item_id,event_type,from_status,to_status,actor_user_id,request_id)
  select id,'approved','draft','approved',v_actor,gen_random_uuid() from public.kp_payout_items
   where batch_id=p_batch_id and status='approved';
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    request_id,after_snapshot,reason)
  values(v_actor,'platform_admin','payout_batch_approved','kp_payout_batch',p_batch_id,p_request_id,
    jsonb_build_object('status','approved'),'Maker-checker approval recorded; no payout transfer is initiated');
  return 'approved';
end $$;

create or replace function public.kp_payout_record_transfer_result(
  p_payout_item_id uuid,p_succeeded boolean,p_provider_reference text,
  p_transfer_charge_minor bigint,p_ledger_transaction_id uuid,p_request_id uuid
) returns text language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_item public.kp_payout_items%rowtype; v_batch uuid; v_status text;
begin
  if p_payout_item_id is null or p_request_id is null
     or char_length(btrim(coalesce(p_provider_reference,''))) not between 1 and 200
     or p_transfer_charge_minor is null or p_transfer_charge_minor<0 then
    raise exception 'Verified payout provider result is required' using errcode='22023';
  end if;
  select * into v_item from public.kp_payout_items where id=p_payout_item_id for update;
  if not found then raise exception 'Payout item not found' using errcode='P0002'; end if;
  if v_item.status='paid' and p_succeeded
     and v_item.provider_transfer_reference=p_provider_reference
     and v_item.provider_transfer_charge_minor=p_transfer_charge_minor
     and v_item.ledger_transaction_id=p_ledger_transaction_id then
    return 'paid';
  end if;
  if v_item.status='failed' and not p_succeeded
     and v_item.provider_transfer_reference=p_provider_reference then
    return 'failed';
  end if;
  if v_item.status not in ('approved','processing') then
    raise exception 'Payout item is not approved for reconciliation' using errcode='23514';
  end if;
  if p_succeeded then
    if p_transfer_charge_minor>v_item.eligible_payout_minor or p_ledger_transaction_id is null
       or not exists(select 1 from public.kp_ledger_transactions t
         where t.id=p_ledger_transaction_id and t.source_type='kp_payout_item'
           and t.source_id=v_item.id and t.status='posted') then
      raise exception 'Successful payout requires a balanced linked ledger transaction and valid transfer charge'
        using errcode='23514';
    end if;
    v_status:='paid';
    update public.kp_payout_items set status='paid',provider_transfer_reference=p_provider_reference,
      provider_transfer_charge_minor=p_transfer_charge_minor,ledger_transaction_id=p_ledger_transaction_id,
      paid_at=now() where id=p_payout_item_id;
    update public.kp_creator_earning_entries e set status='paid'
      from public.kp_payout_item_earning_entries pe
     where pe.payout_item_id=p_payout_item_id and pe.earning_entry_id=e.id and pe.status='reserved';
    update public.kp_payout_item_earning_entries set status='paid',updated_at=now()
      where payout_item_id=p_payout_item_id and status='reserved';
  else
    v_status:='failed';
    update public.kp_payout_items set status='failed',provider_transfer_reference=p_provider_reference
      where id=p_payout_item_id;
    update public.kp_payout_item_earning_entries set status='released',updated_at=now()
      where payout_item_id=p_payout_item_id and status='reserved';
  end if;
  insert into public.kp_payout_events(payout_item_id,event_type,from_status,to_status,
    provider_reference,actor_user_id,request_id)
  values(p_payout_item_id,case when p_succeeded then 'succeeded' else 'failed' end,
    v_item.status,v_status,p_provider_reference,null,p_request_id);
  select batch_id into v_batch from public.kp_payout_items where id=p_payout_item_id;
  if not exists(select 1 from public.kp_payout_items where batch_id=v_batch
    and status not in ('paid','failed','held','cancelled')) then
    update public.kp_payout_batches set status=case
      when exists(select 1 from public.kp_payout_items where batch_id=v_batch and status in ('failed','held'))
        then 'failed' else 'completed' end,
      completed_at=case
        when not exists(select 1 from public.kp_payout_items where batch_id=v_batch and status<>'paid')
          then now() else null end
    where id=v_batch and status in ('approved','processing','failed');
  end if;
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_payout_item',p_payout_item_id,'commerce.payout.reconciled',
    jsonb_build_object('payout_item_id',p_payout_item_id,'status',v_status,'reference',p_provider_reference),
    'payout-reconciled:'||p_payout_item_id::text||':'||p_request_id::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return v_status;
end $$;

revoke all on function public.kp_finance_post_order_earnings(uuid,uuid) from public,anon,authenticated;
revoke all on function public.kp_admin_prepare_payout_batch(date,text) from public,anon;
revoke all on function public.kp_admin_approve_payout_batch(uuid,uuid) from public,anon;
revoke all on function public.kp_payout_record_transfer_result(uuid,boolean,text,bigint,uuid,uuid) from public,anon,authenticated;
grant execute on function public.kp_finance_post_order_earnings(uuid,uuid) to service_role;
grant execute on function public.kp_admin_prepare_payout_batch(date,text) to authenticated;
grant execute on function public.kp_admin_approve_payout_batch(uuid,uuid) to authenticated;
grant execute on function public.kp_payout_record_transfer_result(uuid,boolean,text,bigint,uuid,uuid) to service_role;

comment on function public.kp_finance_post_order_earnings(uuid,uuid) is
  'Explicit service-role order settlement. Holds missing verified charges, approved POD costs, fee policy, refunds or disputes; posts balanced ledger and immutable creator earnings only when complete.';
comment on function public.kp_admin_prepare_payout_batch(date,text) is
  'Admin-only twice-monthly payout preparation for the 15th or month-end; reserves available earnings and never initiates a transfer.';
comment on function public.kp_payout_record_transfer_result(uuid,boolean,text,bigint,uuid,uuid) is
  'Service-role-only reconciliation of an externally verified payout result linked to a balanced payout ledger transaction.';

commit;
