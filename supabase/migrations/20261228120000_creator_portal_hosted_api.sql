-- KREATIVE POD creator portal compatibility API for the existing hosted KP schema.
-- This migration is additive. It does not alter the Timau Union FC shop.
-- All writes remain authenticated, creator-scoped, audited, and unpublished by default.

create table public.kp_product_media (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.kp_products(id) on delete cascade,
  creator_id uuid not null references public.kp_creators(id) on delete cascade,
  storage_path text not null unique,
  alt_text text not null default '',
  sort_order integer not null default 0 check (sort_order >= 0),
  is_primary boolean not null default false,
  created_at timestamptz not null default now(),
  constraint kp_product_media_product_order_uq unique(product_id, sort_order)
);

create index kp_product_media_product_idx
  on public.kp_product_media(product_id, sort_order);

-- Enforce the one-primary-image invariant in the database as well as in the
-- row-locked RPC, so direct or concurrent writers cannot create two primaries.
create unique index kp_product_media_one_primary_per_product
  on public.kp_product_media(product_id) where is_primary;

alter table public.kp_product_media enable row level security;

-- Read metadata only for the owning active creator or an active marketplace admin.
create policy kp_product_media_read_creator_or_admin
  on public.kp_product_media for select to authenticated
  using (
    private.kp_is_creator_member(creator_id)
    or private.kp_is_marketplace_admin()
  );

grant select on public.kp_product_media to authenticated;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('kp-marketplace-product-media','kp-marketplace-product-media',false,5242880,
  array['image/jpeg','image/png','image/webp','image/avif'])
on conflict(id) do update set
  public=false,
  file_size_limit=excluded.file_size_limit,
  allowed_mime_types=excluded.allowed_mime_types;

create policy kp_marketplace_product_media_read
  on storage.objects for select to authenticated
  using (
    bucket_id='kp-marketplace-product-media'
    and (
      (select private.kp_is_marketplace_admin())
      or exists (
        select 1 from public.kp_product_media m
        where m.storage_path=name
          and private.kp_is_creator_member(m.creator_id)
      )
    )
  );

create policy kp_marketplace_product_media_upload
  on storage.objects for insert to authenticated
  with check (
    bucket_id='kp-marketplace-product-media'
    and exists (
      select 1 from public.kp_product_media m
      where m.storage_path=name
        and private.kp_is_creator_member(m.creator_id)
        and exists (
          select 1 from public.kp_products p
          where p.id=m.product_id and p.creator_id=m.creator_id
            and p.status in ('draft','rejected')
        )
    )
  );

