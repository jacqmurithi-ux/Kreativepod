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
 * Verify Paystack's timestamped signing-secret header against the exact raw
 * request bytes. A previous secret may be supplied during Paystack's rotation
 * overlap; each v1 entry is checked against every configured secret.
 */
export async function verifyPaystackSignature(
  rawBody,
  header,
  signingSecrets,
  now = Math.floor(Date.now() / 1000),
) {
  if (!(typeof rawBody === "string" || rawBody instanceof Uint8Array) ||
      typeof header !== "string" || !header) return false;
  const secrets = (Array.isArray(signingSecrets) ? signingSecrets : [signingSecrets])
    .filter((secret) => typeof secret === "string" && secret.startsWith("whsec_"));
  if (secrets.length === 0 || !Number.isSafeInteger(now)) return false;

  let timestamp = null;
  const signatures = [];
  for (const part of header.split(",")) {
    const separator = part.indexOf("=");
    if (separator < 0) continue;
    const key = part.slice(0, separator).trim();
    const value = part.slice(separator + 1).trim();
    if (key === "t") {
      if (timestamp !== null || !/^\d{9,12}$/.test(value)) return false;
      timestamp = Number(value);
      if (!Number.isSafeInteger(timestamp)) return false;
    } else if (key === "v1") {
      const split = value.indexOf(":");
      if (split > 0) signatures.push({ keyId: value.slice(0, split), hex: value.slice(split + 1) });
    }
  }

  if (timestamp === null || signatures.length === 0 ||
      Math.abs(now - timestamp) > 300) return false;

  const bodyBytes = typeof rawBody === "string" ? encoder.encode(rawBody) : rawBody;
  const prefix = encoder.encode(`${timestamp}.`);
  const message = new Uint8Array(prefix.length + bodyBytes.length);
  message.set(prefix, 0);
  message.set(bodyBytes, prefix.length);

  for (const secret of secrets) {
    const key = await crypto.subtle.importKey(
      "raw",
      encoder.encode(secret),
      { name: "HMAC", hash: "SHA-512" },
      false,
      ["sign"],
    );
    const digest = await crypto.subtle.sign("HMAC", key, message);
    const expected = [...new Uint8Array(digest)]
      .map((byte) => byte.toString(16).padStart(2, "0")).join("");
    for (const entry of signatures) {
      if (/^whk_[A-Za-z0-9_-]{4,100}$/.test(entry.keyId) &&
          /^[0-9a-f]{128}$/.test(entry.hex) &&
          constantTimeHexEqual(entry.hex, expected)) return true;
    }
  }
  return false;
}

// Paystack's verified transaction API returns fees in provider minor units.
// Keep absent, unsafe, negative, or non-numeric values as NULL accounting evidence.
export function extractPaystackProviderChargeMinor(data) {
  const fees = data && typeof data === "object" && !Array.isArray(data) ? data.fees : null;
  return typeof fees === "number" && Number.isSafeInteger(fees) && fees >= 0 ? fees : null;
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
