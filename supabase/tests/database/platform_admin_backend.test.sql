begin;
select plan(19);

select has_function('public', 'admin_list_members', array['text','integer','integer'], 'admin member directory RPC exists');
select has_function('public', 'admin_platform_statistics', array[]::text[], 'admin statistics RPC exists');
select has_table('public', 'user_notifications', 'private in-app notification inbox exists');
select ok((select relrowsecurity from pg_class where oid = 'public.user_notifications'::regclass), 'notification inbox enforces RLS');
select ok(has_table_privilege('authenticated', 'public.user_notifications', 'SELECT'), 'authenticated users can read through own-row policy');
select ok(not has_table_privilege('authenticated', 'public.user_notifications', 'INSERT'), 'clients cannot forge notifications');
select ok(not has_table_privilege('anon', 'public.user_notifications', 'SELECT'), 'anonymous visitors cannot read notifications');
select ok(has_function_privilege('authenticated', 'public.admin_list_members(text,integer,integer)', 'EXECUTE'), 'authenticated sessions can invoke guarded member directory');
select ok(has_function_privilege('authenticated', 'public.admin_platform_statistics()', 'EXECUTE'), 'authenticated sessions can invoke guarded platform statistics');
select ok(not has_function_privilege('anon', 'public.admin_list_members(text,integer,integer)', 'EXECUTE'), 'anonymous visitors cannot invoke member directory');
select ok(not has_function_privilege('anon', 'public.admin_platform_statistics()', 'EXECUTE'), 'anonymous visitors cannot invoke platform statistics');
select ok(has_function_privilege('authenticated', 'public.mark_notification_read(bigint)', 'EXECUTE'), 'authenticated users can mark their own notifications read');
select ok(not has_function_privilege('anon', 'public.mark_notification_read(bigint)', 'EXECUTE'), 'anonymous visitors cannot mark notifications read');
select ok(exists (select 1 from pg_trigger where tgname = 'platform_admin_audit_notify_creator' and not tgisinternal), 'audited creator actions generate in-app notification events');

-- Set a real JWT subject before assuming the authenticated role. This ensures
-- the negative assertions exercise an authenticated non-admin, not auth.uid() = NULL.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000099', true);
set local role authenticated;
select throws_ok(
  $query$select * from public.admin_list_members(null, 50, 0)$query$,
  '42501', 'platform administrator access required',
  'authenticated non-admin users cannot enumerate members'
);
select throws_ok(
  $query$select public.admin_platform_statistics()$query$,
  '42501', 'platform administrator access required',
  'authenticated non-admin users cannot read platform statistics'
);
select throws_ok(
  $query$select public.mark_notification_read(999999999)$query$,
  'P0002', 'notification not found',
  'authenticated users cannot update notifications that do not belong to them'
);
reset role;
select set_config('request.jwt.claim.sub', '', true);

select ok(not has_table_privilege('authenticated', 'auth.users', 'SELECT'), 'member email directory is not exposed through direct auth table access');
select ok(not has_table_privilege('anon', 'public.platform_admin_audit_log', 'SELECT'), 'anonymous visitors cannot read platform audit history');

select * from finish();
rollback;