create or replace function public.kp_creator_product_create(
  p_title text, p_slug text, p_description text, p_price_kes bigint, p_category_id uuid default null
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_creator_id uuid; v_product_id uuid; v_variant_id uuid;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  if length(btrim(coalesce(p_title,''))) not between 1 and 160
     or p_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
     or p_price_kes is null or p_price_kes<0
     or length(coalesce(p_description,''))>10000 then
    raise exception 'invalid product fields' using errcode='22023';
  end if;
  select m.creator_id into v_creator_id
  from public.kp_creator_members m
  where m.user_id=v_actor and m.status='active' and m.membership_role='owner'
  order by m.created_at limit 1;
  if v_creator_id is null then raise exception 'active creator owner membership required' using errcode='42501'; end if;
  if p_category_id is not null and not exists(select 1 from public.kp_categories c where c.id=p_category_id and c.active) then
    raise exception 'active category not found' using errcode='22023';
  end if;
  insert into public.kp_products(creator_id,category_id,title,slug,description,price_kes,status)
  values(v_creator_id,p_category_id,btrim(p_title),p_slug,btrim(coalesce(p_description,'')),p_price_kes,'draft')
  returning id into v_product_id;
  insert into public.kp_product_variants(product_id,creator_id,attributes)
  values(v_product_id,v_creator_id,'{}'::jsonb)
  returning id into v_variant_id;
  insert into public.kp_variant_inventory(variant_id,quantity_on_hand,quantity_reserved)
  values(v_variant_id,0,0) on conflict(variant_id) do nothing;
  insert into private.kp_marketplace_audit(actor_user_id,action,entity_type,entity_id,details)
  values(v_actor,'creator_product_created','product',v_product_id,jsonb_build_object('creator_id',v_creator_id,'status','draft'));
  return jsonb_build_object('product_id',v_product_id,'status','draft');
end $$;

create or replace function public.kp_creator_product_update(
  p_product_id uuid, p_title text, p_slug text, p_description text, p_price_kes bigint, p_category_id uuid default null
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_product public.kp_products%rowtype;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  if length(btrim(coalesce(p_title,''))) not between 1 and 160
     or p_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
     or p_price_kes is null or p_price_kes<0
     or length(coalesce(p_description,''))>10000 then
    raise exception 'invalid product fields' using errcode='22023';
  end if;
  select * into v_product from public.kp_products where id=p_product_id for update;
  if not found then raise exception 'product not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_product.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  if v_product.status not in ('draft','rejected') then raise exception 'only draft or rejected products may be edited' using errcode='55000'; end if;
  if p_category_id is not null and not exists(select 1 from public.kp_categories c where c.id=p_category_id and c.active) then
    raise exception 'active category not found' using errcode='22023';
  end if;
  update public.kp_products set title=btrim(p_title),slug=p_slug,description=btrim(coalesce(p_description,'')),
    price_kes=p_price_kes,category_id=p_category_id,updated_at=now()
  where id=p_product_id;
  insert into private.kp_marketplace_audit(actor_user_id,action,entity_type,entity_id,details)
  values(v_actor,'creator_product_updated','product',p_product_id,jsonb_build_object('status',v_product.status));
  return jsonb_build_object('product_id',p_product_id,'status',v_product.status);
end $$;

create or replace function public.kp_creator_variant_create(
  p_product_id uuid,p_sku text,p_size_label text,p_color_label text,p_attributes jsonb,p_price_override_kes bigint
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_product public.kp_products%rowtype; v_variant_id uuid;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  select * into v_product from public.kp_products where id=p_product_id for update;
  if not found then raise exception 'product not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_product.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  if v_product.status not in ('draft','rejected') then raise exception 'product is locked for review or published' using errcode='55000'; end if;
  if p_price_override_kes is not null and p_price_override_kes<0 then raise exception 'invalid variant price' using errcode='22023'; end if;
  insert into public.kp_product_variants(product_id,creator_id,sku,size_label,color_label,attributes,price_override_kes)
  values(p_product_id,v_product.creator_id,nullif(btrim(coalesce(p_sku,'')),''),nullif(btrim(coalesce(p_size_label,'')),''),
    nullif(btrim(coalesce(p_color_label,'')),''),coalesce(p_attributes,'{}'::jsonb),p_price_override_kes)
  returning id into v_variant_id;
  insert into public.kp_variant_inventory(variant_id,quantity_on_hand,quantity_reserved)
  values(v_variant_id,0,0);
  insert into private.kp_marketplace_audit(actor_user_id,action,entity_type,entity_id,details)
  values(v_actor,'creator_variant_created','product_variant',v_variant_id,jsonb_build_object('product_id',p_product_id));
  return jsonb_build_object('variant_id',v_variant_id,'quantity_on_hand',0);
end $$;

create or replace function public.kp_creator_variant_update(
  p_variant_id uuid,p_sku text,p_size_label text,p_color_label text,p_attributes jsonb,p_price_override_kes bigint
) returns jsonb
language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_variant public.kp_product_variants%rowtype; v_product public.kp_products%rowtype;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  select * into v_variant from public.kp_product_variants where id=p_variant_id for update;
  if not found then raise exception 'variant not found' using errcode='P0002'; end if;
  select * into v_product from public.kp_products where id=v_variant.product_id for update;
  if not private.kp_is_creator_member(v_variant.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  if v_product.status not in ('draft','rejected') then raise exception 'product is locked for review or published' using errcode='55000'; end if;
  if p_price_override_kes is not null and p_price_override_kes<0 then raise exception 'invalid variant price' using errcode='22023'; end if;
  update public.kp_product_variants set sku=nullif(btrim(coalesce(p_sku,'')),''),size_label=nullif(btrim(coalesce(p_size_label,'')),''),
    color_label=nullif(btrim(coalesce(p_color_label,'')),''),attributes=coalesce(p_attributes,'{}'::jsonb),
    price_override_kes=p_price_override_kes,updated_at=now() where id=p_variant_id;
  insert into private.kp_marketplace_audit(actor_user_id,action,entity_type,entity_id,details)
  values(v_actor,'creator_variant_updated','product_variant',p_variant_id,jsonb_build_object('product_id',v_product.id));
  return jsonb_build_object('variant_id',p_variant_id,'updated',true);
end $$;

create or replace function public.kp_creator_inventory_adjust(p_variant_id uuid,p_delta integer,p_reason text)
returns jsonb language sql security definer set search_path=''
as $$ select private.kp_adjust_variant_inventory(p_variant_id,p_delta,p_reason); $$;

create or replace function public.kp_creator_submit_product(p_product_id uuid)
returns jsonb language sql security definer set search_path=''
as $$ select private.kp_submit_product_for_review(p_product_id); $$;

create or replace function public.kp_admin_review_creator_application(
  p_application_id uuid,p_decision text,p_creator_slug text,p_reviewer_note text default null
) returns jsonb language sql security definer set search_path=''
as $$ select private.kp_review_creator_application(p_application_id,p_decision,p_creator_slug,p_reviewer_note); $$;

create or replace function public.kp_admin_review_product(p_product_id uuid,p_decision text,p_note text default null)
returns jsonb language sql security definer set search_path=''
as $$ select private.kp_review_product(p_product_id,p_decision,p_note); $$;

-- PostgreSQL grants EXECUTE on newly-created functions to PUBLIC by default.
-- Remove that default explicitly before exposing these privileged APIs only to
-- authenticated callers. Each function also performs its own role/ownership check.
revoke all on function public.kp_creator_product_create(text,text,text,bigint,uuid) from public, anon, authenticated;
revoke all on function public.kp_creator_product_update(uuid,text,text,text,bigint,uuid) from public, anon, authenticated;
revoke all on function public.kp_creator_variant_create(uuid,text,text,text,jsonb,bigint) from public, anon, authenticated;
revoke all on function public.kp_creator_variant_update(uuid,text,text,text,jsonb,bigint) from public, anon, authenticated;
revoke all on function public.kp_creator_inventory_adjust(uuid,integer,text) from public, anon, authenticated;
revoke all on function public.kp_creator_submit_product(uuid) from public, anon, authenticated;
revoke all on function public.kp_admin_review_creator_application(uuid,text,text,text) from public, anon, authenticated;
revoke all on function public.kp_admin_review_product(uuid,text,text) from public, anon, authenticated;

grant execute on function public.kp_creator_product_create(text,text,text,bigint,uuid) to authenticated;
grant execute on function public.kp_creator_product_update(uuid,text,text,text,bigint,uuid) to authenticated;
grant execute on function public.kp_creator_variant_create(uuid,text,text,text,jsonb,bigint) to authenticated;
grant execute on function public.kp_creator_variant_update(uuid,text,text,text,jsonb,bigint) to authenticated;
grant execute on function public.kp_creator_inventory_adjust(uuid,integer,text) to authenticated;
grant execute on function public.kp_creator_submit_product(uuid) to authenticated;
grant execute on function public.kp_admin_review_creator_application(uuid,text,text,text) to authenticated;
grant execute on function public.kp_admin_review_product(uuid,text,text) to authenticated;

-- Creator identity and public profile media belong to the canonical kp_creators row.
-- The December 18 hosted catalogue snapshot contains no avatar/cover columns.
alter table public.kp_creators
  add column avatar_path text,
  add column cover_path text;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('kp-creator-profile-media','kp-creator-profile-media',true,2097152,
  array['image/jpeg','image/png','image/webp','image/avif'])
on conflict(id) do nothing;

create policy kp_creator_profile_media_upload
  on storage.objects for insert to authenticated
  with check (
    bucket_id='kp-creator-profile-media'
    and name ~ '^[0-9a-fA-F-]{36}/(avatar|cover)-[A-Za-z0-9-]+\\.(jpg|png|webp|avif)
create or replace function public.kp_creator_inventory_set(p_variant_id uuid,p_quantity integer,p_reason text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_variant public.kp_product_variants%rowtype;
  v_inventory public.kp_variant_inventory%rowtype; v_delta integer;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  if p_quantity is null or p_quantity<0 then raise exception 'quantity must be a non-negative integer' using errcode='22023'; end if;
  if p_reason is null or char_length(btrim(p_reason))<4 or char_length(p_reason)>500 then
    raise exception 'a reason of 4 to 500 characters is required' using errcode='22023';
  end if;
  select * into v_variant from public.kp_product_variants where id=p_variant_id for update;
  if not found then raise exception 'variant not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_variant.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  insert into public.kp_variant_inventory(variant_id) values(p_variant_id) on conflict(variant_id) do nothing;
  select * into v_inventory from public.kp_variant_inventory where variant_id=p_variant_id for update;
  if p_quantity<v_inventory.quantity_reserved then raise exception 'quantity cannot fall below reserved stock' using errcode='23514'; end if;
  v_delta:=p_quantity-v_inventory.quantity_on_hand;
  if v_delta=0 then return jsonb_build_object('variant_id',p_variant_id,'quantity_on_hand',p_quantity,'unchanged',true); end if;
  update public.kp_variant_inventory set quantity_on_hand=p_quantity,updated_at=now() where variant_id=p_variant_id;
  insert into private.kp_inventory_events(variant_id,event_type,quantity_delta,actor_user_id,reason)
  values(p_variant_id,case when v_delta>0 then 'restock' else 'adjustment' end,v_delta,v_actor,btrim(p_reason));
  insert into private.kp_marketplace_audit(actor_user_id,action,entity_type,entity_id,details)
  values(v_actor,'inventory_adjusted','product_variant',p_variant_id,jsonb_build_object('delta',v_delta,'quantity_on_hand',p_quantity,'reason',btrim(p_reason)));
  return jsonb_build_object('variant_id',p_variant_id,'quantity_on_hand',p_quantity);
end $$;
revoke all on function public.kp_creator_inventory_set(uuid,integer,text) from public, anon, authenticated;
grant execute on function public.kp_creator_inventory_set(uuid,integer,text) to authenticated;

create or replace function public.kp_creator_product_media_register(
  p_product_id uuid,p_storage_path text,p_alt_text text,p_sort_order integer
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_product public.kp_products%rowtype; v_media_id uuid;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  select * into v_product from public.kp_products where id=p_product_id for update;
  if not found then raise exception 'product not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_product.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  if v_product.status not in ('draft','rejected') then raise exception 'product media is locked for review or published' using errcode='55000'; end if;
  if p_storage_path !~ ('^'||v_product.creator_id::text||'/'||p_product_id::text||'/[A-Za-z0-9._-]+$') then
    raise exception 'invalid creator media path' using errcode='22023';
  end if;
  if p_sort_order is null or p_sort_order<0 or length(coalesce(p_alt_text,''))>250 then
    raise exception 'invalid media metadata' using errcode='22023';
  end if;
  insert into public.kp_product_media(product_id,creator_id,storage_path,alt_text,sort_order,is_primary)
  values(p_product_id,v_product.creator_id,p_storage_path,btrim(coalesce(p_alt_text,'')),p_sort_order,
    not exists(select 1 from public.kp_product_media m where m.product_id=p_product_id))
  returning id into v_media_id;
  return jsonb_build_object('media_id',v_media_id,'storage_path',p_storage_path);
end $$;
revoke all on function public.kp_creator_product_media_register(uuid,text,text,integer) from public, anon, authenticated;
grant execute on function public.kp_creator_product_media_register(uuid,text,text,integer) to authenticated;

create or replace function public.kp_is_marketplace_admin()
returns boolean language sql stable security definer set search_path=''
as $$ select private.kp_is_marketplace_admin(); $$;
revoke all on function public.kp_is_marketplace_admin() from public, anon, authenticated;
grant execute on function public.kp_is_marketplace_admin() to authenticated;

create or replace function public.kp_admin_creator_workspace()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_apps jsonb; v_creators jsonb; v_products jsonb; v_stats jsonb;
begin
  if v_actor is null or not private.kp_is_marketplace_admin() then
    raise exception 'marketplace administrator permission required' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',a.id,'user_id',a.applicant_user_id,'display_name',a.display_name,
    'requested_handle','','about',a.bio,'portfolio_url',a.public_link,
    'status',a.status,'submitted_at',a.created_at
  ) order by a.created_at),'[]'::jsonb)
  into v_apps from public.kp_creator_applications a where a.status in ('submitted','under_review');
  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id',m.user_id,'creator_id',c.id,'slug',c.slug,'display_name',c.display_name,
    'status',m.status,'approved_at',m.created_at
  ) order by m.created_at desc),'[]'::jsonb)
  into v_creators from public.kp_creator_members m join public.kp_creators c on c.id=m.creator_id;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',p.id,'creator_id',p.creator_id,'name',p.title,'slug',p.slug,
    'description',p.description,'product_type','physical','currency','KES',
    'base_price_minor',p.price_kes*100,'created_at',p.created_at
  ) order by p.created_at),'[]'::jsonb)
  into v_products from public.kp_products p where p.status='pending_review';
  select jsonb_build_object(
    'members_total',(select count(distinct user_id) from public.kp_creator_members),
    'applications_pending',(select count(*) from public.kp_creator_applications where status in ('submitted','under_review')),
    'creators_active',(select count(*) from public.kp_creator_members where status='active'),
    'creators_suspended',(select count(*) from public.kp_creator_members where status='suspended'),
    'products_total',(select count(*) from public.kp_products),
    'products_draft',(select count(*) from public.kp_products where status='draft'),
    'products_pending_review',(select count(*) from public.kp_products where status='pending_review'),
    'products_published',(select count(*) from public.kp_products where status='published')
  ) into v_stats;
  return jsonb_build_object('applications',v_apps,'creators',v_creators,'products',v_products,'stats',v_stats);
