-- Creator payout destination submission and platform-admin ownership verification.
-- This records evidence status only; it does not initiate a payout transfer.

begin;

create or replace function public.kp_creator_submit_payout_destination(
  p_provider text,p_protected_reference text,p_request_id uuid
) returns uuid language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid(); v_account uuid; v_destination uuid;
begin
  if v_actor is null or not private.is_active_creator(v_actor) then
    raise exception 'Active creator access is required' using errcode='42501';
  end if;
  if p_provider not in ('paystack','mobile_money','bank_transfer')
     or char_length(btrim(coalesce(p_protected_reference,''))) not between 8 and 240
     or p_request_id is null then
    raise exception 'Valid payout provider reference is required' using errcode='22023';
  end if;
  insert into public.kp_creator_financial_accounts(creator_id,currency,status)
  values(v_actor,'KES','inactive')
  on conflict(creator_id,currency) do nothing;
  select id into v_account from public.kp_creator_financial_accounts
   where creator_id=v_actor and currency='KES' and status<>'closed' for update;
  if not found then raise exception 'Creator financial account is closed' using errcode='23514'; end if;
  insert into public.kp_payout_destinations(creator_financial_account_id,creator_id,provider,
    protected_destination_reference,status,ownership_verified,is_default)
  values(v_account,v_actor,p_provider,btrim(p_protected_reference),'pending_verification',false,false)
  returning id into v_destination;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    creator_id,request_id,after_snapshot,reason)
  values(v_actor,'creator','payout_destination_submitted','kp_payout_destination',v_destination,
    v_actor,p_request_id,jsonb_build_object('provider',p_provider,'status','pending_verification'),
    'Creator submitted a protected payout destination reference for ownership verification');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_payout_destination',v_destination,'commerce.payout_destination.submitted',
    jsonb_build_object('destination_id',v_destination,'creator_id',v_actor,'provider',p_provider),
    'payout-destination-submitted:'||v_destination::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return v_destination;
end $$;

create or replace function public.kp_admin_verify_payout_destination(
  p_destination_id uuid,p_approve boolean,p_make_default boolean,p_request_id uuid
) returns text language plpgsql security definer set search_path=pg_catalog,public,private
as $$
declare v_actor uuid:=auth.uid(); v_destination public.kp_payout_destinations%rowtype;
begin
  if v_actor is null or not private.is_platform_admin() then
    raise exception 'Platform administrator access required' using errcode='42501';
  end if;
  if p_destination_id is null or p_request_id is null or (p_make_default and not p_approve) then
    raise exception 'Invalid payout destination verification decision' using errcode='22023';
  end if;
  select * into v_destination from public.kp_payout_destinations
   where id=p_destination_id for update;
  if not found then raise exception 'Payout destination not found' using errcode='P0002'; end if;
  if v_destination.status<>'pending_verification' then
    raise exception 'Only pending payout destinations can be verified' using errcode='23514';
  end if;
  if p_approve then
    if p_make_default then
      update public.kp_payout_destinations set is_default=false
       where creator_financial_account_id=v_destination.creator_financial_account_id and is_default;
    end if;
    update public.kp_payout_destinations set status='verified',ownership_verified=true,
      verified_at=now(),is_default=p_make_default,updated_at=now()
     where id=p_destination_id;
  else
    update public.kp_payout_destinations set status='suspended',ownership_verified=false,
      verified_at=null,is_default=false,updated_at=now() where id=p_destination_id;
  end if;
  insert into public.kp_commerce_audit_events(actor_user_id,actor_type,action,resource_type,resource_id,
    creator_id,request_id,before_snapshot,after_snapshot,reason)
  values(v_actor,'platform_admin','payout_destination_verification_decided','kp_payout_destination',
    p_destination_id,v_destination.creator_id,p_request_id,
    jsonb_build_object('status','pending_verification'),
    jsonb_build_object('status',case when p_approve then 'verified' else 'suspended' end,
      'is_default',case when p_approve then p_make_default else false end),
    'Marketplace administrator reviewed payout destination ownership evidence');
  insert into public.kp_outbox_events(aggregate_type,aggregate_id,event_type,payload,dedupe_key)
  values('kp_payout_destination',p_destination_id,'commerce.payout_destination.verification_decision',
    jsonb_build_object('destination_id',p_destination_id,'creator_id',v_destination.creator_id,
      'status',case when p_approve then 'verified' else 'suspended' end),
    'payout-destination-decision:'||p_destination_id::text||':'||p_request_id::text)
  on conflict(dedupe_key) where dedupe_key is not null do nothing;
  return case when p_approve then 'verified' else 'suspended' end;
end $$;

revoke all on function public.kp_creator_submit_payout_destination(text,text,uuid) from public,anon;
revoke all on function public.kp_admin_verify_payout_destination(uuid,boolean,boolean,uuid) from public,anon;
grant execute on function public.kp_creator_submit_payout_destination(text,text,uuid) to authenticated;
grant execute on function public.kp_admin_verify_payout_destination(uuid,boolean,boolean,uuid) to authenticated;

commit;
