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
  return new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });
}

export async function sha256Hex(bytes: Uint8Array) {
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)].map((v) => v.toString(16).padStart(2, "0")).join("");
}

export function validProductMediaPath(path: string, creatorId: string, productId: string) {
  const parts = path.split("/");
  return parts.length === 3 && parts.every((part) => part.length > 0 && part !== "." && part !== "..") &&
    parts[0] === creatorId && parts[1] === productId;
}

async function audit(admin: ReturnType<typeof createClient>, row: Record<string, unknown>) {
  const { error } = await admin.from("kp_product_media_publication_audit").insert(row);
  if (error) throw new Error("audit_write_failed");
}

async function failed(admin: ReturnType<typeof createClient>, actor: string, product: string, path: string, code: string,
  meta: { content_type?: string; byte_size?: number; sha256?: string } = {}) {
  await audit(admin, {
    actor_user_id: actor, product_id: product, source_bucket: SOURCE_BUCKET, source_path: path,
    destination_bucket: PUBLIC_BUCKET, destination_path: path, content_type: meta.content_type ?? null,
    byte_size: meta.byte_size ?? null, sha256: meta.sha256 ?? null, outcome: "failed", error_code: code,
  });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return response({ error: "method_not_allowed" }, 405);
  const authorization = req.headers.get("Authorization");
  if (!authorization?.startsWith("Bearer ")) return response({ error: "authentication_required" }, 401);

  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anon || !service) return response({ error: "server_configuration_missing" }, 500);

  const caller = createClient(url, anon, { global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false } });
  const { data: userData, error: userError } = await caller.auth.getUser();
  if (userError || !userData.user) return response({ error: "invalid_session" }, 401);
  const { data: adminCheck, error: adminError } = await caller.rpc("admin_platform_statistics");
  if (adminError || adminCheck == null || adminCheck === false) {
    return response({ error: "platform_administrator_access_required" }, 403);
  }

  let productIds: string[] | undefined;
  try {
    const body = await req.json();
    if (body.product_ids !== undefined) {
      if (!Array.isArray(body.product_ids) || body.product_ids.length < 1 || body.product_ids.length > 20 ||
        body.product_ids.some((id: unknown) => typeof id !== "string" ||
          !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id))) {
        return response({ error: "invalid_product_ids" }, 400);
      }
      productIds = [...new Set(body.product_ids)];
    }
  } catch { return response({ error: "invalid_json" }, 400); }

  const admin = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });
  let query = admin.from("products").select("id,creator_id,status,product_media!inner(storage_path,is_primary)")
    .eq("status", "published").eq("product_media.is_primary", true);
  if (productIds) query = query.in("id", productIds);
  const { data: products, error: queryError } = await query;
  if (queryError) return response({ error: "published_media_lookup_failed" }, 500);

  const results = [];
  for (const product of products ?? []) {
    const media = Array.isArray(product.product_media) ? product.product_media[0] : product.product_media;
    const path = typeof media?.storage_path === "string" ? media.storage_path : "";
    if (!validProductMediaPath(path, product.creator_id, product.id)) {
      await failed(admin, userData.user.id, product.id, path, "invalid_source_path");
      results.push({ product_id: product.id, outcome: "failed", error: "invalid_source_path" });
      continue;
    }

    const { data: file, error: downloadError } = await admin.storage.from(SOURCE_BUCKET).download(path);
    if (downloadError || !file) {
      await failed(admin, userData.user.id, product.id, path, "source_download_failed");
      results.push({ product_id: product.id, outcome: "failed", error: "source_download_failed" });
      continue;
    }
    const type = (file.type || "").toLowerCase().split(";")[0];
    if (!ALLOWED_TYPES.has(type) || file.size < 1 || file.size > MAX_BYTES) {
      await failed(admin, userData.user.id, product.id, path, "unsupported_media_type_or_size", {
        content_type: ALLOWED_TYPES.has(type) ? type : undefined,
        byte_size: file.size >= 1 && file.size <= MAX_BYTES ? file.size : undefined,
      });
      results.push({ product_id: product.id, outcome: "failed", error: "unsupported_media_type_or_size" });
      continue;
    }

    const bytes = new Uint8Array(await file.arrayBuffer());
    const digest = await sha256Hex(bytes);
    const destination = admin.storage.from(PUBLIC_BUCKET);
    const { data: existing, error: existingError } = await destination.download(path);
    if (!existingError && existing) {
      const existingBytes = new Uint8Array(await existing.arrayBuffer());
      const existingDigest = await sha256Hex(existingBytes);
      if (existingDigest === digest && existingBytes.byteLength === bytes.byteLength) {
        await audit(admin, { actor_user_id: userData.user.id, product_id: product.id,
          source_bucket: SOURCE_BUCKET, source_path: path, destination_bucket: PUBLIC_BUCKET, destination_path: path,
          content_type: type, byte_size: bytes.byteLength, sha256: digest, outcome: "already_present" });
        results.push({ product_id: product.id, outcome: "already_present", sha256: digest, byte_size: bytes.byteLength });
      } else {
        await failed(admin, userData.user.id, product.id, path, "destination_conflict",
          { content_type: type, byte_size: bytes.byteLength, sha256: digest });
        results.push({ product_id: product.id, outcome: "failed", error: "destination_conflict" });
      }
      continue;
    }

    const { error: uploadError } = await destination.upload(path, bytes,
      { contentType: type, cacheControl: "3600", upsert: false });
    if (uploadError) {
      await failed(admin, userData.user.id, product.id, path, "public_copy_failed",
        { content_type: type, byte_size: bytes.byteLength, sha256: digest });
      results.push({ product_id: product.id, outcome: "failed", error: "public_copy_failed" });
      continue;
    }
    try {
      await audit(admin, { actor_user_id: userData.user.id, product_id: product.id,
        source_bucket: SOURCE_BUCKET, source_path: path, destination_bucket: PUBLIC_BUCKET, destination_path: path,
        content_type: type, byte_size: bytes.byteLength, sha256: digest, outcome: "copied" });
    } catch {
      // Do not leave an un-audited public copy behind if the ledger write fails.
      const cleanup = await destination.remove([path]);
      return response({
        error: cleanup.error ? "audit_write_and_cleanup_failed" : "audit_write_failed",
        product_id: product.id,
      }, 500);
    }
    results.push({ product_id: product.id, outcome: "copied", sha256: digest, byte_size: bytes.byteLength });
  }
  return response({ processed: results.length, results });
});
