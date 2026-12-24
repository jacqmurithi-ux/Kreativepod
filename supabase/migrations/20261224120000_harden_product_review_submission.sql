-- Close the remaining creator-insert path into the review queue and
-- preserve complete rejection feedback within the notifications column limit.
drop policy products_creator_insert on public.products;
create policy products_creator_insert
  on public.products for insert to authenticated
  with check (
    (select auth.uid()) = creator_id
    and (select private.is_active_creator(creator_id))
    and status = 'draft'
    and is_featured = false
  );

alter table public.user_notifications
  drop constraint user_notifications_body_check;
alter table public.user_notifications
  add constraint user_notifications_body_check
  check (char_length(body) between 1 and 1500);
