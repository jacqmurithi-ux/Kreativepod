-- Controlled creator product submission and platform-admin review.
-- Freeze product data and artwork as soon as a submission enters the review queue.
drop policy products_creator_update on public.products;
create policy products_creator_update
  on public.products for update to authenticated
  using ((select auth.uid()) = creator_id
    and (select private.is_active_creator(creator_id))
    and status in ('draft', 'rejected'))
  with check ((select auth.uid()) = creator_id
    and (select private.is_active_creator(creator_id))
    and status in ('draft', 'rejected')
    and is_featured = false);

drop policy product_variants_creator_insert on public.product_variants;
create policy product_variants_creator_insert
  on public.product_variants for insert to authenticated
  with check (exists (
    select 1 from public.products p where p.id = product_id
      and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status in ('draft', 'rejected')
  ));
drop policy product_variants_creator_update on public.product_variants;
create policy product_variants_creator_update
  on public.product_variants for update to authenticated
  using (exists (
    select 1 from public.products p where p.id = product_id
      and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status in ('draft', 'rejected')
  ))
  with check (exists (
    select 1 from public.products p where p.id = product_id
      and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status in ('draft', 'rejected')
  ));
drop policy product_variants_creator_delete on public.product_variants;
create policy product_variants_creator_delete
  on public.product_variants for delete to authenticated
  using (exists (
    select 1 from public.products p where p.id = product_id
      and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status in ('draft', 'rejected')
  ));

drop policy inventory_creator_manage on public.inventory;
create policy inventory_creator_manage
  on public.inventory for all to authenticated
  using (exists (
    select 1 from public.product_variants v join public.products p on p.id = v.product_id
    where v.id = variant_id and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status in ('draft', 'rejected')
  ))
  with check (exists (
    select 1 from public.product_variants v join public.products p on p.id = v.product_id
    where v.id = variant_id and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status in ('draft', 'rejected')
  ));

drop policy product_media_creator_insert on public.product_media;
create policy product_media_creator_insert
  on public.product_media for insert to authenticated
  with check (exists (
    select 1 from public.products p where p.id = product_id
      and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status in ('draft', 'rejected')
  ));
drop policy product_media_creator_update on public.product_media;
create policy product_media_creator_update
  on public.product_media for update to authenticated
  using (exists (
    select 1 from public.products p where p.id = product_id
      and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status in ('draft', 'rejected')
  ))
  with check (exists (
    select 1 from public.products p where p.id = product_id
      and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status in ('draft', 'rejected')
  ));
drop policy product_media_creator_delete on public.product_media;
create policy product_media_creator_delete
  on public.product_media for delete to authenticated
  using (exists (
    select 1 from public.products p where p.id = product_id
      and p.creator_id = (select auth.uid())
      and (select private.is_active_creator(p.creator_id))
      and p.status in ('draft', 'rejected')
  ));

-- Storage object writes are also frozen while review is pending or after publication.
drop policy kp_product_media_upload_own on storage.objects;
create policy kp_product_media_upload_own
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'kp-product-media'
    and (storage.foldername(objects.name))[1] = (select auth.uid())::text
    and exists (
      select 1 from public.products p
      where p.id::text = (storage.foldername(objects.name))[2]
        and p.creator_id = (select auth.uid())
        and (select private.is_active_creator(p.creator_id))
        and p.status in ('draft', 'rejected')
    )
  );
drop policy kp_product_media_update_own on storage.objects;
create policy kp_product_media_update_own
  on storage.objects for update to authenticated
  using (
    bucket_id = 'kp-product-media'
    and (storage.foldername(objects.name))[1] = (select auth.uid())::text
    and exists (
      select 1 from public.products p
      where p.id::text = (storage.foldername(objects.name))[2]
        and p.creator_id = (select auth.uid())
        and (select private.is_active_creator(p.creator_id))
        and p.status in ('draft', 'rejected')
    )
  )
  with check (
    bucket_id = 'kp-product-media'
    and (storage.foldername(objects.name))[1] = (select auth.uid())::text
    and exists (
      select 1 from public.products p
      where p.id::text = (storage.foldername(objects.name))[2]
        and p.creator_id = (select auth.uid())
        and (select private.is_active_creator(p.creator_id))
        and p.status in ('draft', 'rejected')
    )
  );
drop policy kp_product_media_delete_own on storage.objects;
create policy kp_product_media_delete_own
  on storage.objects for delete to authenticated
  using (
    bucket_id = 'kp-product-media'
    and (storage.foldername(objects.name))[1] = (select auth.uid())::text
    and exists (
      select 1 from public.products p
      where p.id::text = (storage.foldername(objects.name))[2]
        and p.creator_id = (select auth.uid())
        and (select private.is_active_creator(p.creator_id))
        and p.status in ('draft', 'rejected')
    )
  );


-- Approval makes catalogue metadata visible; private media delivery and commerce stay disabled.

create table public.product_review_events (
  id bigint generated always as identity primary key,
  product_id uuid not null references public.products(id) on delete cascade,
  creator_id uuid not null references auth.users(id) on delete restrict,
  actor_user_id uuid not null references auth.users(id) on delete restrict,
  decision text not null check (decision in ('submitted', 'approved', 'rejected', 'resubmitted')),
  reason text check (reason is null or char_length(reason) between 5 and 1000),
  created_at timestamptz not null default now()
);
create index product_review_events_product_created_idx
  on public.product_review_events(product_id, created_at desc);

