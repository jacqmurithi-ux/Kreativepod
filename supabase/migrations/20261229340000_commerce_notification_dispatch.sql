-- Transactional outbox to private in-app notification dispatch.
-- Service-role callable only; no scheduler or external email/SMS provider is activated.

begin;

alter table public.user_notifications
  drop constraint if exists user_notifications_event_type_check;
alter table public.user_notifications
  add column source_outbox_event_id uuid null references public.kp_outbox_events(id) on delete restrict;
alter table public.user_notifications
  add constraint user_notifications_event_type_check check (event_type in (
    'creator_application_approved','creator_application_rejected','creator_suspended','creator_reactivated',
    'commerce_payment_succeeded','commerce_fulfilment_created','commerce_fulfilment_status_changed',
    'commerce_refund_requested','commerce_refund_decision','commerce_refund_provider_result',
    'commerce_dispute_opened','commerce_dispute_resolved','commerce_creator_earnings_available',
    'commerce_payout_reconciled','commerce_provider_staff_membership_changed',
    'commerce_payout_destination_submitted','commerce_payout_destination_verification_decision',
    'commerce_production_job_requested','commerce_production_job_status_changed',
    'commerce_handoff_created','commerce_handoff_confirmed',
    'commerce_production_quote_submitted','commerce_production_quote_decided',
    'product_approved','product_rejected'
  ));
create unique index user_notifications_source_event_user_uq
  on public.user_notifications(user_id,source_outbox_event_id)
  where source_outbox_event_id is not null;

create or replace function public.kp_dispatch_commerce_notifications(p_limit integer default 100)
returns integer language plpgsql security definer set search_path=pg_catalog,public
as $$
declare
  v_event public.kp_outbox_events%rowtype;
  v_recipients uuid[];
  v_type text;
  v_title text;
  v_body text;
  v_count integer:=0;
