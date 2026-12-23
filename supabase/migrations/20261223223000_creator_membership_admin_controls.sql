-- Platform-admin creator membership controls.
-- All access changes are server-side, serialized and audit logged.

create function public.suspend_creator_membership(target_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := auth.uid();
  current_status text;
begin
  if actor_id is null or not private.is_platform_admin() then
    raise exception 'platform administrator access required' using errcode = '42501';
  end if;

  select status into current_status
  from public.creator_memberships
  where user_id = target_user_id
  for update;

  if not found then
    raise exception 'creator membership not found' using errcode = 'P0002';
  end if;
  if current_status = 'suspended' then
    raise exception 'creator membership is already suspended' using errcode = '55000';
  end if;

  update public.creator_memberships set status = 'suspended' where user_id = target_user_id;
  insert into public.platform_admin_audit_log (actor_user_id, action, target_user_id, details)
  values (actor_id, 'creator_suspended', target_user_id, jsonb_build_object('previous_status', current_status, 'new_status', 'suspended'));
end;
$$;

create function public.reactivate_creator_membership(target_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := auth.uid();
  current_status text;
begin
  if actor_id is null or not private.is_platform_admin() then
    raise exception 'platform administrator access required' using errcode = '42501';
  end if;

  select status into current_status
  from public.creator_memberships
  where user_id = target_user_id
  for update;

  if not found then
    raise exception 'creator membership not found' using errcode = 'P0002';
  end if;
  if current_status = 'active' then
    raise exception 'creator membership is already active' using errcode = '55000';
  end if;

  update public.creator_memberships set status = 'active' where user_id = target_user_id;
  insert into public.platform_admin_audit_log (actor_user_id, action, target_user_id, details)
  values (actor_id, 'creator_reactivated', target_user_id, jsonb_build_object('previous_status', current_status, 'new_status', 'active'));
end;
$$;

revoke all on function public.suspend_creator_membership(uuid) from public, anon;
revoke all on function public.reactivate_creator_membership(uuid) from public, anon;
grant execute on function public.suspend_creator_membership(uuid) to authenticated;
grant execute on function public.reactivate_creator_membership(uuid) to authenticated;

comment on function public.suspend_creator_membership(uuid) is
  'Platform-admin-only creator suspension; access changes immediately under active-membership row-level security and an audit event is recorded.';
comment on function public.reactivate_creator_membership(uuid) is
  'Platform-admin-only creator reactivation with an audit event.';
