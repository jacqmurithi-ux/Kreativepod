-- KREATIVE POD commerce wave 7: dormant ledger and creator financial foundations.
-- No chart-of-accounts rows, posting functions, earnings or fee assessments are activated.

begin;

create table public.kp_ledger_accounts (
  id uuid primary key default gen_random_uuid(),
  account_code text not null unique check (char_length(account_code) between 1 and 80),
  name text not null check (char_length(name) between 1 and 160),
  account_type text not null check (account_type in ('asset','liability','equity','revenue','expense')),
  currency char(3) not null check (currency = 'KES'),
  owner_creator_id uuid null references public.creator_memberships(user_id) on delete restrict,
  is_system boolean not null default false,
  status text not null default 'inactive' check (status in ('inactive','active','closed')),
  created_at timestamptz not null default now(),
  constraint kp_ledger_accounts_system_owner_check check (
    (is_system and owner_creator_id is null) or (not is_system and owner_creator_id is not null)
  ),
  constraint kp_ledger_accounts_owner_code_uq unique(owner_creator_id, account_code),
  constraint kp_ledger_accounts_id_owner_uq unique(id, owner_creator_id)
);
create index kp_ledger_accounts_type_currency_idx
  on public.kp_ledger_accounts(account_type, currency);

create table public.kp_ledger_transactions (
  id uuid primary key default gen_random_uuid(),
  transaction_type text not null check (char_length(transaction_type) between 1 and 80),
  source_type text not null check (char_length(source_type) between 1 and 80),
  source_id uuid not null,
  idempotency_key text not null unique,
  currency char(3) not null check (currency = 'KES'),
  status text not null default 'posted' check (status in ('posted','reversed')),
  effective_at timestamptz not null,
  posted_at timestamptz not null default now(),
  reversal_of uuid null references public.kp_ledger_transactions(id) on delete restrict,
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata) = 'object'),
  created_by uuid null references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
create index kp_ledger_transactions_source_idx
  on public.kp_ledger_transactions(source_type, source_id);
create index kp_ledger_transactions_effective_idx
  on public.kp_ledger_transactions(effective_at);
create index kp_ledger_transactions_type_posted_idx
  on public.kp_ledger_transactions(transaction_type, posted_at);

create table public.kp_ledger_entries (
  id uuid primary key default gen_random_uuid(),
  transaction_id uuid not null references public.kp_ledger_transactions(id) on delete restrict,
  account_id uuid not null references public.kp_ledger_accounts(id) on delete restrict,
  creator_id uuid null references public.creator_memberships(user_id) on delete restrict,
  side text not null check (side in ('debit','credit')),
  amount_minor bigint not null check (amount_minor > 0),
  currency char(3) not null check (currency = 'KES'),
  memo text not null default '',
  created_at timestamptz not null default now(),
  constraint kp_ledger_entries_account_creator_fk
    foreign key (account_id, creator_id)
    references public.kp_ledger_accounts(id, owner_creator_id) on delete restrict
);
create index kp_ledger_entries_transaction_idx on public.kp_ledger_entries(transaction_id);
create index kp_ledger_entries_account_created_idx on public.kp_ledger_entries(account_id, created_at);
create index kp_ledger_entries_creator_created_idx
  on public.kp_ledger_entries(creator_id, created_at) where creator_id is not null;

create table public.kp_creator_financial_accounts (
  id uuid primary key default gen_random_uuid(),
  creator_id uuid not null references public.creator_memberships(user_id) on delete restrict,
  currency char(3) not null default 'KES' check (currency = 'KES'),
  status text not null default 'inactive' check (status in ('inactive','active','suspended','closed')),
  opened_at timestamptz null,
  closed_at timestamptz null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kp_creator_financial_accounts_creator_currency_uq unique(creator_id, currency),
  constraint kp_creator_financial_accounts_id_creator_uq unique(id, creator_id),
  constraint kp_creator_financial_accounts_closed_check check (
    (status = 'closed' and closed_at is not null) or status <> 'closed'
  )
);
create index kp_creator_financial_accounts_status_creator_idx
  on public.kp_creator_financial_accounts(status, creator_id);

