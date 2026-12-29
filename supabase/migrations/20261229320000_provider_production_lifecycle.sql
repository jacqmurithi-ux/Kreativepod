-- KREATIVE POD provider onboarding, service activation, locations and production-job requests.
-- Provider staff invitations and quote submission are guarded by the operational workflow migration.

begin;

create or replace function public.kp_admin_create_provider(
  p_provider_name text,p_provider_type text,p_contact_snapshot jsonb,p_request_id uuid
) returns uuid language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid(); v_id uuid;
begin
  if v_actor is null or not private.is_platform_admin() then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  if char_length(btrim(coalesce(p_provider_name,''))) not between 1 and 160
     or p_provider_type not in ('production','storage','pickup','delivery','digital')
     or jsonb_typeof(coalesce(p_contact_snapshot,'{}'::jsonb))<>'object'
     or p_request_id is null then
    raise exception 'Invalid provider registration' using errcode='22023';
  end if;
  insert into public.kp_fulfilment_providers(provider_name,provider_type,contact_snapshot)
  values(btrim(p_provider_name),p_provider_type,coalesce(p_contact_snapshot,'{}'::jsonb))
  returning id into v_id;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    request_id,after_snapshot,reason)
  values(v_actor,'platform_admin','provider_registered','kp_fulfilment_provider',v_id,p_request_id,
    jsonb_build_object('provider_name',btrim(p_provider_name),'provider_type',p_provider_type,'status','pending'),
    'Marketplace administrator registered a fulfilment provider pending review');
  return v_id;
end $$;

create or replace function public.kp_admin_set_provider_status(
  p_provider_id uuid,p_status text,p_request_id uuid
) returns text language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid(); v_old text;
begin
  if v_actor is null or not private.is_platform_admin() then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  if p_status not in ('active','suspended','retired') or p_request_id is null then
    raise exception 'Invalid provider status' using errcode='22023';
  end if;
  select status into v_old from public.kp_fulfilment_providers where id=p_provider_id for update;
  if not found then raise exception 'Provider not found' using errcode='P0002'; end if;
  if v_old='retired' or (v_old='pending' and p_status='retired') then
    raise exception 'Provider status transition is not allowed' using errcode='23514';
  end if;
  update public.kp_fulfilment_providers set status=p_status,
    approved_by=case when p_status='active' then v_actor else approved_by end,
    approved_at=case when p_status='active' then coalesce(approved_at,now()) else approved_at end,
    updated_at=now() where id=p_provider_id;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    request_id,before_snapshot,after_snapshot,reason)
  values(v_actor,'platform_admin','provider_status_changed','kp_fulfilment_provider',p_provider_id,
    p_request_id,jsonb_build_object('status',v_old),jsonb_build_object('status',p_status),
    'Marketplace administrator changed provider approval status');
  return p_status;
end $$;

create or replace function public.kp_admin_create_provider_service(
  p_provider_id uuid,p_service_code text,p_name text,p_service_type text,p_description text,p_request_id uuid
) returns uuid language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid(); v_id uuid;
begin
  if v_actor is null or not private.is_platform_admin() then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  if p_provider_id is null or p_request_id is null or p_service_code !~ '^[a-z0-9][a-z0-9_-]{1,79}$'
     or char_length(btrim(coalesce(p_name,''))) not between 1 and 120
     or p_service_type not in ('print_on_demand','storage','pickup','packing','digital_support') then
    raise exception 'Invalid provider service' using errcode='22023';
  end if;
  if not exists(select 1 from public.kp_fulfilment_providers where id=p_provider_id and status='active') then
    raise exception 'Provider must be active before services can be configured' using errcode='23514';
  end if;
  insert into public.kp_provider_services(provider_id,service_code,name,service_type,description)
  values(p_provider_id,p_service_code,btrim(p_name),p_service_type,coalesce(p_description,''))
  returning id into v_id;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    request_id,after_snapshot,reason)
  values(v_actor,'platform_admin','provider_service_created','kp_provider_service',v_id,p_request_id,
    jsonb_build_object('provider_id',p_provider_id,'service_code',p_service_code,'service_type',p_service_type),
    'Marketplace administrator configured a provider service pending activation');
  return v_id;
