import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { execFileSync } from 'node:child_process';
import { createClient } from '@supabase/supabase-js';

const url = process.env.SUPABASE_URL || process.env.API_URL;
const anonKey = process.env.SUPABASE_ANON_KEY || process.env.ANON_KEY;
const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY || process.env.SERVICE_ROLE_KEY;
assert(url && anonKey && serviceRoleKey, 'Local Supabase URL, anon key and service-role key are required.');

const admin = createClient(url, serviceRoleKey, { auth: { autoRefreshToken: false, persistSession: false } });
const password = `KP-test-${randomUUID()}-Aa9!`;
const suffix = randomUUID().slice(0, 8);
const emailA = `kp-storage-a-${suffix}@example.test`;
const emailB = `kp-storage-b-${suffix}@example.test`;
const createdUsers = [];
const createdProducts = [];
const uploadedPaths = [];

function client() {
  return createClient(url, anonKey, { auth: { autoRefreshToken: false, persistSession: false } });
}
async function must(result, label) {
  if (result.error) throw new Error(`${label}: ${result.error.message} [${result.error.code ?? 'no-code'}] ${result.error.details ?? ''} ${result.error.hint ?? ''}`);
  return result.data;
}
async function createCreator(email) {
  const { data, error } = await admin.auth.admin.createUser({ email, password, email_confirm: true });
  if (error || !data.user) throw new Error(`create test user: ${error?.message ?? 'missing user'}`);
  createdUsers.push(data.user.id);
  await must(await admin.from('creator_memberships').insert({ user_id: data.user.id, status: 'active' }), 'create membership');
  await must(await admin.from('creator_profiles').insert({ user_id: data.user.id, slug: `test-${data.user.id.slice(0, 8)}`, display_name: 'Storage test creator', bio: '' }), 'create creator profile');
  const { data: product, error: productError } = await admin.from('products').insert({
    creator_id: data.user.id, slug: `draft-${data.user.id.slice(0, 8)}`, name: 'Storage test draft',
    description: 'Private draft used by the local Storage HTTP integration test.',
    product_type: 'physical', status: 'draft', currency: 'KES', base_price_minor: 1000,
  }).select('id').single();
  if (productError || !product) throw new Error(`create product: ${productError?.message ?? 'missing product'}`);
  createdProducts.push(product.id);
  const { data: variant, error: variantError } = await admin.from('product_variants').insert({
    product_id: product.id, name: 'Default', price_minor: 1000, attributes: {},
  }).select('id').single();
  if (variantError || !variant) throw new Error(`create variant: ${variantError?.message ?? 'missing variant'}`);
  await must(await admin.from('inventory').insert({ variant_id: variant.id, quantity_on_hand: 0 }), 'create inventory');
  return { user: data.user, product, variant };
}