end $$;
revoke all on function public.kp_admin_creator_workspace() from public, anon, authenticated;
grant execute on function public.kp_admin_creator_workspace() to authenticated;

create policy kp_marketplace_product_media_delete
  on storage.objects for delete to authenticated
  using (
    bucket_id='kp-marketplace-product-media'
    and exists (
      select 1
      from public.kp_product_media m
      join public.kp_products p on p.id=m.product_id and p.creator_id=m.creator_id
      where m.storage_path=name
        and p.status in ('draft','rejected')
        and private.kp_is_creator_member(m.creator_id)
    )
  );

create or replace function public.kp_creator_product_media_set_primary(p_media_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_product_id uuid; v_media public.kp_product_media%rowtype; v_product public.kp_products%rowtype;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  -- Lock order is product first, then media. This matches delete/update paths
  -- and avoids deadlocks between concurrent primary-image changes.
  select m.product_id into v_product_id
  from public.kp_product_media m where m.id=p_media_id;
  if not found then raise exception 'media not found' using errcode='P0002'; end if;
  select * into v_product from public.kp_products where id=v_product_id for update;
  if not found then raise exception 'product not found' using errcode='P0002'; end if;
  select * into v_media from public.kp_product_media where id=p_media_id for update;
  if not found or v_media.product_id <> v_product.id then raise exception 'media not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_media.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  if v_product.status not in ('draft','rejected') then raise exception 'product media is locked' using errcode='55000'; end if;
  update public.kp_product_media set is_primary=false where product_id=v_media.product_id;
  update public.kp_product_media set is_primary=true where id=p_media_id;
  return jsonb_build_object('media_id',p_media_id,'is_primary',true);
end $$;
revoke all on function public.kp_creator_product_media_set_primary(uuid) from public, anon, authenticated;
grant execute on function public.kp_creator_product_media_set_primary(uuid) to authenticated;

create or replace function public.kp_creator_product_media_delete(p_media_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_media public.kp_product_media%rowtype; v_product public.kp_products%rowtype;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  -- Keep the same product-before-media lock order as set_primary.
  select m.product_id into v_product_id
  from public.kp_product_media m where m.id=p_media_id;
  if not found then raise exception 'media not found' using errcode='P0002'; end if;
  select * into v_product from public.kp_products where id=v_product_id for update;
  if not found then raise exception 'product not found' using errcode='P0002'; end if;
  select * into v_media from public.kp_product_media where id=p_media_id for update;
  if not found or v_media.product_id <> v_product.id then raise exception 'media not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_media.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  if v_product.status not in ('draft','rejected') then raise exception 'product media is locked' using errcode='55000'; end if;
  delete from public.kp_product_media where id=p_media_id;
  return jsonb_build_object('media_id',p_media_id,'deleted',true,'storage_path',v_media.storage_path);
end $$;
revoke all on function public.kp_creator_product_media_delete(uuid) from public, anon, authenticated;
grant execute on function public.kp_creator_product_media_delete(uuid) to authenticated;

    and exists (
      select 1 from public.kp_creator_members m
      where m.creator_id::text=(storage.foldername(name))[1]
        and m.user_id=(select auth.uid())
        and m.status='active'
        and m.membership_role='owner'
    )
  );

create policy kp_creator_profile_media_delete
  on storage.objects for delete to authenticated
  using (
    bucket_id='kp-creator-profile-media'
    and name ~ '^[0-9a-fA-F-]{36}/(avatar|cover)-[A-Za-z0-9-]+\\.(jpg|png|webp|avif)
create or replace function public.kp_creator_inventory_set(p_variant_id uuid,p_quantity integer,p_reason text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_variant public.kp_product_variants%rowtype;
  v_inventory public.kp_variant_inventory%rowtype; v_delta integer;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  if p_quantity is null or p_quantity<0 then raise exception 'quantity must be a non-negative integer' using errcode='22023'; end if;
  if p_reason is null or char_length(btrim(p_reason))<4 or char_length(p_reason)>500 then
    raise exception 'a reason of 4 to 500 characters is required' using errcode='22023';
  end if;
  select * into v_variant from public.kp_product_variants where id=p_variant_id for update;
  if not found then raise exception 'variant not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_variant.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  insert into public.kp_variant_inventory(variant_id) values(p_variant_id) on conflict(variant_id) do nothing;
  select * into v_inventory from public.kp_variant_inventory where variant_id=p_variant_id for update;
  if p_quantity<v_inventory.quantity_reserved then raise exception 'quantity cannot fall below reserved stock' using errcode='23514'; end if;
  v_delta:=p_quantity-v_inventory.quantity_on_hand;
  if v_delta=0 then return jsonb_build_object('variant_id',p_variant_id,'quantity_on_hand',p_quantity,'unchanged',true); end if;
  update public.kp_variant_inventory set quantity_on_hand=p_quantity,updated_at=now() where variant_id=p_variant_id;
  insert into private.kp_inventory_events(variant_id,event_type,quantity_delta,actor_user_id,reason)
  values(p_variant_id,case when v_delta>0 then 'restock' else 'adjustment' end,v_delta,v_actor,btrim(p_reason));
  insert into private.kp_marketplace_audit(actor_user_id,action,entity_type,entity_id,details)
  values(v_actor,'inventory_adjusted','product_variant',p_variant_id,jsonb_build_object('delta',v_delta,'quantity_on_hand',p_quantity,'reason',btrim(p_reason)));
  return jsonb_build_object('variant_id',p_variant_id,'quantity_on_hand',p_quantity);
end $$;
revoke all on function public.kp_creator_inventory_set(uuid,integer,text) from public, anon, authenticated;
grant execute on function public.kp_creator_inventory_set(uuid,integer,text) to authenticated;

create or replace function public.kp_creator_product_media_register(
  p_product_id uuid,p_storage_path text,p_alt_text text,p_sort_order integer
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_product public.kp_products%rowtype; v_media_id uuid;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  select * into v_product from public.kp_products where id=p_product_id for update;
  if not found then raise exception 'product not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_product.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  if v_product.status not in ('draft','rejected') then raise exception 'product media is locked for review or published' using errcode='55000'; end if;
  if p_storage_path !~ ('^'||v_product.creator_id::text||'/'||p_product_id::text||'/[A-Za-z0-9._-]+$') then
    raise exception 'invalid creator media path' using errcode='22023';
  end if;
  if p_sort_order is null or p_sort_order<0 or length(coalesce(p_alt_text,''))>250 then
    raise exception 'invalid media metadata' using errcode='22023';
  end if;
  insert into public.kp_product_media(product_id,creator_id,storage_path,alt_text,sort_order,is_primary)
  values(p_product_id,v_product.creator_id,p_storage_path,btrim(coalesce(p_alt_text,'')),p_sort_order,
    not exists(select 1 from public.kp_product_media m where m.product_id=p_product_id))
  returning id into v_media_id;
  return jsonb_build_object('media_id',v_media_id,'storage_path',p_storage_path);
end $$;
revoke all on function public.kp_creator_product_media_register(uuid,text,text,integer) from public, anon, authenticated;
grant execute on function public.kp_creator_product_media_register(uuid,text,text,integer) to authenticated;

create or replace function public.kp_is_marketplace_admin()
returns boolean language sql stable security definer set search_path=''
as $$ select private.kp_is_marketplace_admin(); $$;
revoke all on function public.kp_is_marketplace_admin() from public, anon, authenticated;
grant execute on function public.kp_is_marketplace_admin() to authenticated;

create or replace function public.kp_admin_creator_workspace()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_apps jsonb; v_creators jsonb; v_products jsonb; v_stats jsonb;
begin
  if v_actor is null or not private.kp_is_marketplace_admin() then
    raise exception 'marketplace administrator permission required' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',a.id,'user_id',a.applicant_user_id,'display_name',a.display_name,
    'requested_handle','','about',a.bio,'portfolio_url',a.public_link,
    'status',a.status,'submitted_at',a.created_at
  ) order by a.created_at),'[]'::jsonb)
  into v_apps from public.kp_creator_applications a where a.status in ('submitted','under_review');
  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id',m.user_id,'creator_id',c.id,'slug',c.slug,'display_name',c.display_name,
    'status',m.status,'approved_at',m.created_at
  ) order by m.created_at desc),'[]'::jsonb)
  into v_creators from public.kp_creator_members m join public.kp_creators c on c.id=m.creator_id;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',p.id,'creator_id',p.creator_id,'name',p.title,'slug',p.slug,
    'description',p.description,'product_type','physical','currency','KES',
    'base_price_minor',p.price_kes*100,'created_at',p.created_at
  ) order by p.created_at),'[]'::jsonb)
  into v_products from public.kp_products p where p.status='pending_review';
  select jsonb_build_object(
    'members_total',(select count(distinct user_id) from public.kp_creator_members),
    'applications_pending',(select count(*) from public.kp_creator_applications where status in ('submitted','under_review')),
    'creators_active',(select count(*) from public.kp_creator_members where status='active'),
    'creators_suspended',(select count(*) from public.kp_creator_members where status='suspended'),
    'products_total',(select count(*) from public.kp_products),
    'products_draft',(select count(*) from public.kp_products where status='draft'),
    'products_pending_review',(select count(*) from public.kp_products where status='pending_review'),
    'products_published',(select count(*) from public.kp_products where status='published')
  ) into v_stats;
  return jsonb_build_object('applications',v_apps,'creators',v_creators,'products',v_products,'stats',v_stats);
