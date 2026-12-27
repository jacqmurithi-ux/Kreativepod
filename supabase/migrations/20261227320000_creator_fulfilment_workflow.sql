-- KREATIVE POD creator fulfilment workflow.
-- A verified payment consumes its reserved physical stock and creates creator-scoped
-- fulfilment groups atomically. Creator transitions are server-authorized and audited.
begin;

alter table public.kp_fulfilments
  add column dispatch_reference text null
    check (dispatch_reference is null or char_length(dispatch_reference) between 1 and 200);

create or replace function private.kp_orders_after_payment_paid()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, private
as $$
declare
  v_reservation record;
  v_creator record;
  v_fulfilment_id uuid;
  v_physical_count integer := 0;
  v_consumed_count integer := 0;
  v_request_id uuid := gen_random_uuid();
  v_address jsonb;
begin
  if new.payment_status = 'paid' and old.payment_status is distinct from 'paid' then
    if new.status <> 'paid' then
      raise exception 'Paid payment evidence must transition the order to paid' using errcode = '23514';
    end if;
    if not exists (
      select 1 from public.kp_payment_attempts pa
       where pa.order_id = new.id
         and pa.provider = 'paystack'
         and pa.status = 'succeeded'
         and pa.verified_at is not null
         and pa.amount_minor = new.total_minor
         and pa.currency = new.currency
    ) then
      raise exception 'A server-verified matching Paystack payment attempt is required'
        using errcode = '23514';
    end if;

    select count(*)::integer into v_physical_count
      from public.kp_order_items oi
     where oi.order_id = new.id and oi.product_type_snapshot = 'physical';

    for v_reservation in
      select r.id, r.variant_id, r.quantity, r.expires_at, r.status
        from public.kp_inventory_reservations r
        join public.kp_order_items oi on oi.id = r.order_item_id
       where r.order_id = new.id
         and oi.product_type_snapshot = 'physical'
         and r.status = 'reserved'
       order by r.variant_id, r.id
       for update of r
    loop
      if v_reservation.status <> 'reserved' or v_reservation.expires_at <= clock_timestamp() then
        raise exception 'Physical inventory reservation is no longer valid; manual reconciliation is required'
          using errcode = '23514';
      end if;

      update public.inventory
         set quantity_on_hand = quantity_on_hand - v_reservation.quantity,
             quantity_reserved = quantity_reserved - v_reservation.quantity,
             updated_at = clock_timestamp()
       where variant_id = v_reservation.variant_id
         and quantity_on_hand >= v_reservation.quantity
         and quantity_reserved >= v_reservation.quantity;
      if not found then
        raise exception 'Reserved inventory counters are inconsistent; payment cannot be committed'
          using errcode = '23514';
      end if;

      update public.kp_inventory_reservations
         set status = 'consumed', consumed_at = clock_timestamp()
       where id = v_reservation.id and status = 'reserved';
      if not found then
        raise exception 'Inventory reservation changed during payment acceptance'
          using errcode = '40001';
      end if;
      v_consumed_count := v_consumed_count + 1;
    end loop;

    if v_consumed_count <> v_physical_count then
      raise exception 'Every physical order item must have exactly one live reservation'
        using errcode = '23514';
    end if;

    v_address := case
      when new.delivery_method = 'delivery'
        then coalesce(new.delivery_location_snapshot -> 'address', new.delivery_location_snapshot)
      else null
    end;

    for v_creator in
      select oi.creator_id,
             count(*)::integer as item_count,
             coalesce(sum(oi.quantity), 0)::integer as quantity_total
        from public.kp_order_items oi
       where oi.order_id = new.id
         and oi.product_type_snapshot = 'physical'
       group by oi.creator_id
       order by oi.creator_id
    loop
      insert into public.kp_fulfilments(
        order_id, creator_id, delivery_method, status,
        customer_location_snapshot, customer_instructions
      )
      values (
        new.id, v_creator.creator_id, new.delivery_method, 'pending',
        v_address,
        case when new.delivery_method = 'delivery'
          then nullif(btrim(coalesce(v_address ->> 'delivery_instructions', '')), '')
          else null end
      )
      returning id into v_fulfilment_id;

      insert into public.kp_fulfilment_items(
        fulfilment_id, order_item_id, order_id, creator_id, quantity, status
      )
      select v_fulfilment_id, oi.id, oi.order_id, oi.creator_id, oi.quantity, 'pending'
        from public.kp_order_items oi
       where oi.order_id = new.id
         and oi.creator_id = v_creator.creator_id
         and oi.product_type_snapshot = 'physical';
    end loop;

    insert into public.kp_commerce_audit_events(
      actor_user_id, actor_type, action, resource_type, resource_id,
      request_id, after_snapshot, reason
    )
    values (
      null, 'system', 'paid_order_fulfilment_created', 'kp_order', new.id,
      v_request_id,
      jsonb_build_object(
        'fulfilment_groups', (select count(*) from public.kp_fulfilments f where f.order_id = new.id),
        'physical_items', v_physical_count,
        'consumed_reservations', v_consumed_count
      ),
      'Server-verified payment consumed reserved physical stock and created creator-scoped fulfilment groups'
    );

    insert into public.kp_outbox_events(
      aggregate_type, aggregate_id, event_type, payload, dedupe_key
    )
    values (
      'kp_order', new.id, 'commerce.fulfilment.created',
      jsonb_build_object('order_id', new.id, 'physical_items', v_physical_count),
      'fulfilment-created:' || new.id::text
    )
    on conflict (dedupe_key) where dedupe_key is not null do nothing;
  elsif new.payment_status = 'reversed' and old.payment_status is distinct from 'reversed' then
    update public.kp_fulfilment_items fi
       set status = 'held', updated_at = clock_timestamp()
      from public.kp_fulfilments f
     where fi.fulfilment_id = f.id
       and f.order_id = new.id
       and fi.status in ('pending','preparing','ready');

    update public.kp_fulfilments
       set status = 'held', updated_at = clock_timestamp()
     where order_id = new.id and status in ('pending','preparing','ready');

    if found then
      insert into public.kp_commerce_audit_events(
        actor_user_id, actor_type, action, resource_type, resource_id,
        request_id, after_snapshot, reason
      )
      values (
        null, 'system', 'payment_reversal_fulfilment_hold', 'kp_order', new.id,
        v_request_id,
        jsonb_build_object('payment_status', new.payment_status),
        'Uncompleted creator fulfilment was held after payment reversal'
      );
    end if;
  end if;

  return new;
