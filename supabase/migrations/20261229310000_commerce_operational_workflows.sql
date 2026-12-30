-- KREATIVE POD: callable provider, production quote, refund/dispute and finance controls.
-- All provider/payment/payout side effects remain evidence-driven; no external transfer is performed here.

begin;

alter table public.kp_order_items
  add column if not exists approved_pod_cost_minor bigint not null default 0
  check (approved_pod_cost_minor >= 0 and approved_pod_cost_minor <= merchandise_total_minor);

create table public.kp_disputes (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.kp_orders(id) on delete restrict,
  order_item_id uuid null,
  opened_by uuid not null references auth.users(id) on delete restrict,
  case_type text not null check (case_type in ('quality','delivery','missing_item','payment','refund','other')),
  description text not null check (char_length(btrim(description)) between 10 and 4000),
  status text not null default 'open' check (status in ('open','investigating','resolved','rejected','closed')),
  resolution_code text null,
  resolved_by uuid null references auth.users(id) on delete restrict,
  resolved_at timestamptz null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kp_disputes_item_order_fk foreign key (order_item_id, order_id)
    references public.kp_order_items(id, order_id) on delete restrict,
  constraint kp_disputes_resolution_check check (
    (status in ('resolved','rejected','closed') and resolved_by is not null and resolved_at is not null)
    or status not in ('resolved','rejected','closed')
  )
);
create index kp_disputes_order_status_idx on public.kp_disputes(order_id,status,created_at desc);
alter table public.kp_disputes enable row level security;
create policy kp_disputes_customer_read on public.kp_disputes for select to authenticated
  using (exists(select 1 from public.kp_orders o where o.id=order_id and o.customer_user_id=(select auth.uid())));
create policy kp_disputes_creator_read on public.kp_disputes for select to authenticated
  using (exists(select 1 from public.kp_order_items oi where oi.order_id=kp_disputes.order_id and oi.creator_id=(select auth.uid())));
create policy kp_disputes_admin_read on public.kp_disputes for select to authenticated
  using ((select private.is_platform_admin()));
revoke all on public.kp_disputes from anon,authenticated;
grant select on public.kp_disputes to authenticated;

create or replace function public.kp_admin_set_provider_staff(
  p_provider_id uuid,p_user_id uuid,p_role text,p_status text,p_request_id uuid
) returns uuid
language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid(); v_id uuid;
begin
  if v_actor is null or not private.is_platform_admin() then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  if p_provider_id is null or p_user_id is null or p_request_id is null
     or p_role not in ('provider_manager','production_operator','fulfilment_operator','read_only')
     or p_status not in ('invited','active','suspended','revoked') then
    raise exception 'Invalid provider staff change' using errcode='22023';
  end if;
  if not exists(select 1 from public.kp_fulfilment_providers where id=p_provider_id and status='active') then
    raise exception 'Provider must be active before staff can be assigned' using errcode='23514';
  end if;
  insert into public.kp_provider_staff_memberships(provider_id,user_id,role,status,invited_by,activated_by,revoked_at)
  values(p_provider_id,p_user_id,p_role,p_status,v_actor,
    case when p_status='active' then v_actor else null end,
    case when p_status='revoked' then now() else null end)
  on conflict(provider_id,user_id) do update set
    role=excluded.role,status=excluded.status,invited_by=excluded.invited_by,
    activated_by=excluded.activated_by,revoked_at=excluded.revoked_at,updated_at=now()
  returning id into v_id;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    request_id,after_snapshot,reason)
  values(v_actor,'platform_admin','provider_staff_membership_changed','kp_provider_staff_membership',v_id,
    p_request_id,jsonb_build_object('provider_id',p_provider_id,'user_id',p_user_id,'role',p_role,'status',p_status),
    'Marketplace administrator changed provider staff access');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_provider_staff_membership',v_id,'commerce.provider_staff.membership_changed',
    jsonb_build_object('provider_id',p_provider_id,'user_id',p_user_id,'role',p_role,'status',p_status),
    'provider-staff-change:'||v_id::text||':'||p_request_id::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return v_id;