begin
  if p_limit is null or p_limit not between 1 and 500 then
    raise exception 'Dispatch batch size must be between 1 and 500' using errcode='22023';
  end if;
  for v_event in
    select e.* from public.kp_outbox_events e
     where e.status in ('pending','failed') and e.available_at<=now()
     order by e.created_at,e.id
     limit p_limit
     for update skip locked
  loop
    begin
      v_recipients:=array[]::uuid[];
      v_type:=null;
      v_title:=null;
      v_body:=null;

      if v_event.event_type='commerce.payment.succeeded' then
        v_type:='commerce_payment_succeeded'; v_title:='Payment confirmed';
        v_body:='Your KREATIVE POD order payment has been verified.';
        select array_agg(distinct recipient_id) into v_recipients from (
          select o.customer_user_id as recipient_id from public.kp_orders o where o.id=v_event.aggregate_id
          union all
          select oi.creator_id from public.kp_order_items oi where oi.order_id=v_event.aggregate_id
        ) r where recipient_id is not null;
      elsif v_event.event_type='commerce.fulfilment.created' then
        v_type:='commerce_fulfilment_created'; v_title:='Order fulfilment started';
        v_body:='Your paid order has entered creator fulfilment.';
        select array_agg(distinct recipient_id) into v_recipients from (
          select o.customer_user_id as recipient_id from public.kp_orders o where o.id=v_event.aggregate_id
          union all
          select oi.creator_id from public.kp_order_items oi where oi.order_id=v_event.aggregate_id
            and oi.product_type_snapshot='physical'
        ) r where recipient_id is not null;
      elsif v_event.event_type='commerce.fulfilment.status_changed' then
        v_type:='commerce_fulfilment_status_changed'; v_title:='Order fulfilment update';
        v_body:='A creator updated the fulfilment status of your order.';
        select array_agg(distinct recipient_id) into v_recipients from (
          select o.customer_user_id as recipient_id from public.kp_fulfilments f
            join public.kp_orders o on o.id=f.order_id where f.id=v_event.aggregate_id
          union all
          select f.creator_id from public.kp_fulfilments f where f.id=v_event.aggregate_id
        ) r where recipient_id is not null;
      elsif v_event.event_type in ('commerce.refund.requested','commerce.refund.decision','commerce.refund.provider_result') then
        v_type:=case v_event.event_type
          when 'commerce.refund.requested' then 'commerce_refund_requested'
          when 'commerce.refund.decision' then 'commerce_refund_decision'
          else 'commerce_refund_provider_result' end;
        v_title:=case v_event.event_type
          when 'commerce.refund.requested' then 'Refund request received'
          when 'commerce.refund.decision' then 'Refund request updated'
          else 'Refund processing update' end;
        v_body:='There is an update about a refund for your KREATIVE POD order.';
        select array_agg(distinct recipient_id) into v_recipients from (
          select o.customer_user_id as recipient_id from public.kp_refunds r
            join public.kp_orders o on o.id=r.order_id where r.id=v_event.aggregate_id
          union all
          select oi.creator_id from public.kp_refunds r
            join public.kp_order_items oi on oi.order_id=r.order_id where r.id=v_event.aggregate_id
        ) r where recipient_id is not null;
      elsif v_event.event_type in ('commerce.dispute.opened','commerce.dispute.resolved') then
        v_type:=case when v_event.event_type='commerce.dispute.opened'
          then 'commerce_dispute_opened' else 'commerce_dispute_resolved' end;
        v_title:=case when v_event.event_type='commerce.dispute.opened'
          then 'Commerce case opened' else 'Commerce case updated' end;
        v_body:='There is an update about a KREATIVE POD order case.';
        select array_agg(distinct recipient_id) into v_recipients from (
          select o.customer_user_id as recipient_id from public.kp_disputes d
            join public.kp_orders o on o.id=d.order_id where d.id=v_event.aggregate_id
          union all
          select oi.creator_id from public.kp_disputes d
            join public.kp_order_items oi on oi.order_id=d.order_id where d.id=v_event.aggregate_id
        ) r where recipient_id is not null;
      elsif v_event.event_type='commerce.creator_earnings.available' then
        v_type:='commerce_creator_earnings_available'; v_title:='Creator earnings updated';
        v_body:='Verified order earnings have been recorded in your creator account.';
        select array_agg(distinct oi.creator_id) into v_recipients
          from public.kp_order_items oi where oi.order_id=v_event.aggregate_id;
      elsif v_event.event_type='commerce.payout.reconciled' then
        v_type:='commerce_payout_reconciled'; v_title:='Payout status updated';
        v_body:='Your creator payout has been reconciled against provider evidence.';
        select array_agg(distinct p.creator_id) into v_recipients
          from public.kp_payout_items p where p.id=v_event.aggregate_id;
      elsif v_event.event_type='commerce.provider_staff.membership_changed' then
        v_type:='commerce_provider_staff_membership_changed'; v_title:='Provider access updated';
        v_body:='Your provider staff access or role has been updated by the marketplace administrator.';
        select array[m.user_id] into v_recipients
          from public.kp_provider_staff_memberships m where m.id=v_event.aggregate_id;
      elsif v_event.event_type in ('commerce.production_quote.submitted','commerce.production_quote.decided') then
        v_type:=case when v_event.event_type='commerce.production_quote.submitted'
          then 'commerce_production_quote_submitted' else 'commerce_production_quote_decided' end;
        v_title:=case when v_event.event_type='commerce.production_quote.submitted'
          then 'Production quote received' else 'Production quote decision recorded' end;
        v_body:=case when v_event.event_type='commerce.production_quote.submitted'
          then 'A provider submitted a versioned production quote for your review.'
          else 'The creator recorded a decision on the production quote.' end;
        select array_agg(distinct recipient_id) into v_recipients from (
          select j.creator_id as recipient_id from public.kp_production_quotes q
            join public.kp_production_jobs j on j.id=q.production_job_id where q.id=v_event.aggregate_id
          union all
          select m.user_id from public.kp_production_quotes q
            join public.kp_production_jobs j on j.id=q.production_job_id
            join public.kp_provider_staff_memberships m on m.provider_id=j.provider_id
           where q.id=v_event.aggregate_id and m.status='active'
        ) r where recipient_id is not null;
      elsif v_event.event_type='commerce.production_job.status_changed' then
        v_type:='commerce_production_job_status_changed'; v_title:='Production job updated';
        v_body:='The provider updated the status of your production job.';
        select array_agg(distinct recipient_id) into v_recipients from (
          select j.creator_id as recipient_id from public.kp_production_jobs j where j.id=v_event.aggregate_id
          union all
          select m.user_id from public.kp_production_jobs j
            join public.kp_provider_staff_memberships m on m.provider_id=j.provider_id
           where j.id=v_event.aggregate_id and m.status='active'
        ) r where recipient_id is not null;
      elsif v_event.event_type='commerce.handoff.created' then
        v_type:='commerce_handoff_created'; v_title:='Custody handoff awaiting confirmation';
        v_body:='A KREATIVE POD handoff has been recorded and needs receiving-party confirmation.';
        select array_agg(distinct recipient_id) into v_recipients from (
          select h.creator_id as recipient_id from public.kp_fulfilment_handoffs h where h.id=v_event.aggregate_id
          union all
          select h.to_customer_user_id from public.kp_fulfilment_handoffs h where h.id=v_event.aggregate_id
          union all
          select m.user_id from public.kp_fulfilment_handoffs h
            join public.kp_provider_staff_memberships m
              on m.provider_id=coalesce(h.to_provider_id,h.from_provider_id)
           where h.id=v_event.aggregate_id and m.status='active'
        ) r where recipient_id is not null;
      elsif v_event.event_type='commerce.handoff.confirmed' then
        v_type:='commerce_handoff_confirmed'; v_title:='Custody handoff confirmed';
        v_body:='The receiving party confirmed a KREATIVE POD custody or customer handoff.';
        select array_agg(distinct recipient_id) into v_recipients from (
          select h.creator_id as recipient_id from public.kp_fulfilment_handoffs h where h.id=v_event.aggregate_id
          union all
          select h.to_customer_user_id from public.kp_fulfilment_handoffs h where h.id=v_event.aggregate_id
          union all
          select m.user_id from public.kp_fulfilment_handoffs h
            join public.kp_provider_staff_memberships m
              on m.provider_id=coalesce(h.to_provider_id,h.from_provider_id)
           where h.id=v_event.aggregate_id and m.status='active'
        ) r where recipient_id is not null;
      elsif v_event.event_type='commerce.payout_destination.submitted' then
        v_type:='commerce_payout_destination_submitted'; v_title:='Payout destination submitted';
        v_body:='A creator submitted a payout destination for ownership verification.';
        select array_agg(distinct a.user_id) into v_recipients from public.platform_admins a;
      elsif v_event.event_type='commerce.payout_destination.verification_decision' then
        v_type:='commerce_payout_destination_verification_decision'; v_title:='Payout destination reviewed';
        v_body:='Your payout destination ownership verification status has been updated.';
        select array[d.creator_id] into v_recipients
          from public.kp_payout_destinations d where d.id=v_event.aggregate_id;
      elsif v_event.event_type='commerce.production_job.requested' then
        v_type:='commerce_production_job_requested'; v_title:='Production job received';
        v_body:='A creator has submitted a production job for provider review.';
        select array_agg(distinct recipient_id) into v_recipients from (
          select j.creator_id as recipient_id from public.kp_production_jobs j where j.id=v_event.aggregate_id
          union all
          select m.user_id from public.kp_production_jobs j
            join public.kp_provider_staff_memberships m on m.provider_id=j.provider_id
           where j.id=v_event.aggregate_id and m.status='active'
             and m.role in ('provider_manager','production_operator')
        ) r where recipient_id is not null;
      end if;

      if v_type is not null and coalesce(cardinality(v_recipients),0)>0 then
        insert into public.user_notifications(user_id,event_type,title,body,source_outbox_event_id)
        select distinct recipient_id,v_type,v_title,v_body,v_event.id
          from unnest(v_recipients) as recipient_id
         where recipient_id is not null
        on conflict(user_id,source_outbox_event_id) where source_outbox_event_id is not null do nothing;
      end if;

      update public.kp_outbox_events set status='delivered',delivered_at=now(),
        attempt_count=attempt_count+1,locked_at=null,last_error=null
       where id=v_event.id;
      v_count:=v_count+1;
    exception when others then
      update public.kp_outbox_events set status='failed',delivered_at=null,
        attempt_count=attempt_count+1,available_at=now()+interval '5 minutes',
        locked_at=null,last_error=left(sqlerrm,500)
       where id=v_event.id;
    end;
  end loop;
  return v_count;
end $$;

revoke all on function public.kp_dispatch_commerce_notifications(integer) from public,anon,authenticated;
grant execute on function public.kp_dispatch_commerce_notifications(integer) to service_role;

comment on function public.kp_dispatch_commerce_notifications(integer) is
  'Service-role-only idempotent dispatcher from commerce outbox events to private member in-app notifications. No cron or external messaging provider is enabled.';

commit;
