-- Resolve PL/pgSQL ambiguity between the product_id argument and table columns.
-- Drop/recreate is required because PostgreSQL does not allow input argument names
-- to be changed with CREATE OR REPLACE FUNCTION.
drop function public.submit_product_for_review(uuid);
drop function public.admin_review_product(uuid, boolean, text);

create function public.submit_product_for_review(p_product_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := auth.uid();
  product_row public.products%rowtype;
begin
  if actor_id is null then
    raise exception 'authentication required' using errcode = '42501';
  end if;

  select p.* into product_row
  from public.products as p
  where p.id = p_product_id
    and p.creator_id = actor_id
  for update;

  if not found then
    raise exception 'product not found' using errcode = 'P0002';
  end if;
  if not private.is_active_creator(actor_id) then
    raise exception 'active creator membership required' using errcode = '42501';
  end if;
  if product_row.status not in ('draft', 'rejected') then
    raise exception 'only draft or rejected products can be submitted' using errcode = '55000';
  end if;
  if char_length(trim(product_row.name)) < 3
    or char_length(trim(product_row.description)) < 20 then
    raise exception 'add a product name and description of at least 20 characters' using errcode = '22023';
  end if;
  if product_row.base_price_minor <= 0 then
    raise exception 'product price must be greater than zero' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.product_variants as v
    where v.product_id = p_product_id and v.is_active
  ) then
    raise exception 'add at least one active variant before submission' using errcode = '22023';
  end if;
  if not exists (
    select 1 from public.product_media as m
    where m.product_id = p_product_id and m.is_primary
  ) then
    raise exception 'upload and select a primary product image before submission' using errcode = '22023';
  end if;

  update public.products as p
  set status = 'pending_review', published_at = null, updated_at = now()
  where p.id = p_product_id;

  insert into public.product_review_events(product_id, creator_id, actor_user_id, decision)
  values (
    p_product_id,
    actor_id,
    actor_id,
    case when product_row.status = 'rejected' then 'resubmitted' else 'submitted' end
  );
end;
$$;

create function public.admin_review_product(
  p_product_id uuid,
  approve boolean,
  reason text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor_id uuid := auth.uid();
  product_row public.products%rowtype;
  clean_reason text := nullif(trim(coalesce(reason, '')), '');
begin
  if actor_id is null or not private.is_platform_admin() then
    raise exception 'platform administrator access required' using errcode = '42501';
  end if;

  select p.* into product_row
  from public.products as p
  where p.id = p_product_id
  for update;

  if not found then
    raise exception 'product not found' using errcode = 'P0002';
  end if;
  if product_row.status <> 'pending_review' then
    raise exception 'product is not awaiting review' using errcode = '55000';
  end if;
  if not exists (
    select 1 from public.creator_memberships as cm
    where cm.user_id = product_row.creator_id and cm.status = 'active'
  ) then
    raise exception 'creator membership is not active' using errcode = '55000';
  end if;

  if approve then
    if clean_reason is not null then
      raise exception 'approval does not accept a rejection reason' using errcode = '22023';
    end if;
    update public.products as p
      set status = 'published', published_at = now(), updated_at = now()
      where p.id = p_product_id;
    insert into public.product_review_events(product_id, creator_id, actor_user_id, decision)
      values (p_product_id, product_row.creator_id, actor_id, 'approved');
    insert into public.platform_admin_audit_log(actor_user_id, action, target_user_id, details)
      values (actor_id, 'product_approved', product_row.creator_id,
        jsonb_build_object('product_id', p_product_id, 'product_name', product_row.name));
    insert into public.user_notifications(user_id, event_type, title, body)
      values (product_row.creator_id, 'product_approved', 'Product approved',
        'Your product "' || product_row.name || '" has been approved and is now listed in the KREATIVE POD marketplace.');
  else
    if clean_reason is null or char_length(clean_reason) < 5 or char_length(clean_reason) > 1000 then
      raise exception 'a rejection reason of 5–1000 characters is required' using errcode = '22023';
    end if;
    update public.products as p
      set status = 'rejected', published_at = null, updated_at = now()
      where p.id = p_product_id;
    insert into public.product_review_events(product_id, creator_id, actor_user_id, decision, reason)
      values (p_product_id, product_row.creator_id, actor_id, 'rejected', clean_reason);
    insert into public.platform_admin_audit_log(actor_user_id, action, target_user_id, details)
      values (actor_id, 'product_rejected', product_row.creator_id,
        jsonb_build_object('product_id', p_product_id, 'product_name', product_row.name, 'reason', clean_reason));
    insert into public.user_notifications(user_id, event_type, title, body)
      values (product_row.creator_id, 'product_rejected', 'Product needs changes',
        'Your product "' || product_row.name || '" was not approved. Review the feedback and update your draft: ' || clean_reason);
  end if;
end;
$$;

revoke all on function public.submit_product_for_review(uuid) from public, anon;
revoke all on function public.admin_review_product(uuid, boolean, text) from public, anon;
grant execute on function public.submit_product_for_review(uuid) to authenticated;
grant execute on function public.admin_review_product(uuid, boolean, text) to authenticated;

comment on function public.submit_product_for_review(uuid) is
  'Creator-owned, validated transition from draft/rejected to pending_review. Uses an explicitly named p_product_id parameter; no public media delivery or commerce is enabled.';
comment on function public.admin_review_product(uuid, boolean, text) is
  'Platform-admin-only approval/rejection with an explicitly named p_product_id parameter, row locking, append-only review history, audit log and in-app creator notice. Approval exposes catalogue metadata only.';