end $$;

create or replace function public.kp_provider_staff_accept_invite(p_provider_id uuid)
returns boolean language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_actor uuid:=auth.uid(); v_count integer;
begin
  if v_actor is null then raise exception 'Sign in required' using errcode='42501'; end if;
  update public.kp_provider_staff_memberships set status='active',activated_by=v_actor,updated_at=now()
   where provider_id=p_provider_id and user_id=v_actor and status='invited';
  get diagnostics v_count=row_count;
  if v_count<>1 then raise exception 'Provider invitation not found' using errcode='P0002'; end if;
  return true;
end $$;

create or replace function public.kp_provider_submit_production_quote(
  p_job_id uuid,p_production_cost_minor bigint,p_provider_margin_minor bigint,
  p_line_items jsonb,p_valid_until timestamptz,p_request_id uuid
) returns uuid language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid(); v_job public.kp_production_jobs%rowtype;
  v_quote_id uuid; v_version integer; v_provider uuid;
begin
  if v_actor is null or p_job_id is null or p_request_id is null
     or p_production_cost_minor<0 or p_provider_margin_minor<0
     or jsonb_typeof(p_line_items)<>'array' or p_valid_until<=now() then
    raise exception 'Invalid production quote' using errcode='22023';
  end if;
  select j.* into v_job from public.kp_production_jobs j
   join public.kp_provider_staff_memberships m on m.provider_id=j.provider_id
   where j.id=p_job_id and m.user_id=v_actor and m.status='active'
     and m.role in ('provider_manager','production_operator')
   for update of j;
  if not found then raise exception 'Assigned production job not found' using errcode='P0002'; end if;
  if v_job.status not in ('requested','quoted','awaiting_creator_approval') then
    raise exception 'Production job is not open for a quote' using errcode='23514';
  end if;
  if not exists(select 1 from public.kp_fulfilment_providers p where p.id=v_job.provider_id and p.status='active')
     or not exists(select 1 from public.kp_provider_services s where s.id=v_job.provider_service_id
       and s.provider_id=v_job.provider_id and s.status='active') then
    raise exception 'Provider or service is not active' using errcode='23514';
  end if;
  select coalesce(max(q.quote_version),0)+1 into v_version
    from public.kp_production_quotes q where q.production_job_id=p_job_id;
  update public.kp_production_quotes set status='superseded'
   where production_job_id=p_job_id and status in ('draft','submitted');
  insert into public.kp_production_quotes(production_job_id,quote_version,production_cost_minor,
    provider_margin_minor,line_items,valid_until,status,submitted_by)
  values(p_job_id,v_version,p_production_cost_minor,p_provider_margin_minor,p_line_items,
    p_valid_until,'submitted',v_actor) returning id into v_quote_id;
  update public.kp_production_jobs set status='awaiting_creator_approval',updated_at=now()
   where id=p_job_id;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    creator_id,request_id,after_snapshot,reason)
  values(v_actor,'provider_staff','production_quote_submitted','kp_production_quote',v_quote_id,
    v_job.creator_id,p_request_id,jsonb_build_object('job_id',p_job_id,'version',v_version,
      'production_cost_minor',p_production_cost_minor,'provider_margin_minor',p_provider_margin_minor),
    'Provider submitted a versioned production quote for creator approval');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_production_quote',v_quote_id,'commerce.production_quote.submitted',
    jsonb_build_object('quote_id',v_quote_id,'job_id',p_job_id,'creator_id',v_job.creator_id),
    'production-quote-submitted:'||v_quote_id::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return v_quote_id;
end $$;

create or replace function public.kp_creator_decide_production_quote(
  p_quote_id uuid,p_accept boolean,p_request_id uuid
) returns uuid language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_actor uuid:=auth.uid(); v_job public.kp_production_jobs%rowtype;
  v_quote public.kp_production_quotes%rowtype; v_item public.kp_order_items%rowtype;