end $$;

create or replace function public.kp_admin_set_provider_service_status(
  p_service_id uuid,p_status text,p_request_id uuid
) returns text language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid(); v_provider uuid; v_old text;
begin
  if v_actor is null or not private.is_platform_admin() then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  if p_status not in ('active','suspended','retired') or p_request_id is null then
    raise exception 'Invalid provider service status' using errcode='22023';
  end if;
  select provider_id,status into v_provider,v_old from public.kp_provider_services
   where id=p_service_id for update;
  if not found then raise exception 'Provider service not found' using errcode='P0002'; end if;
  if p_status='active' and not exists(select 1 from public.kp_fulfilment_providers
    where id=v_provider and status='active') then
    raise exception 'Provider must remain active to activate its service' using errcode='23514';
  end if;
  update public.kp_provider_services set status=p_status,updated_at=now() where id=p_service_id;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    request_id,before_snapshot,after_snapshot,reason)
  values(v_actor,'platform_admin','provider_service_status_changed','kp_provider_service',p_service_id,
    p_request_id,jsonb_build_object('status',v_old),jsonb_build_object('status',p_status),
    'Marketplace administrator changed provider service availability');
  return p_status;
end $$;

create or replace function public.kp_admin_create_provider_location(
  p_provider_id uuid,p_label text,p_address_snapshot jsonb,p_location_type text,p_request_id uuid
) returns uuid language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid(); v_id uuid;
begin
  if v_actor is null or not private.is_platform_admin() then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  if p_provider_id is null or p_request_id is null
     or char_length(btrim(coalesce(p_label,''))) not between 1 and 120
     or jsonb_typeof(p_address_snapshot)<>'object'
     or p_location_type not in ('provider_shop','pickup_point') then
    raise exception 'Invalid provider location' using errcode='22023';
  end if;
  if not exists(select 1 from public.kp_fulfilment_providers where id=p_provider_id and status='active') then
    raise exception 'Provider must be active before adding locations' using errcode='23514';
  end if;
  insert into public.kp_fulfilment_locations(provider_id,label,address_snapshot,location_type,status)
  values(p_provider_id,btrim(p_label),p_address_snapshot,p_location_type,'active')
  returning id into v_id;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    request_id,after_snapshot,reason)
  values(v_actor,'platform_admin','provider_location_created','kp_fulfilment_location',v_id,p_request_id,
    jsonb_build_object('provider_id',p_provider_id,'label',btrim(p_label),'location_type',p_location_type),
    'Marketplace administrator configured a provider shop or pickup point');
  return v_id;
end $$;

create or replace function public.kp_creator_request_production_job(
  p_order_item_id uuid,p_quantity integer,p_specification_snapshot jsonb,p_request_id uuid
) returns uuid language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid(); v_item public.kp_order_items%rowtype;
  v_option public.kp_product_fulfilment_options%rowtype; v_provider uuid;
  v_sequence integer; v_allocated integer; v_job uuid;
