-- Provider production transitions and auditable creator/provider/customer custody handoffs.

begin;

create policy kp_fulfilment_handoffs_customer_read on public.kp_fulfilment_handoffs
  for select to authenticated using (exists(select 1 from public.kp_orders o
    where o.id=kp_fulfilment_handoffs.order_id and o.customer_user_id=(select auth.uid())));

create or replace function public.kp_creator_handoff_job_to_provider(
  p_job_id uuid,p_request_id uuid
) returns uuid language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_actor uuid:=auth.uid(); v_job public.kp_production_jobs%rowtype;
  v_fulfilment public.kp_fulfilments%rowtype; v_item uuid; v_handoff uuid;
begin
  if v_actor is null or p_job_id is null or p_request_id is null then
    raise exception 'Job and request identifiers are required' using errcode='22023';
  end if;
  select * into v_job from public.kp_production_jobs
   where id=p_job_id and creator_id=v_actor for update;
  if not found or v_job.status<>'approved' or v_job.accepted_quote_id is null then
    raise exception 'Only an approved and quoted production job can be handed to a provider' using errcode='23514';
  end if;
  if not exists(select 1 from public.kp_order_items oi join public.kp_orders o on o.id=oi.order_id
    where oi.id=v_job.order_item_id and o.status='paid' and o.payment_status='paid') then
    raise exception 'Paid order status is required for provider custody transfer' using errcode='23514';
  end if;
  select f.* into v_fulfilment from public.kp_fulfilments f
   join public.kp_order_items oi on oi.order_id=f.order_id and oi.creator_id=f.creator_id
   where oi.id=v_job.order_item_id and f.creator_id=v_actor for update of f;
  if not found then raise exception 'Creator fulfilment record not found' using errcode='P0002'; end if;
  select id into v_item from public.kp_fulfilment_items
   where fulfilment_id=v_fulfilment.id and order_item_id=v_job.order_item_id;
  if not found then raise exception 'Fulfilment item not found' using errcode='P0002'; end if;
  if exists(select 1 from public.kp_fulfilment_handoffs h
    where h.production_job_id=p_job_id and h.handoff_type='custody_in'
      and h.status in ('pending','confirmed')) then
    raise exception 'A provider custody handoff already exists for this job' using errcode='23514';
  end if;
  insert into public.kp_fulfilment_handoffs(
    fulfilment_id,fulfilment_item_id,production_job_id,order_item_id,order_id,creator_id,
    from_creator_id,to_provider_id,from_party_snapshot,to_party_snapshot,quantity,handoff_type,status
  ) values(
    v_fulfilment.id,v_item,v_job.id,v_job.order_item_id,v_fulfilment.order_id,v_actor,
    v_actor,v_job.provider_id,
    jsonb_build_object('party_type','creator','creator_id',v_actor),
    jsonb_build_object('party_type','provider','provider_id',v_job.provider_id),
    v_job.quantity,'custody_in','pending'
  ) returning id into v_handoff;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    creator_id,request_id,after_snapshot,reason)
  values(v_actor,'creator','production_custody_handoff_created','kp_fulfilment_handoff',v_handoff,
    v_actor,p_request_id,jsonb_build_object('production_job_id',p_job_id,'provider_id',v_job.provider_id),
    'Creator recorded custody transfer to the assigned production provider');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_fulfilment_handoff',v_handoff,'commerce.handoff.created',
    jsonb_build_object('handoff_id',v_handoff,'production_job_id',p_job_id,'provider_id',v_job.provider_id),
    'handoff-created:'||v_handoff::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return v_handoff;
end $$;