end $$;
revoke all on function public.kp_admin_creator_workspace() from public, anon, authenticated;
grant execute on function public.kp_admin_creator_workspace() to authenticated;

create policy kp_marketplace_product_media_delete
  on storage.objects for delete to authenticated
  using (
    bucket_id='kp-marketplace-product-media'
    and exists (
      select 1
      from public.kp_product_media m
      join public.kp_products p on p.id=m.product_id and p.creator_id=m.creator_id
      where m.storage_path=name
        and p.status in ('draft','rejected')
        and private.kp_is_creator_member(m.creator_id)
    )
  );

create or replace function public.kp_creator_product_media_set_primary(p_media_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_product_id uuid; v_media public.kp_product_media%rowtype; v_product public.kp_products%rowtype;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  -- Lock order is product first, then media. This matches delete/update paths
  -- and avoids deadlocks between concurrent primary-image changes.
  select m.product_id into v_product_id
  from public.kp_product_media m where m.id=p_media_id;
  if not found then raise exception 'media not found' using errcode='P0002'; end if;
  select * into v_product from public.kp_products where id=v_product_id for update;
  if not found then raise exception 'product not found' using errcode='P0002'; end if;
  select * into v_media from public.kp_product_media where id=p_media_id for update;
  if not found or v_media.product_id <> v_product.id then raise exception 'media not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_media.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  if v_product.status not in ('draft','rejected') then raise exception 'product media is locked' using errcode='55000'; end if;
  update public.kp_product_media set is_primary=false where product_id=v_media.product_id;
  update public.kp_product_media set is_primary=true where id=p_media_id;
  return jsonb_build_object('media_id',p_media_id,'is_primary',true);
end $$;
revoke all on function public.kp_creator_product_media_set_primary(uuid) from public, anon, authenticated;
grant execute on function public.kp_creator_product_media_set_primary(uuid) to authenticated;

create or replace function public.kp_creator_product_media_delete(p_media_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_media public.kp_product_media%rowtype; v_product public.kp_products%rowtype;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  -- Keep the same product-before-media lock order as set_primary.
  select m.product_id into v_product_id
  from public.kp_product_media m where m.id=p_media_id;
  if not found then raise exception 'media not found' using errcode='P0002'; end if;
  select * into v_product from public.kp_products where id=v_product_id for update;
  if not found then raise exception 'product not found' using errcode='P0002'; end if;
  select * into v_media from public.kp_product_media where id=p_media_id for update;
  if not found or v_media.product_id <> v_product.id then raise exception 'media not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_media.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  if v_product.status not in ('draft','rejected') then raise exception 'product media is locked' using errcode='55000'; end if;
  delete from public.kp_product_media where id=p_media_id;
  return jsonb_build_object('media_id',p_media_id,'deleted',true,'storage_path',v_media.storage_path);
end $$;
revoke all on function public.kp_creator_product_media_delete(uuid) from public, anon, authenticated;
grant execute on function public.kp_creator_product_media_delete(uuid) to authenticated;

    and exists (
      select 1 from public.kp_creator_members m
      where m.creator_id::text=(storage.foldername(name))[1]
        and m.user_id=(select auth.uid())
        and m.status='active'
        and m.membership_role='owner'
    )
  );

create or replace function public.kp_creator_profile_update(
  p_creator_id uuid,
  p_display_name text,
  p_bio text,
  p_avatar_path text,
  p_cover_path text
) returns jsonb
language plpgsql security definer set search_path=''
as $
declare v_actor uuid:=auth.uid();
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  if length(btrim(coalesce(p_display_name,''))) not between 1 and 80
     or length(coalesce(p_bio,''))>1200 then
    raise exception 'invalid creator profile fields' using errcode='22023';
  end if;
  if p_avatar_path is not null and p_avatar_path !~ ('^'||p_creator_id::text||'/avatar-[A-Za-z0-9-]+\\.(jpg|png|webp|avif)
create or replace function public.kp_creator_inventory_set(p_variant_id uuid,p_quantity integer,p_reason text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_variant public.kp_product_variants%rowtype;
  v_inventory public.kp_variant_inventory%rowtype; v_delta integer;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  if p_quantity is null or p_quantity<0 then raise exception 'quantity must be a non-negative integer' using errcode='22023'; end if;
  if p_reason is null or char_length(btrim(p_reason))<4 or char_length(p_reason)>500 then
    raise exception 'a reason of 4 to 500 characters is required' using errcode='22023';
  end if;
  select * into v_variant from public.kp_product_variants where id=p_variant_id for update;
  if not found then raise exception 'variant not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_variant.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  insert into public.kp_variant_inventory(variant_id) values(p_variant_id) on conflict(variant_id) do nothing;
  select * into v_inventory from public.kp_variant_inventory where variant_id=p_variant_id for update;
  if p_quantity<v_inventory.quantity_reserved then raise exception 'quantity cannot fall below reserved stock' using errcode='23514'; end if;
  v_delta:=p_quantity-v_inventory.quantity_on_hand;
  if v_delta=0 then return jsonb_build_object('variant_id',p_variant_id,'quantity_on_hand',p_quantity,'unchanged',true); end if;
  update public.kp_variant_inventory set quantity_on_hand=p_quantity,updated_at=now() where variant_id=p_variant_id;
  insert into private.kp_inventory_events(variant_id,event_type,quantity_delta,actor_user_id,reason)
  values(p_variant_id,case when v_delta>0 then 'restock' else 'adjustment' end,v_delta,v_actor,btrim(p_reason));
  insert into private.kp_marketplace_audit(actor_user_id,action,entity_type,entity_id,details)
  values(v_actor,'inventory_adjusted','product_variant',p_variant_id,jsonb_build_object('delta',v_delta,'quantity_on_hand',p_quantity,'reason',btrim(p_reason)));
  return jsonb_build_object('variant_id',p_variant_id,'quantity_on_hand',p_quantity);
end $$;
revoke all on function public.kp_creator_inventory_set(uuid,integer,text) from public, anon, authenticated;
grant execute on function public.kp_creator_inventory_set(uuid,integer,text) to authenticated;

create or replace function public.kp_creator_product_media_register(
  p_product_id uuid,p_storage_path text,p_alt_text text,p_sort_order integer
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_product public.kp_products%rowtype; v_media_id uuid;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  select * into v_product from public.kp_products where id=p_product_id for update;
  if not found then raise exception 'product not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_product.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  if v_product.status not in ('draft','rejected') then raise exception 'product media is locked for review or published' using errcode='55000'; end if;
  if p_storage_path !~ ('^'||v_product.creator_id::text||'/'||p_product_id::text||'/[A-Za-z0-9._-]+$') then
    raise exception 'invalid creator media path' using errcode='22023';
  end if;
  if p_sort_order is null or p_sort_order<0 or length(coalesce(p_alt_text,''))>250 then
    raise exception 'invalid media metadata' using errcode='22023';
  end if;
  insert into public.kp_product_media(product_id,creator_id,storage_path,alt_text,sort_order,is_primary)
  values(p_product_id,v_product.creator_id,p_storage_path,btrim(coalesce(p_alt_text,'')),p_sort_order,
    not exists(select 1 from public.kp_product_media m where m.product_id=p_product_id))
  returning id into v_media_id;
  return jsonb_build_object('media_id',v_media_id,'storage_path',p_storage_path);
end $$;
revoke all on function public.kp_creator_product_media_register(uuid,text,text,integer) from public, anon, authenticated;
grant execute on function public.kp_creator_product_media_register(uuid,text,text,integer) to authenticated;

create or replace function public.kp_is_marketplace_admin()
returns boolean language sql stable security definer set search_path=''
as $$ select private.kp_is_marketplace_admin(); $$;
revoke all on function public.kp_is_marketplace_admin() from public, anon, authenticated;
grant execute on function public.kp_is_marketplace_admin() to authenticated;

create or replace function public.kp_admin_creator_workspace()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_apps jsonb; v_creators jsonb; v_products jsonb; v_stats jsonb;
begin
  if v_actor is null or not private.kp_is_marketplace_admin() then
    raise exception 'marketplace administrator permission required' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',a.id,'user_id',a.applicant_user_id,'display_name',a.display_name,
    'requested_handle','','about',a.bio,'portfolio_url',a.public_link,
    'status',a.status,'submitted_at',a.created_at
  ) order by a.created_at),'[]'::jsonb)
  into v_apps from public.kp_creator_applications a where a.status in ('submitted','under_review');
  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id',m.user_id,'creator_id',c.id,'slug',c.slug,'display_name',c.display_name,
    'status',m.status,'approved_at',m.created_at
  ) order by m.created_at desc),'[]'::jsonb)
  into v_creators from public.kp_creator_members m join public.kp_creators c on c.id=m.creator_id;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',p.id,'creator_id',p.creator_id,'name',p.title,'slug',p.slug,
    'description',p.description,'product_type','physical','currency','KES',
    'base_price_minor',p.price_kes*100,'created_at',p.created_at
  ) order by p.created_at),'[]'::jsonb)
  into v_products from public.kp_products p where p.status='pending_review';
  select jsonb_build_object(
    'members_total',(select count(distinct user_id) from public.kp_creator_members),
    'applications_pending',(select count(*) from public.kp_creator_applications where status in ('submitted','under_review')),
    'creators_active',(select count(*) from public.kp_creator_members where status='active'),
    'creators_suspended',(select count(*) from public.kp_creator_members where status='suspended'),
    'products_total',(select count(*) from public.kp_products),
    'products_draft',(select count(*) from public.kp_products where status='draft'),
    'products_pending_review',(select count(*) from public.kp_products where status='pending_review'),
    'products_published',(select count(*) from public.kp_products where status='published')
  ) into v_stats;
  return jsonb_build_object('applications',v_apps,'creators',v_creators,'products',v_products,'stats',v_stats);