begin
  if v_actor is null or p_quote_id is null or p_request_id is null then
    raise exception 'Invalid quote decision' using errcode='22023';
  end if;
  select q.* into v_quote from public.kp_production_quotes q
   join public.kp_production_jobs j on j.id=q.production_job_id
   where q.id=p_quote_id and j.creator_id=v_actor for update of q;
  if not found then raise exception 'Production quote not found' using errcode='P0002'; end if;
  select * into v_job from public.kp_production_jobs where id=v_quote.production_job_id for update;
  if v_quote.status<>'submitted' or v_quote.valid_until<=now()
     or v_job.status<>'awaiting_creator_approval' then
    raise exception 'Quote is no longer available for decision' using errcode='23514';
  end if;
  select * into v_item from public.kp_order_items where id=v_job.order_item_id for update;
  if p_accept then
    if v_quote.total_quote_minor>v_item.merchandise_total_minor then
      raise exception 'Approved production quote exceeds creator item proceeds' using errcode='23514';
    end if;
    update public.kp_production_quotes set status='accepted',creator_decision_by=v_actor,
      creator_decision_at=now() where id=p_quote_id;
    update public.kp_production_jobs set status='approved',accepted_quote_id=p_quote_id,updated_at=now()
      where id=v_job.id;
    update public.kp_order_items set approved_pod_cost_minor=v_quote.total_quote_minor
      where id=v_item.id;
  else
    update public.kp_production_quotes set status='rejected',creator_decision_by=v_actor,
      creator_decision_at=now() where id=p_quote_id;
    update public.kp_production_jobs set status='quoted',accepted_quote_id=null,updated_at=now()
      where id=v_job.id;
  end if;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    creator_id,request_id,after_snapshot,reason)
  values(v_actor,'creator','production_quote_decided','kp_production_quote',p_quote_id,v_actor,
    p_request_id,jsonb_build_object('accepted',p_accept,'total_quote_minor',v_quote.total_quote_minor),
    'Creator explicitly accepted or rejected the provider production quote');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_production_quote',p_quote_id,'commerce.production_quote.decided',
    jsonb_build_object('quote_id',p_quote_id,'job_id',v_job.id,'creator_id',v_actor,'accepted',p_accept),
    'production-quote-decided:'||p_quote_id::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return v_job.id;
end $$;

create or replace function public.kp_refund_request(
  p_order_id uuid,p_allocations jsonb,p_reason_code text,p_idempotency_key text
) returns uuid language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid(); v_order public.kp_orders%rowtype;
  v_attempt public.kp_payment_attempts%rowtype; v_refund uuid; v_total bigint:=0;
  v_row jsonb; v_item public.kp_order_items%rowtype; v_amount bigint; v_qty integer;
  v_already bigint; v_item_total bigint;
