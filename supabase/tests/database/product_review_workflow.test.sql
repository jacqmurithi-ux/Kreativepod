-- Security contract tests for creator product review and publishing.
begin;
select plan(10);

select ok((select relrowsecurity from pg_class where oid='public.product_review_events'::regclass),
  'review history has row-level security enabled');
select ok(has_table_privilege('authenticated', 'public.product_review_events', 'select'),
  'authenticated role has review-history read grant for RLS-scoped admins');
select ok(not has_table_privilege('authenticated', 'public.product_review_events', 'insert,update,delete'),
  'clients cannot mutate review history directly');
select ok(not has_table_privilege('anon', 'public.product_review_events', 'select,insert,update,delete'),
  'anonymous visitors cannot access review history');
select ok(has_function_privilege('authenticated', 'public.submit_product_for_review(uuid)', 'execute'),
  'authenticated creators can call the submission RPC');
select ok(not has_function_privilege('anon', 'public.submit_product_for_review(uuid)', 'execute'),
  'anonymous visitors cannot submit products');
select ok(has_function_privilege('authenticated', 'public.admin_review_product(uuid,boolean,text)', 'execute'),
  'authenticated sessions can invoke the admin RPC, which enforces platform-admin identity internally');
select ok(not has_function_privilege('anon', 'public.admin_review_product(uuid,boolean,text)', 'execute'),
  'anonymous visitors cannot invoke the admin review RPC');
select ok((
  select position('draft' in pg_get_expr(polqual, polrelid)) > 0
    and position('rejected' in pg_get_expr(polqual, polrelid)) > 0
    and position('pending_review' in pg_get_expr(polqual, polrelid)) = 0
  from pg_policy where polrelid='public.products'::regclass and polname='products_creator_update'
), 'creator product updates are restricted to draft and rejected products, not pending review');

select ok((
  select position('draft' in pg_get_expr(polwithcheck, polrelid)) > 0
    and position('pending_review' in pg_get_expr(polwithcheck, polrelid)) = 0
  from pg_policy where polrelid='public.products'::regclass and polname='products_creator_insert'
), 'creators can only insert draft products; direct insertion into the review queue is blocked');

select * from finish();
rollback;
