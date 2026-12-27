-- Let an active product owner make immediate changes to an already-published
-- listing. New products still follow the existing moderation workflow.
-- Product artwork stays private and its public-copy operation remains separately guarded.

drop policy products_creator_update on public.products;
create policy products_creator_update
  on public.products for update to authenticated
  using (
    (select auth.uid()) = creator_id
    and (select private.is_active_creator(creator_id))
    and status in ('draft', 'rejected', 'published')
  )
  with check (
    (select auth.uid()) = creator_id
    and (select private.is_active_creator(creator_id))
    and status in ('draft', 'rejected', 'published')
    and is_featured = false
  );

drop policy product_variants_creator_insert on public.product_variants;
create policy product_variants_creator_insert
  on public.product_variants for insert to authenticated
  with check (exists (
    select 1 from public.products p where p.id = product_id
      and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status in ('draft', 'rejected', 'published')
  ));

drop policy product_variants_creator_update on public.product_variants;
create policy product_variants_creator_update
  on public.product_variants for update to authenticated
  using (exists (
    select 1 from public.products p where p.id = product_id
      and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status in ('draft', 'rejected', 'published')
  ))
  with check (exists (
    select 1 from public.products p where p.id = product_id
      and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status in ('draft', 'rejected', 'published')
  ));

drop policy product_variants_creator_delete on public.product_variants;
create policy product_variants_creator_delete
  on public.product_variants for delete to authenticated
  using (exists (
    select 1 from public.products p where p.id = product_id
      and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status in ('draft', 'rejected', 'published')
  ));

-- Column-level grants remain narrow: creators can supply variant IDs,
-- but reserved stock remains server-controlled.
grant insert (id) on public.product_variants to authenticated;

-- Published products may receive a new variant and its initial stock row.
-- Deletion and unrelated inventory management remain outside this policy.
create policy inventory_creator_published_insert
  on public.inventory for insert to authenticated
  with check (exists (
    select 1 from public.product_variants v
    join public.products p on p.id = v.product_id
    where v.id = variant_id and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status = 'published'
  ));

-- Preserve the existing draft-only inventory INSERT/DELETE scope. Add a
-- separate UPDATE policy for published products rather than broadening ALL.
create policy inventory_creator_published_update
  on public.inventory for update to authenticated
  using (exists (
    select 1 from public.product_variants v
    join public.products p on p.id = v.product_id
    where v.id = variant_id and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status = 'published'
  ))
  with check (exists (
    select 1 from public.product_variants v
    join public.products p on p.id = v.product_id
    where v.id = variant_id and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status = 'published'
  ));

-- A creator may edit a published listing but cannot publish a draft, unpublish
-- a listing, or otherwise change its moderation state through direct table updates.
create or replace function private.prevent_creator_product_status_change()
returns trigger
language plpgsql
set search_path = ''
as $status_guard$
begin
  if new.status is distinct from old.status
     and current_user not in ('postgres', 'service_role')
     and not private.is_platform_admin() then
    raise exception 'product publication status is controlled by the moderation workflow'
      using errcode = '42501';
  end if;
  return new;
end;
$status_guard$;
revoke all on function private.prevent_creator_product_status_change() from public, anon, authenticated;
-- The trusted service-role backend must be able to run controlled publication workflows.
grant usage on schema private to service_role, supabase_admin;
grant execute on function private.is_platform_admin() to service_role, supabase_admin;
create trigger prevent_creator_product_status_change
  before update of status on public.products
  for each row execute function private.prevent_creator_product_status_change();

-- Append-only audit trail for creator changes to product data, variants and stock.
create table public.creator_product_change_events (
  id bigint generated always as identity primary key,
  product_id uuid not null references public.products(id) on delete restrict,
  creator_id uuid not null references auth.users(id) on delete restrict,
  actor_user_id uuid references auth.users(id) on delete set null,
  table_name text not null check (table_name in ('products', 'product_variants', 'inventory')),
  record_id uuid not null,
  operation text not null check (operation in ('INSERT', 'UPDATE', 'DELETE')),
  before_data jsonb,
  after_data jsonb,
  created_at timestamptz not null default now()
);
create index creator_product_change_events_product_created_idx
  on public.creator_product_change_events(product_id, created_at desc);