begin
  if v_actor is null or p_order_id is null or jsonb_typeof(p_allocations)<>'array'
     or jsonb_array_length(p_allocations)=0 or p_reason_code is null
     or char_length(btrim(p_reason_code)) not between 1 and 80
     or p_idempotency_key is null or char_length(p_idempotency_key) not between 16 and 160 then
    raise exception 'Invalid refund request' using errcode='22023';
  end if;
  if exists(select 1 from jsonb_array_elements(p_allocations) a
    group by a.value->>'order_item_id' having count(*)>1) then
    raise exception 'A refund request may allocate each order item only once' using errcode='22023';
  end if;
  select * into v_order from public.kp_orders where id=p_order_id for update;
  if not found or (v_order.customer_user_id is distinct from v_actor and not private.is_platform_admin()) then
    raise exception 'Order not found' using errcode='P0002';
  end if;
  if v_order.status<>'paid' or v_order.payment_status<>'paid' then
    raise exception 'Only paid orders can be refunded' using errcode='23514';
  end if;
  select * into v_attempt from public.kp_payment_attempts
   where order_id=p_order_id and status='succeeded' order by verified_at desc limit 1 for update;
  if not found then raise exception 'Verified payment attempt not found' using errcode='P0002'; end if;
  for v_row in select value from jsonb_array_elements(p_allocations) loop
    if coalesce(v_row->>'order_item_id','') !~* '^[0-9a-f-]{36}$'
       or coalesce(v_row->>'amount_minor','') !~ '^[0-9]+$'
       or coalesce(v_row->>'quantity','') !~ '^[0-9]+$' then
      raise exception 'Invalid refund item allocation' using errcode='22023';
    end if;
    v_amount:=(v_row->>'amount_minor')::bigint; v_qty:=(v_row->>'quantity')::integer;
    select * into v_item from public.kp_order_items where id=(v_row->>'order_item_id')::uuid
      and order_id=p_order_id for update;
    if not found or v_qty<=0 or v_amount<=0 or v_qty>v_item.quantity then
      raise exception 'Refund allocation does not match an order item' using errcode='23514';
    end if;
    select coalesce(sum(ri.amount_minor),0) into v_already
      from public.kp_refund_items ri join public.kp_refunds r on r.id=ri.refund_id
     where ri.order_item_id=v_item.id and r.status in ('requested','approved','processing','succeeded');
    v_item_total:=v_item.merchandise_total_minor;
    if v_amount+v_already>v_item_total then
      raise exception 'Refund exceeds the remaining refundable item value' using errcode='23514';
    end if;
    v_total:=v_total+v_amount;
  end loop;
  if v_total<=0 or v_total>v_attempt.amount_minor then
    raise exception 'Refund amount exceeds verified payment' using errcode='23514';
  end if;
  select id into v_refund from public.kp_refunds
   where idempotency_key=p_idempotency_key;
  if found then
    if not exists(select 1 from public.kp_refunds r where r.id=v_refund
      and r.order_id=p_order_id and r.amount_minor=v_total and r.reason_code=p_reason_code) then
      raise exception 'Refund idempotency key was reused for a different request' using errcode='22023';
    end if;
    return v_refund;
  end if;
  insert into public.kp_refunds(order_id,payment_attempt_id,idempotency_key,amount_minor,
    currency,reason_code,requested_by)
  values(p_order_id,v_attempt.id,p_idempotency_key,v_total,'KES',p_reason_code,v_actor)
  returning id into v_refund;
  for v_row in select value from jsonb_array_elements(p_allocations) loop
    insert into public.kp_refund_items(refund_id,order_item_id,order_id,quantity,amount_minor,currency)
    values(v_refund,(v_row->>'order_item_id')::uuid,p_order_id,
      (v_row->>'quantity')::integer,(v_row->>'amount_minor')::bigint,'KES');
  end loop;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    request_id,after_snapshot,reason)
  values(v_actor,case when private.is_platform_admin() then 'platform_admin' else 'customer' end,
    'refund_requested','kp_refund',v_refund,gen_random_uuid(),
    jsonb_build_object('order_id',p_order_id,'amount_minor',v_total,'reason_code',p_reason_code),
    'Refund request recorded; no provider refund has been initiated');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_refund',v_refund,'commerce.refund.requested',
    jsonb_build_object('refund_id',v_refund,'order_id',p_order_id,'amount_minor',v_total),
    'refund-requested:'||v_refund::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return v_refund;
end $$;

create or replace function public.kp_admin_decide_refund(
  p_refund_id uuid,p_approve boolean,p_request_id uuid
) returns text language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid(); v_refund public.kp_refunds%rowtype; v_status text;
begin
  if v_actor is null or not private.is_platform_admin() then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  select * into v_refund from public.kp_refunds where id=p_refund_id for update;
  if not found then raise exception 'Refund not found' using errcode='P0002'; end if;
  if v_refund.status<>'requested' or v_refund.requested_by=v_actor then
    raise exception 'Refund cannot be approved by its requester or in its current state' using errcode='23514';
  end if;
  v_status:=case when p_approve then 'approved' else 'cancelled' end;
  update public.kp_refunds set status=v_status,approved_by=case when p_approve then v_actor else null end,
    completed_at=case when p_approve then null else now() end where id=p_refund_id;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    request_id,after_snapshot,reason)
  values(v_actor,'platform_admin','refund_decided','kp_refund',p_refund_id,p_request_id,
    jsonb_build_object('status',v_status),'Marketplace administrator reviewed refund request');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_refund',p_refund_id,'commerce.refund.decision',
    jsonb_build_object('refund_id',p_refund_id,'status',v_status),
    'refund-decision:'||p_refund_id::text||':'||p_request_id::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return v_status;
