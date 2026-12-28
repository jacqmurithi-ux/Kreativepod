-- Capture Paystack's verified processing charge without activating ledger posting.
-- Missing provider fee evidence remains NULL and will hold downstream accounting.

begin;

alter table public.kp_payment_attempts
  add column provider_charge_minor bigint null
    check (provider_charge_minor is null or provider_charge_minor >= 0),
  add column provider_charge_verified_at timestamptz null;

create function public.kp_payment_attempt_apply_verification_with_charge(
  p_provider_reference text,
  p_provider_status text,
  p_amount_minor bigint,
  p_currency text,
  p_provider_transaction_id numeric,
  p_provider_charge_minor bigint
)
returns table(attempt_id uuid, order_id uuid, attempt_status text, payment_status text)
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_result record;
  v_existing_charge bigint;
begin
  if p_provider_charge_minor is not null and p_provider_charge_minor < 0 then
    raise exception 'Provider processing charge must be non-negative' using errcode = '22023';
  end if;

  select * into v_result
  from public.kp_payment_attempt_apply_verification(
    p_provider_reference,
    p_provider_status,
    p_amount_minor,
    p_currency,
    p_provider_transaction_id
  );

  if v_result.attempt_status = 'succeeded' and p_provider_charge_minor is not null then
    select provider_charge_minor into v_existing_charge
    from public.kp_payment_attempts
    where id = v_result.attempt_id
    for update;

    if v_existing_charge is not null and v_existing_charge <> p_provider_charge_minor then
      raise exception 'Verified provider charge conflicts with previously captured evidence'
        using errcode = '23514';
    end if;

    update public.kp_payment_attempts
    set provider_charge_minor = p_provider_charge_minor,
        provider_charge_verified_at = coalesce(provider_charge_verified_at, now())
    where id = v_result.attempt_id
      and provider_charge_minor is null;
  elsif p_provider_charge_minor is not null then
    raise exception 'Provider processing charge can only be recorded for a successful payment'
      using errcode = '23514';
  end if;

  return query select v_result.attempt_id, v_result.order_id,
    v_result.attempt_status, v_result.payment_status;
end;
$$;

revoke all on function public.kp_payment_attempt_apply_verification_with_charge(
  text,text,bigint,text,numeric,bigint
) from public, anon, authenticated;
grant execute on function public.kp_payment_attempt_apply_verification_with_charge(
  text,text,bigint,text,numeric,bigint
) to service_role;

comment on column public.kp_payment_attempts.provider_charge_minor is
  'Actual Paystack processing charge in KES minor units from the server-verified transaction response; NULL means accounting must remain held.';
comment on function public.kp_payment_attempt_apply_verification_with_charge(
  text,text,bigint,text,numeric,bigint
) is
  'Service-role-only wrapper that atomically applies provider verification and captures the actual processor charge when supplied. It does not post ledger entries or activate commerce finance.';

commit;
