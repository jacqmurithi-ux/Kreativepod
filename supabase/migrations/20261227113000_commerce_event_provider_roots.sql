-- KREATIVE POD commerce wave 4: event custody, audit and provider registry roots.
-- No worker, provider activation, staff invitation or fulfilment workflow is enabled.

begin;

create table public.kp_outbox_events (
  id uuid primary key default gen_random_uuid(),
  aggregate_type text not null check (char_length(aggregate_type) between 1 and 80),
  aggregate_id uuid not null,
  event_type text not null check (char_length(event_type) between 1 and 120),
  payload jsonb not null default '{}'::jsonb check (jsonb_typeof(payload) = 'object'),
  dedupe_key text null,
  status text not null default 'pending'
    check (status in ('pending','processing','delivered','failed','dead_letter')),
  attempt_count integer not null default 0 check (attempt_count >= 0),
  available_at timestamptz not null default now(),
  locked_at timestamptz null,
  delivered_at timestamptz null,
  last_error text null,
  created_at timestamptz not null default now(),
  constraint kp_outbox_delivery_timestamp_check check (
    (status = 'delivered' and delivered_at is not null)
    or (status <> 'delivered' and delivered_at is null)
  )
);
create unique index kp_outbox_dedupe_key_uq
  on public.kp_outbox_events(dedupe_key) where dedupe_key is not null;
create index kp_outbox_pending_delivery_idx
  on public.kp_outbox_events(status, available_at)
  where status in ('pending','failed');
create index kp_outbox_aggregate_idx
  on public.kp_outbox_events(aggregate_type, aggregate_id);

create table public.kp_commerce_audit_events (
  id uuid primary key default gen_random_uuid(),
  actor_user_id uuid null references auth.users(id) on delete set null,
  actor_type text not null check (actor_type in ('customer','creator','provider_staff','platform_admin','system')),
  action text not null check (char_length(action) between 1 and 120),
  resource_type text not null check (char_length(resource_type) between 1 and 80),
  resource_id uuid not null,
  creator_id uuid null references public.creator_memberships(user_id) on delete restrict,
  request_id uuid not null,
  before_snapshot jsonb null check (before_snapshot is null or jsonb_typeof(before_snapshot) = 'object'),
  after_snapshot jsonb null check (after_snapshot is null or jsonb_typeof(after_snapshot) = 'object'),
  reason text null,
  created_at timestamptz not null default now()
);
create index kp_commerce_audit_resource_idx
  on public.kp_commerce_audit_events(resource_type, resource_id, created_at desc);
create index kp_commerce_audit_creator_idx
  on public.kp_commerce_audit_events(creator_id, created_at desc)
  where creator_id is not null;
create index kp_commerce_audit_actor_idx
  on public.kp_commerce_audit_events(actor_user_id, created_at desc)
  where actor_user_id is not null;
create unique index kp_commerce_audit_request_action_uq
  on public.kp_commerce_audit_events(request_id, action, resource_type, resource_id);