create or replace function public.kp_provider_update_production_job_status(
  p_job_id uuid,p_status text,p_request_id uuid
) returns text language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_actor uuid:=auth.uid(); v_job public.kp_production_jobs%rowtype; v_old text;
begin
  if v_actor is null or p_job_id is null or p_request_id is null
     or p_status not in ('quality_check','completed','disputed','cancelled') then
    raise exception 'Invalid provider production status update' using errcode='22023';
  end if;
  select j.* into v_job from public.kp_production_jobs j
   join public.kp_provider_staff_memberships m on m.provider_id=j.provider_id
   where j.id=p_job_id and m.user_id=v_actor and m.status='active'
     and m.role in ('provider_manager','production_operator','fulfilment_operator')
   for update of j;
  if not found then raise exception 'Assigned production job not found' using errcode='P0002'; end if;
  v_old:=v_job.status;
  if not exists(select 1 from public.kp_order_items oi join public.kp_orders o on o.id=oi.order_id
    where oi.id=v_job.order_item_id and o.status='paid' and o.payment_status='paid') then
    raise exception 'Production job is held because the order is not paid' using errcode='23514';
  end if;
  if not (
    (v_old='in_production' and p_status in ('quality_check','disputed','cancelled'))
    or (v_old='quality_check' and p_status in ('completed','disputed','cancelled'))
  ) then
    raise exception 'Production job status transition is not allowed' using errcode='23514';
  end if;
  update public.kp_production_jobs set status=p_status,
    completed_at=case when p_status='completed' then now() else completed_at end,
    updated_at=now()
   where id=p_job_id;
  if p_status='completed' then
    update public.kp_fulfilment_items fi set status='ready',updated_at=now()
     where fi.order_item_id=v_job.order_item_id and fi.status in ('pending','preparing')
       and (select coalesce(sum(other.quantity),0) from public.kp_production_jobs other
         where other.order_item_id=v_job.order_item_id and other.status<>'cancelled')
         >= (select oi.quantity from public.kp_order_items oi where oi.id=v_job.order_item_id)
       and not exists(select 1 from public.kp_production_jobs other
         where other.order_item_id=v_job.order_item_id
           and other.status not in ('completed','cancelled'));
    update public.kp_fulfilments f set status='ready',ready_at=coalesce(ready_at,now()),updated_at=now()
     where f.id in (select fi.fulfilment_id from public.kp_fulfilment_items fi
       where fi.order_item_id=v_job.order_item_id)
       and f.status in ('pending','preparing')
       and not exists(select 1 from public.kp_fulfilment_items other
         where other.fulfilment_id=f.id and other.status not in ('ready','completed','cancelled'));
  end if;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    creator_id,request_id,before_snapshot,after_snapshot,reason)
  values(v_actor,'provider_staff','production_job_status_changed','kp_production_job',p_job_id,
    v_job.creator_id,p_request_id,jsonb_build_object('status',v_old),
    jsonb_build_object('status',p_status),'Assigned provider staff updated production job status');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_production_job',p_job_id,'commerce.production_job.status_changed',
    jsonb_build_object('job_id',p_job_id,'order_item_id',v_job.order_item_id,'status',p_status),
    'production-job-status:'||p_job_id::text||':'||p_status)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return p_status;
end $$;

create or replace function public.kp_provider_create_return_handoff(
  p_job_id uuid,p_request_id uuid
) returns uuid language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_actor uuid:=auth.uid(); v_job public.kp_production_jobs%rowtype;
  v_fulfilment_id uuid; v_item_id uuid; v_handoff uuid;
begin
  if v_actor is null or p_job_id is null or p_request_id is null then
    raise exception 'Job and request identifiers are required' using errcode='22023';
  end if;
  select j.* into v_job from public.kp_production_jobs j
   join public.kp_provider_staff_memberships m on m.provider_id=j.provider_id
   where j.id=p_job_id and m.user_id=v_actor and m.status='active'
     and m.role in ('provider_manager','production_operator','fulfilment_operator')
   for update of j;
  if not found or v_job.status<>'completed' then
    raise exception 'Only completed assigned production jobs can be returned' using errcode='23514';
  end if;
  if not exists(select 1 from public.kp_order_items oi join public.kp_orders o on o.id=oi.order_id
    where oi.id=v_job.order_item_id and o.status='paid' and o.payment_status='paid') then
    raise exception 'Production return is held because the order is not paid' using errcode='23514';
  end if;
  select f.id,fi.id into v_fulfilment_id,v_item_id
    from public.kp_fulfilments f
    join public.kp_fulfilment_items fi on fi.fulfilment_id=f.id
    where fi.order_item_id=v_job.order_item_id and f.creator_id=v_job.creator_id
    limit 1;
  if not found then raise exception 'Creator fulfilment item not found' using errcode='P0002'; end if;
  if exists(select 1 from public.kp_fulfilment_handoffs h
    where h.production_job_id=p_job_id and h.handoff_type='custody_out'
      and h.status in ('pending','confirmed')) then
    raise exception 'A return custody handoff already exists for this job' using errcode='23514';
  end if;
  insert into public.kp_fulfilment_handoffs(
    fulfilment_id,fulfilment_item_id,production_job_id,order_item_id,order_id,creator_id,
    from_provider_id,to_creator_id,from_party_snapshot,to_party_snapshot,quantity,handoff_type,status
  ) values(
    v_fulfilment_id,v_item_id,v_job.id,v_job.order_item_id,
    (select order_id from public.kp_order_items where id=v_job.order_item_id),v_job.creator_id,
    v_job.provider_id,v_job.creator_id,
    jsonb_build_object('party_type','provider','provider_id',v_job.provider_id),
    jsonb_build_object('party_type','creator','creator_id',v_job.creator_id),
    v_job.quantity,'custody_out','pending'
  ) returning id into v_handoff;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    creator_id,request_id,after_snapshot,reason)
  values(v_actor,'provider_staff','production_return_handoff_created','kp_fulfilment_handoff',v_handoff,
    v_job.creator_id,p_request_id,jsonb_build_object('production_job_id',p_job_id),
    'Provider recorded return custody handoff to creator');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_fulfilment_handoff',v_handoff,'commerce.handoff.created',
    jsonb_build_object('handoff_id',v_handoff,'production_job_id',p_job_id,'creator_id',v_job.creator_id),
    'handoff-created:'||v_handoff::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return v_handoff;
