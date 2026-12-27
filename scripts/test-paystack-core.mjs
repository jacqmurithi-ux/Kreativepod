import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import {
  constantTimeHexEqual,
  extractPaystackProviderChargeMinor,
  hmacSha512Hex,
  isPaystackTestMode,
  redactPaystackWebhook,
  sha256Hex,
  validatePaystackTransaction,
  verifyPaystackSignature,
} from "../supabase/functions/_shared/paystack-core.js";

const body = JSON.stringify({ event: "charge.success", data: { id: 42, reference: "KP-ABC12345", amount: 12500, currency: "KES", status: "success", customer: { email: "private@example.com" } } });
const secret = "whsec_test_signing_secret_for_ci";
const previousSecret = "whsec_previous_signing_secret_for_ci";
const now = 1760270400;
function signature(rawBody, signingSecret = secret, timestamp = now, keyId = "whk_abcd1234") {
  const digest = createHmac("sha512", signingSecret)
    .update(`${timestamp}.`).update(rawBody).digest("hex");
  return `t=${timestamp},v1=${keyId}:${digest}`;
}
const digest = createHmac("sha512", secret).update(`${now}.`).update(body).digest("hex");
const signed = signature(body);

assert.equal(await sha256Hex("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
assert.equal(await hmacSha512Hex(secret, body), createHmac("sha512", secret).update(body).digest("hex"));
assert.equal(constantTimeHexEqual(digest, digest), true);
assert.equal(constantTimeHexEqual(digest, digest.slice(1)), false);

// Paystack's documented t + "." + exact raw-body algorithm.
assert.equal(await verifyPaystackSignature(body, signed, secret, now), true);
assert.equal(await verifyPaystackSignature(new TextEncoder().encode(body), signed, secret, now), true);
assert.equal(await verifyPaystackSignature(body + " ", signed, secret, now), false);
assert.equal(await verifyPaystackSignature(body, signature(body, secret, now - 301), secret, now), false);
assert.equal(await verifyPaystackSignature(body, signature(body, secret, now + 301), secret, now), false);
assert.equal(await verifyPaystackSignature(body, signature(body, secret, now - 300), secret, now), true);
assert.equal(await verifyPaystackSignature(body, signature(body, secret, now + 300), secret, now), true);
assert.equal(await verifyPaystackSignature(body, `t=${now},t=${now},v1=whk_abcd1234:${digest}`, secret, now), false);
assert.equal(await verifyPaystackSignature(body, `t=${now},v1=whk_oldkey:${"0".repeat(128)},v1=whk_abcd1234:${digest}`, secret, now), true);
const rotatedHeader = `${signature(body, previousSecret, now, "whk_oldkey")},v1=whk_newkey:${digest}`;
assert.equal(await verifyPaystackSignature(body, rotatedHeader, [secret, previousSecret], now), true);
assert.equal(await verifyPaystackSignature(body, "v1=bad", secret, now), false);
assert.equal(await verifyPaystackSignature(body, signed, "sk_test_not_a_webhook_secret", now), false);

// Verified fee parsing: zero is valid evidence; missing or malformed data stays NULL.
assert.equal(extractPaystackProviderChargeMinor({ fees: 125 }), 125);
assert.equal(extractPaystackProviderChargeMinor({ fees: 0 }), 0);
assert.equal(extractPaystackProviderChargeMinor({}), null);
assert.equal(extractPaystackProviderChargeMinor({ fees: null }), null);
assert.equal(extractPaystackProviderChargeMinor({ fees: "125" }), null);
assert.equal(extractPaystackProviderChargeMinor({ fees: -1 }), null);
assert.equal(extractPaystackProviderChargeMinor({ fees: Number.MAX_SAFE_INTEGER + 1 }), null);
assert.equal(extractPaystackProviderChargeMinor(null), null);

const expected = { reference: "KP-ABC12345", amountMinor: 12500, currency: "KES" };
assert.deepEqual(validatePaystackTransaction({
  reference: expected.reference, amount: 12500, currency: "KES", domain: "test", status: "success",
}, expected), { valid: true, status: "success" });
assert.equal(validatePaystackTransaction({
  reference: expected.reference, amount: 12501, currency: "KES", status: "success",
}, expected).reason, "amount_mismatch");
assert.equal(validatePaystackTransaction({
  reference: expected.reference, amount: 12500, currency: "NGN", status: "success",
}, expected).reason, "currency_mismatch");
assert.equal(validatePaystackTransaction({
  reference: "other", amount: 12500, currency: "KES", status: "success",
}, expected).reason, "reference_mismatch");
assert.equal(validatePaystackTransaction({
  reference: expected.reference, amount: 12500, currency: "KES", status: "unknown",
}, expected).reason, "unknown_provider_status");
assert.equal(validatePaystackTransaction({
  reference: expected.reference, amount: 12500, currency: "KES", domain: "live", status: "success",
}, { ...expected, mode: "test" }).reason, "provider_mode_mismatch");

assert.equal(isPaystackTestMode({
  PAYSTACK_TRANSACTIONS_ENABLED: "true", PAYSTACK_MODE: "test", PAYSTACK_SECRET_KEY: "sk_test_ci_only",
}), true);
assert.equal(isPaystackTestMode({
  PAYSTACK_TRANSACTIONS_ENABLED: "false", PAYSTACK_MODE: "test", PAYSTACK_SECRET_KEY: "sk_test_ci_only",
}), false);
assert.equal(isPaystackTestMode({
  PAYSTACK_TRANSACTIONS_ENABLED: "true", PAYSTACK_MODE: "live", PAYSTACK_SECRET_KEY: "sk_live_never",
}), false);

const redacted = redactPaystackWebhook(JSON.parse(body));
assert.equal(redacted.reference, "KP-ABC12345");
assert.equal(redacted.transaction_id, "42");
assert.equal("customer" in redacted, false);
assert.equal(JSON.stringify(redacted).includes("private@example.com"), false);

console.log("Paystack core tests passed: timestamped raw-byte HMAC, 300-second replay window, duplicate timestamp rejection, multiple v1/key rotation, KES amount/reference checks, test-only key guard and webhook redaction.");