end;
$$;

revoke all on function private.kp_orders_after_payment_paid() from public, anon, authenticated;

create trigger kp_orders_paid_fulfilment_workflow
after update of payment_status on public.kp_orders
for each row
when (old.payment_status is distinct from new.payment_status)
execute function private.kp_orders_after_payment_paid();

create or replace function public.kp_creator_fulfilment_transition(
  p_fulfilment_id uuid,
  p_target_status text,
  p_request_id uuid,
  p_dispatch_reference text default null
)
returns table(result_fulfilment_id uuid, fulfilment_status text, updated_at timestamptz)
language plpgsql
security definer
set search_path = pg_catalog, public, private
as $$
declare
  v_actor uuid := auth.uid();
  v_fulfilment public.kp_fulfilments%rowtype;
  v_order public.kp_orders%rowtype;
  v_existing jsonb;
  v_previous_status text;
  v_now timestamptz := clock_timestamp();
begin
  if v_actor is null or not private.is_active_creator(v_actor) then
    raise exception 'Active creator access is required' using errcode = '42501';
  end if;
  if p_fulfilment_id is null or p_request_id is null
     or p_target_status not in ('preparing','ready','dispatched','completed')
     or (p_dispatch_reference is not null and char_length(btrim(p_dispatch_reference)) not between 1 and 200) then
    raise exception 'Invalid fulfilment transition request' using errcode = '22023';
  end if;

  select e.after_snapshot into v_existing
    from public.kp_commerce_audit_events e
   where e.request_id = p_request_id
     and e.action = 'creator_fulfilment_status_changed'
     and e.resource_type = 'kp_fulfilment'
     and e.resource_id = p_fulfilment_id
   limit 1;
  if found then
    if v_existing ->> 'to_status' <> p_target_status then
      raise exception 'Idempotency request was reused for a different transition' using errcode = '22023';
    end if;
    select f.* into v_fulfilment from public.kp_fulfilments f
     where f.id = p_fulfilment_id and f.creator_id = v_actor;
    if not found then raise exception 'Fulfilment not found' using errcode = 'P0002'; end if;
    return query select v_fulfilment.id, v_fulfilment.status, v_fulfilment.updated_at;
    return;
  end if;

  select f.* into v_fulfilment
    from public.kp_fulfilments f
   where f.id = p_fulfilment_id and f.creator_id = v_actor
   for update;
  if not found then raise exception 'Fulfilment not found' using errcode = 'P0002'; end if;

  select o.* into v_order from public.kp_orders o
   where o.id = v_fulfilment.order_id for update;
  if not found or v_order.status <> 'paid' or v_order.payment_status <> 'paid' then
    raise exception 'Only fully paid orders can enter creator fulfilment' using errcode = '23514';
  end if;
  if v_fulfilment.status = 'held' or v_fulfilment.status in ('cancelled','completed') then
    raise exception 'Fulfilment is in a terminal or held state' using errcode = '23514';
  end if;

  v_previous_status := v_fulfilment.status;

  if not (
    (v_fulfilment.status = 'pending' and p_target_status = 'preparing')
    or (v_fulfilment.status = 'preparing' and p_target_status = 'ready')
    or (v_fulfilment.status = 'ready' and (
      (v_fulfilment.delivery_method = 'delivery' and p_target_status = 'dispatched')
      or (v_fulfilment.delivery_method = 'pickup' and p_target_status = 'completed')
    ))
    or (v_fulfilment.status = 'dispatched' and
      v_fulfilment.delivery_method = 'delivery' and p_target_status = 'completed')
  ) then
    raise exception 'Fulfilment status transition is not allowed' using errcode = '23514';
  end if;

  if p_target_status = 'dispatched' and nullif(btrim(coalesce(p_dispatch_reference,'')), '') is null then
    raise exception 'A dispatch reference is required before dispatch' using errcode = '22023';
  end if;
  if p_target_status = 'completed' and v_fulfilment.delivery_method = 'delivery'
     and nullif(btrim(coalesce(p_dispatch_reference,'')), '') is null
     and v_fulfilment.dispatch_reference is null then
    raise exception 'Delivery completion requires dispatch or proof reference' using errcode = '22023';
  end if;

  update public.kp_fulfilments
     set status = p_target_status,
         ready_at = case when p_target_status = 'ready' then v_now else ready_at end,
         completed_at = case when p_target_status = 'completed' then v_now else completed_at end,
         dispatch_reference = coalesce(nullif(btrim(p_dispatch_reference),''), dispatch_reference),
         updated_at = v_now
   where id = p_fulfilment_id
   returning * into v_fulfilment;

  update public.kp_fulfilment_items as fi
     set status = p_target_status, updated_at = v_now
   where fi.fulfilment_id = p_fulfilment_id;

  insert into public.kp_commerce_audit_events(
    actor_user_id, actor_type, action, resource_type, resource_id,
    creator_id, request_id, before_snapshot, after_snapshot, reason
  )
  values (
    v_actor, 'creator', 'creator_fulfilment_status_changed', 'kp_fulfilment',
    p_fulfilment_id, v_actor, p_request_id,
    jsonb_build_object('status', v_previous_status),
    jsonb_build_object('to_status', p_target_status, 'dispatch_reference', v_fulfilment.dispatch_reference),
    'Creator advanced a paid order fulfilment through the guarded lifecycle'
  );

  insert into public.kp_outbox_events(
    aggregate_type, aggregate_id, event_type, payload, dedupe_key
  )
  values (
    'kp_fulfilment', p_fulfilment_id, 'commerce.fulfilment.status_changed',
    jsonb_build_object('fulfilment_id', p_fulfilment_id, 'order_id', v_order.id,
      'creator_id', v_actor, 'status', p_target_status),
    'fulfilment-status:' || p_fulfilment_id::text || ':' || p_request_id::text
  )
  on conflict (dedupe_key) where dedupe_key is not null do nothing;

  return query select v_fulfilment.id, v_fulfilment.status, v_fulfilment.updated_at;
end;
$$;

revoke all on function public.kp_creator_fulfilment_transition(uuid,text,uuid,text) from public, anon;
grant execute on function public.kp_creator_fulfilment_transition(uuid,text,uuid,text) to authenticated;

comment on function public.kp_creator_fulfilment_transition(uuid,text,uuid,text) is
  'Creator-owned, idempotent fulfilment transition. Requires an active creator and a paid order; records audit and outbox evidence.';

commit;