end $$;

create or replace function public.kp_refund_record_provider_result(
  p_refund_id uuid,p_succeeded boolean,p_provider_reference text,p_request_id uuid
) returns text language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_refund public.kp_refunds%rowtype; v_status text;
begin
  if p_refund_id is null or p_request_id is null or nullif(btrim(p_provider_reference),'') is null
     or char_length(p_provider_reference)>200 then
    raise exception 'Verified provider refund evidence is required' using errcode='22023';
  end if;
  select * into v_refund from public.kp_refunds where id=p_refund_id for update;
  if not found then raise exception 'Refund not found' using errcode='P0002'; end if;
  if v_refund.status not in ('approved','processing') then
    raise exception 'Refund is not approved for provider processing' using errcode='23514';
  end if;
  v_status:=case when p_succeeded then 'succeeded' else 'failed' end;
  update public.kp_refunds set status=v_status,provider_refund_reference=p_provider_reference,
    completed_at=now() where id=p_refund_id;
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_refund',p_refund_id,'commerce.refund.provider_result',
    jsonb_build_object('refund_id',p_refund_id,'status',v_status,'reference',p_provider_reference),
    'refund-result:'||p_refund_id::text||':'||p_request_id::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return v_status;
end $$;

create or replace function public.kp_dispute_open(
  p_order_id uuid,p_order_item_id uuid,p_case_type text,p_description text
) returns uuid language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_actor uuid:=auth.uid(); v_id uuid;
begin
  if v_actor is null or p_case_type not in ('quality','delivery','missing_item','payment','refund','other')
     or char_length(btrim(coalesce(p_description,''))) not between 10 and 4000 then
    raise exception 'Invalid dispute case' using errcode='22023';
  end if;
  if not exists(select 1 from public.kp_orders o where o.id=p_order_id
    and (o.customer_user_id=v_actor or exists(select 1 from public.kp_order_items oi
      where oi.order_id=o.id and oi.creator_id=v_actor))) then
    raise exception 'Order not found' using errcode='P0002';
  end if;
  if p_order_item_id is not null and not exists(select 1 from public.kp_order_items oi
    where oi.id=p_order_item_id and oi.order_id=p_order_id
      and (oi.creator_id=v_actor or exists(select 1 from public.kp_orders o
        where o.id=p_order_id and o.customer_user_id=v_actor))) then
    raise exception 'Dispute item is outside the caller order scope' using errcode='42501';
  end if;
  insert into public.kp_disputes(order_id,order_item_id,opened_by,case_type,description)
  values(p_order_id,p_order_item_id,v_actor,p_case_type,btrim(p_description)) returning id into v_id;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    request_id,after_snapshot,reason)
  values(v_actor,case when exists(select 1 from public.creator_memberships where user_id=v_actor)
    then 'creator' else 'customer' end,'dispute_opened','kp_dispute',v_id,gen_random_uuid(),
    jsonb_build_object('order_id',p_order_id,'case_type',p_case_type),'Customer or creator opened a commerce dispute');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_dispute',v_id,'commerce.dispute.opened',
    jsonb_build_object('dispute_id',v_id,'order_id',p_order_id,'case_type',p_case_type),
    'dispute-opened:'||v_id::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return v_id;
end $$;

