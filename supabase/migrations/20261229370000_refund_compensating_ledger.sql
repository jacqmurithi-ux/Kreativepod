-- Full-item refund compensating ledger workflow.
-- Partial refunds are recorded but held for manual allocation review; no provider refund is initiated.

begin;

create or replace function public.kp_finance_post_refund_compensating_ledger(
  p_refund_id uuid,p_request_id uuid
) returns table(result_status text,reason_code text,ledger_transaction_id uuid)
language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare
  v_refund public.kp_refunds%rowtype;
  v_refund_item public.kp_refund_items%rowtype;
  v_order_item public.kp_order_items%rowtype;
  v_earning public.kp_creator_earning_entries%rowtype;
  v_creator_account uuid;
  v_system_accounts jsonb;
  v_entries jsonb:='[]'::jsonb;
  v_total bigint:=0;
  v_tx uuid;
  v_hold text;
  v_payout record;
begin
  if p_refund_id is null or p_request_id is null then
    raise exception 'Refund and request identifiers are required' using errcode='22023';
  end if;
  select * into v_refund from public.kp_refunds where id=p_refund_id for update;
  if not found then raise exception 'Refund not found' using errcode='P0002'; end if;
  if v_refund.status<>'succeeded' then
    raise exception 'Only provider-confirmed successful refunds can be posted' using errcode='23514';
  end if;
  select id into v_tx from public.kp_ledger_transactions
   where idempotency_key='kp-refund-reversal:'||p_refund_id::text||':v1';
  if found then
    return query select 'posted'::text,null::text,v_tx;
    return;
  end if;

  for v_refund_item in select * from public.kp_refund_items
    where refund_id=p_refund_id order by order_item_id for update
  loop
    select * into v_order_item from public.kp_order_items
     where id=v_refund_item.order_item_id and order_id=v_refund_item.order_id for update;
    if not found or v_refund_item.quantity<>v_order_item.quantity
       or v_refund_item.amount_minor<>v_order_item.merchandise_total_minor then
      v_hold:='partial_refund_financial_review';
      exit;
    end if;
    select * into v_earning from public.kp_creator_earning_entries
     where source_type='kp_order_item' and source_id=v_order_item.id
       and source_version=1 and entry_type='sale' for update;
    if not found or v_earning.status not in ('available','paid') then
      v_hold:='refund_financial_reversal_pending';
      exit;
    end if;
    if exists(select 1 from public.kp_payout_item_earning_entries pe
      join public.kp_payout_items pi on pi.id=pe.payout_item_id
      where pe.earning_entry_id=v_earning.id and pe.status='reserved'
        and pi.status='processing') then
      v_hold:='payout_processing_refund_review';
      exit;
    end if;
    select id into v_creator_account from public.kp_ledger_accounts
     where account_code='creator_payable_'||replace(v_earning.creator_id::text,'-','')
       and owner_creator_id=v_earning.creator_id and status='active';
    if not found then v_hold:='creator_ledger_account_missing'; exit; end if;
    if v_earning.creator_entitlement_minor>0 then
      v_entries:=v_entries||jsonb_build_array(jsonb_build_object(
        'account_id',v_creator_account,'creator_id',v_earning.creator_id,'side','debit',
        'amount_minor',v_earning.creator_entitlement_minor,'memo','Reverse creator entitlement for refunded item'));
    end if;
    v_total:=v_total+v_refund_item.amount_minor;
  end loop;

  if v_hold is not null then
    insert into public.kp_finance_reconciliation_holds(order_id,hold_code,details)
    values(v_refund.order_id,v_hold,jsonb_build_object('refund_id',p_refund_id,'request_id',p_request_id))
    on conflict(order_id,hold_code) do update set status='open',resolved_at=null,details=excluded.details;
    update public.kp_payout_items pi set status='held'
     where pi.status in ('draft','pending_approval','approved')
       and exists(select 1 from public.kp_payout_item_earning_entries pe
         join public.kp_creator_earning_entries e on e.id=pe.earning_entry_id
         where pe.payout_item_id=pi.id and e.order_item_id in
           (select order_item_id from public.kp_refund_items where refund_id=p_refund_id));
    update public.kp_payout_item_earning_entries pe set status='held',updated_at=now()
     where pe.status='reserved' and exists(
       select 1 from public.kp_creator_earning_entries e
       join public.kp_refund_items ri on ri.order_item_id=e.order_item_id
       where e.id=pe.earning_entry_id and ri.refund_id=p_refund_id);
    return query select 'held'::text,v_hold,null::uuid;
    return;
  end if;

  select jsonb_object_agg(account_code,id) into v_system_accounts
    from public.kp_ledger_accounts
   where account_code in ('kp_platform_cash_settlement','kp_provider_production_payable',
     'kp_platform_fee_revenue','kp_creator_processor_fee_recovery')
     and status='active';
  if jsonb_object_length(coalesce(v_system_accounts,'{}'::jsonb))<>4 then
    insert into public.kp_finance_reconciliation_holds(order_id,hold_code,details)
    values(v_refund.order_id,'refund_system_ledger_accounts_missing',
      jsonb_build_object('refund_id',p_refund_id,'request_id',p_request_id))
    on conflict(order_id,hold_code) do update set status='open',resolved_at=null,details=excluded.details;
    return query select 'held'::text,'refund_system_ledger_accounts_missing',null::uuid;
    return;
  end if;

  for v_refund_item in select * from public.kp_refund_items
    where refund_id=p_refund_id order by order_item_id
  loop
    select * into v_earning from public.kp_creator_earning_entries
     where source_type='kp_order_item' and source_id=v_refund_item.order_item_id
       and source_version=1 and entry_type='sale';
    if v_earning.approved_pod_cost_minor>0 then
      v_entries:=v_entries||jsonb_build_array(jsonb_build_object(
        'account_id',v_system_accounts->>'kp_provider_production_payable','side','debit',
        'amount_minor',v_earning.approved_pod_cost_minor,'memo','Reverse approved production cost for refunded item'));
    end if;
    if v_earning.platform_fee_minor>0 then
      v_entries:=v_entries||jsonb_build_array(jsonb_build_object(
        'account_id',v_system_accounts->>'kp_platform_fee_revenue','side','debit',
        'amount_minor',v_earning.platform_fee_minor,'memo','Reverse platform fee for refunded item'));
    end if;
    if v_earning.payment_provider_charge_minor>0 then
      v_entries:=v_entries||jsonb_build_array(jsonb_build_object(
        'account_id',v_system_accounts->>'kp_creator_processor_fee_recovery','side','debit',
        'amount_minor',v_earning.payment_provider_charge_minor,'memo','Reverse creator processor charge recovery for refunded item'));
    end if;
  end loop;
  if v_total<>v_refund.amount_minor or v_total<=0 then
    raise exception 'Refund item allocation total does not match refund header' using errcode='23514';
  end if;
  v_entries:=v_entries||jsonb_build_array(jsonb_build_object(
    'account_id',v_system_accounts->>'kp_platform_cash_settlement','side','credit',
    'amount_minor',v_total,'memo','Provider-confirmed customer refund'));

  v_tx:=public.kp_ledger_post_balanced('refund_compensation','kp_refund',p_refund_id,
    'kp-refund-reversal:'||p_refund_id::text||':v1',v_entries,now(),
    jsonb_build_object('refund_id',p_refund_id,'order_id',v_refund.order_id,
      'provider_reference',v_refund.provider_refund_reference,'full_item_refund_only',true));

  for v_refund_item in select * from public.kp_refund_items
    where refund_id=p_refund_id order by order_item_id
  loop
    select * into v_earning from public.kp_creator_earning_entries
     where source_type='kp_order_item' and source_id=v_refund_item.order_item_id
       and source_version=1 and entry_type='sale' for update;
    update public.kp_creator_earning_entries set status='reversed'
     where id=v_earning.id and status in ('available','paid');
    insert into public.kp_creator_earning_entries(
      creator_financial_account_id,creator_id,order_item_id,ledger_transaction_id,
      entry_type,source_type,source_id,source_version,reversal_of_entry_id,currency,
      gross_merchandise_minor,discount_minor,approved_pod_cost_minor,platform_fee_minor,
      payment_provider_charge_minor,creator_entitlement_minor,status,eligible_at
    ) values(
      v_earning.creator_financial_account_id,v_earning.creator_id,v_earning.order_item_id,v_tx,
      'refund_reversal','kp_refund_item',v_refund_item.id,1,v_earning.id,v_earning.currency,
      v_earning.gross_merchandise_minor,v_earning.discount_minor,v_earning.approved_pod_cost_minor,
      v_earning.platform_fee_minor,v_earning.payment_provider_charge_minor,
      v_earning.creator_entitlement_minor,'reversed',null
    ) on conflict(source_type,source_id,source_version,entry_type) do nothing;
    insert into public.kp_creator_earning_events(earning_entry_id,from_status,to_status,actor_user_id,
      reason_code,request_id)
    values(v_earning.id,v_earning.status,'reversed',null,'full_item_refund',gen_random_uuid());
    insert into public.kp_creator_earning_events(earning_entry_id,from_status,to_status,actor_user_id,
      reason_code,request_id)
    select e.id,null,'reversed',null,'full_item_refund_reversal_entry',gen_random_uuid()
      from public.kp_creator_earning_entries e
     where e.source_type='kp_refund_item' and e.source_id=v_refund_item.id
       and e.entry_type='refund_reversal' and e.source_version=1
       and not exists(select 1 from public.kp_creator_earning_events ev where ev.earning_entry_id=e.id);
    for v_payout in
      select pe.payout_item_id from public.kp_payout_item_earning_entries pe
       where pe.earning_entry_id=v_earning.id and pe.status='reserved'
    loop
      update public.kp_payout_items set eligible_payout_minor=
        greatest(0,eligible_payout_minor-v_earning.creator_entitlement_minor),
        status=case when eligible_payout_minor<=v_earning.creator_entitlement_minor then 'held' else status end
       where id=v_payout.payout_item_id and status in ('draft','pending_approval','approved');
      update public.kp_payout_item_earning_entries set status='released',updated_at=now()
       where payout_item_id=v_payout.payout_item_id and earning_entry_id=v_earning.id;
    end loop;
  end loop;
  update public.kp_finance_reconciliation_holds set status='resolved',resolved_at=now()
   where order_id=v_refund.order_id and status='open' and hold_code like 'refund_%';
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_refund',p_refund_id,'commerce.refund.ledger_reversed',
    jsonb_build_object('refund_id',p_refund_id,'ledger_transaction_id',v_tx,'amount_minor',v_total),
    'refund-ledger-reversed:'||p_refund_id::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return query select 'posted'::text,null::text,v_tx;