end $$;

create or replace function public.kp_creator_create_customer_handoff(
  p_fulfilment_item_id uuid,p_request_id uuid
) returns uuid language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_actor uuid:=auth.uid(); v_item public.kp_fulfilment_items%rowtype;
  v_fulfilment public.kp_fulfilments%rowtype; v_customer uuid; v_handoff uuid; v_type text;
begin
  if v_actor is null or p_fulfilment_item_id is null or p_request_id is null then
    raise exception 'Fulfilment item and request identifiers are required' using errcode='22023';
  end if;
  select fi.* into v_item from public.kp_fulfilment_items fi
   where fi.id=p_fulfilment_item_id and fi.creator_id=v_actor for update;
  if not found or v_item.status<>'ready' then
    raise exception 'Only ready creator fulfilment items can be handed to a customer' using errcode='23514';
  end if;
  select * into v_fulfilment from public.kp_fulfilments where id=v_item.fulfilment_id for update;
  select customer_user_id into v_customer from public.kp_orders
   where id=v_item.order_id and status='paid' and payment_status='paid';
  if not found then raise exception 'Customer handoff is held because the order is not paid' using errcode='23514'; end if;
  if v_customer is null then
    raise exception 'Guest customer handoff requires a separately verified service workflow' using errcode='23514';
  end if;
  if exists(select 1 from public.kp_production_jobs j
    where j.order_item_id=v_item.order_item_id and j.status='completed'
      and not exists(select 1 from public.kp_fulfilment_handoffs h
        where h.production_job_id=j.id and h.handoff_type='custody_out' and h.status='confirmed')) then
    raise exception 'Creator must confirm receipt of every completed production job before customer handoff'
      using errcode='23514';
  end if;
  if exists(select 1 from public.kp_fulfilment_handoffs h
    where h.fulfilment_item_id=p_fulfilment_item_id and h.handoff_type in ('pickup','delivery')
      and h.status in ('pending','confirmed')) then
    raise exception 'A customer handoff already exists for this fulfilment item' using errcode='23514';
  end if;
  v_type:=case when v_fulfilment.delivery_method='pickup' then 'pickup' else 'delivery' end;
  insert into public.kp_fulfilment_handoffs(
    fulfilment_id,fulfilment_item_id,order_item_id,order_id,creator_id,
    from_creator_id,to_customer_user_id,from_party_snapshot,to_party_snapshot,
    quantity,handoff_type,status
  ) values(
    v_fulfilment.id,v_item.id,v_item.order_item_id,v_item.order_id,v_actor,
    v_actor,v_customer,
    jsonb_build_object('party_type','creator','creator_id',v_actor),
    jsonb_build_object('party_type','customer','customer_user_id',v_customer),
    v_item.quantity,v_type,'pending'
  ) returning id into v_handoff;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    creator_id,request_id,after_snapshot,reason)
  values(v_actor,'creator','customer_handoff_created','kp_fulfilment_handoff',v_handoff,
    v_actor,p_request_id,jsonb_build_object('fulfilment_item_id',v_item.id,'customer_user_id',v_customer),
    'Creator recorded pickup or delivery handoff awaiting customer confirmation');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_fulfilment_handoff',v_handoff,'commerce.handoff.created',
    jsonb_build_object('handoff_id',v_handoff,'order_id',v_item.order_id,'customer_user_id',v_customer),
    'handoff-created:'||v_handoff::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return v_handoff;
end $$;

create or replace function public.kp_confirm_fulfilment_handoff(
  p_handoff_id uuid,p_proof_reference text,p_request_id uuid
) returns text language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_actor uuid:=auth.uid(); v_handoff public.kp_fulfilment_handoffs%rowtype;
  v_recipient boolean:=false; v_order_id uuid;