create table public.kp_fulfilment_providers (
  id uuid primary key default gen_random_uuid(),
  provider_name text not null check (char_length(provider_name) between 1 and 160),
  provider_name_normalized text generated always as (lower(btrim(regexp_replace(provider_name, '[[:space:]]+', ' ', 'g')))) stored,
  provider_type text not null
    check (provider_type in ('production','storage','pickup','delivery','digital')),
  status text not null default 'pending'
    check (status in ('pending','active','suspended','retired')),
  approved_by uuid null references auth.users(id) on delete restrict,
  approved_at timestamptz null,
  contact_snapshot jsonb not null default '{}'::jsonb
    check (jsonb_typeof(contact_snapshot) = 'object'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kp_fulfilment_provider_approval_check check (
    (status = 'pending' and approved_by is null and approved_at is null)
    or status <> 'pending'
  ),
  constraint kp_fulfilment_provider_name_uq unique(provider_name_normalized),
  constraint kp_fulfilment_providers_id_type_uq unique(id, provider_type)
);
create index kp_fulfilment_providers_type_status_idx
  on public.kp_fulfilment_providers(provider_type, status);

create table public.kp_fulfilment_locations (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid null references public.kp_fulfilment_providers(id) on delete restrict,
  creator_id uuid null references public.creator_memberships(user_id) on delete restrict,
  label text not null check (char_length(label) between 1 and 120),
  address_snapshot jsonb not null check (jsonb_typeof(address_snapshot) = 'object'),
  location_type text not null check (location_type in ('provider_shop','creator_premises','pickup_point')),
  status text not null default 'pending'
    check (status in ('pending','active','suspended','retired')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kp_fulfilment_locations_owner_xor check (
    (provider_id is not null and creator_id is null)
    or (provider_id is null and creator_id is not null)
  ),
  constraint kp_fulfilment_locations_owner_type check (
    (provider_id is not null and location_type in ('provider_shop','pickup_point'))
    or (creator_id is not null and location_type in ('creator_premises','pickup_point'))
  ),
  constraint kp_fulfilment_locations_id_provider_uq unique(id, provider_id)
);
create index kp_fulfilment_locations_provider_status_idx
  on public.kp_fulfilment_locations(provider_id, status) where provider_id is not null;
create index kp_fulfilment_locations_creator_status_idx
  on public.kp_fulfilment_locations(creator_id, status) where creator_id is not null;

create table public.kp_provider_services (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references public.kp_fulfilment_providers(id) on delete restrict,
  service_code text not null check (service_code ~ '^[a-z0-9][a-z0-9_-]{1,79}$'),
  name text not null check (char_length(name) between 1 and 120),
  service_type text not null
    check (service_type in ('print_on_demand','storage','pickup','packing','digital_support')),
  description text not null default '',
  status text not null default 'pending'
    check (status in ('pending','active','suspended','retired')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kp_provider_services_provider_code_uq unique(provider_id, service_code),
  constraint kp_provider_services_id_provider_uq unique(id, provider_id)
);
create index kp_provider_services_type_status_idx
  on public.kp_provider_services(service_type, status);

create table public.kp_provider_staff_memberships (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references public.kp_fulfilment_providers(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete restrict,
  role text not null check (role in ('provider_manager','production_operator','fulfilment_operator','read_only')),
  status text not null default 'invited'
    check (status in ('invited','active','suspended','revoked')),
  invited_by uuid not null references auth.users(id) on delete restrict,
  activated_by uuid null references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  revoked_at timestamptz null,
  constraint kp_provider_staff_provider_user_uq unique(provider_id, user_id),
  constraint kp_provider_staff_revoked_at_check check (
    (status = 'revoked' and revoked_at is not null)
    or (status <> 'revoked' and revoked_at is null)
  )
);
create index kp_provider_staff_user_status_idx
  on public.kp_provider_staff_memberships(user_id, status);
create index kp_provider_staff_provider_status_idx
  on public.kp_provider_staff_memberships(provider_id, status);

alter table public.kp_outbox_events enable row level security;
alter table public.kp_commerce_audit_events enable row level security;
alter table public.kp_fulfilment_providers enable row level security;
alter table public.kp_fulfilment_locations enable row level security;
alter table public.kp_provider_services enable row level security;
alter table public.kp_provider_staff_memberships enable row level security;

create policy kp_audit_admin_read on public.kp_commerce_audit_events
  for select to authenticated using ((select private.is_platform_admin()));
create policy kp_provider_admin_read on public.kp_fulfilment_providers
  for select to authenticated using ((select private.is_platform_admin()));
create policy kp_provider_assigned_staff_read on public.kp_fulfilment_providers
  for select to authenticated using (exists (
    select 1 from public.kp_provider_staff_memberships m
    where m.provider_id = kp_fulfilment_providers.id and m.user_id = (select auth.uid()) and m.status = 'active'
  ));
create policy kp_provider_location_admin_read on public.kp_fulfilment_locations
  for select to authenticated using ((select private.is_platform_admin()));
create policy kp_provider_location_owner_or_staff_read on public.kp_fulfilment_locations
  for select to authenticated using (
    creator_id = (select auth.uid())
    or exists (
      select 1 from public.kp_provider_staff_memberships m
      where m.provider_id = kp_fulfilment_locations.provider_id and m.user_id = (select auth.uid()) and m.status = 'active'
    )
  );
create policy kp_provider_service_admin_read on public.kp_provider_services
  for select to authenticated using ((select private.is_platform_admin()));
create policy kp_provider_service_assigned_staff_read on public.kp_provider_services
  for select to authenticated using (exists (
    select 1 from public.kp_provider_staff_memberships m
    where m.provider_id = kp_provider_services.provider_id and m.user_id = (select auth.uid()) and m.status = 'active'
  ));
create policy kp_provider_staff_own_or_admin_read on public.kp_provider_staff_memberships
  for select to authenticated using (
    user_id = (select auth.uid()) or (select private.is_platform_admin())
  );

revoke all on public.kp_outbox_events, public.kp_commerce_audit_events,
  public.kp_fulfilment_providers, public.kp_fulfilment_locations,
  public.kp_provider_services, public.kp_provider_staff_memberships
  from anon, authenticated;
grant select on public.kp_commerce_audit_events, public.kp_fulfilment_providers,
  public.kp_fulfilment_locations, public.kp_provider_services,
  public.kp_provider_staff_memberships to authenticated;

comment on table public.kp_outbox_events is
  'Transactional outbox custody. Worker delivery and all state mutation remain disabled pending trusted worker implementation.';
comment on table public.kp_commerce_audit_events is
  'Append-only evidence for privileged commerce actions; application roles have no insert, update or delete grants.';
comment on table public.kp_provider_staff_memberships is
  'Provider staff are individually identified; all membership lifecycle changes are platform-admin controlled.';

commit;