end $$;

create or replace function public.kp_refund_record_provider_result(
  p_refund_id uuid,p_succeeded boolean,p_provider_reference text,p_request_id uuid
) returns text language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_refund public.kp_refunds%rowtype; v_status text; v_finance_status text;
begin
  if p_refund_id is null or p_request_id is null or nullif(btrim(p_provider_reference),'') is null
     or char_length(p_provider_reference)>200 then
    raise exception 'Verified provider refund evidence is required' using errcode='22023';
  end if;
  select * into v_refund from public.kp_refunds where id=p_refund_id for update;
  if not found then raise exception 'Refund not found' using errcode='P0002'; end if;
  if v_refund.status not in ('approved','processing') then
    if v_refund.status='succeeded' and p_succeeded
       and v_refund.provider_refund_reference=p_provider_reference then
      return 'succeeded';
    end if;
    raise exception 'Refund is not approved for provider processing' using errcode='23514';
  end if;
  v_status:=case when p_succeeded then 'succeeded' else 'failed' end;
  update public.kp_refunds set status=v_status,provider_refund_reference=p_provider_reference,
    completed_at=now() where id=p_refund_id;
  if p_succeeded then
    select result_status into v_finance_status
      from public.kp_finance_post_refund_compensating_ledger(p_refund_id,p_request_id);
  end if;
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_refund',p_refund_id,'commerce.refund.provider_result',
    jsonb_build_object('refund_id',p_refund_id,'status',v_status,
      'finance_status',coalesce(v_finance_status,'not_applicable'),'reference',p_provider_reference),
    'refund-result:'||p_refund_id::text||':'||p_request_id::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return v_status;
end $$;

revoke all on function public.kp_finance_post_refund_compensating_ledger(uuid,uuid) from public,anon,authenticated;
revoke all on function public.kp_refund_record_provider_result(uuid,boolean,text,uuid) from public,anon,authenticated;
grant execute on function public.kp_finance_post_refund_compensating_ledger(uuid,uuid) to service_role;
grant execute on function public.kp_refund_record_provider_result(uuid,boolean,text,uuid) to service_role;

comment on function public.kp_finance_post_refund_compensating_ledger(uuid,uuid) is
  'Posts a balanced compensating ledger transaction for full-item refunds only. Partial allocations and missing earnings are held for manual review.';
comment on function public.kp_refund_record_provider_result(uuid,boolean,text,uuid) is
  'Records externally verified refund result, then posts full-item compensating entries or creates a finance hold. Never initiates the provider refund.';

commit;
