import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { createClient } from '@supabase/supabase-js';

const url = process.env.SUPABASE_URL || process.env.API_URL;
const anonKey = process.env.SUPABASE_ANON_KEY || process.env.ANON_KEY;
const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY || process.env.SERVICE_ROLE_KEY;
assert(url && anonKey && serviceRoleKey, 'Local Supabase URL, anon key and service-role key are required.');

const admin = createClient(url, serviceRoleKey, { auth: { autoRefreshToken: false, persistSession: false } });
const suffix = randomUUID().replaceAll('-', '').slice(0, 12);
const password = 'KP-order-' + randomUUID() + '-Aa9!';
const users = [];
const ids = { orders: [], carts: [], products: [], creator: null, creators: [], variants: [], publicPhotos: [], paymentAttempts: [], webhookEvents: [], fulfilments: [] };

async function must(result, label) {
  if (result.error) throw new Error(label + ': ' + result.error.message + ' [' + (result.error.code ?? 'no-code') + ']');
  return result.data;
}
async function createMember(label) {
  const email = label + '-' + suffix + '@example.test';
  const { data, error } = await admin.auth.admin.createUser({ email, password, email_confirm: true });
  if (error || !data.user) throw new Error('create ' + label + ': ' + (error?.message ?? 'missing user'));
  users.push(data.user.id);
  const client = createClient(url, anonKey, { auth: { autoRefreshToken: false, persistSession: false } });
  await must(await client.auth.signInWithPassword({ email, password }), 'sign in ' + label);
  return { user: data.user, client };
}

