-- Data API wrappers for existing private marketplace workflows.
-- SECURITY INVOKER preserves the caller identity; authorization, validation,
-- row locks and audit writes remain inside the existing private functions.

create function public.kp_marketplace_admin_access()
returns boolean
language sql
stable
security invoker
set search_path = ''
as $function$
  select private.kp_is_marketplace_admin();
$function$;

create function public.kp_submit_product_for_review(p_product_id uuid)
returns jsonb
language sql
security invoker
set search_path = ''
as $function$
  select private.kp_submit_product_for_review(p_product_id);
$function$;

create function public.kp_adjust_variant_inventory(
  p_variant_id uuid, p_delta integer, p_reason text
)
returns jsonb
language sql
security invoker
set search_path = ''
as $function$
  select private.kp_adjust_variant_inventory(p_variant_id, p_delta, p_reason);
$function$;

create function public.kp_review_product(
  p_product_id uuid, p_decision text, p_note text default null
)
returns jsonb
language sql
security invoker
set search_path = ''
as $function$
  select private.kp_review_product(p_product_id, p_decision, p_note);
$function$;

create function public.kp_review_creator_application(
  p_application_id uuid, p_decision text, p_creator_slug text,
  p_reviewer_note text default null
)
returns jsonb
language sql
security invoker
set search_path = ''
as $function$
  select private.kp_review_creator_application(
    p_application_id, p_decision, p_creator_slug, p_reviewer_note
  );
$function$;

revoke all on function public.kp_marketplace_admin_access() from public, anon;
revoke all on function public.kp_submit_product_for_review(uuid) from public, anon;
revoke all on function public.kp_adjust_variant_inventory(uuid, integer, text) from public, anon;
revoke all on function public.kp_review_product(uuid, text, text) from public, anon;
revoke all on function public.kp_review_creator_application(uuid, text, text, text) from public, anon;

grant execute on function public.kp_marketplace_admin_access() to authenticated;
grant execute on function public.kp_submit_product_for_review(uuid) to authenticated;
grant execute on function public.kp_adjust_variant_inventory(uuid, integer, text) to authenticated;
grant execute on function public.kp_review_product(uuid, text, text) to authenticated;
grant execute on function public.kp_review_creator_application(uuid, text, text, text) to authenticated;

comment on function public.kp_marketplace_admin_access() is
  'Read-only result from the existing private marketplace administrator authority.';
comment on function public.kp_submit_product_for_review(uuid) is
  'Calls the existing private creator-membership guarded product submission workflow.';
comment on function public.kp_adjust_variant_inventory(uuid, integer, text) is
  'Calls the existing private guarded inventory adjustment and audit workflow.';
comment on function public.kp_review_product(uuid, text, text) is
  'Calls the existing private marketplace-admin product review workflow.';
comment on function public.kp_review_creator_application(uuid, text, text, text) is
  'Calls the existing private marketplace-admin creator application review workflow.';
