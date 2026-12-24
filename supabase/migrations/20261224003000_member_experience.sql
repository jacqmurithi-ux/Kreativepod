-- Member-facing account tools: profile settings and a private saved-products list.
-- Saved items are not orders, carts, payments or purchase commitments.

create table public.member_saved_products (
  user_id uuid not null references auth.users (id) on delete cascade,
  product_id uuid not null references public.products (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, product_id)
);
create index member_saved_products_user_created_idx
  on public.member_saved_products (user_id, created_at desc);

alter table public.member_saved_products enable row level security;
revoke all on public.member_saved_products from anon, authenticated;
grant select, insert, delete on public.member_saved_products to authenticated;

create policy member_saved_products_read_own
  on public.member_saved_products for select to authenticated
  using (user_id = (select auth.uid()));

create policy member_saved_products_save_visible_products
  on public.member_saved_products for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and exists (
      select 1 from public.products p
      where p.id = product_id
        and p.status = 'published'
        and (select private.is_active_creator(p.creator_id))
    )
  );

create policy member_saved_products_remove_own
  on public.member_saved_products for delete to authenticated
  using (user_id = (select auth.uid()));

comment on table public.member_saved_products is
  'Private member bookmarks for published marketplace products; not a cart or order.';