try {
  const creator = await createMember('kp-order-creator');
  ids.creator = creator.user.id;
  ids.creators.push(creator.user.id);
  await must(await admin.from('creator_memberships').insert({ user_id: creator.user.id, status: 'active' }), 'activate fixture creator');
  await must(await admin.from('creator_profiles').insert({
    user_id: creator.user.id, slug: 'order-fixture-' + suffix, display_name: 'Order Fixture Creator', bio: 'Temporary integration fixture.',
  }), 'create fixture creator profile');

  const { data: product, error: productError } = await admin.from('products').insert({
    creator_id: creator.user.id, slug: 'pickup-stock-' + suffix, name: 'Pickup stock race fixture',
    description: 'Temporary physical product for isolated order integration tests.',
    product_type: 'physical', status: 'draft', currency: 'KES',
    base_price_minor: 25000,
  }).select('id').single();
  if (productError || !product) throw new Error('create draft fixture product: ' + (productError?.message ?? 'missing product'));
  ids.products.push(product.id);

  const publicPhotoPath = `${creator.user.id}/${product.id}/pickup-runtime-${suffix}.png`;
  ids.publicPhotos.push(publicPhotoPath);
  const imageBytes = Buffer.from('89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000b49444154789c636000020000050001a5f645400000000049454e44ae426082', 'hex');
  const uploadedPhoto = await admin.storage.from('kp-product-media-public').upload(
    publicPhotoPath, new Blob([imageBytes], { type: 'image/png' }), { contentType: 'image/png', upsert: false },
  );
  if (uploadedPhoto.error) throw new Error('upload pickup runtime public photo: ' + uploadedPhoto.error.message);
  await must(await admin.from('product_media').insert({
    product_id: product.id, storage_path: publicPhotoPath, alt_text: 'Pickup runtime test product photo',
    sort_order: 0, is_primary: true,
  }), 'create primary public product photo metadata');
  const { data: publishedProduct, error: publishError } = await admin.from('products').update({
    status: 'published', published_at: new Date().toISOString(),
  }).eq('id', product.id).select('id').single();
  if (publishError || !publishedProduct) throw new Error('publish photo-backed fixture product: ' + (publishError?.message ?? 'missing product'));

  const { data: variant, error: variantError } = await admin.from('product_variants').insert({
    product_id: product.id, sku: 'RACE-' + suffix, name: 'Single unit', price_minor: 25000, is_active: true,
  }).select('id').single();
  if (variantError || !variant) throw new Error('create fixture variant: ' + (variantError?.message ?? 'missing variant'));
  ids.variants.push(variant.id);
  await must(await admin.from('inventory').insert({ variant_id: variant.id, quantity_on_hand: 1, quantity_reserved: 0 }), 'create one-unit inventory fixture');

  const { data: emptyVariant, error: emptyVariantError } = await admin.from('product_variants').insert({
    product_id: product.id, sku: 'EMPTY-' + suffix, name: 'Out-of-stock line', price_minor: 15000, is_active: true,
  }).select('id').single();
  if (emptyVariantError || !emptyVariant) throw new Error('create out-of-stock variant: ' + (emptyVariantError?.message ?? 'missing variant'));
  ids.variants.push(emptyVariant.id);
  await must(await admin.from('inventory').insert({ variant_id: emptyVariant.id, quantity_on_hand: 0, quantity_reserved: 0 }), 'create zero-stock inventory fixture');

  const { data: secondAvailableVariant, error: secondAvailableError } = await admin.from('product_variants').insert({
    product_id: product.id, sku: 'EXPIRY-' + suffix, name: 'Second expiry line', price_minor: 18000, is_active: true,
  }).select('id').single();
  if (secondAvailableError || !secondAvailableVariant) throw new Error('create second available variant: ' + (secondAvailableError?.message ?? 'missing variant'));
  ids.variants.push(secondAvailableVariant.id);
  await must(await admin.from('inventory').insert({ variant_id: secondAvailableVariant.id, quantity_on_hand: 1, quantity_reserved: 0 }), 'create second available inventory fixture');

  // A second active creator proves that one customer order can atomically snapshot
  // catalogue lines owned by distinct creators.
  const secondCreator = await createMember('kp-order-second-creator');
  ids.creators.push(secondCreator.user.id);
  await must(await admin.from('creator_memberships').insert({ user_id: secondCreator.user.id, status: 'active' }), 'activate second fixture creator');
  await must(await admin.from('creator_profiles').insert({
    user_id: secondCreator.user.id, slug: 'order-fixture-second-' + suffix,
    display_name: 'Second Order Fixture Creator', bio: 'Temporary second integration fixture.',
  }), 'create second fixture creator profile');
  const { data: secondProduct, error: secondProductError } = await admin.from('products').insert({
    creator_id: secondCreator.user.id, slug: 'second-creator-stock-' + suffix,
    name: 'Second creator fixture product', description: 'Temporary second creator product.',
    product_type: 'physical', status: 'draft',
    currency: 'KES', base_price_minor: 25000,
  }).select('id').single();
  if (secondProductError || !secondProduct) throw new Error('create second creator product: ' + (secondProductError?.message ?? 'missing product'));
  ids.products.push(secondProduct.id);
  const secondPhotoPath = `${secondCreator.user.id}/${secondProduct.id}/pickup-runtime-${suffix}.png`;
  ids.publicPhotos.push(secondPhotoPath);
  const secondPhotoUpload = await admin.storage.from('kp-product-media-public').upload(
    secondPhotoPath, new Blob([imageBytes], { type: 'image/png' }), { contentType: 'image/png', upsert: false },
  );
  if (secondPhotoUpload.error) throw new Error('upload second creator public product photo: ' + secondPhotoUpload.error.message);
  await must(await admin.from('product_media').insert({
    product_id: secondProduct.id, storage_path: secondPhotoPath,
    alt_text: 'Second creator pickup runtime test product photo', sort_order: 0, is_primary: true,
  }), 'create second creator primary public product photo metadata');
  const { data: secondPublishedProduct, error: secondPublishError } = await admin.from('products').update({
    status: 'published', published_at: new Date().toISOString(),
  }).eq('id', secondProduct.id).select('id').single();
  if (secondPublishError || !secondPublishedProduct) throw new Error('publish second creator photo-backed fixture: ' + (secondPublishError?.message ?? 'missing product'));
  const { data: secondCreatorVariant, error: secondCreatorVariantError } = await admin.from('product_variants').insert({
    product_id: secondProduct.id, sku: 'SECOND-' + suffix, name: 'Second creator unit',
    price_minor: 25000, is_active: true,
  }).select('id').single();
  if (secondCreatorVariantError || !secondCreatorVariant) throw new Error('create second creator variant: ' + (secondCreatorVariantError?.message ?? 'missing variant'));
  ids.variants.push(secondCreatorVariant.id);
  await must(await admin.from('inventory').insert({
    variant_id: secondCreatorVariant.id, quantity_on_hand: 2, quantity_reserved: 0,
  }), 'create second creator inventory');

  const memberA = await createMember('kp-order-member-a');
  const memberB = await createMember('kp-order-member-b');
  const cartA = await must(await memberA.client.rpc('kp_cart_add_item', {
    p_product_id: product.id, p_variant_id: variant.id, p_quantity: 1,
  }), 'add product to member A cart');
  const cartB = await must(await memberB.client.rpc('kp_cart_add_item', {
    p_product_id: product.id, p_variant_id: variant.id, p_quantity: 1,
  }), 'add product to member B cart');
  assert.equal(cartA.length, 1);
  assert.equal(cartB.length, 1);
  ids.carts.push(cartA[0].cart_id, cartB[0].cart_id);

  const keyA = 'pickup-race-member-a-' + randomUUID();
  const keyB = 'pickup-race-member-b-' + randomUUID();
  const attempts = await Promise.all([
    memberA.client.rpc('kp_order_create_pickup', { p_idempotency_key: keyA }),
    memberB.client.rpc('kp_order_create_pickup', { p_idempotency_key: keyB }),
  ]);
  const successes = attempts.filter(x => !x.error);
  const failures = attempts.filter(x => x.error);
  assert.equal(successes.length, 1, 'exactly one concurrent buyer reserves the single available unit');
  assert.equal(failures.length, 1, 'the competing buyer is rejected when stock is exhausted');
  const winner = attempts[0].error ? memberB : memberA;
  const winningKey = attempts[0].error ? keyB : keyA;
  const order = successes[0].data?.[0];
  assert(order?.order_id, 'winning request returns an order id');
  ids.orders.push(order.order_id);

  const replay = await must(await winner.client.rpc('kp_order_create_pickup', {
    p_idempotency_key: winningKey,
  }), 'replay completed pickup-order request');
  assert.equal(replay[0].order_id, order.order_id, 'duplicate idempotency key returns the original order');
  assert.equal(replay[0].order_number, order.order_number, 'duplicate idempotency key returns the original order number');

  const orderRows = await must(await admin.from('kp_orders').select('id').eq('id', order.order_id), 'count winning order');
  assert.equal(orderRows.length, 1, 'idempotent replay does not create a second order');
  const reservations = await must(await admin.from('kp_inventory_reservations').select('id,quantity,status,expires_at').eq('order_id', order.order_id), 'read winning reservation');
  assert.equal(reservations.length, 1, 'winning order creates one reservation');
  assert.equal(reservations[0].status, 'reserved');
  const stockBefore = await must(await admin.from('inventory').select('quantity_on_hand,quantity_reserved').eq('variant_id', variant.id).single(), 'read reserved stock');
  assert.equal(stockBefore.quantity_reserved, 1, 'one available unit is reserved exactly once');

  const expiredAt = Date.now() - 60_000;
  await must(await admin.from('kp_inventory_reservations').update({
    reserved_at: new Date(expiredAt - 60_000).toISOString(),
    expires_at: new Date(expiredAt).toISOString(),
  }).eq('id', reservations[0].id), 'expire reservation fixture');
  const processed = await must(await admin.rpc('kp_inventory_expire_pickup_reservations', { p_batch_size: 10 }), 'run service-role expiry worker');
  assert.equal(processed, 1, 'expiry worker processes exactly one expired reservation');

  const afterReservation = await must(await admin.from('kp_inventory_reservations').select('status,released_at').eq('id', reservations[0].id).single(), 'verify released reservation');
  assert.equal(afterReservation.status, 'expired');
  assert(afterReservation.released_at, 'expired reservation has release timestamp');
  const stockAfter = await must(await admin.from('inventory').select('quantity_on_hand,quantity_reserved').eq('variant_id', variant.id).single(), 'verify released stock');
  assert.equal(stockAfter.quantity_on_hand, 1);
  assert.equal(stockAfter.quantity_reserved, 0, 'expiry worker restores the reserved-stock counter');
  const expiredOrder = await must(await admin.from('kp_orders').select('status,payment_status').eq('id', order.order_id).single(), 'verify expired order');
  assert.equal(expiredOrder.status, 'expired', 'order expires after its final live reservation is released');
  assert.equal(expiredOrder.payment_status, 'unpaid', 'expiry does not imply payment');

  // A multi-line order must roll back its earlier successful reservation when a later line is out of stock.
  const memberC = await createMember('kp-order-member-c');
  const firstLine = await must(await memberC.client.rpc('kp_cart_add_item', {
    p_product_id: product.id, p_variant_id: variant.id, p_quantity: 1,
  }), 'add available first line to atomic rollback cart');
  const secondLine = await must(await memberC.client.rpc('kp_cart_add_item', {
    p_product_id: product.id, p_variant_id: emptyVariant.id, p_quantity: 1,
  }), 'add unavailable second line to atomic rollback cart');
  assert.equal(firstLine[0].cart_id, secondLine[0].cart_id, 'both lines belong to one active cart');
  ids.carts.push(firstLine[0].cart_id);
  const rollbackAttempt = await memberC.client.rpc('kp_order_create_pickup', {
    p_idempotency_key: 'pickup-atomic-rollback-' + randomUUID(),
  });
  assert(rollbackAttempt.error, 'multi-line order fails when its later line has no stock');
  const rollbackStock = await must(await admin.from('inventory').select('variant_id,quantity_reserved')
    .in('variant_id', [variant.id, emptyVariant.id]), 'verify atomic stock rollback');
  assert.equal(rollbackStock.find(x => x.variant_id === variant.id).quantity_reserved, 0,
    'earlier line reservation rolls back when a later line fails');
  assert.equal(rollbackStock.find(x => x.variant_id === emptyVariant.id).quantity_reserved, 0,
    'unavailable line never increments reserved stock');
  const rollbackCart = await must(await admin.from('kp_carts').select('status')
    .eq('id', firstLine[0].cart_id).single(), 'verify failed order leaves cart active');
  assert.equal(rollbackCart.status, 'active', 'failed multi-line order does not convert the cart');
  const rollbackOrders = await must(await admin.from('kp_orders').select('id')
    .eq('customer_user_id', memberC.user.id), 'verify failed order leaves no order');
  assert.equal(rollbackOrders.length, 0, 'failed multi-line order leaves no partial order');

  // Two expiry workers compete for a two-line order. Each reservation must be released once.
  const memberD = await createMember('kp-order-member-d');
  const expiryLineA = await must(await memberD.client.rpc('kp_cart_add_item', {
    p_product_id: product.id, p_variant_id: variant.id, p_quantity: 1,
  }), 'add first line to multi-reservation expiry cart');
  const expiryLineB = await must(await memberD.client.rpc('kp_cart_add_item', {
    p_product_id: product.id, p_variant_id: secondAvailableVariant.id, p_quantity: 1,
  }), 'add second line to multi-reservation expiry cart');
  assert.equal(expiryLineA[0].cart_id, expiryLineB[0].cart_id);
  ids.carts.push(expiryLineA[0].cart_id);
  const expiryOrderRows = await must(await memberD.client.rpc('kp_order_create_pickup', {
    p_idempotency_key: 'pickup-multi-expiry-' + randomUUID(),
  }), 'create two-line order for competing expiry workers');
  const expiryOrder = expiryOrderRows[0];
  ids.orders.push(expiryOrder.order_id);
  const multiReservations = await must(await admin.from('kp_inventory_reservations')
    .select('id,variant_id,quantity,status').eq('order_id', expiryOrder.order_id), 'read multi-line expiry reservations');
  assert.equal(multiReservations.length, 2, 'two-line order creates two independent reservation rows');
  const past = Date.now() - 120_000;
  for (const reservation of multiReservations) {
    await must(await admin.from('kp_inventory_reservations').update({
      reserved_at: new Date(past - 60_000).toISOString(),
      expires_at: new Date(past).toISOString(),
    }).eq('id', reservation.id), 'backdate multi-line reservation');
  }
  const workerResults = await Promise.all([
    admin.rpc('kp_inventory_expire_pickup_reservations', { p_batch_size: 1 }),
    admin.rpc('kp_inventory_expire_pickup_reservations', { p_batch_size: 1 }),
  ]);
  for (const result of workerResults) if (result.error) throw new Error('competing expiry worker: ' + result.error.message);
  assert.equal(workerResults.reduce((sum, result) => sum + result.data, 0), 2,
    'competing bounded workers process both expired reservation rows exactly once');
  const multiAfter = await must(await admin.from('kp_inventory_reservations')
    .select('status,released_at,variant_id').eq('order_id', expiryOrder.order_id), 'verify multi-line expiry completion');
  assert(multiAfter.every(row => row.status === 'expired' && row.released_at),
    'both reservations reach terminal expired state with release timestamps');
  const multiStock = await must(await admin.from('inventory').select('variant_id,quantity_reserved')
    .in('variant_id', [variant.id, secondAvailableVariant.id]), 'verify competing workers restored stock');
  assert(multiStock.every(row => row.quantity_reserved === 0),
    'competing workers restore both reserved-stock counters without double release');
  const multiOrderStatus = await must(await admin.from('kp_orders').select('status,payment_status')
    .eq('id', expiryOrder.order_id).single(), 'verify multi-line order expiry');
  assert.equal(multiOrderStatus.status, 'expired');
  assert.equal(multiOrderStatus.payment_status, 'unpaid');
  const repeatExpiry = await must(await admin.rpc('kp_inventory_expire_pickup_reservations', { p_batch_size: 10 }),
    'repeat expiry worker after completion');
  assert.equal(repeatExpiry, 0, 'repeated expiry invocation is idempotent after all rows are released');

  // Server-authoritative pricing is re-read at order time, not trusted from the cart UI.
  const memberE = await createMember('kp-order-multi-creator');
  await must(await memberE.client.rpc('kp_cart_add_item', {
    p_product_id: product.id, p_variant_id: variant.id, p_quantity: 1,
  }), 'add first creator item to multi-creator cart');
  await must(await memberE.client.rpc('kp_cart_add_item', {
    p_product_id: secondProduct.id, p_variant_id: secondCreatorVariant.id, p_quantity: 1,
  }), 'add second creator item to multi-creator cart');
  await must(await admin.from('product_variants').update({ price_minor: 30000 }).eq('id', variant.id),
    'change catalogue price after cart add to prove server-side repricing');
  const multiCreatorRows = await must(await memberE.client.rpc('kp_order_create_pickup', {
    p_idempotency_key: 'pickup-multi-creator-' + randomUUID(),
  }), 'create multi-creator pickup order');
  const multiCreatorOrder = multiCreatorRows[0];
  ids.orders.push(multiCreatorOrder.order_id);
  assert.equal(multiCreatorOrder.total_minor, 55000,
    'order total uses the current server-side price for both creator lines');
  const snapshotRows = await must(await admin.from('kp_order_items')
    .select('creator_id,product_id,variant_id,quantity,unit_price_minor,list_subtotal_minor')
    .eq('order_id', multiCreatorOrder.order_id), 'read multi-creator order snapshots');
  assert.equal(snapshotRows.length, 2, 'one order contains both creator items');
  assert.deepEqual(new Set(snapshotRows.map(row => row.creator_id)),
    new Set([creator.user.id, secondCreator.user.id]),
    'order snapshots preserve both distinct creator owners');
  assert(snapshotRows.some(row => row.variant_id === variant.id && row.unit_price_minor === 30000),
    'snapshot uses repriced authoritative amount rather than stale cart amount');
  assert(snapshotRows.some(row => row.variant_id === secondCreatorVariant.id && row.unit_price_minor === 25000),
    'second creator line preserves its own authoritative amount');
  const snapshotMutation = await admin.from('kp_order_items')
    .update({ unit_price_minor: 1 }).eq('order_id', multiCreatorOrder.order_id);
  assert(snapshotMutation.error, 'even service-role update cannot rewrite immutable order-item snapshots');
  assert.match(snapshotMutation.error.message, /immutable/i,
    'snapshot mutation fails with the explicit immutability guard');

  // Exercise the real database payment-attempt RPCs with synthetic provider evidence.
  // No Paystack HTTP request or financial transaction is made by this local test.
  const prematurePaid = await admin.from('kp_orders').update({
    status: 'paid', payment_status: 'paid',
  }).eq('id', multiCreatorOrder.order_id);
  assert(prematurePaid.error,
    'a privileged direct order update cannot create fulfilment without a verified Paystack attempt');
  const stillUnpaid = await must(await admin.from('kp_orders').select('status,payment_status')
    .eq('id', multiCreatorOrder.order_id).single(), 'verify unverified order remains unpaid');
  assert.equal(stillUnpaid.status, 'pending_payment');
  assert.equal(stillUnpaid.payment_status, 'unpaid');

  const paymentKey = 'paystack-runtime-' + randomUUID();
  const paymentKeyHash = createHash('sha256')
    .update(multiCreatorOrder.order_id + ':' + paymentKey).digest('hex');
  const paymentAttemptRows = await must(await admin.rpc('kp_payment_attempt_create', {
    p_order_id: multiCreatorOrder.order_id,
    p_idempotency_hash: paymentKeyHash,
  }), 'create server-priced Paystack attempt');
  const paymentAttempt = paymentAttemptRows[0];
  assert(paymentAttempt?.attempt_id, 'payment attempt RPC returns an attempt id');
  ids.paymentAttempts.push(paymentAttempt.attempt_id);
  assert.equal(Number(paymentAttempt.amount_minor), 55000, 'payment amount comes from the immutable order total');
  assert.equal(paymentAttempt.currency, 'KES');
  assert.equal(paymentAttempt.attempt_status, 'created');

  const resumeHash = createHash('sha256')
    .update(multiCreatorOrder.order_id + ':payment-resume-' + randomUUID()).digest('hex');
  const resumedAttempt = await must(await admin.rpc('kp_payment_attempt_create', {
    p_order_id: multiCreatorOrder.order_id,
    p_idempotency_hash: resumeHash,
  }), 'resume active payment attempt with a fresh browser key');
  assert.equal(resumedAttempt[0].attempt_id, paymentAttempt.attempt_id,
    'a second browser key resumes the one active attempt rather than creating another attempt');

  const initializedAttempt = await must(await admin.rpc('kp_payment_attempt_mark_initialized', {
    p_attempt_id: paymentAttempt.attempt_id,
    p_access_code: 'ci-synthetic-access-code',
    p_authorization_url: 'https://checkout.paystack.com/ci-synthetic',
    p_provider_message: 'Synthetic CI initialization',
  }), 'record synthetic hosted-checkout initialization');
  assert.equal(initializedAttempt[0].attempt_status, 'pending');
  assert.equal(initializedAttempt[0].authorization_url, 'https://checkout.paystack.com/ci-synthetic');

  const badAmount = await admin.rpc('kp_payment_attempt_apply_verification', {
    p_provider_reference: paymentAttempt.provider_reference,
    p_provider_status: 'success',
    p_amount_minor: 55001,
    p_currency: 'KES',
    p_provider_transaction_id: '987654321',
  });
  assert(badAmount.error, 'verification rejects an amount mismatch without changing payment state');
  const badCurrency = await admin.rpc('kp_payment_attempt_apply_verification', {
    p_provider_reference: paymentAttempt.provider_reference,
    p_provider_status: 'success',
    p_amount_minor: 55000,
    p_currency: 'USD',
    p_provider_transaction_id: '987654321',
  });
  assert(badCurrency.error, 'verification rejects a currency mismatch without changing payment state');

  const verified = await must(await admin.rpc('kp_payment_attempt_apply_verification', {
    p_provider_reference: paymentAttempt.provider_reference,
    p_provider_status: 'success',
    p_amount_minor: 55000,
    p_currency: 'KES',
    p_provider_transaction_id: '987654321',
  }), 'apply synthetic server-verified payment evidence');
  assert.equal(verified[0].attempt_status, 'succeeded');
  assert.equal(verified[0].payment_status, 'paid');
  const paidOrder = await must(await admin.from('kp_orders').select('status,payment_status')
    .eq('id', multiCreatorOrder.order_id).single(), 'read payment-verified order');
  assert.equal(paidOrder.status, 'paid');
  assert.equal(paidOrder.payment_status, 'paid');

  const consumedReservations = await must(await admin.from('kp_inventory_reservations')
    .select('status,quantity,consumed_at').eq('order_id', multiCreatorOrder.order_id),
    'read reservations consumed by verified payment');
  assert.equal(consumedReservations.length, 2, 'both physical order lines have a reservation');
  assert(consumedReservations.every(row => row.status === 'consumed' && row.consumed_at),
    'verified payment consumes each reservation exactly once');
  const consumedStock = await must(await admin.from('inventory')
    .select('variant_id,quantity_on_hand,quantity_reserved')
    .in('variant_id', [variant.id, secondCreatorVariant.id]), 'read stock after payment consumption');
  assert(consumedStock.every(row => row.quantity_reserved === 0),
    'payment consumption releases the reserved-stock counters');
  assert.equal(consumedStock.find(row => row.variant_id === variant.id).quantity_on_hand, 0,
    'paid order decrements first creator on-hand stock');
  assert.equal(consumedStock.find(row => row.variant_id === secondCreatorVariant.id).quantity_on_hand, 1,
    'paid order decrements second creator on-hand stock');

  const creatorFulfilmentRows = await must(await creator.client.from('kp_fulfilments')
    .select('id,creator_id,status,delivery_method').eq('order_id', multiCreatorOrder.order_id),
    'creator reads own fulfilment group');
  assert.equal(creatorFulfilmentRows.length, 1, 'first creator sees exactly one fulfilment group');
  assert.equal(creatorFulfilmentRows[0].creator_id, creator.user.id);
  assert.equal(creatorFulfilmentRows[0].status, 'pending');
  ids.fulfilments.push(creatorFulfilmentRows[0].id);
  const secondCreatorFulfilmentRows = await must(await secondCreator.client.from('kp_fulfilments')
    .select('id,creator_id,status,delivery_method').eq('order_id', multiCreatorOrder.order_id),
    'second creator reads own fulfilment group');
  assert.equal(secondCreatorFulfilmentRows.length, 1, 'second creator sees exactly one fulfilment group');
  assert.equal(secondCreatorFulfilmentRows[0].creator_id, secondCreator.user.id);
  ids.fulfilments.push(secondCreatorFulfilmentRows[0].id);
  const firstCreatorItems = await must(await creator.client.from('kp_fulfilment_items')
    .select('order_item_id,creator_id').eq('fulfilment_id', creatorFulfilmentRows[0].id),
    'creator reads own fulfilment items');
  assert.equal(firstCreatorItems.length, 1);
  assert(firstCreatorItems.every(row => row.creator_id === creator.user.id),
    'creator fulfilment items remain owner scoped');

  const unauthorizedFulfilment = await memberE.client.rpc('kp_creator_fulfilment_transition', {
    p_fulfilment_id: creatorFulfilmentRows[0].id,
    p_target_status: 'preparing',
    p_request_id: randomUUID(),
    p_dispatch_reference: null,
  });
  assert(unauthorizedFulfilment.error, 'non-creator customer cannot advance another creator fulfilment');

  const invalidTransition = await creator.client.rpc('kp_creator_fulfilment_transition', {
    p_fulfilment_id: creatorFulfilmentRows[0].id,
    p_target_status: 'ready',
    p_request_id: randomUUID(),
    p_dispatch_reference: null,
  });
  assert(invalidTransition.error, 'creator cannot skip the preparing transition');

  const preparingRequestId = randomUUID();
  const preparing = await must(await creator.client.rpc('kp_creator_fulfilment_transition', {
    p_fulfilment_id: creatorFulfilmentRows[0].id,
    p_target_status: 'preparing',
    p_request_id: preparingRequestId,
    p_dispatch_reference: null,
  }), 'creator advances paid fulfilment to preparing');
  assert.equal(preparing[0].result_fulfilment_id, creatorFulfilmentRows[0].id,
    'transition RPC returns its result id without colliding with table column names');
  assert.equal(preparing[0].fulfilment_status, 'preparing');
  const preparingReplay = await must(await creator.client.rpc('kp_creator_fulfilment_transition', {
    p_fulfilment_id: creatorFulfilmentRows[0].id,
    p_target_status: 'preparing',
    p_request_id: preparingRequestId,
    p_dispatch_reference: null,
  }), 'replay creator fulfilment transition');
  assert.equal(preparingReplay[0].fulfilment_status, 'preparing',
    'same request id replays idempotently');
  const ready = await must(await creator.client.rpc('kp_creator_fulfilment_transition', {
    p_fulfilment_id: creatorFulfilmentRows[0].id,
    p_target_status: 'ready',
    p_request_id: randomUUID(),
    p_dispatch_reference: null,
  }), 'creator advances fulfilment to ready');
  assert.equal(ready[0].fulfilment_status, 'ready');
  const completed = await must(await creator.client.rpc('kp_creator_fulfilment_transition', {
    p_fulfilment_id: creatorFulfilmentRows[0].id,
    p_target_status: 'completed',
    p_request_id: randomUUID(),
    p_dispatch_reference: null,
  }), 'creator completes pickup fulfilment');
  assert.equal(completed[0].fulfilment_status, 'completed');

  const secondPreparing = await must(await secondCreator.client.rpc('kp_creator_fulfilment_transition', {
    p_fulfilment_id: secondCreatorFulfilmentRows[0].id,
    p_target_status: 'preparing',
    p_request_id: randomUUID(),
    p_dispatch_reference: null,
  }), 'second creator advances own fulfilment');
  assert.equal(secondPreparing[0].fulfilment_status, 'preparing');

  const attemptEvidence = await must(await admin.from('kp_payment_attempts')
    .select('status,provider_transaction_id,authorization_url,provider_response')
    .eq('id', paymentAttempt.attempt_id).single(), 'read payment attempt evidence');
  assert.equal(attemptEvidence.status, 'succeeded');
  assert.equal(String(attemptEvidence.provider_transaction_id), '987654321');
  assert.equal(attemptEvidence.authorization_url, 'https://checkout.paystack.com/ci-synthetic');
  assert.equal(JSON.stringify(attemptEvidence.provider_response).includes('ci-synthetic-access-code'), false,
    'the provider access code is not persisted in the response snapshot');

  await must(await admin.rpc('kp_payment_attempt_apply_verification', {
    p_provider_reference: paymentAttempt.provider_reference,
    p_provider_status: 'success',
    p_amount_minor: 55000,
    p_currency: 'KES',
    p_provider_transaction_id: '987654321',
  }), 'replay successful payment verification');
  const paymentAudit = await must(await admin.from('kp_commerce_audit_events')
    .select('action,resource_id').eq('action', 'paystack_payment_verified')
    .eq('resource_id', multiCreatorOrder.order_id), 'read successful payment audit');
  assert.equal(paymentAudit.length, 1, 'repeated successful verification does not duplicate the payment audit');
  const paymentOutbox = await must(await admin.from('kp_outbox_events')
    .select('event_type').eq('aggregate_id', multiCreatorOrder.order_id)
    .eq('event_type', 'commerce.payment.succeeded'), 'read payment success outbox event');
  assert.equal(paymentOutbox.length, 1, 'repeated successful verification does not duplicate the payment outbox event');

  const customerStatusRows = await must(await admin.rpc('kp_payment_customer_status', {
    p_order_id: multiCreatorOrder.order_id,
    p_order_number: null,
    p_order_access_secret: null,
    p_user_id: memberE.user.id,
  }), 'read authorized customer payment status');
  assert.equal(customerStatusRows[0].payment_status, 'paid');
  assert.equal(customerStatusRows[0].attempts.length, 1, 'customer status exposes the redacted attempt timeline');
  assert.equal(customerStatusRows[0].attempts[0].provider_reference, paymentAttempt.provider_reference);
  assert.equal(customerStatusRows[0].reservation_active, false,
    'payment status reports reservations consumed atomically when payment was verified');

  const webhookEventId = 'paystack:charge.success:recovery-' + randomUUID();
  const webhookRow = await must(await admin.from('kp_payment_webhook_events').insert({
    provider: 'paystack', provider_event_id: webhookEventId, provider_reference: paymentAttempt.provider_reference,
    event_type: 'charge.success', payload_hash: createHash('sha256').update(webhookEventId).digest('hex'),
    signature_valid: true, redacted_payload: { event: 'charge.success', reference: paymentAttempt.provider_reference },
    processing_status: 'received',
  }).select('id').single(), 'create synthetic webhook recovery event');
  ids.webhookEvents.push(webhookRow.id);
  const claimRace = await Promise.all([
    admin.rpc('kp_payment_webhook_claim', { p_provider_event_id: webhookEventId, p_stale_after: '2 minutes' }),
    admin.rpc('kp_payment_webhook_claim', { p_provider_event_id: webhookEventId, p_stale_after: '2 minutes' }),
  ]);
  for (const result of claimRace) if (result.error) throw new Error('webhook claim race: ' + result.error.message);
  assert.equal(claimRace.filter(result => result.data === true).length, 1,
    'only one concurrent webhook delivery can claim a received event');
  assert.equal(claimRace.filter(result => result.data === false).length, 1,
    'a concurrent duplicate cannot steal a fresh processing lease');
  await must(await admin.from('kp_payment_webhook_events').update({
    processing_started_at: new Date(Date.now() - 180000).toISOString(),
  }).eq('id', webhookRow.id), 'age webhook processing lease');
  const recoveredClaim = await must(await admin.rpc('kp_payment_webhook_claim', {
    p_provider_event_id: webhookEventId, p_stale_after: '2 minutes',
  }), 'reclaim stale webhook lease');
  assert.equal(recoveredClaim, true, 'stale webhook processing lease can be reclaimed safely');

  const expiredPaymentKeyHash = createHash('sha256').update(order.order_id + ':expired-payment-attempt').digest('hex');
  const expiredAttempt = await admin.rpc('kp_payment_attempt_create', {
    p_order_id: order.order_id,
    p_idempotency_hash: expiredPaymentKeyHash,
  });
  assert(expiredAttempt.error, 'payment attempt creation rejects an expired order whose inventory reservation was released');

  console.log('PASS: order concurrency/expiry, synthetic Paystack verification, atomic stock consumption, creator-isolated paid fulfilment groups, guarded idempotent fulfilment transitions, customer status and webhook recovery; no provider HTTP or real transaction.');
} finally {
  if (ids.webhookEvents.length) await admin.from('kp_payment_webhook_events').delete().in('id', ids.webhookEvents);
  if (ids.paymentAttempts.length) {
    await admin.from('kp_payment_attempts').delete().in('id', ids.paymentAttempts);
    await admin.from('kp_commerce_audit_events').delete().in('resource_id', ids.paymentAttempts);
  }
  if (ids.orders.length) {
    if (ids.fulfilments.length) {
      await admin.from('kp_commerce_audit_events').delete().in('resource_id', ids.fulfilments);
      await admin.from('kp_outbox_events').delete().in('aggregate_id', ids.fulfilments);
    }
    await admin.from('kp_fulfilment_items').delete().in('order_id', ids.orders);
    await admin.from('kp_fulfilments').delete().in('order_id', ids.orders);
    await admin.from('kp_inventory_reservations').delete().in('order_id', ids.orders);
    await admin.from('kp_order_items').delete().in('order_id', ids.orders);
    await admin.from('kp_commerce_audit_events').delete().in('resource_id', ids.orders);
    await admin.from('kp_outbox_events').delete().in('aggregate_id', ids.orders);
    await admin.from('kp_orders').delete().in('id', ids.orders);
  }
  if (ids.carts.length) {
    await admin.from('kp_cart_items').delete().in('cart_id', ids.carts);
    await admin.from('kp_carts').delete().in('id', ids.carts);
  }
  if (ids.variants.length) {
    await admin.from('inventory').delete().in('variant_id', ids.variants);
    await admin.from('product_variants').delete().in('id', ids.variants);
  }
  if (ids.products.length) await admin.from('product_media').delete().in('product_id', ids.products);
  if (ids.publicPhotos.length) await admin.storage.from('kp-product-media-public').remove(ids.publicPhotos);
  if (ids.products.length) await admin.from('products').delete().in('id', ids.products);
  if (ids.creator) {
    for (const creatorId of ids.creators) {
      await admin.from('creator_profiles').delete().eq('user_id', creatorId);
      await admin.from('creator_memberships').delete().eq('user_id', creatorId);
    }
  }
  for (const id of users) await admin.auth.admin.deleteUser(id);
}
