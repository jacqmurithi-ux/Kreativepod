const encoder = new TextEncoder();

export async function sha256Hex(value) {
  const bytes = typeof value === "string" ? encoder.encode(value) : value;
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

export async function hmacSha512Hex(secret, value) {
  const key = await crypto.subtle.importKey(
    "raw",
    encoder.encode(secret),
    { name: "HMAC", hash: "SHA-512" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign("HMAC", key, encoder.encode(value));
  return [...new Uint8Array(signature)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

export function constantTimeHexEqual(left, right) {
  if (typeof left !== "string" || typeof right !== "string" ||
      left.length !== right.length || !/^[0-9a-f]+$/i.test(left) || !/^[0-9a-f]+$/i.test(right)) {
    return false;
  }
  let difference = 0;
  for (let index = 0; index < left.length; index += 1) {
    difference |= left.charCodeAt(index) ^ right.charCodeAt(index);
  }
  return difference === 0;
}

/**
 * Paystack's current signing-secret format:
 * Paystack-Signature: t=<unix-seconds>,v1=<webhook-key-id>:<HMAC-SHA512>
 * The HMAC is computed over the exact raw request body. Multiple v1 values
 * are accepted during signing-secret rotation.
 */
export async function verifyPaystackSignature(rawBody, header, signingSecret) {
  if (typeof rawBody !== "string" || !header || !signingSecret?.startsWith("whsec_")) return false;
  const fields = header.split(",").map((part) => part.trim());
  const timestamp = fields.find((part) => part.startsWith("t="))?.slice(2);
  if (!timestamp || !/^\d{9,12}$/.test(timestamp)) return false;
  const signatures = fields.filter((part) => part.startsWith("v1=")).map((part) => part.slice(3));
  if (signatures.length === 0) return false;
  const expected = await hmacSha512Hex(signingSecret, rawBody);
  return signatures.some((entry) => {
    const separator = entry.indexOf(":");
    if (separator < 1) return false;
    const keyId = entry.slice(0, separator);
    const signature = entry.slice(separator + 1);
    return /^whk_[A-Za-z0-9_-]{4,100}$/.test(keyId) &&
      /^[0-9a-f]{128}$/.test(signature) &&
      constantTimeHexEqual(signature, expected);
  });
}

export function validatePaystackTransaction(data, expected) {
  if (!data || typeof data !== "object" || Array.isArray(data)) {
    return { valid: false, reason: "invalid_provider_payload" };
  }
  const amount = typeof data.amount === "string" ? Number(data.amount) : data.amount;
  const expectedAmount = Number(expected.amountMinor);
  if (!Number.isSafeInteger(amount) || amount !== expectedAmount) {
    return { valid: false, reason: "amount_mismatch" };
  }
  if (typeof data.currency !== "string" || data.currency.toUpperCase() !== expected.currency) {
    return { valid: false, reason: "currency_mismatch" };
  }
  if (typeof data.reference !== "string" || data.reference !== expected.reference) {
    return { valid: false, reason: "reference_mismatch" };
  }
  if (expected.mode === "test" && data.domain !== "test") {
    return { valid: false, reason: "provider_mode_mismatch" };
  }
  const allowed = new Set(["success", "failed", "abandoned", "pending", "ongoing", "processing", "reversed"]);
  if (!allowed.has(data.status)) return { valid: false, reason: "unknown_provider_status" };
  return { valid: true, status: data.status };
}

export function redactPaystackWebhook(payload) {
  const data = payload && typeof payload === "object" ? payload.data : null;
  return {
    event: typeof payload?.event === "string" ? payload.event.slice(0, 120) : "unknown",
    transaction_id: data && (typeof data.id === "number" || /^\d+$/.test(String(data.id ?? "")))
      ? String(data.id) : null,
    reference: typeof data?.reference === "string" ? data.reference.slice(0, 100) : null,
    status: typeof data?.status === "string" ? data.status.slice(0, 40) : null,
    amount: Number.isSafeInteger(Number(data?.amount)) ? Number(data.amount) : null,
    currency: typeof data?.currency === "string" ? data.currency.slice(0, 3).toUpperCase() : null,
    paid_at: typeof data?.paid_at === "string" ? data.paid_at.slice(0, 40) : null,
  };
}

export function isPaystackTestMode(env) {
  return env?.PAYSTACK_TRANSACTIONS_ENABLED === "true" &&
    env?.PAYSTACK_MODE === "test" &&
    typeof env?.PAYSTACK_SECRET_KEY === "string" &&
    env.PAYSTACK_SECRET_KEY.startsWith("sk_test_");
}
