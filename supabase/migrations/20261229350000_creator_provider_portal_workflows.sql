-- Creator product-to-provider routing controls for made-to-order POD products.

begin;

create policy kp_provider_services_active_creator_read on public.kp_provider_services
  for select to authenticated using (
    status='active' and service_type='print_on_demand'
    and exists(select 1 from public.kp_fulfilment_providers p
      where p.id=kp_provider_services.provider_id and p.status='active')
  );

create or replace function public.kp_creator_set_product_fulfilment_option(
  p_product_id uuid,p_provider_service_id uuid,p_location_id uuid,p_request_id uuid
) returns uuid language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid(); v_product public.products%rowtype;
  v_provider uuid; v_option uuid;
begin
  if v_actor is null or not private.is_active_creator(v_actor) then
    raise exception 'Active creator access is required' using errcode='42501';
  end if;
  if p_product_id is null or p_provider_service_id is null or p_request_id is null then
    raise exception 'Product, provider service and request identifiers are required' using errcode='22023';
  end if;
  select * into v_product from public.products p
   where p.id=p_product_id and p.creator_id=v_actor and p.product_type='physical'
   for update;
  if not found then raise exception 'Creator physical product not found' using errcode='P0002'; end if;
  select s.provider_id into v_provider from public.kp_provider_services s
    join public.kp_fulfilment_providers p on p.id=s.provider_id
   where s.id=p_provider_service_id and s.service_type='print_on_demand'
     and s.status='active' and p.status='active';
  if not found then raise exception 'Selected provider service is not active' using errcode='23514'; end if;
  if p_location_id is not null and not exists(select 1 from public.kp_fulfilment_locations l
    where l.id=p_location_id and l.provider_id=v_provider and l.status='active') then
    raise exception 'Pickup location is not active for the selected provider' using errcode='23514';
  end if;
  update public.kp_product_fulfilment_options set is_default=false,updated_at=now()
   where product_id=p_product_id and creator_id=v_actor and is_default;
  select id into v_option from public.kp_product_fulfilment_options
   where product_id=p_product_id and creator_id=v_actor
     and fulfilment_mode='made_to_order' and provider_service_id=p_provider_service_id
   limit 1 for update;
  if found then
    update public.kp_product_fulfilment_options set provider_service_id=p_provider_service_id,
      location_id=p_location_id,is_default=true,status='active',updated_at=now()
     where id=v_option;
  else
    insert into public.kp_product_fulfilment_options(product_id,creator_id,fulfilment_mode,
      provider_service_id,location_id,is_default,status)
    values(p_product_id,v_actor,'made_to_order',p_provider_service_id,p_location_id,true,'active')
    returning id into v_option;
  end if;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    creator_id,request_id,after_snapshot,reason)
  values(v_actor,'creator','product_provider_fulfilment_configured','kp_product_fulfilment_option',
    v_option,v_actor,p_request_id,jsonb_build_object('product_id',p_product_id,
      'provider_id',v_provider,'provider_service_id',p_provider_service_id,'location_id',p_location_id),
    'Creator assigned an active POD provider service to a physical product');
  return v_option;
end $$;

revoke all on function public.kp_creator_set_product_fulfilment_option(uuid,uuid,uuid,uuid) from public,anon;
grant execute on function public.kp_creator_set_product_fulfilment_option(uuid,uuid,uuid,uuid) to authenticated;

commit;
