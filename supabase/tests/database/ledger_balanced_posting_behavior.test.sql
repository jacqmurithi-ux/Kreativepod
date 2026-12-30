begin;
select plan(7);

create temporary table ledger_workflow_test_context(
  debit_account uuid,credit_account uuid,source_id uuid,transaction_id uuid
) on commit drop;

insert into public.kp_ledger_accounts(account_code,name,account_type,currency,is_system,status)
values
 ('test_workflow_cash_asset','Test workflow cash','asset','KES',true,'active'),
 ('test_workflow_fee_revenue','Test workflow revenue','revenue','KES',true,'active')
on conflict(account_code) do update set status='active';

insert into ledger_workflow_test_context(debit_account,credit_account,source_id)
select
 (select id from public.kp_ledger_accounts where account_code='test_workflow_cash_asset'),
 (select id from public.kp_ledger_accounts where account_code='test_workflow_fee_revenue'),
 gen_random_uuid();

update ledger_workflow_test_context c set transaction_id=public.kp_ledger_post_balanced(
  'test_balanced_post','test_source',c.source_id,'test-ledger-idempotency-key-001',
  jsonb_build_array(
    jsonb_build_object('account_id',c.debit_account,'side','debit','amount_minor',1250,'memo','test debit'),
    jsonb_build_object('account_id',c.credit_account,'side','credit','amount_minor',1250,'memo','test credit')
  ),now(),'{"test":true}'::jsonb
);

select has_function('public','kp_ledger_post_balanced',array['text','text','uuid','text','jsonb','timestamp with time zone','jsonb'],
  'balanced ledger posting function is installed');
select ok(exists(select 1 from public.kp_ledger_transactions t
  join ledger_workflow_test_context c on c.transaction_id=t.id
  where t.status='posted' and t.currency='KES'),
  'balanced posting creates a posted KES transaction');
select ok((select sum(case when side='debit' then amount_minor else 0 end)=
  sum(case when side='credit' then amount_minor else 0 end)
  from public.kp_ledger_entries e join ledger_workflow_test_context c on c.transaction_id=e.transaction_id),
  'ledger debit and credit totals are equal');
select ok((select count(*)=2 from public.kp_ledger_entries e
  join ledger_workflow_test_context c on c.transaction_id=e.transaction_id),
  'both sides of the ledger transaction are persisted');

select ok((select transaction_id=public.kp_ledger_post_balanced(
  'test_balanced_post','test_source',source_id,'test-ledger-idempotency-key-001',
  jsonb_build_array(
    jsonb_build_object('account_id',debit_account,'side','debit','amount_minor',1250),
    jsonb_build_object('account_id',credit_account,'side','credit','amount_minor',1250)
  ),now(),'{"test":true}'::jsonb
) from ledger_workflow_test_context),
  'repeating the same source and idempotency key returns the original transaction');

select throws_ok(
  $query$select public.kp_ledger_post_balanced('test_balanced_post','different_source',gen_random_uuid(),
    'test-ledger-idempotency-key-001',
    jsonb_build_array(
      jsonb_build_object('account_id',(select debit_account from ledger_workflow_test_context),'side','debit','amount_minor',1250),
      jsonb_build_object('account_id',(select credit_account from ledger_workflow_test_context),'side','credit','amount_minor',1250)
    ),now(),'{}'::jsonb)$query$,
  '22023','Ledger idempotency key was reused for another source',
  'reusing a ledger idempotency key for a different source is rejected'
);
select throws_ok(
  $query$select public.kp_ledger_post_balanced('test_unbalanced_post','test_source',gen_random_uuid(),
    'test-ledger-unbalanced-key-001',
    jsonb_build_array(
      jsonb_build_object('account_id',(select debit_account from ledger_workflow_test_context),'side','debit','amount_minor',1250),
      jsonb_build_object('account_id',(select credit_account from ledger_workflow_test_context),'side','credit','amount_minor',1249)
    ),now(),'{}'::jsonb)$query$,
  '23514','Ledger transaction is not balanced',
  'an unbalanced ledger transaction is rejected'
);

select * from finish();
rollback;