try {
  const a = await createCreator(emailA);
  const b = await createCreator(emailB);
  const creatorA = client();
  const creatorB = client();
  await must(await creatorA.auth.signInWithPassword({ email: emailA, password }), 'sign in creator A');
  await must(await creatorB.auth.signInWithPassword({ email: emailB, password }), 'sign in creator B');

  const { data: authA } = await creatorA.auth.getUser();
  assert.equal(authA.user?.id, a.user.id, 'creator A session matches the provisioned owner');
  const membershipA = await must(await creatorA.from('creator_memberships').select('user_id,status').eq('user_id', a.user.id).single(), 'creator A membership preflight');
  assert.equal(membershipA.status, 'active', 'creator A membership is active');
  const productA = await must(await creatorA.from('products').select('id,creator_id,status').eq('id', a.product.id).single(), 'creator A product preflight');
  assert.equal(productA.creator_id, a.user.id, 'creator A owns the test product');
  assert.equal(productA.status, 'draft', 'test product is a draft');

  const ownEdit = await creatorA.from('products').update({ name: 'Creator A edited draft' }).eq('id', a.product.id);
  assert(!ownEdit.error, 'creator A can edit an owned draft product');
  const crossCreatorEdit = await creatorA.from('products').update({ name: 'Unauthorized cross-creator edit' }).eq('id', b.product.id);
  assert(!crossCreatorEdit.error, 'cross-creator update is safely filtered by row-level security');
  const ownerProductAfterAttempt = await must(await creatorB.from('products').select('name').eq('id', b.product.id).single(), 'creator B verifies product ownership');
  assert.equal(ownerProductAfterAttempt.name, 'Storage test draft', 'creator A cannot alter creator B product');

  const pathA = `${a.user.id}/${a.product.id}/${randomUUID()}.png`;
  uploadedPaths.push(pathA);
  const imageBytes = Buffer.from('89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000b49444154789c636000020000050001a5f645400000000049454e44ae426082', 'hex');
  const blob = new Blob([imageBytes], { type: 'image/png' });
  const uploadResult = await creatorA.storage.from('kp-product-media').upload(pathA, blob, { contentType: 'image/png' });
  if (uploadResult.error) {
    console.error('Storage upload rejected; evaluating each INSERT policy predicate as creator A.');
    const sql = `
      -- Inspect bucket and every storage.objects policy as the privileged test connection.
      select id, name, public, file_size_limit, allowed_mime_types
      from storage.buckets where id = 'kp-product-media';
      select policyname, permissive, roles, cmd, qual, with_check
      from pg_policies
      where schemaname = 'storage' and tablename = 'objects'
      order by policyname;

      begin;
      set local role authenticated;
      select set_config('request.jwt.claims', '{"sub":"${a.user.id}","role":"authenticated"}', true);
      select set_config('request.jwt.claim.sub', '${a.user.id}', true);
      select
        auth.uid() as authenticated_uid,
        (storage.foldername('${pathA}'))[1] = auth.uid()::text as folder_owner_matches,
        (storage.foldername('${pathA}'))[2] as parsed_product_folder,
        exists (
          select 1 from public.products p
          where p.id::text = (storage.foldername('${pathA}'))[2]
        ) as product_folder_matches,
        exists (
          select 1 from public.products p
          where p.id::text = (storage.foldername('${pathA}'))[2]
            and p.creator_id = auth.uid()
        ) as product_owner_matches,
        private.is_active_creator(auth.uid()) as active_creator,
        exists (
          select 1 from public.products p
          where p.id::text = (storage.foldername('${pathA}'))[2]
            and p.creator_id = auth.uid()
            and private.is_active_creator(p.creator_id)
            and p.status in ('draft', 'pending_review')
        ) as full_product_check_passes;
      rollback;
    `;
    try {
      const diagnostic = execFileSync('docker', [
        'exec', 'supabase_db_Kreativepod', 'psql', '-X', '-v', 'ON_ERROR_STOP=1',
        '-U', 'postgres', '-d', 'postgres', '-P', 'format=unaligned', '-F', ' | ', '-c', sql,
      ], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
      console.error('CREATOR_A_STORAGE_POLICY_DIAGNOSTICS\\n' + diagnostic);
    } catch (diagnosticError) {
      console.error('Could not run authenticated SQL diagnostics:', diagnosticError.stderr?.toString() ?? diagnosticError.message);
    }
    throw new Error(`creator A uploads own product media: ${uploadResult.error.message} [${uploadResult.error.code ?? 'no-code'}] ${uploadResult.error.details ?? ''} ${uploadResult.error.hint ?? ''}`);
  }
  const signed = await creatorA.storage.from('kp-product-media').createSignedUrl(pathA, 300);
  assert(signed.data?.signedUrl && !signed.error, 'creator A can create a short-lived signed preview for own private media');

  const foreignRead = await creatorB.storage.from('kp-product-media').download(pathA);
  assert(foreignRead.error, 'creator B cannot download creator A private media');
  const foreignSigned = await creatorB.storage.from('kp-product-media').createSignedUrl(pathA, 300);
  assert(foreignSigned.error, 'creator B cannot sign creator A private media');

  const foreignPath = `${b.user.id}/${a.product.id}/${randomUUID()}.png`;
  const foreignUpload = await creatorB.storage.from('kp-product-media').upload(foreignPath, blob, { contentType: 'image/png' });
  assert(foreignUpload.error, 'creator B cannot upload into creator A product folder');

  const foreignUpsert = await creatorB.storage.from('kp-product-media').upload(pathA, blob, { contentType: 'image/png', upsert: true });
  assert(foreignUpsert.error, 'creator B cannot replace creator A private media');
  await creatorB.storage.from('kp-product-media').remove([pathA]);
  const afterForeignDelete = await creatorA.storage.from('kp-product-media').download(pathA);
  assert(!afterForeignDelete.error, 'creator B cannot delete creator A private media');

  const replacement = await creatorA.storage.from('kp-product-media').upload(pathA, blob, { contentType: 'image/png', upsert: true });
  assert(!replacement.error, `creator A can replace own media when SELECT and UPDATE policies apply: ${replacement.error?.message ?? ''}`);

  const mediaRow = await creatorA.from('product_media').insert({
    product_id: a.product.id, storage_path: pathA, alt_text: 'Test image', sort_order: 0, is_primary: true,
  }).select('id').single();
  await must(mediaRow, 'creator A records own media metadata');
  const foreignRows = await must(await creatorB.from('product_media').select('id').eq('product_id', a.product.id), 'creator B reads media metadata');
  assert(foreignRows.length === 0, 'creator B cannot read creator A media metadata');
  await creatorB.from('product_media').delete().eq('product_id', a.product.id);
  const ownerRowsAfterForeignDelete = await must(await creatorA.from('product_media').select('id').eq('product_id', a.product.id), 'creator A verifies media metadata ownership');
  assert(ownerRowsAfterForeignDelete.length === 1, 'creator B cannot delete creator A media metadata');

  const ownVariants = await must(await creatorA.from('product_variants').select('id').eq('product_id', a.product.id), 'creator A reads own variants');
  assert(ownVariants.length === 1, 'creator A can read own variant');
  const foreignVariants = await must(await creatorB.from('product_variants').select('id').eq('product_id', a.product.id), 'creator B reads variants');
  assert(foreignVariants.length === 0, 'creator B cannot read creator A variants');

  await must(await creatorA.from('inventory').update({ quantity_on_hand: 4 }).eq('variant_id', a.variant.id), 'creator A updates on-hand stock');
  const ownStock = await must(await creatorA.from('inventory').select('quantity_on_hand,quantity_reserved').eq('variant_id', a.variant.id).single(), 'creator A verifies own stock');
  assert.equal(ownStock.quantity_on_hand, 4, 'creator A stock update persists');
  assert.equal(ownStock.quantity_reserved, 0, 'creator A cannot alter reserved stock');

  const foreignStock = await must(await creatorB.from('inventory').select('quantity_on_hand').eq('variant_id', a.variant.id), 'creator B reads stock');
  assert.equal(foreignStock.length, 0, 'creator B cannot read another creator draft inventory');
  const foreignStockUpdate = await creatorB.from('inventory').update({ quantity_on_hand: 99 }).eq('variant_id', a.variant.id);
  assert(!foreignStockUpdate.error, 'foreign stock update is safely filtered by row-level security');
  const stockAfterForeignUpdate = await must(await creatorA.from('inventory').select('quantity_on_hand').eq('variant_id', a.variant.id).single(), 'creator A verifies stock after foreign update');
  assert.equal(stockAfterForeignUpdate.quantity_on_hand, 4, 'creator B cannot change creator A on-hand stock');

  const foreignVariantUpdate = await creatorB.from('product_variants').update({ price_minor: 999999 }).eq('id', a.variant.id);
  assert(!foreignVariantUpdate.error, 'foreign variant update is safely filtered by row-level security');
  const variantAfterForeignUpdate = await must(await creatorA.from('product_variants').select('price_minor').eq('id', a.variant.id).single(), 'creator A verifies variant after foreign update');
  assert.equal(variantAfterForeignUpdate.price_minor, 1000, 'creator B cannot change creator A variant price');

  const ownershipTransfer = await creatorA.from('products').update({ creator_id: b.user.id }).eq('id', a.product.id);
  assert(ownershipTransfer.error, 'creator A cannot reassign product ownership');
  const productAfterTransfer = await must(await creatorA.from('products').select('creator_id').eq('id', a.product.id).single(), 'verify product ownership remains immutable');
  assert.equal(productAfterTransfer.creator_id, a.user.id, 'product ownership remains assigned to original creator');

  const forgedProduct = await creatorB.from('products').insert({
    creator_id: a.user.id, slug: 'foreign-owner-' + suffix, name: 'Forged foreign-owned product',
    description: 'A creator must not create products under another creator identity.',
    product_type: 'physical', status: 'draft', currency: 'KES', base_price_minor: 1000,
  }).select('id');
  assert(forgedProduct.error, 'creator B cannot insert a product owned by creator A');

  await must(await admin.from('creator_memberships').update({ status: 'suspended' }).eq('user_id', a.user.id), 'suspend creator A for boundary test');
  const suspendedRead = await creatorA.storage.from('kp-product-media').download(pathA);
  assert(suspendedRead.error, 'a suspended creator cannot read private product media');
  const suspendedUpload = await creatorA.storage.from('kp-product-media').upload(
    a.user.id + '/' + a.product.id + '/suspended-' + randomUUID() + '.png', blob, { contentType: 'image/png' },
  );
  assert(suspendedUpload.error, 'a suspended creator cannot upload product media');
  await creatorA.from('products').update({ name: 'Suspended creator edit' }).eq('id', a.product.id);
  const suspendedProduct = await must(await admin.from('products').select('name').eq('id', a.product.id).single(), 'verify suspended creator product remains unchanged');
  assert.equal(suspendedProduct.name, 'Creator A edited draft', 'a suspended creator cannot edit their draft product');

  console.log('PASS: Storage HTTP ownership, private previews, foreign replace/delete denial, media metadata, variants, inventory and suspended-creator isolation.');
} finally {
  for (const path of uploadedPaths) await admin.storage.from('kp-product-media').remove([path]);
  if (createdProducts.length) await admin.from('products').delete().in('id', createdProducts);
  for (const id of createdUsers) await admin.auth.admin.deleteUser(id);
}