create or replace function public.kp_admin_resolve_dispute(
  p_dispute_id uuid,p_status text,p_resolution_code text,p_request_id uuid
) returns text language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid();
begin
  if v_actor is null or not private.is_platform_admin() then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  if p_status not in ('resolved','rejected','closed') or p_request_id is null
     or char_length(btrim(coalesce(p_resolution_code,''))) not between 1 and 80 then
    raise exception 'Invalid dispute resolution' using errcode='22023';
  end if;
  update public.kp_disputes set status=p_status,resolution_code=p_resolution_code,
    resolved_by=v_actor,resolved_at=now(),updated_at=now()
   where id=p_dispute_id and status in ('open','investigating');
  if not found then raise exception 'Open dispute not found' using errcode='P0002'; end if;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    request_id,after_snapshot,reason)
  values(v_actor,'platform_admin','dispute_resolved','kp_dispute',p_dispute_id,p_request_id,
    jsonb_build_object('status',p_status,'resolution_code',p_resolution_code),
    'Marketplace administrator recorded a dispute resolution');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_dispute',p_dispute_id,'commerce.dispute.resolved',
    jsonb_build_object('dispute_id',p_dispute_id,'status',p_status,'resolution_code',p_resolution_code),
    'dispute-resolved:'||p_dispute_id::text||':'||p_request_id::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return p_status;
end $$;

create or replace function public.kp_ledger_post_balanced(
  p_transaction_type text,p_source_type text,p_source_id uuid,p_idempotency_key text,
  p_entries jsonb,p_effective_at timestamptz,p_metadata jsonb default '{}'::jsonb
) returns uuid language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_tx uuid; v_debits numeric:=0; v_credits numeric:=0; v_count integer:=0;
  v_row jsonb; v_account public.kp_ledger_accounts%rowtype; v_amount bigint; v_side text;
begin
  if p_transaction_type is null or p_source_type is null or p_source_id is null
     or p_idempotency_key is null or char_length(p_idempotency_key) not between 16 and 200
     or jsonb_typeof(p_entries)<>'array' or jsonb_array_length(p_entries)<2
     or p_effective_at is null or jsonb_typeof(coalesce(p_metadata,'{}'::jsonb))<>'object' then
    raise exception 'Invalid balanced ledger transaction' using errcode='22023';
  end if;
  select id into v_tx from public.kp_ledger_transactions where idempotency_key=p_idempotency_key;
  if found then
    if not exists(select 1 from public.kp_ledger_transactions t where t.id=v_tx
      and t.transaction_type=p_transaction_type and t.source_type=p_source_type
      and t.source_id=p_source_id and t.currency='KES') then
      raise exception 'Ledger idempotency key was reused for another source' using errcode='22023';
    end if;
    return v_tx;
  end if;
  for v_row in select value from jsonb_array_elements(p_entries) loop
    if coalesce(v_row->>'account_id','') !~* '^[0-9a-f-]{36}$'
       or coalesce(v_row->>'amount_minor','') !~ '^[0-9]+$'
       or v_row->>'side' not in ('debit','credit') then
      raise exception 'Invalid ledger entry shape' using errcode='22023';
    end if;
    v_amount:=(v_row->>'amount_minor')::bigint; v_side:=v_row->>'side';
    if v_amount<=0 then raise exception 'Ledger amounts must be positive' using errcode='23514'; end if;
    select * into v_account from public.kp_ledger_accounts where id=(v_row->>'account_id')::uuid;
    if not found or v_account.status<>'active' or v_account.currency<>'KES' then
      raise exception 'Ledger account is not active for KES posting' using errcode='23514';
    end if;
    if v_side='debit' then v_debits:=v_debits+v_amount; else v_credits:=v_credits+v_amount; end if;
    v_count:=v_count+1;
  end loop;
  if v_count<2 or v_debits<>v_credits then
    raise exception 'Ledger transaction is not balanced' using errcode='23514';
  end if;
  insert into public.kp_ledger_transactions(transaction_type,source_type,source_id,idempotency_key,
    currency,effective_at,metadata,created_by)
  values(p_transaction_type,p_source_type,p_source_id,p_idempotency_key,'KES',
    p_effective_at,coalesce(p_metadata,'{}'::jsonb),auth.uid()) returning id into v_tx;
  for v_row in select value from jsonb_array_elements(p_entries) loop
    insert into public.kp_ledger_entries(transaction_id,account_id,creator_id,side,amount_minor,currency,memo)
    values(v_tx,(v_row->>'account_id')::uuid,nullif(v_row->>'creator_id','')::uuid,
      v_row->>'side',(v_row->>'amount_minor')::bigint,'KES',left(coalesce(v_row->>'memo',''),240));
  end loop;
  return v_tx;
