import assert from "node:assert/strict";
import { createHmac } from "node:crypto";

const base = process.env.SUPABASE_URL;
const anon = process.env.SUPABASE_ANON_KEY;
const secret = "whsec_kp_webhook_ci_secret";
if (!base || !anon) throw new Error("SUPABASE_URL and SUPABASE_ANON_KEY are required");
const endpoint = `${base}/functions/v1/kreative-pod-paystack-webhook`;
const headers = { apikey: anon, Authorization: `Bearer ${anon}`, "Content-Type": "application/json" };

function signature(body, timestamp = Math.floor(Date.now() / 1000)) {
  const digest = createHmac("sha512", secret).update(`${timestamp}.`).update(body).digest("hex");
  return `t=${timestamp},v1=whk_ci1234:${digest}`;
}
async function send(payload, signed = true) {
  const body = JSON.stringify(payload);
  return fetch(endpoint, {
    method: "POST",
    headers: { ...headers, ...(signed ? { "Paystack-Signature": signature(body) } : {}) },
    body,
  });
}

const options = await fetch(endpoint, { method: "OPTIONS", headers });
assert.equal(options.status, 200);
const get = await fetch(endpoint, { headers });
assert.equal(get.status, 405);

const invalid = await send({ event: "ping", data: {} }, false);
assert.equal(invalid.status, 401, "unsigned requests must be rejected");

const ping = await send({ event: "ping", data: {} });
assert.equal(ping.status, 200);
assert.deepEqual(await ping.json(), { received: true, ping: true });

const unionShopEvent = await send({
  event: "charge.success",
  data: {
    id: 123456,
    reference: "UNION-SHOP-ORDER-12345",
    amount: 5000,
    currency: "KES",
    status: "success",
    metadata: { platform: "TIMAU_UNION_SHOP" },
  },
});
assert.equal(unionShopEvent.status, 200);
assert.deepEqual(await unionShopEvent.json(), { received: true, ignored: true });

const missingPlatform = await send({
  event: "charge.success",
  data: { id: 123457, reference: "KP-ABCDEFGH12345678", amount: 5000, currency: "KES", status: "success" },
});
assert.equal(missingPlatform.status, 200);
assert.deepEqual(await missingPlatform.json(), { received: true, ignored: true });

console.log("KREATIVE POD webhook HTTP tests passed: method/CORS, timestamped Paystack signature, unsigned rejection, signed ping, and strict Union/untagged isolation.");