end $$;
revoke all on function public.kp_admin_creator_workspace() from public, anon, authenticated;
grant execute on function public.kp_admin_creator_workspace() to authenticated;

create policy kp_marketplace_product_media_delete
  on storage.objects for delete to authenticated
  using (
    bucket_id='kp-marketplace-product-media'
    and exists (
      select 1
      from public.kp_product_media m
      join public.kp_products p on p.id=m.product_id and p.creator_id=m.creator_id
      where m.storage_path=name
        and p.status in ('draft','rejected')
        and private.kp_is_creator_member(m.creator_id)
    )
  );

create or replace function public.kp_creator_product_media_set_primary(p_media_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_product_id uuid; v_media public.kp_product_media%rowtype; v_product public.kp_products%rowtype;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  -- Lock order is product first, then media. This matches delete/update paths
  -- and avoids deadlocks between concurrent primary-image changes.
  select m.product_id into v_product_id
  from public.kp_product_media m where m.id=p_media_id;
  if not found then raise exception 'media not found' using errcode='P0002'; end if;
  select * into v_product from public.kp_products where id=v_product_id for update;
  if not found then raise exception 'product not found' using errcode='P0002'; end if;
  select * into v_media from public.kp_product_media where id=p_media_id for update;
  if not found or v_media.product_id <> v_product.id then raise exception 'media not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_media.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  if v_product.status not in ('draft','rejected') then raise exception 'product media is locked' using errcode='55000'; end if;
  update public.kp_product_media set is_primary=false where product_id=v_media.product_id;
  update public.kp_product_media set is_primary=true where id=p_media_id;
  return jsonb_build_object('media_id',p_media_id,'is_primary',true);
end $$;
revoke all on function public.kp_creator_product_media_set_primary(uuid) from public, anon, authenticated;
grant execute on function public.kp_creator_product_media_set_primary(uuid) to authenticated;

create or replace function public.kp_creator_product_media_delete(p_media_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_media public.kp_product_media%rowtype; v_product public.kp_products%rowtype;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  -- Keep the same product-before-media lock order as set_primary.
  select m.product_id into v_product_id
  from public.kp_product_media m where m.id=p_media_id;
  if not found then raise exception 'media not found' using errcode='P0002'; end if;
  select * into v_product from public.kp_products where id=v_product_id for update;
  if not found then raise exception 'product not found' using errcode='P0002'; end if;
  select * into v_media from public.kp_product_media where id=p_media_id for update;
  if not found or v_media.product_id <> v_product.id then raise exception 'media not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_media.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  if v_product.status not in ('draft','rejected') then raise exception 'product media is locked' using errcode='55000'; end if;
  delete from public.kp_product_media where id=p_media_id;
  return jsonb_build_object('media_id',p_media_id,'deleted',true,'storage_path',v_media.storage_path);
end $$;
revoke all on function public.kp_creator_product_media_delete(uuid) from public, anon, authenticated;
grant execute on function public.kp_creator_product_media_delete(uuid) to authenticated;
) then
    raise exception 'invalid avatar storage path' using errcode='22023';
  end if;
  if p_cover_path is not null and p_cover_path !~ ('^'||p_creator_id::text||'/cover-[A-Za-z0-9-]+\\.(jpg|png|webp|avif)
create or replace function public.kp_creator_inventory_set(p_variant_id uuid,p_quantity integer,p_reason text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_variant public.kp_product_variants%rowtype;
  v_inventory public.kp_variant_inventory%rowtype; v_delta integer;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  if p_quantity is null or p_quantity<0 then raise exception 'quantity must be a non-negative integer' using errcode='22023'; end if;
  if p_reason is null or char_length(btrim(p_reason))<4 or char_length(p_reason)>500 then
    raise exception 'a reason of 4 to 500 characters is required' using errcode='22023';
  end if;
  select * into v_variant from public.kp_product_variants where id=p_variant_id for update;
  if not found then raise exception 'variant not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_variant.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  insert into public.kp_variant_inventory(variant_id) values(p_variant_id) on conflict(variant_id) do nothing;
  select * into v_inventory from public.kp_variant_inventory where variant_id=p_variant_id for update;
  if p_quantity<v_inventory.quantity_reserved then raise exception 'quantity cannot fall below reserved stock' using errcode='23514'; end if;
  v_delta:=p_quantity-v_inventory.quantity_on_hand;
  if v_delta=0 then return jsonb_build_object('variant_id',p_variant_id,'quantity_on_hand',p_quantity,'unchanged',true); end if;
  update public.kp_variant_inventory set quantity_on_hand=p_quantity,updated_at=now() where variant_id=p_variant_id;
  insert into private.kp_inventory_events(variant_id,event_type,quantity_delta,actor_user_id,reason)
  values(p_variant_id,case when v_delta>0 then 'restock' else 'adjustment' end,v_delta,v_actor,btrim(p_reason));
  insert into private.kp_marketplace_audit(actor_user_id,action,entity_type,entity_id,details)
  values(v_actor,'inventory_adjusted','product_variant',p_variant_id,jsonb_build_object('delta',v_delta,'quantity_on_hand',p_quantity,'reason',btrim(p_reason)));
  return jsonb_build_object('variant_id',p_variant_id,'quantity_on_hand',p_quantity);
end $$;
revoke all on function public.kp_creator_inventory_set(uuid,integer,text) from public, anon, authenticated;
grant execute on function public.kp_creator_inventory_set(uuid,integer,text) to authenticated;

create or replace function public.kp_creator_product_media_register(
  p_product_id uuid,p_storage_path text,p_alt_text text,p_sort_order integer
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_product public.kp_products%rowtype; v_media_id uuid;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  select * into v_product from public.kp_products where id=p_product_id for update;
  if not found then raise exception 'product not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_product.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  if v_product.status not in ('draft','rejected') then raise exception 'product media is locked for review or published' using errcode='55000'; end if;
  if p_storage_path !~ ('^'||v_product.creator_id::text||'/'||p_product_id::text||'/[A-Za-z0-9._-]+$') then
    raise exception 'invalid creator media path' using errcode='22023';
  end if;
  if p_sort_order is null or p_sort_order<0 or length(coalesce(p_alt_text,''))>250 then
    raise exception 'invalid media metadata' using errcode='22023';
  end if;
  insert into public.kp_product_media(product_id,creator_id,storage_path,alt_text,sort_order,is_primary)
  values(p_product_id,v_product.creator_id,p_storage_path,btrim(coalesce(p_alt_text,'')),p_sort_order,
    not exists(select 1 from public.kp_product_media m where m.product_id=p_product_id))
  returning id into v_media_id;
  return jsonb_build_object('media_id',v_media_id,'storage_path',p_storage_path);
end $$;
revoke all on function public.kp_creator_product_media_register(uuid,text,text,integer) from public, anon, authenticated;
grant execute on function public.kp_creator_product_media_register(uuid,text,text,integer) to authenticated;

create or replace function public.kp_is_marketplace_admin()
returns boolean language sql stable security definer set search_path=''
as $$ select private.kp_is_marketplace_admin(); $$;
revoke all on function public.kp_is_marketplace_admin() from public, anon, authenticated;
grant execute on function public.kp_is_marketplace_admin() to authenticated;

create or replace function public.kp_admin_creator_workspace()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_apps jsonb; v_creators jsonb; v_products jsonb; v_stats jsonb;
begin
  if v_actor is null or not private.kp_is_marketplace_admin() then
    raise exception 'marketplace administrator permission required' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',a.id,'user_id',a.applicant_user_id,'display_name',a.display_name,
    'requested_handle','','about',a.bio,'portfolio_url',a.public_link,
    'status',a.status,'submitted_at',a.created_at
  ) order by a.created_at),'[]'::jsonb)
  into v_apps from public.kp_creator_applications a where a.status in ('submitted','under_review');
  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id',m.user_id,'creator_id',c.id,'slug',c.slug,'display_name',c.display_name,
    'status',m.status,'approved_at',m.created_at
  ) order by m.created_at desc),'[]'::jsonb)
  into v_creators from public.kp_creator_members m join public.kp_creators c on c.id=m.creator_id;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',p.id,'creator_id',p.creator_id,'name',p.title,'slug',p.slug,
    'description',p.description,'product_type','physical','currency','KES',
    'base_price_minor',p.price_kes*100,'created_at',p.created_at
  ) order by p.created_at),'[]'::jsonb)
  into v_products from public.kp_products p where p.status='pending_review';
  select jsonb_build_object(
    'members_total',(select count(distinct user_id) from public.kp_creator_members),
    'applications_pending',(select count(*) from public.kp_creator_applications where status in ('submitted','under_review')),
    'creators_active',(select count(*) from public.kp_creator_members where status='active'),
    'creators_suspended',(select count(*) from public.kp_creator_members where status='suspended'),
    'products_total',(select count(*) from public.kp_products),
    'products_draft',(select count(*) from public.kp_products where status='draft'),
    'products_pending_review',(select count(*) from public.kp_products where status='pending_review'),
    'products_published',(select count(*) from public.kp_products where status='published')
  ) into v_stats;
  return jsonb_build_object('applications',v_apps,'creators',v_creators,'products',v_products,'stats',v_stats);
