-- Restricted platform-admin directory, aggregate statistics and in-app notification foundation.
-- All reads that cross ordinary RLS boundaries are exposed only through guarded RPCs.
-- Notifications are stored in-app only; no email, push, webhook or external delivery is configured.

create function public.admin_list_members(
  p_query text default null,
  p_limit integer default 50,
  p_offset integer default 0
)
returns table (
  user_id uuid,
  email text,
  display_name text,
  joined_at timestamptz,
  creator_status text,
  creator_slug text,
  latest_application_status text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  actor_id uuid := auth.uid();
  query_text text := nullif(trim(coalesce(p_query, '')), '');
  page_size integer := coalesce(p_limit, 50);
  page_offset integer := coalesce(p_offset, 0);
begin
  if actor_id is null or not private.is_platform_admin() then
    raise exception 'platform administrator access required' using errcode = '42501';
  end if;
  if query_text is not null and char_length(query_text) > 120 then
    raise exception 'search query must be 120 characters or fewer' using errcode = '22023';
  end if;
  if page_size < 1 or page_size > 100 or page_offset < 0 or page_offset > 100000 then
    raise exception 'invalid pagination values' using errcode = '22023';
  end if;

  return query
  select u.id,
         u.email::text,
         coalesce(p.display_name, 'Member'),
         u.created_at,
         cm.status,
         cp.slug,
         latest.status
  from auth.users as u
  left join public.profiles as p on p.id = u.id
  left join public.creator_memberships as cm on cm.user_id = u.id
  left join public.creator_profiles as cp on cp.user_id = u.id
  left join lateral (
    select ca.status
    from public.creator_applications as ca
    where ca.user_id = u.id
    order by ca.submitted_at desc
    limit 1
  ) as latest on true
  where query_text is null
     or u.email ilike '%' || query_text || '%'
     or coalesce(p.display_name, '') ilike '%' || query_text || '%'
  order by u.created_at desc, u.id
  limit page_size offset page_offset;
end;
$$;

create function public.admin_platform_statistics()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not private.is_platform_admin() then
    raise exception 'platform administrator access required' using errcode = '42501';
  end if;

  return jsonb_build_object(
    'members_total', (select count(*) from auth.users),
    'creators_active', (select count(*) from public.creator_memberships where status = 'active'),
    'creators_suspended', (select count(*) from public.creator_memberships where status = 'suspended'),
    'applications_pending', (select count(*) from public.creator_applications where status = 'pending'),
    'products_total', (select count(*) from public.products),
    'products_draft', (select count(*) from public.products where status = 'draft'),
    'products_pending_review', (select count(*) from public.products where status = 'pending_review'),
    'products_published', (select count(*) from public.products where status = 'published')
  );
end;
$$;

revoke all on function public.admin_list_members(text, integer, integer) from public, anon;
revoke all on function public.admin_platform_statistics() from public, anon;
grant execute on function public.admin_list_members(text, integer, integer) to authenticated;
grant execute on function public.admin_platform_statistics() to authenticated;

comment on function public.admin_list_members(text, integer, integer) is
  'Platform-admin-only paginated member directory. Email and account metadata are never exposed through direct table grants.';
comment on function public.admin_platform_statistics() is
  'Platform-admin-only operational counts. Deliberately excludes sales, revenue and payouts until a reviewed order/ledger schema exists.';

create table public.user_notifications (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users (id) on delete cascade,
  event_type text not null check (event_type in (
    'creator_application_approved',
    'creator_application_rejected',
    'creator_suspended',
    'creator_reactivated'
  )),
  title text not null check (char_length(title) between 1 and 120),
  body text not null check (char_length(body) between 1 and 500),
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index user_notifications_inbox_idx
  on public.user_notifications (user_id, created_at desc, id desc);

alter table public.user_notifications enable row level security;
revoke all on public.user_notifications from anon, authenticated;
grant select on public.user_notifications to authenticated;
create policy user_notifications_read_own
  on public.user_notifications for select to authenticated
  using (user_id = (select auth.uid()));

create function public.mark_notification_read(notification_id bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'authentication required' using errcode = '42501';
  end if;
  update public.user_notifications
  set read_at = coalesce(read_at, now())
  where id = notification_id
    and user_id = auth.uid();
  if not found then
    raise exception 'notification not found' using errcode = 'P0002';
  end if;
end;
$$;
revoke all on function public.mark_notification_read(bigint) from public, anon;
grant execute on function public.mark_notification_read(bigint) to authenticated;

create function private.notify_creator_from_admin_audit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  notification_title text;
  notification_body text;
begin
  if new.target_user_id is null then
    return new;
  end if;

  case new.action
    when 'creator_application_approved' then
      notification_title := 'Creator application approved';
      notification_body := 'Your creator application has been approved. Your creator workspace is ready.';
    when 'creator_application_rejected' then
      notification_title := 'Creator application update';
      notification_body := 'Your creator application was not approved. Sign in to review the application update.';
    when 'creator_suspended' then
      notification_title := 'Creator access paused';
      notification_body := 'Your creator workspace access has been paused. Contact platform support if you need assistance.';
    when 'creator_reactivated' then
      notification_title := 'Creator access restored';
      notification_body := 'Your creator workspace access has been restored.';
    else
      return new;
  end case;

  insert into public.user_notifications (user_id, event_type, title, body)
  values (new.target_user_id, new.action, notification_title, notification_body);
  return new;
end;
$$;
revoke all on function private.notify_creator_from_admin_audit() from public, anon, authenticated;

create trigger platform_admin_audit_notify_creator
  after insert on public.platform_admin_audit_log
  for each row execute function private.notify_creator_from_admin_audit();

comment on table public.user_notifications is
  'Private in-app notifications created from audited platform-admin creator actions. No external delivery is enabled.';
