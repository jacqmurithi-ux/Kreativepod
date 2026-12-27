import assert from "node:assert/strict";

const base = process.env.SUPABASE_URL;
const anon = process.env.SUPABASE_ANON_KEY;
if (!base || !anon) throw new Error("SUPABASE_URL and SUPABASE_ANON_KEY are required");
const endpoint = `${base}/functions/v1/paystack-payments`;

const gatewayHeaders = { apikey: anon, Authorization: `Bearer ${anon}` };
const options = await fetch(endpoint, { method: "OPTIONS", headers: gatewayHeaders });
assert.equal(options.status, 200);

const get = await fetch(endpoint, { headers: gatewayHeaders });
assert.equal(get.status, 405);

for (const body of [
  { action: "initialize", order_number: "KP-TEST-ORDER", order_access_secret: "a".repeat(64), idempotency_key: "ci-idempotency-key-0001" },
  { action: "verify", order_number: "KP-TEST-ORDER", order_access_secret: "a".repeat(64), reference: "KP-TESTREF123" },
  { action: "webhook" },

]) {
  const response = await fetch(endpoint, {
    method: "POST",
    headers: { "Content-Type": "application/json", apikey: anon, Authorization: `Bearer ${anon}` },
    body: JSON.stringify(body),
  });
  assert.equal(response.status, 503);
  const payload = await response.json();
  assert.equal(payload.error, "paystack_test_integration_disabled");
}
const status = await fetch(endpoint, {
  method: "POST",
  headers: { "Content-Type": "application/json", apikey: anon, Authorization: `Bearer ${anon}` },
  body: JSON.stringify({ action: "status", order_number: "KP-TEST-ORDER", order_access_secret: "a".repeat(64) }),
});
assert.equal(status.status, 403, "customer status remains available but requires a valid guest order secret while checkout is disabled");
console.log("Paystack Edge Function safety tests passed: provider actions fail closed while disabled; status remains authorization-protected.");
