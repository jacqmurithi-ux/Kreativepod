import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { readFile, writeFile } from 'node:fs/promises';
import { createClient } from '@supabase/supabase-js';

const mode = process.argv[2];
const manifestPath = process.argv[3] || '/tmp/kp-supabase-recovery-manifest.json';
const url = process.env.SUPABASE_URL || process.env.API_URL;
const anonKey = process.env.SUPABASE_ANON_KEY || process.env.ANON_KEY;
const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY || process.env.SERVICE_ROLE_KEY;
assert(url && anonKey && serviceRoleKey, 'A local Supabase URL, anon key and service-role key are required.');

const admin = createClient(url, serviceRoleKey, { auth: { autoRefreshToken: false, persistSession: false } });
const hash = (bytes) => createHash('sha256').update(bytes).digest('hex');
const must = (result, label) => {
  if (result.error) throw new Error(label + ': ' + result.error.message + ' [' + (result.error.code ?? 'no-code') + '] ' + (result.error.details ?? ''));
  return result.data;
};
const getManifest = async () => JSON.parse(await readFile(manifestPath, 'utf8'));

async function createFixture() {
  const suffix = randomUUID();
  const password = 'KP-Recovery-' + randomUUID() + '-Aa9!';
  const memberEmail = 'kp-recovery-member-' + suffix + '@example.test';
  const creatorEmail = 'kp-recovery-creator-' + suffix + '@example.test';
  const createdUserIds = [];
  const createdProductIds = [];
  const createdObjectPaths = [];
  const createdPublicObjectPaths = [];
  const createdNotificationIds = [];
  const objectBytes = Buffer.from('89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000b49444154789c636000020000050001a5f645400000000049454e44ae426082', 'hex');
  const objectFileName = 'kp-recovery-' + suffix + '.png';

  try {
    const memberResult = await admin.auth.admin.createUser({ email: memberEmail, password, email_confirm: true, user_metadata: { recovery_fixture: true } });
    if (memberResult.error || !memberResult.data.user) throw new Error('Create recovery member: ' + (memberResult.error?.message ?? 'missing user'));
    const member = memberResult.data.user;
    createdUserIds.push(member.id);

    const creatorResult = await admin.auth.admin.createUser({ email: creatorEmail, password, email_confirm: true, user_metadata: { recovery_fixture: true } });
    if (creatorResult.error || !creatorResult.data.user) throw new Error('Create recovery creator: ' + (creatorResult.error?.message ?? 'missing user'));
    const creator = creatorResult.data.user;
    createdUserIds.push(creator.id);

    must(await admin.from('creator_memberships').insert({ user_id: creator.id, status: 'active' }), 'Create recovery creator membership');
    must(await admin.from('creator_profiles').insert({
      user_id: creator.id, slug: 'kp-recovery-' + suffix.slice(0, 8), display_name: 'Recovery Fixture Creator', bio: 'Disposable local restore rehearsal.',
    }), 'Create recovery creator profile');

    const draftResult = await admin.from('products').insert({
      creator_id: creator.id, slug: 'kp-recovery-draft-' + suffix.slice(0, 8), name: 'Recovery Draft Product',
      description: 'Disposable local recovery fixture.', product_type: 'physical', status: 'draft',
      currency: 'KES', base_price_minor: 2500,
    }).select('id').single();
    if (draftResult.error || !draftResult.data) throw new Error('Create recovery draft product: ' + (draftResult.error?.message ?? 'missing product'));
    const draftProduct = draftResult.data;
    createdProductIds.push(draftProduct.id);

    const publishedResult = await admin.from('products').insert({
      creator_id: creator.id, slug: 'kp-recovery-published-' + suffix.slice(0, 8), name: 'Recovery Published Product',
      description: 'Disposable published catalogue fixture for member bookmarks.', product_type: 'digital',
      status: 'draft', currency: 'KES', base_price_minor: 1500,
    }).select('id').single();
    if (publishedResult.error || !publishedResult.data) throw new Error('Create recovery draft published-product fixture: ' + (publishedResult.error?.message ?? 'missing product'));
    const publishedProduct = publishedResult.data;
    createdProductIds.push(publishedProduct.id);

    const publicObjectPath = creator.id + '/' + publishedProduct.id + '/kp-recovery-public-' + suffix + '.png';
    createdPublicObjectPaths.push(publicObjectPath);
    const publicUpload = await admin.storage.from('kp-product-media-public').upload(publicObjectPath, new Blob([objectBytes], { type: 'image/png' }), { contentType: 'image/png', upsert: false });
    if (publicUpload.error) throw new Error('Upload recovery public product photo: ' + publicUpload.error.message);
    const publicMediaResult = await admin.from('product_media').insert({
      product_id: publishedProduct.id, storage_path: publicObjectPath, alt_text: 'Recovery published product photo', sort_order: 0, is_primary: true,
    }).select('id').single();
    if (publicMediaResult.error || !publicMediaResult.data) throw new Error('Create recovery published product media metadata: ' + (publicMediaResult.error?.message ?? 'missing row'));
    const publishResult = await admin.from('products').update({ status: 'published', published_at: new Date().toISOString() }).eq('id', publishedProduct.id);
    must(publishResult, 'Publish recovery product after public primary photo exists');

    const variantResult = await admin.from('product_variants').insert({
      product_id: draftProduct.id, name: 'Recovery Default Variant', price_minor: 2500, attributes: { size: 'fixture' },
    }).select('id').single();
    if (variantResult.error || !variantResult.data) throw new Error('Create recovery variant: ' + (variantResult.error?.message ?? 'missing variant'));
    const variant = variantResult.data;
    must(await admin.from('inventory').insert({ variant_id: variant.id, quantity_on_hand: 7 }), 'Create recovery inventory');

    const objectPath = creator.id + '/' + draftProduct.id + '/' + objectFileName;
    createdObjectPaths.push(objectPath);
    const upload = await admin.storage.from('kp-product-media').upload(objectPath, new Blob([objectBytes], { type: 'image/png' }), { contentType: 'image/png', upsert: false });
    if (upload.error) throw new Error('Upload recovery object bytes: ' + upload.error.message);
    const mediaResult = await admin.from('product_media').insert({
      product_id: draftProduct.id, storage_path: objectPath, alt_text: 'Recovery fixture object', sort_order: 0, is_primary: true,
    }).select('id').single();
    if (mediaResult.error || !mediaResult.data) throw new Error('Create recovery media metadata: ' + (mediaResult.error?.message ?? 'missing row'));

    must(await admin.from('member_saved_products').insert({ user_id: member.id, product_id: publishedProduct.id }), 'Create recovery saved-product row');
    const notificationResult = await admin.from('user_notifications').insert({
      user_id: member.id, event_type: 'creator_reactivated', title: 'Recovery fixture notification',
      body: 'This private notification must survive the restore.',
    }).select('id').single();
    if (notificationResult.error || !notificationResult.data) throw new Error('Create recovery notification: ' + (notificationResult.error?.message ?? 'missing row'));
    createdNotificationIds.push(notificationResult.data.id);

    const manifest = {
      member: { id: member.id, email: memberEmail, password },
      creator: { id: creator.id, email: creatorEmail },
      creatorMembershipStatus: 'active',
      draftProductId: draftProduct.id,
      publishedProductId: publishedProduct.id,
      variantId: variant.id,
      mediaId: mediaResult.data.id,
      publishedMediaId: publicMediaResult.data.id,
      publishedPublicObjectPath: publicObjectPath,
      savedProductId: publishedProduct.id,
      notificationId: notificationResult.data.id,
      bucketId: 'kp-product-media',
      publicBucketId: 'kp-product-media-public',
      objectPath,
      objectFileName,
      objectSha256: hash(objectBytes),
      createdUserIds,
      createdProductIds,
      createdObjectPaths,
      createdPublicObjectPaths,
      createdNotificationIds,
    };
    await writeFile(manifestPath, JSON.stringify(manifest, null, 2), { mode: 0o600 });
    console.log('Created recovery fixtures: 2 Auth users, creator membership/profile, 2 products, variant, inventory, private and public media metadata/objects, saved product and notification.');
  } catch (error) {
    for (const path of createdObjectPaths) await admin.storage.from('kp-product-media').remove([path]).catch(() => {});
    for (const path of createdPublicObjectPaths) await admin.storage.from('kp-product-media-public').remove([path]).catch(() => {});
    for (const id of createdProductIds) { try { await admin.from('products').delete().eq('id', id); } catch {} }
    for (const id of createdUserIds) await admin.auth.admin.deleteUser(id).catch(() => {});
    throw error;
  }
}

