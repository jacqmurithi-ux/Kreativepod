-- KREATIVE POD commerce wave 8: customer address, status, production and handoff records.
-- Custody/evidence only: no production allocation, quote acceptance or custody transfer RPC.

begin;

create table public.kp_customer_addresses (
  id uuid primary key default gen_random_uuid(),
  customer_user_id uuid null references auth.users(id) on delete set null,
  guest_order_id uuid null references public.kp_orders(id) on delete restrict,
  label text null check (label is null or char_length(label) <= 80),
  recipient_name text not null check (char_length(recipient_name) between 1 and 160),
  phone text not null check (char_length(phone) between 5 and 40),
  address_text text not null check (char_length(address_text) between 1 and 500),
  town text not null check (char_length(town) between 1 and 120),
  county text not null check (char_length(county) between 1 and 120),
  country_code char(2) not null default 'KE',
  delivery_instructions text null check (delivery_instructions is null or char_length(delivery_instructions) <= 1000),
  is_default boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kp_customer_addresses_identity_xor check (
    (customer_user_id is not null and guest_order_id is null)
    or (customer_user_id is null and guest_order_id is not null and is_default = false)
  )
);
create index kp_customer_addresses_customer_idx
  on public.kp_customer_addresses(customer_user_id) where customer_user_id is not null;
create unique index kp_customer_addresses_one_default_uq
  on public.kp_customer_addresses(customer_user_id)
  where customer_user_id is not null and is_default;

create table public.kp_order_status_events (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.kp_orders(id) on delete restrict,
  from_status text null,
  to_status text not null,
  actor_user_id uuid null references auth.users(id) on delete set null,
  source text not null check (source in ('customer','creator','provider','platform_admin','system','payment_provider')),
  reason_code text null check (reason_code is null or char_length(reason_code) <= 80),
  request_id uuid not null unique,
  created_at timestamptz not null default now()
);
create index kp_order_status_events_order_created_idx
  on public.kp_order_status_events(order_id, created_at);

