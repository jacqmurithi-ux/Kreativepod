-- Data API wrappers for the existing hosted Timau kp_* marketplace workflows.
-- The Timau production project already owns these private functions. The repository's
-- clean-install test schema is a separate legacy baseline and does not contain kp_*.
-- Create each wrapper only when its exact private target exists; never manufacture
-- production authorization functions or substitute the legacy platform-admin system.
-- SECURITY INVOKER preserves caller identity and the private function's own guards.

do $migration$
begin
  if to_regprocedure('private.kp_is_marketplace_admin()') is not null then
    execute $ddl$
      create function public.kp_marketplace_admin_access()
      returns boolean language sql stable security invoker set search_path = ''
      as $function$ select private.kp_is_marketplace_admin(); $function$;
      revoke all on function public.kp_marketplace_admin_access() from public, anon;
      grant execute on function public.kp_marketplace_admin_access() to authenticated;
      comment on function public.kp_marketplace_admin_access() is
        'Read-only result from the existing private marketplace administrator authority.';
    $ddl$;
  end if;

  if to_regprocedure('private.kp_submit_product_for_review(uuid)') is not null then
    execute $ddl$
      create function public.kp_submit_product_for_review(p_product_id uuid)
      returns jsonb language sql security invoker set search_path = ''
      as $function$ select private.kp_submit_product_for_review(p_product_id); $function$;
      revoke all on function public.kp_submit_product_for_review(uuid) from public, anon;
      grant execute on function public.kp_submit_product_for_review(uuid) to authenticated;
      comment on function public.kp_submit_product_for_review(uuid) is
        'Calls the existing private creator-membership guarded product submission workflow.';
    $ddl$;
  end if;

  if to_regprocedure('private.kp_adjust_variant_inventory(uuid,integer,text)') is not null then
    execute $ddl$
      create function public.kp_adjust_variant_inventory(
        p_variant_id uuid, p_delta integer, p_reason text
      ) returns jsonb language sql security invoker set search_path = ''
      as $function$
        select private.kp_adjust_variant_inventory(p_variant_id, p_delta, p_reason);
      $function$;
      revoke all on function public.kp_adjust_variant_inventory(uuid, integer, text) from public, anon;
      grant execute on function public.kp_adjust_variant_inventory(uuid, integer, text) to authenticated;
      comment on function public.kp_adjust_variant_inventory(uuid, integer, text) is
        'Calls the existing private guarded inventory adjustment and audit workflow.';
    $ddl$;
  end if;

  if to_regprocedure('private.kp_review_product(uuid,text,text)') is not null then
    execute $ddl$
      create function public.kp_review_product(
        p_product_id uuid, p_decision text, p_note text default null
      ) returns jsonb language sql security invoker set search_path = ''
      as $function$ select private.kp_review_product(p_product_id, p_decision, p_note); $function$;
      revoke all on function public.kp_review_product(uuid, text, text) from public, anon;
      grant execute on function public.kp_review_product(uuid, text, text) to authenticated;
      comment on function public.kp_review_product(uuid, text, text) is
        'Calls the existing private marketplace-admin product review workflow.';
    $ddl$;
  end if;

  if to_regprocedure('private.kp_review_creator_application(uuid,text,text,text)') is not null then
    execute $ddl$
      create function public.kp_review_creator_application(
        p_application_id uuid, p_decision text, p_creator_slug text,
        p_reviewer_note text default null
      ) returns jsonb language sql security invoker set search_path = ''
      as $function$
        select private.kp_review_creator_application(
          p_application_id, p_decision, p_creator_slug, p_reviewer_note
        );
      $function$;
      revoke all on function public.kp_review_creator_application(uuid, text, text, text) from public, anon;
      grant execute on function public.kp_review_creator_application(uuid, text, text, text) to authenticated;
      comment on function public.kp_review_creator_application(uuid, text, text, text) is
        'Calls the existing private marketplace-admin creator application review workflow.';
    $ddl$;
  end if;
end
$migration$;