async function verifyFixture() {
  const m = await getManifest();
  for (const [label, user] of [['member', m.member], ['creator', m.creator]]) {
    const authUser = must(await admin.auth.admin.getUserById(user.id), 'Read restored ' + label + ' through Auth admin API').user;
    assert.equal(authUser.id, user.id, label + ' Auth UUID is preserved');
    assert.equal(authUser.email, user.email, label + ' Auth email is preserved');
  }

  const signedIn = createClient(url, anonKey, { auth: { autoRefreshToken: false, persistSession: false } });
  const signIn = await signedIn.auth.signInWithPassword({ email: m.member.email, password: m.member.password });
  if (signIn.error) throw new Error('Restored Auth password login failed: ' + signIn.error.message);
  assert.equal(signIn.data.user.id, m.member.id, 'restored Auth password login resolves to the original member UUID');

  const profile = must(await admin.from('profiles').select('id').eq('id', m.member.id).single(), 'Read restored member profile');
  assert.equal(profile.id, m.member.id);
  const membership = must(await admin.from('creator_memberships').select('user_id,status').eq('user_id', m.creator.id).single(), 'Read restored creator membership');
  assert.equal(membership.status, m.creatorMembershipStatus);
  const creatorProfile = must(await admin.from('creator_profiles').select('user_id,slug').eq('user_id', m.creator.id).single(), 'Read restored creator profile');
  assert.equal(creatorProfile.user_id, m.creator.id);
  assert(creatorProfile.slug.startsWith('kp-recovery-'));

  const draft = must(await admin.from('products').select('id,creator_id,status').eq('id', m.draftProductId).single(), 'Read restored draft product');
  assert.equal(draft.creator_id, m.creator.id);
  assert.equal(draft.status, 'draft');
  const published = must(await admin.from('products').select('id,creator_id,status').eq('id', m.publishedProductId).single(), 'Read restored published product');
  assert.equal(published.creator_id, m.creator.id);
  assert.equal(published.status, 'published');

  const variant = must(await admin.from('product_variants').select('id,product_id').eq('id', m.variantId).single(), 'Read restored product variant');
  assert.equal(variant.product_id, m.draftProductId);
  const inventory = must(await admin.from('inventory').select('variant_id,quantity_on_hand').eq('variant_id', m.variantId).single(), 'Read restored inventory');
  assert.equal(inventory.quantity_on_hand, 7);
  const media = must(await admin.from('product_media').select('id,product_id,storage_path').eq('id', m.mediaId).single(), 'Read restored product media metadata');
  assert.equal(media.product_id, m.draftProductId);
  assert.equal(media.storage_path, m.objectPath);
  const publishedMedia = must(await admin.from('product_media').select('id,product_id,storage_path,is_primary').eq('id', m.publishedMediaId).single(), 'Read restored published product media metadata');
  assert.equal(publishedMedia.product_id, m.publishedProductId);
  assert.equal(publishedMedia.storage_path, m.publishedPublicObjectPath);
  assert.equal(publishedMedia.is_primary, true);

  const saved = must(await admin.from('member_saved_products').select('user_id,product_id').eq('user_id', m.member.id).eq('product_id', m.savedProductId).single(), 'Read restored member saved-product relationship');
  assert.equal(saved.user_id, m.member.id);
  assert.equal(saved.product_id, m.publishedProductId);
  const notification = must(await admin.from('user_notifications').select('id,user_id,title').eq('id', m.notificationId).single(), 'Read restored member notification');
  assert.equal(notification.user_id, m.member.id);
  assert.equal(notification.title, 'Recovery fixture notification');

  const bucket = must(await admin.storage.getBucket(m.bucketId), 'Read restored private Storage bucket metadata');
  assert.equal(bucket.public, false, 'restored product media bucket remains private');
  const downloaded = must(await admin.storage.from(m.bucketId).download(m.objectPath), 'Download restored private Storage object bytes');
  const bytes = Buffer.from(await downloaded.arrayBuffer());
  assert.equal(hash(bytes), m.objectSha256, 'restored private Storage object bytes match the original SHA-256');
  const publicDownloaded = must(await admin.storage.from(m.publicBucketId).download(m.publishedPublicObjectPath), 'Download restored public product photo bytes');
  const publicBytes = Buffer.from(await publicDownloaded.arrayBuffer());
  assert.equal(hash(publicBytes), m.objectSha256, 'restored public product photo bytes match the original SHA-256');

  console.log('PASS: Supabase Auth identities and password login, profile, creator membership/profile, product ownership/status, variant, inventory, media metadata, member bookmark, notification, private bucket and actual object bytes reconcile.');
}