create table public.kp_product_fulfilment_options (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null,
  creator_id uuid not null references public.creator_memberships(user_id) on delete restrict,
  fulfilment_mode text not null
    check (fulfilment_mode in ('creator_stock','provider_stock','made_to_order','digital','pickup','delivery')),
  provider_service_id uuid null references public.kp_provider_services(id) on delete restrict,
  location_id uuid null references public.kp_fulfilment_locations(id) on delete restrict,
  is_default boolean not null default false,
  status text not null default 'draft' check (status in ('draft','active','suspended','retired')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kp_product_fulfilment_options_product_creator_fk
    foreign key (product_id, creator_id)
    references public.products(id, creator_id) on delete restrict,
  constraint kp_product_fulfilment_options_mode_refs_check check (
    (fulfilment_mode = 'digital' and provider_service_id is null)
    or fulfilment_mode <> 'digital'
  )
);
create index kp_product_fulfilment_options_product_status_idx
  on public.kp_product_fulfilment_options(product_id, status);
create index kp_product_fulfilment_options_creator_status_idx
  on public.kp_product_fulfilment_options(creator_id, status);
create unique index kp_product_fulfilment_options_one_default_uq
  on public.kp_product_fulfilment_options(product_id)
  where is_default and status = 'active';

create table public.kp_production_jobs (
  id uuid primary key default gen_random_uuid(),
  order_item_id uuid not null,
  creator_id uuid not null references public.creator_memberships(user_id) on delete restrict,
  provider_id uuid not null references public.kp_fulfilment_providers(id) on delete restrict,
  provider_service_id uuid not null,
  job_sequence integer not null check (job_sequence > 0),
  quantity integer not null check (quantity > 0),
  specification_snapshot jsonb not null default '{}'::jsonb
    check (jsonb_typeof(specification_snapshot) = 'object'),
  status text not null default 'requested'
    check (status in ('requested','quoted','awaiting_creator_approval','approved','in_production','quality_check','completed','cancelled','disputed')),
  accepted_quote_id uuid null,
  received_at timestamptz null,
  started_at timestamptz null,
  completed_at timestamptz null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kp_production_jobs_order_item_creator_fk
    foreign key (order_item_id, creator_id)
    references public.kp_order_items(id, creator_id) on delete restrict,
  constraint kp_production_jobs_service_provider_fk
    foreign key (provider_service_id, provider_id)
    references public.kp_provider_services(id, provider_id) on delete restrict,
  constraint kp_production_jobs_item_sequence_uq unique(order_item_id, job_sequence),
  constraint kp_production_jobs_id_item_uq unique(id, order_item_id),
  constraint kp_production_jobs_status_timestamps_check check (
    (started_at is null or received_at is not null)
    and (completed_at is null or started_at is not null)
  )
);
create index kp_production_jobs_order_item_idx on public.kp_production_jobs(order_item_id);
create index kp_production_jobs_creator_status_idx on public.kp_production_jobs(creator_id, status);
create index kp_production_jobs_provider_status_idx on public.kp_production_jobs(provider_id, status);

create table public.kp_production_quotes (
  id uuid primary key default gen_random_uuid(),
  production_job_id uuid not null references public.kp_production_jobs(id) on delete restrict,
  quote_version integer not null check (quote_version > 0),
  currency char(3) not null default 'KES' check (currency = 'KES'),
  production_cost_minor bigint not null check (production_cost_minor >= 0),
  provider_margin_minor bigint not null check (provider_margin_minor >= 0),
  total_quote_minor bigint generated always as
    (production_cost_minor + provider_margin_minor) stored,
  line_items jsonb not null check (jsonb_typeof(line_items) = 'array'),
  valid_until timestamptz not null,
  status text not null default 'draft'
    check (status in ('draft','submitted','accepted','rejected','expired','superseded')),
  submitted_by uuid not null references auth.users(id) on delete restrict,
  creator_decision_by uuid null references auth.users(id) on delete set null,
  creator_decision_at timestamptz null,
  created_at timestamptz not null default now(),
  constraint kp_production_quotes_job_version_uq unique(production_job_id, quote_version),
  constraint kp_production_quotes_job_id_uq unique(production_job_id, id),
  constraint kp_production_quotes_creator_decision_check check (
    (status = 'accepted' and creator_decision_by is not null and creator_decision_at is not null)
    or status <> 'accepted'
  )
);
create index kp_production_quotes_job_status_idx
  on public.kp_production_quotes(production_job_id, status);

alter table public.kp_production_jobs
  add constraint kp_production_jobs_accepted_quote_fk
  foreign key (id, accepted_quote_id)
  references public.kp_production_quotes(production_job_id, id) on delete restrict;

create table public.kp_fulfilment_handoffs (
  id uuid primary key default gen_random_uuid(),
  fulfilment_id uuid not null,
  fulfilment_item_id uuid null,
  production_job_id uuid null,
  order_item_id uuid not null,
  order_id uuid not null,
  creator_id uuid not null references public.creator_memberships(user_id) on delete restrict,
  from_creator_id uuid null references public.creator_memberships(user_id) on delete restrict,
  from_provider_id uuid null references public.kp_fulfilment_providers(id) on delete restrict,
  from_location_id uuid null references public.kp_fulfilment_locations(id) on delete restrict,
  from_customer_user_id uuid null references auth.users(id) on delete restrict,
  to_creator_id uuid null references public.creator_memberships(user_id) on delete restrict,
  to_provider_id uuid null references public.kp_fulfilment_providers(id) on delete restrict,
  to_location_id uuid null references public.kp_fulfilment_locations(id) on delete restrict,
  to_customer_user_id uuid null references auth.users(id) on delete restrict,
  from_party_snapshot jsonb not null check (jsonb_typeof(from_party_snapshot) = 'object'),
  to_party_snapshot jsonb not null check (jsonb_typeof(to_party_snapshot) = 'object'),
  quantity integer not null check (quantity > 0),
  handoff_type text not null check (handoff_type in ('custody_in','custody_out','pickup','dispatch','delivery')),
  status text not null default 'pending' check (status in ('pending','confirmed','rejected','voided')),
  proof_reference text null,
  confirmed_by uuid null references auth.users(id) on delete set null,
  confirmed_at timestamptz null,
  created_at timestamptz not null default now(),
  constraint kp_fulfilment_handoffs_fulfilment_owner_fk
    foreign key (fulfilment_id, order_id, creator_id)
    references public.kp_fulfilments(id, order_id, creator_id) on delete restrict,
  constraint kp_fulfilment_handoffs_order_item_owner_fk
    foreign key (order_item_id, order_id, creator_id)
    references public.kp_order_items(id, order_id, creator_id) on delete restrict,
  constraint kp_fulfilment_handoffs_fulfilment_item_fk
    foreign key (fulfilment_item_id, fulfilment_id)
    references public.kp_fulfilment_items(id, fulfilment_id) on delete restrict,
  constraint kp_fulfilment_handoffs_production_job_fk
    foreign key (production_job_id, order_item_id)
    references public.kp_production_jobs(id, order_item_id) on delete restrict,
  constraint kp_fulfilment_handoffs_work_ref_check check (
    fulfilment_item_id is not null or production_job_id is not null
  ),
  constraint kp_fulfilment_handoffs_from_party_xor check (
    num_nonnulls(from_creator_id, from_provider_id, from_location_id, from_customer_user_id) = 1
  ),
  constraint kp_fulfilment_handoffs_to_party_xor check (
    num_nonnulls(to_creator_id, to_provider_id, to_location_id, to_customer_user_id) = 1
  ),
  constraint kp_fulfilment_handoffs_confirmation_check check (
    (status = 'confirmed' and confirmed_by is not null and confirmed_at is not null)
    or (status <> 'confirmed' and confirmed_at is null)
  )
);
create index kp_fulfilment_handoffs_fulfilment_created_idx
  on public.kp_fulfilment_handoffs(fulfilment_id, created_at);
create index kp_fulfilment_handoffs_production_job_idx
  on public.kp_fulfilment_handoffs(production_job_id) where production_job_id is not null;
create index kp_fulfilment_handoffs_to_creator_idx
  on public.kp_fulfilment_handoffs(to_creator_id) where to_creator_id is not null;
create index kp_fulfilment_handoffs_to_provider_idx
  on public.kp_fulfilment_handoffs(to_provider_id) where to_provider_id is not null;
create index kp_fulfilment_handoffs_to_location_idx
  on public.kp_fulfilment_handoffs(to_location_id) where to_location_id is not null;
create index kp_fulfilment_handoffs_to_customer_idx
  on public.kp_fulfilment_handoffs(to_customer_user_id) where to_customer_user_id is not null;

alter table public.kp_customer_addresses enable row level security;
alter table public.kp_order_status_events enable row level security;
alter table public.kp_product_fulfilment_options enable row level security;
alter table public.kp_production_jobs enable row level security;
alter table public.kp_production_quotes enable row level security;
alter table public.kp_fulfilment_handoffs enable row level security;

create policy kp_customer_addresses_owner_read on public.kp_customer_addresses
  for select to authenticated using (customer_user_id = (select auth.uid()));
create policy kp_order_status_events_customer_read on public.kp_order_status_events
  for select to authenticated using (exists (
    select 1 from public.kp_orders o
    where o.id = order_id and o.customer_user_id = (select auth.uid())
  ));
create policy kp_order_status_events_creator_read on public.kp_order_status_events
  for select to authenticated using (exists (
    select 1 from public.kp_order_items oi
    where oi.order_id = kp_order_status_events.order_id and oi.creator_id = (select auth.uid())
  ));
create policy kp_order_status_events_admin_read on public.kp_order_status_events
  for select to authenticated using ((select private.is_platform_admin()));
create policy kp_product_fulfilment_options_creator_read on public.kp_product_fulfilment_options
  for select to authenticated using (creator_id = (select auth.uid()));
create policy kp_production_jobs_creator_read on public.kp_production_jobs
  for select to authenticated using (creator_id = (select auth.uid()));
create policy kp_production_jobs_provider_staff_read on public.kp_production_jobs
  for select to authenticated using (exists (
    select 1 from public.kp_provider_staff_memberships m
    where m.provider_id = kp_production_jobs.provider_id
      and m.user_id = (select auth.uid()) and m.status = 'active'
  ));
create policy kp_production_quotes_creator_read on public.kp_production_quotes
  for select to authenticated using (exists (
    select 1 from public.kp_production_jobs j
    where j.id = production_job_id and j.creator_id = (select auth.uid())
  ));
create policy kp_production_quotes_provider_staff_read on public.kp_production_quotes
  for select to authenticated using (exists (
    select 1 from public.kp_production_jobs j
    join public.kp_provider_staff_memberships m on m.provider_id = j.provider_id
    where j.id = kp_production_quotes.production_job_id
      and m.user_id = (select auth.uid()) and m.status = 'active'
  ));
create policy kp_fulfilment_handoffs_creator_read on public.kp_fulfilment_handoffs
  for select to authenticated using (creator_id = (select auth.uid()));
create policy kp_fulfilment_handoffs_provider_staff_read on public.kp_fulfilment_handoffs
  for select to authenticated using (exists (
    select 1 from public.kp_provider_staff_memberships m
    where m.provider_id in (kp_fulfilment_handoffs.from_provider_id, kp_fulfilment_handoffs.to_provider_id)
      and m.user_id = (select auth.uid()) and m.status = 'active'
  ));

revoke all on public.kp_customer_addresses, public.kp_order_status_events,
  public.kp_product_fulfilment_options, public.kp_production_jobs,
  public.kp_production_quotes, public.kp_fulfilment_handoffs
  from anon, authenticated;
grant select on public.kp_customer_addresses, public.kp_order_status_events,
  public.kp_product_fulfilment_options, public.kp_production_jobs,
  public.kp_production_quotes, public.kp_fulfilment_handoffs to authenticated;

comment on table public.kp_production_jobs is
  'Split production-job custody. Aggregate quantity allocation and quote acceptance require locked privileged workflows.';
comment on table public.kp_production_quotes is
  'Immutable quote versions with separately disclosed production cost and provider margin; creator approval precedes production.';
comment on table public.kp_fulfilment_handoffs is
  'Typed custody evidence; confirmations require authorized bilateral workflow and append-only audit.';

commit;
