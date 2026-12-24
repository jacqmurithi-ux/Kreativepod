-- Exercise successful platform-admin workflows and their audit/notification side effects.
begin;
select plan(11);
insert into auth.users (
  id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at
) values
  ('30000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'admin@example.test', '', now(), '{"provider":"email","providers":["email"]}'::jsonb, '{"display_name":"Platform Admin"}'::jsonb, now(), now()),
  ('30000000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'approve@example.test', '', now(), '{"provider":"email","providers":["email"]}'::jsonb, '{"display_name":"Approved Creator"}'::jsonb, now(), now()),
  ('30000000-0000-0000-0000-000000000003', 'authenticated', 'authenticated', 'reject@example.test', '', now(), '{"provider":"email","providers":["email"]}'::jsonb, '{"display_name":"Rejected Applicant"}'::jsonb, now(), now()),
  ('30000000-0000-0000-0000-000000000004', 'authenticated', 'authenticated', 'suspend@example.test', '', now(), '{"provider":"email","providers":["email"]}'::jsonb, '{"display_name":"Suspended Creator"}'::jsonb, now(), now()),
  ('30000000-0000-0000-0000-000000000005', 'authenticated', 'authenticated', 'reactivate@example.test', '', now(), '{"provider":"email","providers":["email"]}'::jsonb, '{"display_name":"Returning Creator"}'::jsonb, now(), now())
on conflict (id) do nothing;
insert into public.platform_admins (user_id) values ('30000000-0000-0000-0000-000000000001') on conflict do nothing;
insert into public.creator_applications (id, user_id, display_name, requested_handle, about, status)
values
  ('40000000-0000-0000-0000-000000000001', '30000000-0000-0000-0000-000000000002', 'Approved Creator', 'approved-creator', 'A creator profile with enough detail for approval.', 'pending'),
  ('40000000-0000-0000-0000-000000000002', '30000000-0000-0000-0000-000000000003', 'Rejected Applicant', 'rejected-applicant', 'An application with enough detail for review and rejection.', 'pending')
on conflict (id) do nothing;
insert into public.creator_memberships (user_id, status)
values
  ('30000000-0000-0000-0000-000000000004', 'active'),
  ('30000000-0000-0000-0000-000000000005', 'suspended')
on conflict (user_id) do update set status = excluded.status;

select set_config('request.jwt.claim.sub', '30000000-0000-0000-0000-000000000001', true);
select set_config('request.jwt.claims', '{"sub":"30000000-0000-0000-0000-000000000001","role":"authenticated"}', true);
set local role authenticated;
select lives_ok($query$select public.approve_creator_application('40000000-0000-0000-0000-000000000001', 'approved-creator')$query$, 'a real platform admin can approve a pending creator application');
select is((select status from public.creator_applications where id = '40000000-0000-0000-0000-000000000001'), 'approved', 'approval updates the application status');
select ok(
  exists (select 1 from public.creator_memberships where user_id = '30000000-0000-0000-0000-000000000002' and status = 'active')
  and exists (select 1 from public.creator_profiles where user_id = '30000000-0000-0000-0000-000000000002' and slug = 'approved-creator'),
  'approval provisions active membership and creator profile'
);
select is((select count(*)::integer from public.platform_admin_audit_log where target_record_id = '40000000-0000-0000-0000-000000000001' and action = 'creator_application_approved'), 1, 'approval writes one audit event');
reset role;
select is((select count(*)::integer from public.user_notifications where user_id = '30000000-0000-0000-0000-000000000002' and event_type = 'creator_application_approved'), 1, 'approval notifies the applicant');
set local role authenticated;
select lives_ok($query$select public.suspend_creator_membership('30000000-0000-0000-0000-000000000004')$query$, 'a real platform admin can suspend a creator');
reset role;
select ok(
  exists (select 1 from public.creator_memberships where user_id = '30000000-0000-0000-0000-000000000004' and status = 'suspended')
  and exists (select 1 from public.user_notifications where user_id = '30000000-0000-0000-0000-000000000004' and event_type = 'creator_suspended'),
  'suspension updates membership and notifies the target creator'
);
set local role authenticated;
select lives_ok($query$select public.reactivate_creator_membership('30000000-0000-0000-0000-000000000005')$query$, 'a real platform admin can reactivate a suspended creator');
reset role;
select ok(
  exists (select 1 from public.creator_memberships where user_id = '30000000-0000-0000-0000-000000000005' and status = 'active')
  and exists (select 1 from public.user_notifications where user_id = '30000000-0000-0000-0000-000000000005' and event_type = 'creator_reactivated'),
  'reactivation restores membership and notifies the target creator'
);
set local role authenticated;
select lives_ok($query$select public.reject_creator_application('40000000-0000-0000-0000-000000000002', 'Portfolio needs more detail')$query$, 'a real platform admin can reject a pending application with a reason');
reset role;
select ok(
  exists (select 1 from public.creator_applications where id = '40000000-0000-0000-0000-000000000002' and status = 'rejected' and review_notes = 'Portfolio needs more detail')
  and exists (select 1 from public.user_notifications where user_id = '30000000-0000-0000-0000-000000000003' and event_type = 'creator_application_rejected'),
  'rejection stores its reason and notifies the applicant'
);
select set_config('request.jwt.claim.sub', '', true);
select set_config('request.jwt.claims', '', true);
select * from finish();
rollback;
