import { createClient } from "npm:@supabase/supabase-js@2";
import {
  isPaystackTestMode,
  redactPaystackWebhook,
  sha256Hex,
  validatePaystackTransaction,
  verifyPaystackSignature,
} from "../_shared/paystack-core.js";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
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

function serverConfig() {
  const url = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const env = {
    PAYSTACK_TRANSACTIONS_ENABLED: Deno.env.get("PAYSTACK_TRANSACTIONS_ENABLED"),
    PAYSTACK_MODE: Deno.env.get("PAYSTACK_MODE"),
    PAYSTACK_SECRET_KEY: Deno.env.get("PAYSTACK_SECRET_KEY"),
    PAYSTACK_WEBHOOK_SECRET: Deno.env.get("PAYSTACK_WEBHOOK_SECRET"),
  };
  if (!url || !anonKey || !serviceKey) return null;
  return { url, anonKey, serviceKey, env, paymentsEnabled: isPaystackTestMode(env) };
}

function serviceClient(config: NonNullable<ReturnType<typeof serverConfig>>) {
  return createClient(config.url, config.serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
}

async function providerRequest(path: string, method: "GET" | "POST", body?: unknown) {
  const secret = Deno.env.get("PAYSTACK_SECRET_KEY")!;
  const response = await fetch(`https://api.paystack.co${path}`, {
    method,
    headers: {
      Authorization: `Bearer ${secret}`,
      "Content-Type": "application/json",
    },
    body: body === undefined ? undefined : JSON.stringify(body),
    signal: AbortSignal.timeout(15000),
  });
  const payload = await response.json().catch(() => null);
  if (!response.ok || !payload?.status) {
    throw new Error("paystack_provider_request_failed");
  }
  return payload;
}

async function authorizeOrder(admin: ReturnType<typeof serviceClient>, body: Record<string, unknown>, req: Request) {
  const authHeader = req.headers.get("Authorization");
  let userId: string | null = null;
  let userEmail: string | null = null;
  if (authHeader?.startsWith("Bearer ")) {
    const caller = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, {
      global: { headers: { Authorization: authHeader } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data } = await caller.auth.getUser();
    if (data.user) {
      userId = data.user.id;
      userEmail = data.user.email ?? null;
    }
  }

  const guest = typeof body.order_number === "string" &&
    typeof body.order_access_secret === "string";
  if (userId && body.order_id) {
    const { data, error } = await admin.rpc("kp_payment_order_authorize", {
      p_order_id: body.order_id,
      p_order_number: null,
      p_order_access_secret: null,
      p_user_id: userId,
    });
    if (error) throw new Error("order_access_denied");
    const row = firstRow(data);
    if (!row) throw new Error("order_access_denied");
    return { order: row, email: userEmail };
  }
  if (!userId && guest) {
    const { data, error } = await admin.rpc("kp_payment_order_authorize", {
      p_order_id: null,
      p_order_number: body.order_number,
      p_order_access_secret: body.order_access_secret,
      p_user_id: null,
    });
    if (error) throw new Error("order_access_denied");
    const row = firstRow(data);
    if (!row) throw new Error("order_access_denied");
    return { order: row, email: row.customer_email };
  }
  throw new Error("order_access_denied");
}

async function createOrReplayAttempt(admin: ReturnType<typeof serviceClient>, orderId: string, key: string) {
  if (key.length < 16 || key.length > 200) throw new Error("invalid_idempotency_key");
  const keyHash = await sha256Hex(`${orderId}:${key}`);
  const { data, error } = await admin.rpc("kp_payment_attempt_create", {
    p_order_id: orderId,
    p_idempotency_hash: keyHash,
  });
  if (error) throw new Error(error.message.includes("active payment attempt")
    ? "active_payment_attempt_exists" : "payment_attempt_create_failed");
  const row = firstRow(data);
  if (!row) throw new Error("payment_attempt_create_failed");
  return row;
}

async function initializePayment(admin: ReturnType<typeof serviceClient>, body: Record<string, unknown>, req: Request) {
  if (typeof body.idempotency_key !== "string") throw new Error("invalid_idempotency_key");
  const { order, email } = await authorizeOrder(admin, body, req);
  const customerEmail = typeof email === "string" && email.includes("@") ? email : null;
  if (!customerEmail) throw new Error("customer_email_required");

  const attempt = await createOrReplayAttempt(admin, order.order_id, body.idempotency_key);
  if (attempt.attempt_status === "pending" && attempt.authorization_url) {
    return {
      attempt_id: attempt.attempt_id,
      reference: attempt.provider_reference,
      amount_minor: Number(attempt.amount_minor),
      currency: attempt.currency,
      authorization_url: attempt.authorization_url,
      status: "pending",
    };
  }
  if (attempt.attempt_status !== "created") throw new Error("payment_attempt_not_initializable");

  const initialized = await providerRequest("/transaction/initialize", "POST", {
    email: customerEmail,
    amount: String(attempt.amount_minor),
    currency: attempt.currency,
    reference: attempt.provider_reference,
    metadata: {
      platform: "KREATIVE_POD",
      order_number: order.order_number,
      payment_attempt_id: attempt.attempt_id,
    },
  });
  const authorizationUrl = initialized.data?.authorization_url;
  const accessCode = initialized.data?.access_code;
  const returnedReference = initialized.data?.reference;
  if (typeof authorizationUrl !== "string" ||
      new URL(authorizationUrl).origin !== "https://checkout.paystack.com" ||
      typeof accessCode !== "string" || returnedReference !== attempt.provider_reference) {
    throw new Error("invalid_paystack_initialization_response");
  }

  const { data, error } = await admin.rpc("kp_payment_attempt_mark_initialized", {
    p_attempt_id: attempt.attempt_id,
    p_access_code: accessCode,
    p_authorization_url: authorizationUrl,
    p_provider_message: typeof initialized.message === "string" ? initialized.message : null,
  });
  if (error) throw new Error("payment_attempt_update_failed");
  const saved = firstRow(data);
  if (!saved?.authorization_url) throw new Error("payment_attempt_update_failed");
  return {
    attempt_id: saved.attempt_id,
    reference: saved.provider_reference,
    amount_minor: Number(saved.amount_minor),
    currency: saved.currency,
    authorization_url: saved.authorization_url,
    status: saved.attempt_status,
  };
}

async function verifyAndApply(admin: ReturnType<typeof serviceClient>, reference: string) {
  if (!/^[A-Za-z0-9.=-]{8,100}$/.test(reference)) throw new Error("invalid_payment_reference");
  const { data: attempts, error: attemptError } = await admin.from("kp_payment_attempts")
    .select("id,order_id,provider_reference,amount_minor,currency,status")
    .eq("provider", "paystack").eq("provider_reference", reference).limit(1);
  const attempt = firstRow(attempts);
  if (attemptError || !attempt) throw new Error("payment_reference_not_found");

  const verified = await providerRequest(`/transaction/verify/${encodeURIComponent(reference)}`, "GET");
  const check = validatePaystackTransaction(verified.data, {
    reference,
    amountMinor: Number(attempt.amount_minor),
    currency: attempt.currency,
    mode: 'test',
  });
  if (!check.valid) throw new Error(check.reason);

  const transactionId = verified.data.id == null ? null : String(verified.data.id);
  if (transactionId !== null && !/^\d{1,20}$/.test(transactionId)) {
    throw new Error("invalid_provider_transaction_id");
  }
  // Only a safe, non-negative integer from the server-verified response is
  // accepted as fee evidence. Missing or malformed fees remain NULL (accounting hold).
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

async function handleWebhook(admin: ReturnType<typeof serviceClient>, req: Request, rawBody: string) {
  const signingSecret = Deno.env.get("PAYSTACK_WEBHOOK_SECRET") ?? "";
  const signature = req.headers.get("Paystack-Signature");
  if (!await verifyPaystackSignature(rawBody, signature, signingSecret)) {
    return reply({ error: "invalid_webhook_signature" }, 401);
  }

  let payload: Record<string, unknown>;
  try { payload = JSON.parse(rawBody); } catch { return reply({ error: "invalid_json" }, 400); }
  const redacted = redactPaystackWebhook(payload);
  const payloadHash = await sha256Hex(rawBody);
  const providerEventId = `paystack:${redacted.event}:${redacted.transaction_id ?? redacted.reference ?? payloadHash}`;
  let claimedForProcessing = false;
  const { error: insertError } = await admin.from("kp_payment_webhook_events").insert({
    provider: "paystack",
    provider_event_id: providerEventId,
    provider_reference: redacted.reference,
    event_type: redacted.event,
    payload_hash: payloadHash,
    signature_valid: true,
    redacted_payload: redacted,
    processing_status: redacted.event === "charge.success" ? "received" : "ignored",
    processed_at: redacted.event === "charge.success" ? null : new Date().toISOString(),
  });
  if (insertError?.code === "23505") {
    const { data: claimed, error: claimError } = await admin.rpc("kp_payment_webhook_claim", {
      p_provider_event_id: providerEventId,
      p_stale_after: "2 minutes",
    });
    if (claimError) return reply({ error: "webhook_retry_claim_failed" }, 503);
    if (!claimed) return reply({ received: true, duplicate: true });
    claimedForProcessing = true;
  } else if (insertError) {
    return reply({ error: "webhook_evidence_write_failed" }, 500);
  }
  if (redacted.event !== "charge.success" || !redacted.reference) {
    await admin.from("kp_payment_webhook_events").update({
      processing_status: "ignored", processed_at: new Date().toISOString(), processing_started_at: null,
    }).eq("provider", "paystack").eq("provider_event_id", providerEventId);
    return reply({ received: true, processed: false });
  }

  if (redacted.event === "charge.success" && !claimedForProcessing) {
    const { data: claimed, error: claimError } = await admin.rpc("kp_payment_webhook_claim", {
      p_provider_event_id: providerEventId,
      p_stale_after: "2 minutes",
    });
    if (claimError) return reply({ error: "webhook_claim_failed" }, 503);
    if (!claimed) return reply({ received: true, duplicate: true });
    claimedForProcessing = true;
  }

  try {
    const result = await verifyAndApply(admin, redacted.reference);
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

  const rawBody = await req.text();
  let body: Record<string, unknown>;
  try {
    const parsed = JSON.parse(rawBody);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return reply({ error: "invalid_json" }, 400);
    body = parsed;
  } catch { return reply({ error: "invalid_json" }, 400); }

  const config = serverConfig();
  if (!config) return reply({ error: "payment_service_unavailable" }, 503);
  if (body.action !== "status" && !config.paymentsEnabled) {
    return reply({ error: "paystack_test_integration_disabled" }, 503);
  }
  if (!Deno.env.get("PAYSTACK_WEBHOOK_SECRET")?.startsWith("whsec_")) {
    if (body.action === "webhook") return reply({ error: "webhook_signing_secret_missing" }, 503);
  }

  const admin = serviceClient(config);
  try {
    if (body.action === "webhook") return await handleWebhook(admin, req, rawBody);
    if (body.action === "status") {
      const authHeader = req.headers.get("Authorization");
      let userId: string | null = null;
      if (authHeader?.startsWith("Bearer ")) {
        const caller = createClient(config.url, config.anonKey, {
          global: { headers: { Authorization: authHeader } },
          auth: { persistSession: false, autoRefreshToken: false },
        });
        const { data } = await caller.auth.getUser();
        userId = data.user?.id ?? null;
      }
      const guest = typeof body.order_number === "string" && typeof body.order_access_secret === "string";
      if (userId && typeof body.order_id === "string") {
        const { data, error } = await admin.rpc("kp_payment_customer_status", {
          p_order_id: body.order_id, p_order_number: null, p_order_access_secret: null, p_user_id: userId,
        });
        if (error) throw new Error("order_access_denied");
        return reply(firstRow(data));
      }
      if (!userId && guest) {
        const { data, error } = await admin.rpc("kp_payment_customer_status", {
          p_order_id: null, p_order_number: body.order_number,
          p_order_access_secret: body.order_access_secret, p_user_id: null,
        });
        if (error) throw new Error("order_access_denied");
        return reply(firstRow(data));
      }
      throw new Error("order_access_denied");
    }
    if (body.action === "initialize") {
      const result = await initializePayment(admin, body, req);
      return reply(result);
    }
    if (body.action === "verify") {
      const { order } = await authorizeOrder(admin, body, req);
      let reference = typeof body.reference === "string" ? body.reference : null;
      if (!reference) {
        const { data: attempts, error } = await admin.from("kp_payment_attempts")
          .select("provider_reference").eq("order_id", order.order_id)
          .eq("provider", "paystack").order("created_at", { ascending: false }).limit(1);
        const latest = firstRow(attempts);
        if (error || !latest?.provider_reference) return reply({ error: "payment_reference_not_found" }, 404);
        reference = latest.provider_reference;
      }
      const { data: attempt, error } = await admin.from("kp_payment_attempts")
        .select("id").eq("order_id", order.order_id).eq("provider_reference", reference).maybeSingle();
      if (error || !attempt) return reply({ error: "payment_reference_not_found" }, 404);
      const result = await verifyAndApply(admin, reference);
      return reply({ attempt_id: result?.attempt_id, payment_status: result?.payment_status });
    }
    return reply({ error: "unsupported_action" }, 400);
  } catch (error) {
    const message = error instanceof Error ? error.message : "payment_request_failed";
    const status = message === "order_access_denied" ? 403
      : message === "customer_email_required" ? 422
      : message === "payment_reference_not_found" ? 404
      : message === "active_payment_attempt_exists" ? 409
      : message.startsWith("invalid_") ? 400 : 502;
    return reply({ error: status >= 500 ? "payment_request_failed" : message }, status);
  }
});