create table public.kp_creator_earning_entries (
  id uuid primary key default gen_random_uuid(),
  creator_financial_account_id uuid not null,
  creator_id uuid not null references public.creator_memberships(user_id) on delete restrict,
  order_item_id uuid null,
  ledger_transaction_id uuid not null references public.kp_ledger_transactions(id) on delete restrict,
  entry_type text not null check (char_length(entry_type) between 1 and 80),
  source_type text not null check (char_length(source_type) between 1 and 80),
  source_id uuid not null,
  source_version integer not null default 1 check (source_version > 0),
  reversal_of_entry_id uuid null references public.kp_creator_earning_entries(id) on delete restrict,
  currency char(3) not null check (currency = 'KES'),
  gross_merchandise_minor bigint not null check (gross_merchandise_minor >= 0),
  discount_minor bigint not null check (discount_minor >= 0),
  approved_pod_cost_minor bigint not null default 0 check (approved_pod_cost_minor >= 0),
  platform_fee_minor bigint not null check (platform_fee_minor >= 0),
  payment_provider_charge_minor bigint not null check (payment_provider_charge_minor >= 0),
  creator_entitlement_minor bigint not null check (creator_entitlement_minor >= 0),
  status text not null check (status in ('pending','held','available','paid','reversed')),
  eligible_at timestamptz null,
  created_at timestamptz not null default now(),
  constraint kp_creator_earning_account_creator_fk
    foreign key (creator_financial_account_id, creator_id)
    references public.kp_creator_financial_accounts(id, creator_id) on delete restrict,
  constraint kp_creator_earning_order_item_creator_fk
    foreign key (order_item_id, creator_id)
    references public.kp_order_items(id, creator_id) on delete restrict,
  constraint kp_creator_earning_source_version_uq
    unique(source_type, source_id, source_version, entry_type)
);
create index kp_creator_earning_account_created_idx
  on public.kp_creator_earning_entries(creator_financial_account_id, created_at);
create index kp_creator_earning_creator_status_idx
  on public.kp_creator_earning_entries(creator_id, status, created_at);
create index kp_creator_earning_order_item_idx
  on public.kp_creator_earning_entries(order_item_id) where order_item_id is not null;

create table public.kp_creator_balance_snapshots (
  id uuid primary key default gen_random_uuid(),
  creator_financial_account_id uuid not null references public.kp_creator_financial_accounts(id) on delete restrict,
  as_of timestamptz not null,
  pending_minor bigint not null check (pending_minor >= 0),
  available_minor bigint not null check (available_minor >= 0),
  held_minor bigint not null check (held_minor >= 0),
  paid_minor bigint not null check (paid_minor >= 0),
  currency char(3) not null check (currency = 'KES'),
  source_watermark jsonb not null check (jsonb_typeof(source_watermark) = 'object'),
  created_at timestamptz not null default now(),
  constraint kp_creator_balance_snapshot_account_asof_uq unique(creator_financial_account_id, as_of)
);
create index kp_creator_balance_snapshots_account_created_idx
  on public.kp_creator_balance_snapshots(creator_financial_account_id, created_at desc);

create table public.kp_creator_earning_events (
  id uuid primary key default gen_random_uuid(),
  earning_entry_id uuid not null references public.kp_creator_earning_entries(id) on delete restrict,
  from_status text null,
  to_status text not null check (to_status in ('pending','held','available','paid','reversed')),
  actor_user_id uuid null references auth.users(id) on delete set null,
  reason_code text null,
  request_id uuid not null unique,
  created_at timestamptz not null default now()
);
create index kp_creator_earning_events_entry_created_idx
  on public.kp_creator_earning_events(earning_entry_id, created_at);