async function exportObject(bucketId, objectPath, label) {
  const m = await getManifest();
  const outputPath = process.argv[4];
  assert(outputPath, 'An output path for the Storage object backup is required.');
  const downloaded = must(await admin.storage.from(bucketId).download(objectPath), 'Download source ' + label);
  const bytes = Buffer.from(await downloaded.arrayBuffer());
  assert.equal(hash(bytes), m.objectSha256, 'source ' + label + ' bytes match fixture SHA-256');
  await writeFile(outputPath, bytes, { mode: 0o600 });
  console.log('PASS: exported actual ' + label + ' bytes through the source local Storage API; SHA-256 ' + hash(bytes));
}

async function importObject(bucketId, objectPath, label) {
  const m = await getManifest();
  const inputPath = process.argv[4];
  assert(inputPath, 'An input path for the Storage object backup is required.');
  const bytes = await readFile(inputPath);
  assert.equal(hash(bytes), m.objectSha256, label + ' backup file matches fixture SHA-256');
  const uploaded = await admin.storage.from(bucketId).upload(objectPath, new Blob([bytes], { type: 'image/png' }), {
    contentType: 'image/png', upsert: true,
  });
  if (uploaded.error) throw new Error('Restore ' + label + ' through target local Storage API: ' + uploaded.error.message);
  console.log('PASS: restored actual ' + label + ' bytes through the target local Storage API; SHA-256 ' + hash(bytes));
}