begin
  if v_actor is null or not private.is_active_creator(v_actor) then
    raise exception 'Active creator access is required' using errcode='42501';
  end if;
  if p_order_item_id is null or p_request_id is null or p_quantity<=0
     or jsonb_typeof(coalesce(p_specification_snapshot,'{}'::jsonb))<>'object' then
    raise exception 'Invalid production job request' using errcode='22023';
  end if;
  select oi.* into v_item from public.kp_order_items oi
   join public.kp_orders o on o.id=oi.order_id
   where oi.id=p_order_item_id and oi.creator_id=v_actor
     and o.status='paid' and o.payment_status='paid'
     and oi.product_type_snapshot='physical'
   for update of oi;
  if not found then raise exception 'Paid physical order item not found' using errcode='P0002'; end if;
  select * into v_option from public.kp_product_fulfilment_options fo
   where fo.product_id=v_item.product_id and fo.creator_id=v_actor
     and fo.status='active' and fo.fulfilment_mode='made_to_order'
   order by fo.is_default desc,fo.created_at desc limit 1;
  if not found or v_option.provider_service_id is null then
    raise exception 'No active made-to-order provider service is configured for this product' using errcode='23514';
  end if;
  select s.provider_id into v_provider from public.kp_provider_services s
   join public.kp_fulfilment_providers p on p.id=s.provider_id
   where s.id=v_option.provider_service_id and s.status='active' and p.status='active';
  if not found then raise exception 'Assigned provider service is not active' using errcode='23514'; end if;
  select coalesce(sum(j.quantity),0)::integer into v_allocated
    from public.kp_production_jobs j where j.order_item_id=p_order_item_id
      and j.status not in ('cancelled');
  if v_allocated+p_quantity>v_item.quantity then
    raise exception 'Production job quantity exceeds the unallocated order quantity' using errcode='23514';
  end if;
  select coalesce(max(j.job_sequence),0)+1 into v_sequence
    from public.kp_production_jobs j where j.order_item_id=p_order_item_id;
  insert into public.kp_production_jobs(order_item_id,creator_id,provider_id,provider_service_id,
    job_sequence,quantity,specification_snapshot,status)
  values(p_order_item_id,v_actor,v_provider,v_option.provider_service_id,v_sequence,p_quantity,
    coalesce(p_specification_snapshot,'{}'::jsonb),'requested') returning id into v_job;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    creator_id,request_id,after_snapshot,reason)
  values(v_actor,'creator','production_job_requested','kp_production_job',v_job,v_actor,p_request_id,
    jsonb_build_object('order_item_id',p_order_item_id,'provider_id',v_provider,'quantity',p_quantity),
    'Creator requested production against a paid order item using an active provider service');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_production_job',v_job,'commerce.production_job.requested',
    jsonb_build_object('job_id',v_job,'order_item_id',p_order_item_id,'provider_id',v_provider),
    'production-job-requested:'||v_job::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return v_job;
end $$;

revoke all on function public.kp_admin_create_provider(text,text,jsonb,uuid) from public,anon;
revoke all on function public.kp_admin_set_provider_status(uuid,text,uuid) from public,anon;
revoke all on function public.kp_admin_create_provider_service(uuid,text,text,text,text,uuid) from public,anon;
revoke all on function public.kp_admin_set_provider_service_status(uuid,text,uuid) from public,anon;
revoke all on function public.kp_admin_create_provider_location(uuid,text,jsonb,text,uuid) from public,anon;
revoke all on function public.kp_creator_request_production_job(uuid,integer,jsonb,uuid) from public,anon;

grant execute on function public.kp_admin_create_provider(text,text,jsonb,uuid) to authenticated;
grant execute on function public.kp_admin_set_provider_status(uuid,text,uuid) to authenticated;
grant execute on function public.kp_admin_create_provider_service(uuid,text,text,text,text,uuid) to authenticated;
grant execute on function public.kp_admin_set_provider_service_status(uuid,text,uuid) to authenticated;
grant execute on function public.kp_admin_create_provider_location(uuid,text,jsonb,text,uuid) to authenticated;
grant execute on function public.kp_creator_request_production_job(uuid,integer,jsonb,uuid) to authenticated;


-- Register the named POD partner in a pending state; no staff, location, quote or production access is activated.
insert into public.kp_fulfilment_providers(provider_name,provider_type,status,contact_snapshot)
values('MJ Tees Print Shop Timau','production','pending','{}'::jsonb)
on conflict(provider_name_normalized) do nothing;

insert into public.kp_provider_services(provider_id,service_code,name,service_type,description,status)
select p.id,v.service_code,v.name,'print_on_demand',v.description,'pending'
  from public.kp_fulfilment_providers p
 cross join (values
   ('apparel_printing','Apparel printing','Apparel printing and garment production service'),
   ('branding','Branding','Garment branding and customization service')
 ) as v(service_code,name,description)
 where p.provider_name_normalized='mj tees print shop timau'
on conflict(provider_id,service_code) do nothing;

commit;
