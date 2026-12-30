begin;
select plan(14);

select has_function('public','kp_dispatch_commerce_notifications',array['integer'],'commerce notification dispatcher exists');
select has_column('public','user_notifications','source_outbox_event_id','notifications retain their source outbox event');
select ok(has_function_privilege('service_role','public.kp_dispatch_commerce_notifications(integer)','EXECUTE'),
  'trusted service role can dispatch commerce notifications');
select ok(not has_function_privilege('authenticated','public.kp_dispatch_commerce_notifications(integer)','EXECUTE'),
  'authenticated users cannot dispatch or forge notifications');
select ok(not has_function_privilege('anon','public.kp_dispatch_commerce_notifications(integer)','EXECUTE'),
  'anonymous users cannot dispatch notifications');
select ok(exists(select 1 from pg_indexes where schemaname='public'
  and indexname='user_notifications_source_event_user_uq'),
  'notification delivery is idempotent per recipient and outbox event');
select ok(exists(select 1 from pg_constraint where conrelid='public.user_notifications'::regclass
  and conname='user_notifications_event_type_check'),
  'notification event types include commerce events');
select ok(not has_table_privilege('authenticated','public.user_notifications','INSERT'),
  'clients cannot forge member notifications');
select ok(not has_table_privilege('authenticated','public.kp_outbox_events','UPDATE'),
  'clients cannot mark outbox events delivered');
select ok((select pg_get_constraintdef(oid) ilike '%commerce_payout_destination_submitted%'
  from pg_constraint where conrelid='public.user_notifications'::regclass
    and conname='user_notifications_event_type_check'),
  'payout destination verification updates are included in the notification contract');
select ok((select pg_get_constraintdef(oid) ilike '%commerce_handoff_created%'
  from pg_constraint where conrelid='public.user_notifications'::regclass
    and conname='user_notifications_event_type_check'),
  'custody handoff creation is included in the notification contract');
select ok((select pg_get_constraintdef(oid) ilike '%commerce_handoff_confirmed%'
  from pg_constraint where conrelid='public.user_notifications'::regclass
    and conname='user_notifications_event_type_check'),
  'custody handoff confirmation is included in the notification contract');
select ok((select pg_get_constraintdef(oid) ilike '%commerce_production_quote_submitted%'
  from pg_constraint where conrelid='public.user_notifications'::regclass
    and conname='user_notifications_event_type_check'),
  'provider quote submissions are included in the notification contract');
select ok((select pg_get_constraintdef(oid) ilike '%commerce_production_quote_decided%'
  from pg_constraint where conrelid='public.user_notifications'::regclass
    and conname='user_notifications_event_type_check'),
  'creator quote decisions are included in the notification contract');

select * from finish();
rollback;