create table public.kp_creator_discount_policies (
  id uuid primary key default gen_random_uuid(),
  creator_id uuid not null references public.creator_memberships(user_id) on delete restrict,
  product_id uuid null,
  currency char(3) not null check (currency = 'KES'),
  max_discount_basis_points integer not null check (max_discount_basis_points between 0 and 10000),
  minimum_price_minor bigint null check (minimum_price_minor >= 0),
  effective_from timestamptz not null,
  effective_to timestamptz null,
  status text not null check (status in ('draft','approved','suspended','expired')),
  created_by uuid not null references auth.users(id) on delete restrict,
  approved_by uuid null references auth.users(id) on delete restrict,
  approved_at timestamptz null,
  created_at timestamptz not null default now(),
  constraint kp_creator_discount_product_creator_fk
    foreign key (product_id, creator_id)
    references public.products(id, creator_id) on delete restrict,
  constraint kp_creator_discount_policy_id_creator_uq unique(id, creator_id),
  constraint kp_creator_discount_period_check check (
    effective_to is null or effective_to > effective_from
  ),
  constraint kp_creator_discount_approval_check check (
    status <> 'approved' or (approved_by is not null and approved_at is not null)
  )
);
create index kp_creator_discount_creator_status_idx
  on public.kp_creator_discount_policies(creator_id, status, effective_from desc);
create index kp_creator_discount_product_status_idx
  on public.kp_creator_discount_policies(product_id, status, effective_from desc)
  where product_id is not null;
create unique index kp_creator_discount_one_approved_creator_uq
  on public.kp_creator_discount_policies(creator_id)
  where product_id is null and status = 'approved';
create unique index kp_creator_discount_one_approved_product_uq
  on public.kp_creator_discount_policies(creator_id, product_id)
  where product_id is not null and status = 'approved';
create unique index kp_creator_discount_creator_effective_uq
  on public.kp_creator_discount_policies(creator_id, effective_from)
  where product_id is null;
create unique index kp_creator_discount_product_effective_uq
  on public.kp_creator_discount_policies(creator_id, product_id, effective_from)
  where product_id is not null;

-- The policy registry is defined in this migration wave, so attach the deferred
-- order-item policy reference only after its composite candidate key exists.
alter table public.kp_order_items
  add constraint kp_order_items_discount_policy_creator_fk
  foreign key (discount_policy_id, creator_id)
  references public.kp_creator_discount_policies(id, creator_id) on delete restrict;

create table public.kp_platform_fee_policies (
  id uuid primary key default gen_random_uuid(),
  policy_key text not null,
  version integer not null check (version > 0),
  fee_basis_points integer not null check (fee_basis_points between 0 and 10000),
  fee_base text not null check (fee_base = 'creator_order_item_sale_less_approved_pod_cost'),
  rounding_rule text not null check (rounding_rule = 'half_up_minor_unit'),
  currency char(3) not null check (currency = 'KES'),
  effective_from timestamptz not null,
  effective_to timestamptz null,
  status text not null check (status in ('draft','approved','retired')),
  created_by uuid not null references auth.users(id) on delete restrict,
  approved_by uuid null references auth.users(id) on delete restrict,
  approved_at timestamptz null,
  created_at timestamptz not null default now(),
  constraint kp_platform_fee_policy_key_version_uq unique(policy_key, version),
  constraint kp_platform_fee_period_check check (
    effective_to is null or effective_to > effective_from
  ),
  constraint kp_platform_fee_approval_check check (
    status <> 'approved' or (approved_by is not null and approved_at is not null)
  )
);
create index kp_platform_fee_policy_status_idx
  on public.kp_platform_fee_policies(policy_key, status, effective_from desc);
create unique index kp_platform_fee_one_approved_policy_uq
  on public.kp_platform_fee_policies(policy_key, currency)
  where status = 'approved';