end $$;
revoke all on function public.kp_admin_creator_workspace() from public, anon, authenticated;
grant execute on function public.kp_admin_creator_workspace() to authenticated;

create policy kp_marketplace_product_media_delete
  on storage.objects for delete to authenticated
  using (
    bucket_id='kp-marketplace-product-media'
    and exists (
      select 1
      from public.kp_product_media m
      join public.kp_products p on p.id=m.product_id and p.creator_id=m.creator_id
      where m.storage_path=name
        and p.status in ('draft','rejected')
        and private.kp_is_creator_member(m.creator_id)
    )
  );

create or replace function public.kp_creator_product_media_set_primary(p_media_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_product_id uuid; v_media public.kp_product_media%rowtype; v_product public.kp_products%rowtype;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  -- Lock order is product first, then media. This matches delete/update paths
  -- and avoids deadlocks between concurrent primary-image changes.
  select m.product_id into v_product_id
  from public.kp_product_media m where m.id=p_media_id;
  if not found then raise exception 'media not found' using errcode='P0002'; end if;
  select * into v_product from public.kp_products where id=v_product_id for update;
  if not found then raise exception 'product not found' using errcode='P0002'; end if;
  select * into v_media from public.kp_product_media where id=p_media_id for update;
  if not found or v_media.product_id <> v_product.id then raise exception 'media not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_media.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  if v_product.status not in ('draft','rejected') then raise exception 'product media is locked' using errcode='55000'; end if;
  update public.kp_product_media set is_primary=false where product_id=v_media.product_id;
  update public.kp_product_media set is_primary=true where id=p_media_id;
  return jsonb_build_object('media_id',p_media_id,'is_primary',true);
end $$;
revoke all on function public.kp_creator_product_media_set_primary(uuid) from public, anon, authenticated;
grant execute on function public.kp_creator_product_media_set_primary(uuid) to authenticated;

create or replace function public.kp_creator_product_media_delete(p_media_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_media public.kp_product_media%rowtype; v_product public.kp_products%rowtype;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  -- Keep the same product-before-media lock order as set_primary.
  select m.product_id into v_product_id
  from public.kp_product_media m where m.id=p_media_id;
  if not found then raise exception 'media not found' using errcode='P0002'; end if;
  select * into v_product from public.kp_products where id=v_product_id for update;
  if not found then raise exception 'product not found' using errcode='P0002'; end if;
  select * into v_media from public.kp_product_media where id=p_media_id for update;
  if not found or v_media.product_id <> v_product.id then raise exception 'media not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_media.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  if v_product.status not in ('draft','rejected') then raise exception 'product media is locked' using errcode='55000'; end if;
  delete from public.kp_product_media where id=p_media_id;
  return jsonb_build_object('media_id',p_media_id,'deleted',true,'storage_path',v_media.storage_path);
end $$;
revoke all on function public.kp_creator_product_media_delete(uuid) from public, anon, authenticated;
grant execute on function public.kp_creator_product_media_delete(uuid) to authenticated;
) then
    raise exception 'invalid cover storage path' using errcode='22023';
  end if;
  if not exists (
    select 1 from public.kp_creator_members m
    where m.creator_id=p_creator_id and m.user_id=v_actor
      and m.status='active' and m.membership_role='owner'
  ) then
    raise exception 'active creator owner membership required' using errcode='42501';
  end if;
  update public.kp_creators
  set display_name=btrim(p_display_name),bio=btrim(coalesce(p_bio,'')),
      avatar_path=p_avatar_path,cover_path=p_cover_path,updated_at=now()
  where id=p_creator_id;
  if not found then raise exception 'creator not found' using errcode='P0002'; end if;
  return jsonb_build_object('creator_id',p_creator_id,'updated',true);
end $;

revoke all on function public.kp_creator_profile_update(uuid,text,text,text,text) from public, anon, authenticated;
grant execute on function public.kp_creator_profile_update(uuid,text,text,text,text) to authenticated;

-- Absolute stock-setting API: serialize the read/modify/write under row locks.
create or replace function public.kp_creator_inventory_set(p_variant_id uuid,p_quantity integer,p_reason text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_variant public.kp_product_variants%rowtype;
  v_inventory public.kp_variant_inventory%rowtype; v_delta integer;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  if p_quantity is null or p_quantity<0 then raise exception 'quantity must be a non-negative integer' using errcode='22023'; end if;
  if p_reason is null or char_length(btrim(p_reason))<4 or char_length(p_reason)>500 then
    raise exception 'a reason of 4 to 500 characters is required' using errcode='22023';
  end if;
  select * into v_variant from public.kp_product_variants where id=p_variant_id for update;
  if not found then raise exception 'variant not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_variant.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  insert into public.kp_variant_inventory(variant_id) values(p_variant_id) on conflict(variant_id) do nothing;
  select * into v_inventory from public.kp_variant_inventory where variant_id=p_variant_id for update;
  if p_quantity<v_inventory.quantity_reserved then raise exception 'quantity cannot fall below reserved stock' using errcode='23514'; end if;
  v_delta:=p_quantity-v_inventory.quantity_on_hand;
  if v_delta=0 then return jsonb_build_object('variant_id',p_variant_id,'quantity_on_hand',p_quantity,'unchanged',true); end if;
  update public.kp_variant_inventory set quantity_on_hand=p_quantity,updated_at=now() where variant_id=p_variant_id;
  insert into private.kp_inventory_events(variant_id,event_type,quantity_delta,actor_user_id,reason)
  values(p_variant_id,case when v_delta>0 then 'restock' else 'adjustment' end,v_delta,v_actor,btrim(p_reason));
  insert into private.kp_marketplace_audit(actor_user_id,action,entity_type,entity_id,details)
  values(v_actor,'inventory_adjusted','product_variant',p_variant_id,jsonb_build_object('delta',v_delta,'quantity_on_hand',p_quantity,'reason',btrim(p_reason)));
  return jsonb_build_object('variant_id',p_variant_id,'quantity_on_hand',p_quantity);
end $$;
revoke all on function public.kp_creator_inventory_set(uuid,integer,text) from public, anon, authenticated;
grant execute on function public.kp_creator_inventory_set(uuid,integer,text) to authenticated;

create or replace function public.kp_creator_product_media_register(
  p_product_id uuid,p_storage_path text,p_alt_text text,p_sort_order integer
) returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_product public.kp_products%rowtype; v_media_id uuid;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  select * into v_product from public.kp_products where id=p_product_id for update;
  if not found then raise exception 'product not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_product.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  if v_product.status not in ('draft','rejected') then raise exception 'product media is locked for review or published' using errcode='55000'; end if;
  if p_storage_path !~ ('^'||v_product.creator_id::text||'/'||p_product_id::text||'/[A-Za-z0-9._-]+$') then
    raise exception 'invalid creator media path' using errcode='22023';
  end if;
  if p_sort_order is null or p_sort_order<0 or length(coalesce(p_alt_text,''))>250 then
    raise exception 'invalid media metadata' using errcode='22023';
  end if;
  insert into public.kp_product_media(product_id,creator_id,storage_path,alt_text,sort_order,is_primary)
  values(p_product_id,v_product.creator_id,p_storage_path,btrim(coalesce(p_alt_text,'')),p_sort_order,
    not exists(select 1 from public.kp_product_media m where m.product_id=p_product_id))
  returning id into v_media_id;
  return jsonb_build_object('media_id',v_media_id,'storage_path',p_storage_path);
end $$;
revoke all on function public.kp_creator_product_media_register(uuid,text,text,integer) from public, anon, authenticated;
grant execute on function public.kp_creator_product_media_register(uuid,text,text,integer) to authenticated;

create or replace function public.kp_is_marketplace_admin()
returns boolean language sql stable security definer set search_path=''
as $$ select private.kp_is_marketplace_admin(); $$;
revoke all on function public.kp_is_marketplace_admin() from public, anon, authenticated;
grant execute on function public.kp_is_marketplace_admin() to authenticated;

create or replace function public.kp_admin_creator_workspace()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_apps jsonb; v_creators jsonb; v_products jsonb; v_stats jsonb;
begin
  if v_actor is null or not private.kp_is_marketplace_admin() then
    raise exception 'marketplace administrator permission required' using errcode='42501';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',a.id,'user_id',a.applicant_user_id,'display_name',a.display_name,
    'requested_handle','','about',a.bio,'portfolio_url',a.public_link,
    'status',a.status,'submitted_at',a.created_at
  ) order by a.created_at),'[]'::jsonb)
  into v_apps from public.kp_creator_applications a where a.status in ('submitted','under_review');
  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id',m.user_id,'creator_id',c.id,'slug',c.slug,'display_name',c.display_name,
    'status',m.status,'approved_at',m.created_at
  ) order by m.created_at desc),'[]'::jsonb)
  into v_creators from public.kp_creator_members m join public.kp_creators c on c.id=m.creator_id;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',p.id,'creator_id',p.creator_id,'name',p.title,'slug',p.slug,
    'description',p.description,'product_type','physical','currency','KES',
    'base_price_minor',p.price_kes*100,'created_at',p.created_at
  ) order by p.created_at),'[]'::jsonb)
  into v_products from public.kp_products p where p.status='pending_review';
  select jsonb_build_object(
    'members_total',(select count(distinct user_id) from public.kp_creator_members),
    'applications_pending',(select count(*) from public.kp_creator_applications where status in ('submitted','under_review')),
    'creators_active',(select count(*) from public.kp_creator_members where status='active'),
    'creators_suspended',(select count(*) from public.kp_creator_members where status='suspended'),
    'products_total',(select count(*) from public.kp_products),
    'products_draft',(select count(*) from public.kp_products where status='draft'),
    'products_pending_review',(select count(*) from public.kp_products where status='pending_review'),
    'products_published',(select count(*) from public.kp_products where status='published')
  ) into v_stats;
  return jsonb_build_object('applications',v_apps,'creators',v_creators,'products',v_products,'stats',v_stats);