alter table public.product_review_events enable row level security;
revoke all on public.product_review_events from anon, authenticated;
grant select on public.product_review_events to authenticated;
create policy product_review_events_read_admin
  on public.product_review_events for select to authenticated
  using ((select private.is_platform_admin()));

alter table public.platform_admin_audit_log
  drop constraint platform_admin_audit_log_action_check;
alter table public.platform_admin_audit_log
  add constraint platform_admin_audit_log_action_check
  check (action = any (array[
    'creator_application_approved', 'creator_application_rejected',
    'creator_suspended', 'creator_reactivated',
    'product_approved', 'product_rejected'
  ]));

alter table public.user_notifications
  drop constraint user_notifications_event_type_check;
alter table public.user_notifications
  add constraint user_notifications_event_type_check
  check (event_type = any (array[
    'creator_application_approved', 'creator_application_rejected',
    'creator_suspended', 'creator_reactivated',
    'product_approved', 'product_rejected'
  ]));

create or replace function public.submit_product_for_review(product_id uuid)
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

  select * into product_row
  from public.products
  where id = product_id and creator_id = actor_id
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
  if char_length(trim(product_row.name)) < 3 or char_length(trim(product_row.description)) < 20 then
    raise exception 'add a product name and description of at least 20 characters' using errcode = '22023';
  end if;
  if product_row.base_price_minor <= 0 then
    raise exception 'product price must be greater than zero' using errcode = '22023';
  end if;
  if not exists (select 1 from public.product_variants v where v.product_id = product_id and v.is_active) then
    raise exception 'add at least one active variant before submission' using errcode = '22023';
  end if;
  if not exists (select 1 from public.product_media m where m.product_id = product_id and m.is_primary) then
    raise exception 'upload and select a primary product image before submission' using errcode = '22023';
  end if;

  update public.products
  set status = 'pending_review', published_at = null, updated_at = now()
  where id = product_id;

  insert into public.product_review_events(product_id, creator_id, actor_user_id, decision)
  values (product_id, actor_id, actor_id,
    case when product_row.status = 'rejected' then 'resubmitted' else 'submitted' end);
end;
$$;

create or replace function public.admin_review_product(
  product_id uuid,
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

  select * into product_row
  from public.products
  where id = product_id
  for update;

  if not found then
    raise exception 'product not found' using errcode = 'P0002';
  end if;
  if product_row.status <> 'pending_review' then
    raise exception 'product is not awaiting review' using errcode = '55000';
  end if;
  if not exists (
    select 1 from public.creator_memberships cm
    where cm.user_id = product_row.creator_id and cm.status = 'active'
  ) then
    raise exception 'creator membership is not active' using errcode = '55000';
  end if;

  if approve then
    if clean_reason is not null then
      raise exception 'approval does not accept a rejection reason' using errcode = '22023';
    end if;
    update public.products
      set status = 'published', published_at = now(), updated_at = now()
      where id = product_id;
    insert into public.product_review_events(product_id, creator_id, actor_user_id, decision)
      values (product_id, product_row.creator_id, actor_id, 'approved');
    insert into public.platform_admin_audit_log(actor_user_id, action, target_user_id, details)
      values (actor_id, 'product_approved', product_row.creator_id,
        jsonb_build_object('product_id', product_id, 'product_name', product_row.name));
    insert into public.user_notifications(user_id, event_type, title, body)
      values (product_row.creator_id, 'product_approved', 'Product approved',
        'Your product "' || product_row.name || '" has been approved and is now listed in the KREATIVE POD marketplace.');
  else
    if clean_reason is null or char_length(clean_reason) < 5 or char_length(clean_reason) > 1000 then
      raise exception 'a rejection reason of 5–1000 characters is required' using errcode = '22023';
    end if;
    update public.products
      set status = 'rejected', published_at = null, updated_at = now()
      where id = product_id;
    insert into public.product_review_events(product_id, creator_id, actor_user_id, decision, reason)
      values (product_id, product_row.creator_id, actor_id, 'rejected', clean_reason);
    insert into public.platform_admin_audit_log(actor_user_id, action, target_user_id, details)
      values (actor_id, 'product_rejected', product_row.creator_id,
        jsonb_build_object('product_id', product_id, 'product_name', product_row.name, 'reason', clean_reason));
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

create or replace function private.notify_creator_from_admin_audit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  notification_title text;
  notification_body text;
begin
  if new.target_user_id is null then return new; end if;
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
    when 'product_approved' then
      notification_title := 'Product approved';
      notification_body := 'Your product has been approved and is now listed in the marketplace.';
    when 'product_rejected' then
      notification_title := 'Product needs changes';
      notification_body := 'Your product was not approved. Sign in to review the feedback and update it.';
    else return new;
  end case;
  -- Product RPCs write their own detailed notification; only creator access events
  -- are mirrored from this generic audit trigger to avoid duplicate product notices.
  if new.action in ('creator_application_approved','creator_application_rejected','creator_suspended','creator_reactivated') then
    insert into public.user_notifications(user_id,event_type,title,body)
      values(new.target_user_id,new.action,notification_title,notification_body);
  end if;
  return new;
end;
$$;

comment on table public.product_review_events is
  'Append-only submission and review history. Decisions are written only by guarded database functions.';
comment on function public.submit_product_for_review(uuid) is
  'Creator-owned, validated transition from draft/rejected to pending_review. No public media delivery or commerce is enabled.';
comment on function public.admin_review_product(uuid, boolean, text) is
  'Platform-admin-only approval/rejection with row locking, append-only review history, audit log and in-app creator notice. Approval exposes catalogue metadata only.';