end $$;

create or replace function public.kp_admin_create_fee_policy(
  p_policy_key text,p_version integer,p_fee_basis_points integer,p_effective_from timestamptz
) returns uuid language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid(); v_id uuid;
begin
  if v_actor is null or not private.is_platform_admin() then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  if p_policy_key is null or char_length(btrim(p_policy_key)) not between 1 and 80
     or p_version<=0 or p_fee_basis_points not between 0 and 10000 or p_effective_from is null then
    raise exception 'Invalid fee policy version' using errcode='22023';
  end if;
  insert into public.kp_platform_fee_policies(policy_key,version,fee_basis_points,fee_base,
    rounding_rule,currency,effective_from,status,created_by)
  values(p_policy_key,p_version,p_fee_basis_points,
    'creator_order_item_sale_less_approved_pod_cost','half_up_minor_unit','KES',
    p_effective_from,'draft',v_actor) returning id into v_id;
  return v_id;
end $$;

create or replace function public.kp_admin_approve_fee_policy(
  p_policy_id uuid,p_request_id uuid
) returns uuid language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid(); v_policy public.kp_platform_fee_policies%rowtype;
begin
  if v_actor is null or not private.is_platform_admin() then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  select * into v_policy from public.kp_platform_fee_policies where id=p_policy_id for update;
  if not found or v_policy.status<>'draft' or v_policy.created_by=v_actor then
    raise exception 'Fee policy must be a draft approved by a different administrator' using errcode='23514';
  end if;
  if exists(select 1 from public.kp_platform_fee_policies p where p.policy_key=v_policy.policy_key
    and p.currency=v_policy.currency and p.status='approved') then
    raise exception 'Retire the current fee policy before approving its successor' using errcode='23514';
  end if;
  update public.kp_platform_fee_policies set status='approved',approved_by=v_actor,approved_at=now()
   where id=p_policy_id;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    request_id,after_snapshot,reason)
  values(v_actor,'platform_admin','platform_fee_policy_approved','kp_platform_fee_policy',p_policy_id,
    p_request_id,jsonb_build_object('policy_key',v_policy.policy_key,'version',v_policy.version,
      'fee_basis_points',v_policy.fee_basis_points,'effective_from',v_policy.effective_from),
    'Versioned platform fee policy approved; no historical order snapshot is recalculated');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_platform_fee_policy',p_policy_id,'commerce.finance.fee_policy_approved',
    jsonb_build_object('policy_id',p_policy_id,'policy_key',v_policy.policy_key,'version',v_policy.version),
    'fee-policy-approved:'||p_policy_id::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return p_policy_id;
end $$;


create or replace function public.kp_admin_retire_fee_policy(
  p_policy_id uuid,p_effective_to timestamptz,p_request_id uuid
) returns uuid language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid(); v_policy public.kp_platform_fee_policies%rowtype;
begin
  if v_actor is null or not private.is_platform_admin() then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  select * into v_policy from public.kp_platform_fee_policies where id=p_policy_id for update;
  if not found or v_policy.status<>'approved' or p_effective_to is null
     or p_effective_to<=v_policy.effective_from or p_request_id is null then
    raise exception 'Approved fee policy and a valid end date are required' using errcode='23514';
  end if;
  update public.kp_platform_fee_policies set status='retired',effective_to=p_effective_to
   where id=p_policy_id;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    request_id,before_snapshot,after_snapshot,reason)
  values(v_actor,'platform_admin','platform_fee_policy_retired','kp_platform_fee_policy',p_policy_id,
    p_request_id,jsonb_build_object('status','approved'),
    jsonb_build_object('status','retired','effective_to',p_effective_to),
    'Platform fee policy retired at an explicit effective end date');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_platform_fee_policy',p_policy_id,'commerce.finance.fee_policy_retired',
    jsonb_build_object('policy_id',p_policy_id,'effective_to',p_effective_to),
    'fee-policy-retired:'||p_policy_id::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return p_policy_id;
