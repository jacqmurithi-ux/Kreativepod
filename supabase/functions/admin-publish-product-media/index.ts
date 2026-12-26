import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const SOURCE_BUCKET = "kp-product-media";
const PUBLIC_BUCKET = "kp-product-media-public";
const MAX_BYTES = 5 * 1024 * 1024;
const ALLOWED_TYPES = new Set(["image/jpeg", "image/png", "image/webp", "image/avif"]);

function response(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

async function sha256Hex(bytes: Uint8Array) {
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)].map((v) => v.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return response({ error: "method_not_allowed" }, 405);

  const authorization = req.headers.get("Authorization");
  if (!authorization?.startsWith("Bearer ")) return response({ error: "authentication_required" }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    return response({ error: "server_configuration_missing" }, 500);
  }

  const caller = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: userData, error: userError } = await caller.auth.getUser();
  if (userError || !userData.user) return response({ error: "invalid_session" }, 401);

  // This guarded RPC checks the caller's current database-backed platform-admin membership.
  const { error: adminError } = await caller.rpc("admin_platform_statistics");
  if (adminError) return response({ error: "platform_administrator_access_required" }, 403);

  let productIds: string[] | undefined;
  try {
    const body = await req.json();
    if (body.product_ids !== undefined) {
      if (!Array.isArray(body.product_ids) || body.product_ids.length < 1 ||
          body.product_ids.length > 20 ||
          body.product_ids.some((id: unknown) => typeof id !== "string" ||
            !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id))) {
        return response({ error: "invalid_product_ids" }, 400);
      }
      productIds = [...new Set(body.product_ids)];
    }
  } catch {
    return response({ error: "invalid_json" }, 400);
  }

  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  let query = admin.from("products")
    .select("id,creator_id,status,product_media!inner(storage_path,is_primary)")
    .eq("status", "published")
    .eq("product_media.is_primary", true);
  if (productIds) query = query.in("id", productIds);

  const { data: products, error: queryError } = await query;
  if (queryError) return response({ error: "published_media_lookup_failed" }, 500);

  const results = [];
  for (const product of products ?? []) {
    const media = Array.isArray(product.product_media) ? product.product_media[0] : product.product_media;
    const sourcePath = media?.storage_path as string | undefined;
    const expectedPrefix = `${product.creator_id}/${product.id}/`;
    if (!sourcePath || !sourcePath.startsWith(expectedPrefix) ||
        sourcePath.split("/").length !== 3 || sourcePath.includes("..")) {
      results.push({ product_id: product.id, outcome: "failed", error: "invalid_source_path" });
      continue;
    }

    const { data: file, error: downloadError } = await admin.storage.from(SOURCE_BUCKET).download(sourcePath);
    if (downloadError || !file) {
      await admin.from("kp_product_media_publication_audit").insert({
        actor_user_id: userData.user.id, product_id: product.id,
        source_bucket: SOURCE_BUCKET, source_path: sourcePath,
        destination_bucket: PUBLIC_BUCKET, destination_path: sourcePath,
        content_type: "image/jpeg", byte_size: 1, sha256: "0".repeat(64),
        outcome: "failed", error_code: "source_download_failed",
      });
      results.push({ product_id: product.id, outcome: "failed", error: "source_download_failed" });
      continue;
    }

    const contentType = (file.type || "").toLowerCase().split(";")[0];
    if (!ALLOWED_TYPES.has(contentType) || file.size < 1 || file.size > MAX_BYTES) {
      results.push({ product_id: product.id, outcome: "failed", error: "unsupported_media_type_or_size" });
      continue;
    }

    const bytes = new Uint8Array(await file.arrayBuffer());
    const digest = await sha256Hex(bytes);
    const { error: uploadError } = await admin.storage.from(PUBLIC_BUCKET).upload(sourcePath, bytes, {
      contentType, cacheControl: "3600", upsert: true,
    });
    if (uploadError) {
      await admin.from("kp_product_media_publication_audit").insert({
        actor_user_id: userData.user.id, product_id: product.id,
        source_bucket: SOURCE_BUCKET, source_path: sourcePath,
        destination_bucket: PUBLIC_BUCKET, destination_path: sourcePath,
        content_type: contentType, byte_size: bytes.byteLength, sha256: digest,
        outcome: "failed", error_code: "public_copy_failed",
      });
      results.push({ product_id: product.id, outcome: "failed", error: "public_copy_failed" });
      continue;
    }

    const { error: auditError } = await admin.from("kp_product_media_publication_audit").insert({
      actor_user_id: userData.user.id, product_id: product.id,
      source_bucket: SOURCE_BUCKET, source_path: sourcePath,
      destination_bucket: PUBLIC_BUCKET, destination_path: sourcePath,
      content_type: contentType, byte_size: bytes.byteLength, sha256: digest,
      outcome: "copied",
    });
    results.push({ product_id: product.id, outcome: auditError ? "copied_audit_failed" : "copied",
      sha256: digest, byte_size: bytes.byteLength });
  }

  return response({ processed: results.length, results });
});
