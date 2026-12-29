-- Complete platform-admin read access to provider custody and require active provider on invite acceptance.

begin;

create policy kp_product_fulfilment_options_admin_read on public.kp_product_fulfilment_options
  for select to authenticated using ((select private.is_platform_admin()));
create policy kp_production_jobs_admin_read on public.kp_production_jobs
  for select to authenticated using ((select private.is_platform_admin()));
create policy kp_production_quotes_admin_read on public.kp_production_quotes
  for select to authenticated using ((select private.is_platform_admin()));
create policy kp_fulfilment_handoffs_admin_read on public.kp_fulfilment_handoffs
  for select to authenticated using ((select private.is_platform_admin()));

create or replace function public.kp_provider_staff_accept_invite(p_provider_id uuid)
returns boolean language plpgsql security definer set search_path=pg_catalog,public
as $$
declare v_actor uuid:=auth.uid(); v_count integer;
begin
  if v_actor is null then raise exception 'Sign in required' using errcode='42501'; end if;
  if not exists(select 1 from public.kp_fulfilment_providers
    where id=p_provider_id and status='active') then
    raise exception 'Provider invitation is unavailable while provider is inactive' using errcode='23514';
  end if;
  update public.kp_provider_staff_memberships set status='active',activated_by=v_actor,updated_at=now()
   where provider_id=p_provider_id and user_id=v_actor and status='invited';
  get diagnostics v_count=row_count;
  if v_count<>1 then raise exception 'Provider invitation not found' using errcode='P0002'; end if;
  return true;
end $$;
revoke all on function public.kp_provider_staff_accept_invite(uuid) from public,anon;
grant execute on function public.kp_provider_staff_accept_invite(uuid) to authenticated;

commit;