end $$;

revoke all on function public.kp_admin_set_provider_staff(uuid,uuid,text,text,uuid) from public,anon;
revoke all on function public.kp_provider_staff_accept_invite(uuid) from public,anon;
revoke all on function public.kp_provider_submit_production_quote(uuid,bigint,bigint,jsonb,timestamptz,uuid) from public,anon;
revoke all on function public.kp_creator_decide_production_quote(uuid,boolean,uuid) from public,anon;
revoke all on function public.kp_refund_request(uuid,jsonb,text,text) from public,anon;
revoke all on function public.kp_admin_decide_refund(uuid,boolean,uuid) from public,anon;
revoke all on function public.kp_refund_record_provider_result(uuid,boolean,text,uuid) from public,anon,authenticated;
revoke all on function public.kp_dispute_open(uuid,uuid,text,text) from public,anon;
revoke all on function public.kp_admin_resolve_dispute(uuid,text,text,uuid) from public,anon;
revoke all on function public.kp_ledger_post_balanced(text,text,uuid,text,jsonb,timestamptz,jsonb) from public,anon,authenticated;
revoke all on function public.kp_admin_create_fee_policy(text,integer,integer,timestamptz) from public,anon;
revoke all on function public.kp_admin_approve_fee_policy(uuid,uuid) from public,anon;
revoke all on function public.kp_admin_retire_fee_policy(uuid,timestamptz,uuid) from public,anon;

grant execute on function public.kp_admin_set_provider_staff(uuid,uuid,text,text,uuid) to authenticated;
grant execute on function public.kp_provider_staff_accept_invite(uuid) to authenticated;
grant execute on function public.kp_provider_submit_production_quote(uuid,bigint,bigint,jsonb,timestamptz,uuid) to authenticated;
grant execute on function public.kp_creator_decide_production_quote(uuid,boolean,uuid) to authenticated;
grant execute on function public.kp_refund_request(uuid,jsonb,text,text) to authenticated;
grant execute on function public.kp_admin_decide_refund(uuid,boolean,uuid) to authenticated;
grant execute on function public.kp_refund_record_provider_result(uuid,boolean,text,uuid) to service_role;
grant execute on function public.kp_dispute_open(uuid,uuid,text,text) to authenticated;
grant execute on function public.kp_admin_resolve_dispute(uuid,text,text,uuid) to authenticated;
grant execute on function public.kp_ledger_post_balanced(text,text,uuid,text,jsonb,timestamptz,jsonb) to service_role;
grant execute on function public.kp_admin_create_fee_policy(text,integer,integer,timestamptz) to authenticated;
grant execute on function public.kp_admin_approve_fee_policy(uuid,uuid) to authenticated;
grant execute on function public.kp_admin_retire_fee_policy(uuid,timestamptz,uuid) to authenticated;

comment on function public.kp_ledger_post_balanced(text,text,uuid,text,jsonb,timestamptz,jsonb) is
  'Service-role-only idempotent balanced KES ledger posting primitive; requires active accounts and equal debits/credits.';
comment on function public.kp_refund_record_provider_result(uuid,boolean,text,uuid) is
  'Records externally verified provider refund evidence only; does not initiate a provider refund.';
comment on function public.kp_admin_approve_fee_policy(uuid,uuid) is
  'Maker-checker approval of a versioned fee policy. No default rate is seeded and prior order snapshots remain immutable.';

commit;