alter table public.creator_product_change_events enable row level security;
revoke all on public.creator_product_change_events from anon, authenticated;
grant select on public.creator_product_change_events to authenticated;
create policy creator_product_change_events_read_owner_or_admin
  on public.creator_product_change_events for select to authenticated
  using (
    creator_id = (select auth.uid())
    or (select private.is_platform_admin())
  );

create or replace function private.audit_creator_product_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  row_data jsonb;
  before_row jsonb;
  after_row jsonb;
  product_key uuid;
  owner_key uuid;
  record_key uuid;
begin
  if tg_op = 'DELETE' then
    before_row := to_jsonb(old);
    row_data := before_row;
  else
    after_row := to_jsonb(new);
    row_data := after_row;
  end if;

  if tg_table_name = 'products' then
    product_key := (row_data ->> 'id')::uuid;
    owner_key := (row_data ->> 'creator_id')::uuid;
    record_key := product_key;
  elsif tg_table_name = 'product_variants' then
    product_key := (row_data ->> 'product_id')::uuid;
    record_key := (row_data ->> 'id')::uuid;
    select p.creator_id into owner_key from public.products p where p.id = product_key;
  else
    record_key := (row_data ->> 'variant_id')::uuid;
    select p.id, p.creator_id into product_key, owner_key
    from public.product_variants v join public.products p on p.id = v.product_id
    where v.id = record_key;
    -- A cascading inventory DELETE can run after its parent variant has been
    -- removed. Its before-image is recorded by the variant BEFORE DELETE hook.
    if not found and tg_op = 'DELETE' then
      return old;
    elsif not found then
      raise exception 'could not resolve product owner for inventory audit row %', record_key;
    end if;
  end if;

  if tg_op = 'UPDATE' then before_row := to_jsonb(old); end if;
  if tg_op = 'DELETE' then after_row := null; end if;

  insert into public.creator_product_change_events(
    product_id, creator_id, actor_user_id, table_name, record_id,
    operation, before_data, after_data
  ) values (
    product_key, owner_key, auth.uid(), tg_table_name, record_key,
    tg_op, before_row, after_row
  );

  if tg_op = 'DELETE' then return old; end if;
  return new;
end;
$$;

-- Snapshot a variant's inventory while the parent and child rows still
-- exist. PostgreSQL may execute the FK cascade after the variant row is gone,
-- so the inventory AFTER DELETE trigger cannot reliably resolve its owner.
create or replace function private.audit_variant_inventory_before_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $variant_inventory_delete$
declare
  inventory_row public.inventory%rowtype;
  owner_key uuid;
begin
  select p.creator_id into owner_key
  from public.products p
  where p.id = old.product_id;

  if owner_key is null then
    raise exception 'could not resolve product owner for variant %', old.id;
  end if;

  for inventory_row in
    select * from public.inventory where variant_id = old.id
  loop
    insert into public.creator_product_change_events(
      product_id, creator_id, actor_user_id, table_name, record_id,
      operation, before_data, after_data
    ) values (
      old.product_id, owner_key, auth.uid(), 'inventory',
      inventory_row.variant_id, 'DELETE', to_jsonb(inventory_row), null
    );
  end loop;

  return old;
end;
$variant_inventory_delete$;
revoke all on function private.audit_variant_inventory_before_delete() from public, anon, authenticated;
create trigger audit_variant_inventory_before_variant_delete
  before delete on public.product_variants
  for each row execute function private.audit_variant_inventory_before_delete();

revoke all on function private.audit_creator_product_change() from public, anon, authenticated;
create trigger audit_creator_product_changes
  after insert or update or delete on public.products
  for each row execute function private.audit_creator_product_change();
create trigger audit_creator_variant_changes
  after insert or update or delete on public.product_variants
  for each row execute function private.audit_creator_product_change();
create trigger audit_creator_inventory_changes
  after insert or update or delete on public.inventory
  for each row execute function private.audit_creator_product_change();

comment on table public.creator_product_change_events is
  'Append-only audit trail of product, variant and inventory mutations. Creator reads are scoped to their own products; writes are trigger-only.';