create table public.kp_platform_fee_entries (
  id uuid primary key default gen_random_uuid(),
  order_item_id uuid not null,
  creator_id uuid not null references public.creator_memberships(user_id) on delete restrict,
  creator_financial_account_id uuid not null,
  policy_id uuid not null references public.kp_platform_fee_policies(id) on delete restrict,
  currency char(3) not null check (currency = 'KES'),
  creator_sales_minor bigint not null check (creator_sales_minor >= 0),
  approved_pod_cost_minor bigint not null check (approved_pod_cost_minor >= 0),
  fee_base_minor bigint not null check (fee_base_minor >= 0),
  fee_basis_points integer not null check (fee_basis_points between 0 and 10000),
  fee_minor bigint not null check (fee_minor >= 0),
  ledger_transaction_id uuid not null unique references public.kp_ledger_transactions(id) on delete restrict,
  created_at timestamptz not null default now(),
  constraint kp_platform_fee_order_item_creator_fk
    foreign key (order_item_id, creator_id)
    references public.kp_order_items(id, creator_id) on delete restrict,
  constraint kp_platform_fee_account_creator_fk
    foreign key (creator_financial_account_id, creator_id)
    references public.kp_creator_financial_accounts(id, creator_id) on delete restrict,
  constraint kp_platform_fee_one_per_item_uq unique(order_item_id),
  constraint kp_platform_fee_base_check check (
    fee_base_minor = creator_sales_minor - approved_pod_cost_minor
    and approved_pod_cost_minor <= creator_sales_minor
  )
);
create index kp_platform_fee_creator_created_idx
  on public.kp_platform_fee_entries(creator_id, created_at desc);
create index kp_platform_fee_policy_idx on public.kp_platform_fee_entries(policy_id);

create table public.kp_commission_policies (
  id uuid primary key default gen_random_uuid(),
  policy_key text not null,
  version integer not null check (version > 0),
  status text not null check (status in ('draft','approved','retired','disabled')),
  rate_basis_points integer not null check (rate_basis_points between 0 and 10000),
  calculation_base text not null,
  currency char(3) not null check (currency = 'KES'),
  effective_from timestamptz not null,
  effective_to timestamptz null,
  created_by uuid not null references auth.users(id) on delete restrict,
  approved_by uuid null references auth.users(id) on delete restrict,
  approved_at timestamptz null,
  created_at timestamptz not null default now(),
  constraint kp_commission_policy_key_version_uq unique(policy_key, version),
  constraint kp_commission_period_check check (
    effective_to is null or effective_to > effective_from
  ),
  constraint kp_commission_approval_check check (
    status <> 'approved' or (approved_by is not null and approved_at is not null)
  )
);
create index kp_commission_policy_status_idx
  on public.kp_commission_policies(policy_key, status, effective_from desc);

create table public.kp_commission_entries (
  id uuid primary key default gen_random_uuid(),
  order_item_id uuid not null,
  creator_id uuid not null references public.creator_memberships(user_id) on delete restrict,
  policy_id uuid not null references public.kp_commission_policies(id) on delete restrict,
  ledger_transaction_id uuid not null references public.kp_ledger_transactions(id) on delete restrict,
  base_minor bigint not null check (base_minor >= 0),
  rate_basis_points integer not null check (rate_basis_points between 0 and 10000),
  commission_minor bigint not null check (commission_minor >= 0),
  currency char(3) not null check (currency = 'KES'),
  status text not null check (status in ('pending','posted','reversed')),
  created_at timestamptz not null default now(),
  constraint kp_commission_order_item_creator_fk
    foreign key (order_item_id, creator_id)
    references public.kp_order_items(id, creator_id) on delete restrict,
  constraint kp_commission_item_policy_uq unique(order_item_id, policy_id)
);
create index kp_commission_creator_created_idx
  on public.kp_commission_entries(creator_id, created_at);
create index kp_commission_ledger_transaction_idx
  on public.kp_commission_entries(ledger_transaction_id);

alter table public.kp_ledger_accounts enable row level security;
alter table public.kp_ledger_transactions enable row level security;
alter table public.kp_ledger_entries enable row level security;
alter table public.kp_creator_financial_accounts enable row level security;
alter table public.kp_creator_earning_entries enable row level security;
alter table public.kp_creator_balance_snapshots enable row level security;
alter table public.kp_creator_earning_events enable row level security;
alter table public.kp_creator_discount_policies enable row level security;
alter table public.kp_platform_fee_policies enable row level security;
alter table public.kp_platform_fee_entries enable row level security;
alter table public.kp_commission_policies enable row level security;
alter table public.kp_commission_entries enable row level security;

