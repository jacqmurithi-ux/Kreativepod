-- Secure creator application review and approval workflow.
-- Creator approval is platform-admin-only and runs server-side.

alter table public.creator_applications
  add constraint creator_applications_review_fields_check check (
    (status in ('approved', 'rejected') and reviewed_by is not null and reviewed_at is not null)
    or status in ('pending', 'withdrawn')
  );

alter table public.creator_applications
  add constraint creator_applications_about_creator_profile_length_check check (char_length(about) <= 1200);

create table public.platform_admin_audit_log (
  id bigint generated always as identity primary key,
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  action text not null check (action in ('creator_application_approved', 'creator_application_rejected', 'creator_suspended', 'creator_reactivated')),
  target_user_id uuid references auth.users (id) on delete set null,
  target_record_id uuid,
  details jsonb not null default '{}'::jsonb check (jsonb_typeof(details) = 'object'),
  created_at timestamptz not null default now()
);
create index platform_admin_audit_log_created_idx on public.platform_admin_audit_log (created_at desc);
create index platform_admin_audit_log_target_idx on public.platform_admin_audit_log (target_user_id, created_at desc);
alter table public.platform_admin_audit_log enable row level security;
revoke all on public.platform_admin_audit_log from anon, authenticated;
grant select on public.platform_admin_audit_log to authenticated;
create policy platform_admin_audit_read_admin
  on public.platform_admin_audit_log for select to authenticated
  using ((select private.is_platform_admin()));

create function public.approve_creator_application(application_id uuid, creator_slug text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  application_row public.creator_applications%rowtype;
  actor_id uuid := auth.uid();
begin
  if actor_id is null or not private.is_platform_admin() then
    raise exception 'platform administrator access required' using errcode = '42501';
  end if;
  if creator_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$' or char_length(creator_slug) > 60 then
    raise exception 'invalid creator slug' using errcode = '22023';
  end if;
  select * into application_row
  from public.creator_applications
  where id = application_id
  for update;
  if not found then
    raise exception 'creator application not found' using errcode = 'P0002';
  end if;
  if application_row.status <> 'pending' then
    raise exception 'creator application is not pending' using errcode = '55000';
  end if;
  if exists (select 1 from public.creator_profiles where slug = creator_slug) then
    raise exception 'creator slug is already in use' using errcode = '23505';
  end if;
  insert into public.creator_memberships (user_id, status, approved_by, approved_at)
  values (application_row.user_id, 'active', actor_id, now())
  on conflict (user_id) do update
    set status = 'active', approved_by = excluded.approved_by, approved_at = excluded.approved_at;
  insert into public.creator_profiles (user_id, slug, display_name, bio)
  values (application_row.user_id, creator_slug, application_row.display_name, application_row.about);
  update public.creator_applications
  set status = 'approved', reviewed_by = actor_id, reviewed_at = now(), review_notes = null
  where id = application_id;
  insert into public.platform_admin_audit_log (actor_user_id, action, target_user_id, target_record_id, details)
  values (actor_id, 'creator_application_approved', application_row.user_id, application_id, jsonb_build_object('creator_slug', creator_slug));
end;
$$;

create function public.reject_creator_application(application_id uuid, reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  application_row public.creator_applications%rowtype;
  actor_id uuid := auth.uid();
begin
  if actor_id is null or not private.is_platform_admin() then
    raise exception 'platform administrator access required' using errcode = '42501';
  end if;
  if reason is null or char_length(trim(reason)) not between 5 and 1000 then
    raise exception 'a review reason between 5 and 1000 characters is required' using errcode = '22023';
  end if;
  select * into application_row
  from public.creator_applications
  where id = application_id
  for update;
  if not found then
    raise exception 'creator application not found' using errcode = 'P0002';
  end if;
  if application_row.status <> 'pending' then
    raise exception 'creator application is not pending' using errcode = '55000';
  end if;
  update public.creator_applications
  set status = 'rejected', reviewed_by = actor_id, reviewed_at = now(), review_notes = trim(reason)
  where id = application_id;
  insert into public.platform_admin_audit_log (actor_user_id, action, target_user_id, target_record_id, details)
  values (actor_id, 'creator_application_rejected', application_row.user_id, application_id, jsonb_build_object('reason', trim(reason)));
end;
$$;

revoke all on function public.approve_creator_application(uuid, text) from public, anon;
revoke all on function public.reject_creator_application(uuid, text) from public, anon;
grant execute on function public.approve_creator_application(uuid, text) to authenticated;
grant execute on function public.reject_creator_application(uuid, text) to authenticated;

comment on function public.approve_creator_application(uuid, text) is
  'Platform-admin-only transactional creator approval; creates creator membership and marketplace profile and records an audit event.';
comment on function public.reject_creator_application(uuid, text) is
  'Platform-admin-only transactional creator rejection with mandatory reason and audit event.';
