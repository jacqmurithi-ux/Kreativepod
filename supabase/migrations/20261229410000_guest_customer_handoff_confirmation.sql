-- Secure guest pickup/delivery handoff confirmation using the order access secret.
-- Guest credentials are checked server-side; no secret is stored on the handoff or returned.
begin;

create or replace function public.kp_creator_create_customer_handoff(
  p_fulfilment_item_id uuid,p_request_id uuid
) returns uuid language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_actor uuid:=auth.uid(); v_item public.kp_fulfilment_items%rowtype;
  v_fulfilment public.kp_fulfilments%rowtype; v_customer uuid; v_order public.kp_orders%rowtype;
  v_handoff uuid; v_type text; v_party jsonb;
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
  select * into v_order from public.kp_orders
   where id=v_item.order_id and status='paid' and payment_status='paid' for update;
  if not found then raise exception 'Customer handoff is held because the order is not paid' using errcode='23514'; end if;
  v_customer:=v_order.customer_user_id;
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
  v_party:=case when v_customer is not null then
    jsonb_build_object('party_type','customer','customer_user_id',v_customer)
    else jsonb_build_object('party_type','guest_customer',
      'contact_name',v_order.guest_contact_name,'email',v_order.guest_email,
      'phone',v_order.guest_phone) end;
  insert into public.kp_fulfilment_handoffs(
    fulfilment_id,fulfilment_item_id,order_item_id,order_id,creator_id,
    from_creator_id,to_customer_user_id,from_party_snapshot,to_party_snapshot,
    quantity,handoff_type,status
  ) values(
    v_fulfilment.id,v_item.id,v_item.order_item_id,v_item.order_id,v_actor,
    v_actor,v_customer,
    jsonb_build_object('party_type','creator','creator_id',v_actor),
    v_party,v_item.quantity,v_type,'pending'
  ) returning id into v_handoff;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    creator_id,request_id,after_snapshot,reason)
  values(v_actor,'creator','customer_handoff_created','kp_fulfilment_handoff',v_handoff,
    v_actor,p_request_id,jsonb_build_object('fulfilment_item_id',v_item.id,
      'customer_user_id',v_customer,'guest_customer',v_customer is null),
    'Creator recorded pickup or delivery handoff awaiting verified customer confirmation');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_fulfilment_handoff',v_handoff,'commerce.handoff.created',
    jsonb_build_object('handoff_id',v_handoff,'order_id',v_item.order_id,
      'customer_user_id',v_customer,'guest_customer',v_customer is null),
    'handoff-created:'||v_handoff::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return v_handoff;
end $$;

create or replace function public.kp_guest_confirm_fulfilment_handoff(
  p_order_number text,p_order_access_secret text,p_handoff_id uuid,
  p_proof_reference text,p_request_id uuid
) returns text language plpgsql security definer
set search_path=pg_catalog,public,extensions
as $$
declare v_order public.kp_orders%rowtype; v_handoff public.kp_fulfilment_handoffs%rowtype;
begin
  if p_order_number is null or char_length(btrim(p_order_number)) not between 8 and 80
     or p_order_access_secret is null or p_order_access_secret !~ '^[0-9a-f]{64}$'
     or p_handoff_id is null or p_request_id is null
     or char_length(btrim(coalesce(p_proof_reference,''))) not between 1 and 200 then
    raise exception 'Valid order reference, access key and handoff proof are required' using errcode='22023';
  end if;
  select * into v_order from public.kp_orders
   where order_number=btrim(p_order_number)
     and guest_access_secret_hash=extensions.digest(convert_to(p_order_access_secret,'UTF8'),'sha256')
     and customer_user_id is null
     and status='paid' and payment_status='paid'
   for update;
  if not found then raise exception 'No paid guest order matched the supplied credentials' using errcode='42501'; end if;
  select * into v_handoff from public.kp_fulfilment_handoffs
   where id=p_handoff_id and order_id=v_order.id
     and to_customer_user_id is null
     and to_party_snapshot->>'party_type'='guest_customer'
     and handoff_type in ('pickup','delivery') and status='pending'
   for update;
  if not found then raise exception 'Pending guest handoff not found for this order' using errcode='P0002'; end if;

  update public.kp_fulfilment_handoffs set status='confirmed',confirmed_by=null,
    confirmed_at=now(),proof_reference=btrim(p_proof_reference)
   where id=p_handoff_id and status='pending';
  if not found then raise exception 'Guest handoff was already confirmed' using errcode='40001'; end if;
  update public.kp_fulfilment_items set status='completed',updated_at=now()
   where id=v_handoff.fulfilment_item_id and order_id=v_order.id and status in ('ready','dispatched');
  if not found then raise exception 'Fulfilment item is not ready for guest receipt' using errcode='23514'; end if;
  update public.kp_fulfilments f set status='completed',completed_at=now(),updated_at=now()
   where f.id=v_handoff.fulfilment_id and f.status in ('ready','dispatched')
     and not exists(select 1 from public.kp_fulfilment_items fi
       where fi.fulfilment_id=f.id and fi.status not in ('completed','cancelled'));

  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    creator_id,request_id,after_snapshot,reason)
  values(null,'customer','guest_fulfilment_handoff_confirmed','kp_fulfilment_handoff',
    p_handoff_id,v_handoff.creator_id,p_request_id,
    jsonb_build_object('order_id',v_order.id,'proof_reference',btrim(p_proof_reference)),
    'Guest customer confirmed pickup or delivery using the private order access secret');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_fulfilment_handoff',p_handoff_id,'commerce.handoff.confirmed',
    jsonb_build_object('handoff_id',p_handoff_id,'order_id',v_order.id,
      'handoff_type',v_handoff.handoff_type,'guest_customer',true),
    'handoff-confirmed:'||p_handoff_id::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return 'confirmed';