begin
  if v_actor is null or p_handoff_id is null or p_request_id is null
     or char_length(btrim(coalesce(p_proof_reference,''))) not between 1 and 200 then
    raise exception 'Authenticated recipient and handoff proof are required' using errcode='22023';
  end if;
  select * into v_handoff from public.kp_fulfilment_handoffs
   where id=p_handoff_id for update;
  if not found or v_handoff.status<>'pending' then
    raise exception 'Pending handoff not found' using errcode='P0002';
  end if;
  if not exists(select 1 from public.kp_orders o where o.id=v_handoff.order_id
    and o.status='paid' and o.payment_status='paid') then
    raise exception 'Handoff is held because the order is not paid' using errcode='23514';
  end if;
  v_recipient:=coalesce(v_handoff.to_creator_id=v_actor,false)
    or coalesce(v_handoff.to_customer_user_id=v_actor,false)
    or (v_handoff.to_provider_id is not null and exists(
      select 1 from public.kp_provider_staff_memberships m
      where m.provider_id=v_handoff.to_provider_id and m.user_id=v_actor and m.status='active'
        and m.role in ('provider_manager','production_operator','fulfilment_operator')
    )) or (v_handoff.to_location_id is not null and exists(
      select 1 from public.kp_fulfilment_locations l
      join public.kp_provider_staff_memberships m on m.provider_id=l.provider_id
      where l.id=v_handoff.to_location_id and m.user_id=v_actor and m.status='active'
        and m.role in ('provider_manager','production_operator','fulfilment_operator')
    ));
  if not v_recipient then raise exception 'Only the intended receiving party can confirm this handoff' using errcode='42501'; end if;

  update public.kp_fulfilment_handoffs set status='confirmed',confirmed_by=v_actor,
    confirmed_at=now(),proof_reference=btrim(p_proof_reference) where id=p_handoff_id;
  if v_handoff.to_provider_id is not null and v_handoff.production_job_id is not null then
    if not exists(select 1 from public.kp_production_jobs j
      where j.id=v_handoff.production_job_id and j.status='approved') then
      raise exception 'Production job is not approved to enter provider custody' using errcode='23514';
    end if;
    update public.kp_production_jobs set status='in_production',
      received_at=coalesce(received_at,now()),started_at=coalesce(started_at,now()),updated_at=now()
     where id=v_handoff.production_job_id and status='approved';
  elsif v_handoff.to_customer_user_id is not null and v_handoff.fulfilment_item_id is not null then
    update public.kp_fulfilment_items set status='completed',updated_at=now()
     where id=v_handoff.fulfilment_item_id and status in ('ready','dispatched');
    if not found then raise exception 'Fulfilment item is not ready for customer receipt' using errcode='23514'; end if;
    update public.kp_fulfilments f set status='completed',completed_at=now(),updated_at=now()
     where f.id=v_handoff.fulfilment_id and f.status in ('ready','dispatched')
       and not exists(select 1 from public.kp_fulfilment_items fi
         where fi.fulfilment_id=f.id and fi.status not in ('completed','cancelled'));
  end if;
  v_order_id:=v_handoff.order_id;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    creator_id,request_id,after_snapshot,reason)
  values(v_actor,case when v_handoff.to_provider_id is not null then 'provider_staff'
    when v_handoff.to_customer_user_id is not null then 'customer' else 'creator' end,
    'fulfilment_handoff_confirmed','kp_fulfilment_handoff',p_handoff_id,v_handoff.creator_id,
    p_request_id,jsonb_build_object('proof_reference',p_proof_reference,'order_id',v_order_id),
    'Receiving party confirmed custody or customer delivery handoff');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_fulfilment_handoff',p_handoff_id,'commerce.handoff.confirmed',
    jsonb_build_object('handoff_id',p_handoff_id,'order_id',v_order_id,
      'production_job_id',v_handoff.production_job_id,'handoff_type',v_handoff.handoff_type),
    'handoff-confirmed:'||p_handoff_id::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return 'confirmed';
end $$;

revoke all on function public.kp_creator_handoff_job_to_provider(uuid,uuid) from public,anon;
revoke all on function public.kp_provider_update_production_job_status(uuid,text,uuid) from public,anon;
revoke all on function public.kp_provider_create_return_handoff(uuid,uuid) from public,anon;
revoke all on function public.kp_creator_create_customer_handoff(uuid,uuid) from public,anon;
revoke all on function public.kp_confirm_fulfilment_handoff(uuid,text,uuid) from public,anon;

grant execute on function public.kp_creator_handoff_job_to_provider(uuid,uuid) to authenticated;
grant execute on function public.kp_provider_update_production_job_status(uuid,text,uuid) to authenticated;
grant execute on function public.kp_provider_create_return_handoff(uuid,uuid) to authenticated;
grant execute on function public.kp_creator_create_customer_handoff(uuid,uuid) to authenticated;
grant execute on function public.kp_confirm_fulfilment_handoff(uuid,text,uuid) to authenticated;

commit;
