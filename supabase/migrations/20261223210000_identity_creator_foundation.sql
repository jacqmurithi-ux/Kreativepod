-- KREATIVE POD identity and creator foundation.
-- Apply only through the versioned migration workflow after clean-install tests.

create schema private;

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  display_name text not null check (char_length(display_name) between 1 and 80),
  avatar_path text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.platform_admins (
  user_id uuid primary key references auth.users (id) on delete cascade,
  granted_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now()
);

create table public.creator_applications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users (id) on delete cascade,
  display_name text not null check (char_length(display_name) between 1 and 80),
  requested_handle text not null check (requested_handle ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  portfolio_url text,
  about text not null check (char_length(about) between 20 and 3000),
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'withdrawn')),
  submitted_at timestamptz not null default now(),
  reviewed_by uuid references auth.users (id) on delete set null,
  reviewed_at timestamptz,
  review_notes text,
  constraint creator_applications_review_state_check check (
    (status = 'pending' and reviewed_at is null and reviewed_by is null)
    or status <> 'pending'
  )
);

create unique index creator_applications_one_pending_per_user
  on public.creator_applications (user_id) where status = 'pending';

create table public.creator_memberships (
  user_id uuid primary key references auth.users (id) on delete cascade,
  status text not null default 'active' check (status in ('active', 'suspended')),
  approved_by uuid references auth.users (id) on delete set null,
  approved_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);

create table public.creator_profiles (
  user_id uuid primary key references public.creator_memberships (user_id) on delete cascade,
  slug text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  display_name text not null check (char_length(display_name) between 1 and 80),
  bio text not null default '' check (char_length(bio) <= 1200),
  avatar_path text,
  banner_path text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create function private.is_platform_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.platform_admins as pa
    where pa.user_id = (select auth.uid())
  );
$$;

create function private.is_active_creator(target_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.creator_memberships as cm
    where cm.user_id = target_user_id
      and cm.status = 'active'
  );
$$;

create function private.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name)
  values (
    new.id,
    coalesce(
      nullif(trim(new.raw_user_meta_data ->> 'display_name'), ''),
      nullif(split_part(coalesce(new.email, ''), '@', 1), ''),
      'New member'
    )
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function private.handle_new_auth_user();

revoke all on schema private from public, anon, authenticated;
grant usage on schema private to anon, authenticated;
revoke all on function private.is_platform_admin() from public;
revoke all on function private.is_active_creator(uuid) from public;
revoke all on function private.handle_new_auth_user() from public, anon, authenticated;
grant execute on function private.is_platform_admin() to anon, authenticated;
grant execute on function private.is_active_creator(uuid) to anon, authenticated;

alter table public.profiles enable row level security;
alter table public.platform_admins enable row level security;
alter table public.creator_applications enable row level security;
alter table public.creator_memberships enable row level security;
alter table public.creator_profiles enable row level security;

create policy profiles_read_own_or_admin
  on public.profiles for select to authenticated
  using ((select auth.uid()) = id or (select private.is_platform_admin()));
create policy profiles_update_own
  on public.profiles for update to authenticated
  using ((select auth.uid()) = id)
  with check ((select auth.uid()) = id);

create policy platform_admins_read_own_or_admin
  on public.platform_admins for select to authenticated
  using ((select auth.uid()) = user_id or (select private.is_platform_admin()));

create policy creator_applications_read_own_or_admin
  on public.creator_applications for select to authenticated
  using ((select auth.uid()) = user_id or (select private.is_platform_admin()));
create policy creator_applications_submit_own
  on public.creator_applications for insert to authenticated
  with check ((select auth.uid()) = user_id and status = 'pending');

create policy creator_memberships_read_own_or_admin
  on public.creator_memberships for select to authenticated
  using ((select auth.uid()) = user_id or (select private.is_platform_admin()));

create policy creator_profiles_public_read_active
  on public.creator_profiles for select to anon, authenticated
  using (
    (select private.is_active_creator(user_id))
    or (select auth.uid()) = user_id
    or (select private.is_platform_admin())
  );
create policy creator_profiles_update_active_own
  on public.creator_profiles for update to authenticated
  using ((select auth.uid()) = user_id and (select private.is_active_creator(user_id)))
  with check ((select auth.uid()) = user_id and (select private.is_active_creator(user_id)));

revoke all on public.profiles from anon, authenticated;
revoke all on public.platform_admins from anon, authenticated;
revoke all on public.creator_applications from anon, authenticated;
revoke all on public.creator_memberships from anon, authenticated;
revoke all on public.creator_profiles from anon, authenticated;

grant select on public.profiles to authenticated;
grant update (display_name, avatar_path) on public.profiles to authenticated;
grant select on public.platform_admins to authenticated;
grant select on public.creator_applications to authenticated;
grant insert (user_id, display_name, requested_handle, portfolio_url, about)
  on public.creator_applications to authenticated;
grant select on public.creator_memberships to authenticated;
grant select on public.creator_profiles to anon, authenticated;
grant update (slug, display_name, bio, avatar_path, banner_path)
  on public.creator_profiles to authenticated;

comment on table public.creator_profiles is
  'Public creator identity within the single shared KREATIVE POD marketplace; not a separate storefront.';
comment on table public.creator_memberships is
  'Platform-controlled creator approval and access status. Clients cannot grant or change membership.';