end $$;


create or replace function public.kp_guest_list_pending_fulfilment_handoffs(
  p_order_number text,p_order_access_secret text
) returns table(handoff_id uuid,handoff_type text,created_at timestamptz)
language plpgsql security definer
set search_path=pg_catalog,public,extensions
as $
declare v_order_id uuid;
begin
  if p_order_number is null or char_length(btrim(p_order_number)) not between 8 and 80
     or p_order_access_secret is null or p_order_access_secret !~ '^[0-9a-f]{64}(uuid,uuid) from public,anon;
grant execute on function public.kp_creator_create_customer_handoff(uuid,uuid) to authenticated;
revoke all on function public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid) from public,authenticated;
grant execute on function public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid) to anon;
revoke all on function public.kp_guest_list_pending_fulfilment_handoffs(text,text) from public,authenticated;
grant execute on function public.kp_guest_list_pending_fulfilment_handoffs(text,text) to anon;

comment on function public.kp_guest_list_pending_fulfilment_handoffs(text,text) is
  'Lists only pending guest pickup/delivery handoff identifiers after validating the private order access secret.';

comment on function public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid) is
  'Confirms a paid guest pickup/delivery handoff only after matching the order number and SHA-256 order access secret; callable by anon but reveals no order data.';

commit;
 then
    raise exception 'Valid order reference and access key are required' using errcode='22023';
  end if;
  select o.id into v_order_id from public.kp_orders o
   where o.order_number=btrim(p_order_number)
     and o.guest_access_secret_hash=extensions.digest(convert_to(p_order_access_secret,'UTF8'),'sha256')
     and o.customer_user_id is null and o.status='paid' and o.payment_status='paid';
  if not found then raise exception 'No paid guest order matched the supplied credentials' using errcode='42501'; end if;
  return query select h.id,h.handoff_type,h.created_at
    from public.kp_fulfilment_handoffs h
   where h.order_id=v_order_id and h.to_customer_user_id is null
     and h.to_party_snapshot->>'party_type'='guest_customer'
     and h.handoff_type in ('pickup','delivery') and h.status='pending'
   order by h.created_at desc;
end $;

revoke all on function public.kp_creator_create_customer_handoff(uuid,uuid) from public,anon;
grant execute on function public.kp_creator_create_customer_handoff(uuid,uuid) to authenticated;
revoke all on function public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid) from public,authenticated;
grant execute on function public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid) to anon;

comment on function public.kp_guest_confirm_fulfilment_handoff(text,text,uuid,text,uuid) is
  'Confirms a paid guest pickup/delivery handoff only after matching the order number and SHA-256 order access secret; callable by anon but reveals no order data.';

commit;