async function cleanupFixture() {
  let m;
  try { m = await getManifest(); } catch { return; }
  for (const path of m.createdObjectPaths ?? []) await admin.storage.from(m.bucketId).remove([path]).catch(() => {});
  for (const path of m.createdPublicObjectPaths ?? []) await admin.storage.from(m.publicBucketId).remove([path]).catch(() => {});
  for (const id of m.createdProductIds ?? []) { try { await admin.from('products').delete().eq('id', id); } catch {} }
  for (const id of m.createdUserIds ?? []) await admin.auth.admin.deleteUser(id).catch(() => {});
  console.log('Cleaned disposable recovery fixture from source Supabase.');
}

if (mode === 'create') await createFixture();
else if (mode === 'verify') await verifyFixture();
else if (mode === 'export-object') { const m = await getManifest(); await exportObject(m.bucketId, m.objectPath, 'private Storage object'); }
else if (mode === 'import-object') { const m = await getManifest(); await importObject(m.bucketId, m.objectPath, 'private Storage object'); }
else if (mode === 'export-public-object') { const m = await getManifest(); await exportObject(m.publicBucketId, m.publishedPublicObjectPath, 'public product photo'); }
else if (mode === 'import-public-object') { const m = await getManifest(); await importObject(m.publicBucketId, m.publishedPublicObjectPath, 'public product photo'); }
else if (mode === 'cleanup') await cleanupFixture();
else throw new Error('Mode must be create, verify, export-object, import-object or cleanup.');