create policy kp_ledger_accounts_admin_read on public.kp_ledger_accounts
  for select to authenticated using ((select private.is_platform_admin()));
create policy kp_ledger_transactions_admin_read on public.kp_ledger_transactions
  for select to authenticated using ((select private.is_platform_admin()));
create policy kp_ledger_entries_creator_or_admin_read on public.kp_ledger_entries
  for select to authenticated using (
    creator_id = (select auth.uid()) or (select private.is_platform_admin())
  );
create policy kp_creator_financial_accounts_owner_or_admin_read on public.kp_creator_financial_accounts
  for select to authenticated using (
    creator_id = (select auth.uid()) or (select private.is_platform_admin())
  );
create policy kp_creator_earning_entries_owner_or_admin_read on public.kp_creator_earning_entries
  for select to authenticated using (
    creator_id = (select auth.uid()) or (select private.is_platform_admin())
  );
create policy kp_creator_balance_snapshots_owner_or_admin_read on public.kp_creator_balance_snapshots
  for select to authenticated using (
    exists (
      select 1 from public.kp_creator_financial_accounts a
      where a.id = creator_financial_account_id
        and (a.creator_id = (select auth.uid()) or (select private.is_platform_admin()))
    )
  );
create policy kp_creator_earning_events_owner_or_admin_read on public.kp_creator_earning_events
  for select to authenticated using (
    exists (
      select 1 from public.kp_creator_earning_entries e
      where e.id = earning_entry_id
        and (e.creator_id = (select auth.uid()) or (select private.is_platform_admin()))
    )
  );
create policy kp_creator_discount_policies_owner_or_admin_read on public.kp_creator_discount_policies
  for select to authenticated using (
    (creator_id = (select auth.uid()) and status = 'approved')
    or (select private.is_platform_admin())
  );
create policy kp_platform_fee_policies_admin_or_approved_read on public.kp_platform_fee_policies
  for select to authenticated using (
    status = 'approved' or (select private.is_platform_admin())
  );
create policy kp_platform_fee_entries_creator_or_admin_read on public.kp_platform_fee_entries
  for select to authenticated using (
    creator_id = (select auth.uid()) or (select private.is_platform_admin())
  );
create policy kp_commission_policies_admin_read on public.kp_commission_policies
  for select to authenticated using ((select private.is_platform_admin()));
create policy kp_commission_entries_admin_read on public.kp_commission_entries
  for select to authenticated using ((select private.is_platform_admin()));

revoke all on public.kp_ledger_accounts, public.kp_ledger_transactions,
  public.kp_ledger_entries, public.kp_creator_financial_accounts,
  public.kp_creator_earning_entries, public.kp_creator_balance_snapshots,
  public.kp_creator_earning_events, public.kp_creator_discount_policies,
  public.kp_platform_fee_policies, public.kp_platform_fee_entries,
  public.kp_commission_policies, public.kp_commission_entries
  from anon, authenticated;
grant select on public.kp_ledger_accounts, public.kp_ledger_transactions,
  public.kp_ledger_entries, public.kp_creator_financial_accounts,
  public.kp_creator_earning_entries, public.kp_creator_balance_snapshots,
  public.kp_creator_earning_events, public.kp_creator_discount_policies,
  public.kp_platform_fee_policies, public.kp_platform_fee_entries,
  public.kp_commission_policies, public.kp_commission_entries to authenticated;

comment on table public.kp_ledger_accounts is
  'Chart-of-accounts structure only. No accounts are seeded or activated before finance approval.';
comment on table public.kp_creator_earning_entries is
  'Creator earning evidence structure only. Posting remains disabled pending finance and refund-policy approval.';
comment on table public.kp_platform_fee_policies is
  'Versioned platform fee policy. No active 5% policy is seeded by this migration.';
comment on table public.kp_commission_policies is
  'Commission policy registry retained for future governance; commission remains disabled.';

commit;
