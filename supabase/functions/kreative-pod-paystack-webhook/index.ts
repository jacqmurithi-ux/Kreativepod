import { createClient } from "npm:@supabase/supabase-js@2";
import {
  redactPaystackWebhook,
  sha256Hex,
  validatePaystackTransaction,
  verifyPaystackSignature,
} from "../_shared/paystack-core.js";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info, paystack-signature",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function reply(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

function firstRow<T>(value: T[] | T | null): T | null {
  return Array.isArray(value) ? value[0] ?? null : value;
}

function config() {
  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const enabled = Deno.env.get("KREATIVE_POD_PAYSTACK_WEBHOOK_ENABLED") === "true";
  const mode = Deno.env.get("PAYSTACK_MODE");
  const secretKey = Deno.env.get("PAYSTACK_SECRET_KEY") ?? "";
  const signingSecret = Deno.env.get("PAYSTACK_WEBHOOK_SECRET") ?? "";
  const previousSigningSecret = Deno.env.get("PAYSTACK_WEBHOOK_SECRET_PREVIOUS") ?? "";
  if (!url || !serviceKey || !enabled || mode !== "test" ||
      !secretKey.startsWith("sk_test_") || !signingSecret.startsWith("whsec_") ||
      (previousSigningSecret && !previousSigningSecret.startsWith("whsec_"))) return null;
  return {
    url,
    serviceKey,
    secretKey,
    signingSecrets: previousSigningSecret ? [signingSecret, previousSigningSecret] : [signingSecret],
  };
}

async function verifyAndApply(admin: ReturnType<typeof createClient>, secretKey: string, reference: string) {
  const { data: attempts, error: attemptError } = await admin.from("kp_payment_attempts")
    .select("id,order_id,provider_reference,amount_minor,currency,status,provider_charge_minor")
    .eq("provider", "paystack").eq("provider_reference", reference).limit(1);
  const attempt = firstRow(attempts);
  if (attemptError || !attempt) throw new Error("payment_reference_not_found");

  const response = await fetch(`https://api.paystack.co/transaction/verify/${encodeURIComponent(reference)}`, {
    headers: { Authorization: `Bearer ${secretKey}` },
    signal: AbortSignal.timeout(15000),
  });
  const verified = await response.json().catch(() => null);
  if (!response.ok || !verified?.status || !verified.data) throw new Error("provider_verification_failed");

  const check = validatePaystackTransaction(verified.data, {
    reference,
    amountMinor: Number(attempt.amount_minor),
    currency: attempt.currency,
    mode: "test",
  });
  if (!check.valid) throw new Error(check.reason);

  const transactionId = verified.data.id == null ? null : String(verified.data.id);
  if (transactionId !== null && !/^\d{1,20}$/.test(transactionId)) {
    throw new Error("invalid_provider_transaction_id");
  }
  const providerChargeMinor = typeof verified.data.fees === "number" &&
    Number.isSafeInteger(verified.data.fees) && verified.data.fees >= 0
    ? verified.data.fees : null;
  const { data, error } = await admin.rpc("kp_payment_attempt_apply_verification_with_charge", {
    p_provider_reference: reference,
    p_provider_status: verified.data.status,
    p_amount_minor: Number(verified.data.amount),
    p_currency: verified.data.currency,
    p_provider_transaction_id: transactionId,
    p_provider_charge_minor: providerChargeMinor,
  });
  if (error) throw new Error("payment_verification_apply_failed");
  return firstRow(data);
}

async function processEvent(admin: ReturnType<typeof createClient>, secretKey: string, req: Request, rawBody: Uint8Array, signingSecrets: string[]) {
  if (!await verifyPaystackSignature(rawBody, req.headers.get("Paystack-Signature"), signingSecrets)) {
    return reply({ error: "invalid_webhook_signature" }, 401);
  }

  let payload: Record<string, unknown>;
  try {
    const rawText = new TextDecoder("utf-8", { fatal: true }).decode(rawBody);
    const parsed = JSON.parse(rawText);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return reply({ error: "invalid_json" }, 400);
    payload = parsed;
  } catch {
    return reply({ error: "invalid_json" }, 400);
  }

  const event = typeof payload.event === "string" ? payload.event : "unknown";
  if (event === "ping") return reply({ received: true, ping: true });
  const data = payload.data && typeof payload.data === "object" && !Array.isArray(payload.data)
    ? payload.data as Record<string, unknown> : {};
  const reference = typeof data.reference === "string" ? data.reference : "";
  const metadata = data.metadata && typeof data.metadata === "object" && !Array.isArray(data.metadata)
    ? data.metadata as Record<string, unknown> : {};

  // Paystack sends subscribed events to every enabled endpoint. Acknowledge
  // unrelated account traffic without looking up or mutating another product's orders.
  if (event !== "charge.success" || metadata.platform !== "KREATIVE_POD" || !/^KP-[A-Z0-9]{8,40}$/.test(reference)) {
    return reply({ received: true, ignored: true });
  }

  const redacted = redactPaystackWebhook(payload);
  const payloadHash = await sha256Hex(rawBody);
  const providerEventId = `kreative-pod:paystack:${redacted.event}:${redacted.transaction_id ?? redacted.reference ?? payloadHash}`;
  const { error: insertError } = await admin.from("kp_payment_webhook_events").insert({
    provider: "paystack",
    provider_event_id: providerEventId,
    provider_reference: redacted.reference,
    event_type: redacted.event,
    payload_hash: payloadHash,
    signature_valid: true,
    redacted_payload: redacted,
    processing_status: "received",
  });

  if (insertError?.code === "23505") {
    const { data: claimed, error: claimError } = await admin.rpc("kp_payment_webhook_claim", {
      p_provider_event_id: providerEventId,
      p_stale_after: "2 minutes",
    });
    if (claimError) return reply({ error: "webhook_retry_claim_failed" }, 503);
    if (!claimed) return reply({ received: true, duplicate: true });
  } else if (insertError) {
    return reply({ error: "webhook_evidence_write_failed" }, 500);
  } else {
    const { data: claimed, error: claimError } = await admin.rpc("kp_payment_webhook_claim", {
      p_provider_event_id: providerEventId,
      p_stale_after: "2 minutes",
    });
    if (claimError || !claimed) return reply({ error: "webhook_claim_failed" }, 503);
  }

  try {
    const result = await verifyAndApply(admin, secretKey, reference);
    const { error: completionError } = await admin.from("kp_payment_webhook_events").update({
      processing_status: "processed",
      processing_started_at: null,
      processed_at: new Date().toISOString(),
    }).eq("provider", "paystack").eq("provider_event_id", providerEventId);
    if (completionError) return reply({ error: "webhook_completion_record_failed" }, 503);
    return reply({ received: true, processed: true, payment_status: result?.payment_status ?? null });
  } catch {
    await admin.from("kp_payment_webhook_events").update({
      processing_status: "failed",
      processing_started_at: null,
      failure_code: "verification_failed",
    }).eq("provider", "paystack").eq("provider_event_id", providerEventId);
    return reply({ error: "webhook_verification_failed" }, 503);
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return reply({ error: "method_not_allowed" }, 405);
  const settings = config();
  if (!settings) return reply({ error: "kreative_pod_paystack_webhook_disabled" }, 503);

  const rawBody = new Uint8Array(await req.arrayBuffer());
  const admin = createClient(settings.url, settings.serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  return await processEvent(admin, settings.secretKey, req, rawBody, settings.signingSecrets);
});