end $$;
revoke all on function public.kp_admin_creator_workspace() from public, anon, authenticated;
grant execute on function public.kp_admin_creator_workspace() to authenticated;

create policy kp_marketplace_product_media_delete
  on storage.objects for delete to authenticated
  using (
    bucket_id='kp-marketplace-product-media'
    and exists (
      select 1
      from public.kp_product_media m
      join public.kp_products p on p.id=m.product_id and p.creator_id=m.creator_id
      where m.storage_path=name
        and p.status in ('draft','rejected')
        and private.kp_is_creator_member(m.creator_id)
    )
  );

create or replace function public.kp_creator_product_media_set_primary(p_media_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_product_id uuid; v_media public.kp_product_media%rowtype; v_product public.kp_products%rowtype;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  -- Lock order is product first, then media. This matches delete/update paths
  -- and avoids deadlocks between concurrent primary-image changes.
  select m.product_id into v_product_id
  from public.kp_product_media m where m.id=p_media_id;
  if not found then raise exception 'media not found' using errcode='P0002'; end if;
  select * into v_product from public.kp_products where id=v_product_id for update;
  if not found then raise exception 'product not found' using errcode='P0002'; end if;
  select * into v_media from public.kp_product_media where id=p_media_id for update;
  if not found or v_media.product_id <> v_product.id then raise exception 'media not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_media.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  if v_product.status not in ('draft','rejected') then raise exception 'product media is locked' using errcode='55000'; end if;
  update public.kp_product_media set is_primary=false where product_id=v_media.product_id;
  update public.kp_product_media set is_primary=true where id=p_media_id;
  return jsonb_build_object('media_id',p_media_id,'is_primary',true);
end $$;
revoke all on function public.kp_creator_product_media_set_primary(uuid) from public, anon, authenticated;
grant execute on function public.kp_creator_product_media_set_primary(uuid) to authenticated;

create or replace function public.kp_creator_product_media_delete(p_media_id uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_actor uuid:=auth.uid(); v_media public.kp_product_media%rowtype; v_product public.kp_products%rowtype;
begin
  if v_actor is null then raise exception 'authentication required' using errcode='28000'; end if;
  -- Keep the same product-before-media lock order as set_primary.
  select m.product_id into v_product_id
  from public.kp_product_media m where m.id=p_media_id;
  if not found then raise exception 'media not found' using errcode='P0002'; end if;
  select * into v_product from public.kp_products where id=v_product_id for update;
  if not found then raise exception 'product not found' using errcode='P0002'; end if;
  select * into v_media from public.kp_product_media where id=p_media_id for update;
  if not found or v_media.product_id <> v_product.id then raise exception 'media not found' using errcode='P0002'; end if;
  if not private.kp_is_creator_member(v_media.creator_id) then raise exception 'creator membership required' using errcode='42501'; end if;
  if v_product.status not in ('draft','rejected') then raise exception 'product media is locked' using errcode='55000'; end if;
  delete from public.kp_product_media where id=p_media_id;
  return jsonb_build_object('media_id',p_media_id,'deleted',true,'storage_path',v_media.storage_path);
end $$;
revoke all on function public.kp_creator_product_media_delete(uuid) from public, anon, authenticated;
grant execute on function public.kp_creator_product_media_delete(uuid) to authenticated;
