import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { createClient } from '@supabase/supabase-js';

const url = process.env.SUPABASE_URL || process.env.API_URL;
const anonKey = process.env.SUPABASE_ANON_KEY || process.env.ANON_KEY;
const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY || process.env.SERVICE_ROLE_KEY;
assert(url && anonKey && serviceRoleKey, 'Local Supabase URL, anon key and service-role key are required.');

const admin = createClient(url, serviceRoleKey, { auth: { autoRefreshToken: false, persistSession: false } });
const password = 'KP-member-' + randomUUID() + '-Aa9!';
const suffix = randomUUID().slice(0, 8);
const createdUsers = [];
const createdProducts = [];

async function must(result, label) {
  if (result.error) throw new Error(label + ': ' + result.error.message + ' [' + (result.error.code ?? 'no-code') + ']');
  return result.data;
}
async function createUser(prefix) {
  const email = prefix + '-' + suffix + '@example.test';
  const { data, error } = await admin.auth.admin.createUser({ email, password, email_confirm: true });
  if (error || !data.user) throw new Error('create ' + prefix + ': ' + (error?.message ?? 'missing user'));
  createdUsers.push(data.user.id);
  const client = createClient(url, anonKey, { auth: { autoRefreshToken: false, persistSession: false } });
  await must(await client.auth.signInWithPassword({ email, password }), 'sign in ' + prefix);
  const { data: auth } = await client.auth.getUser();
  assert.equal(auth.user?.id, data.user.id, prefix + ' has the expected authenticated identity');
  return { user: data.user, client };
}

try {
  const memberA = await createUser('kp-member-a');
  const memberB = await createUser('kp-member-b');
  const creator = await createUser('kp-member-product-creator');
  await must(await admin.from('creator_memberships').insert({ user_id: creator.user.id, status: 'active' }), 'create active product creator membership');
  await must(await admin.from('creator_profiles').insert({
    user_id: creator.user.id, slug: 'member-http-' + suffix, display_name: 'Member HTTP Creator', bio: 'Integration fixture creator.',
  }), 'create product creator profile');

  const { data: published, error: publishedError } = await admin.from('products').insert({
    creator_id: creator.user.id, slug: 'member-http-published-' + suffix, name: 'Member HTTP published product',
    description: 'Published product for authenticated member integration.', product_type: 'digital',
    status: 'published', currency: 'KES', base_price_minor: 125000, published_at: new Date().toISOString(),
  }).select('id').single();
  if (publishedError || !published) throw new Error('create published product: ' + (publishedError?.message ?? 'missing product'));
  createdProducts.push(published.id);

  const { data: draft, error: draftError } = await admin.from('products').insert({
    creator_id: creator.user.id, slug: 'member-http-draft-' + suffix, name: 'Member HTTP draft product',
    description: 'Unpublished product must not be saved by members.', product_type: 'digital',
    status: 'draft', currency: 'KES', base_price_minor: 50000,
  }).select('id').single();
  if (draftError || !draft) throw new Error('create draft product: ' + (draftError?.message ?? 'missing product'));
  createdProducts.push(draft.id);

  const profileBefore = await must(await memberA.client.from('profiles').select('id,display_name').eq('id', memberA.user.id).single(), 'read own member profile');
  assert.equal(profileBefore.id, memberA.user.id, 'member A reads own profile');
  await must(await memberA.client.from('profiles').update({ display_name: 'Member A Updated' }).eq('id', memberA.user.id), 'update own display name');
  const profileAfter = await must(await memberA.client.from('profiles').select('display_name').eq('id', memberA.user.id).single(), 'verify updated member profile');
  assert.equal(profileAfter.display_name, 'Member A Updated', 'member A profile update persists');
  const foreignProfile = await memberB.client.from('profiles').select('id').eq('id', memberA.user.id).maybeSingle();
  assert(!foreignProfile.error && foreignProfile.data === null, 'member B cannot read member A profile');

  await must(await memberA.client.from('member_saved_products').insert({ user_id: memberA.user.id, product_id: published.id }), 'save a published product');
  const ownSaved = await must(await memberA.client.from('member_saved_products').select('product_id').eq('user_id', memberA.user.id), 'read own saved products');
  assert.equal(ownSaved.length, 1, 'member A sees their saved product');
  const foreignSaved = await must(await memberB.client.from('member_saved_products').select('product_id'), 'read member B saved products');
  assert.equal(foreignSaved.length, 0, 'member B cannot see member A saved products');
  const foreignInsert = await memberB.client.from('member_saved_products').insert({ user_id: memberA.user.id, product_id: published.id });
  assert(foreignInsert.error, 'member B cannot write a saved product into member A account');
  const unpublishedInsert = await memberA.client.from('member_saved_products').insert({ user_id: memberA.user.id, product_id: draft.id });
  assert(unpublishedInsert.error, 'members cannot save unpublished products');
  const directUpdate = await memberA.client.from('member_saved_products').update({ created_at: new Date().toISOString() }).eq('product_id', published.id);
  assert(directUpdate.error, 'members cannot directly update saved-product rows');

  const { data: noticeA, error: noticeAError } = await admin.from('user_notifications').insert({
    user_id: memberA.user.id, event_type: 'creator_reactivated', title: 'Member A notice', body: 'Private notice for member A.',
  }).select('id').single();
  if (noticeAError || !noticeA) throw new Error('create member A notification: ' + (noticeAError?.message ?? 'missing notification'));
  const { data: noticeB, error: noticeBError } = await admin.from('user_notifications').insert({
    user_id: memberB.user.id, event_type: 'creator_reactivated', title: 'Member B notice', body: 'Private notice for member B.',
  }).select('id').single();
  if (noticeBError || !noticeB) throw new Error('create member B notification: ' + (noticeBError?.message ?? 'missing notification'));

  const inboxA = await must(await memberA.client.from('user_notifications').select('id,title,read_at'), 'read member A notification inbox');
  assert.equal(inboxA.length, 1, 'member A sees only one own notification');
  assert.equal(inboxA[0].id, noticeA.id, 'member A cannot see member B notification');
  const inboxB = await must(await memberB.client.from('user_notifications').select('id,title,read_at'), 'read member B notification inbox');
  assert.equal(inboxB.length, 1, 'member B sees only one own notification');
  assert.equal(inboxB[0].id, noticeB.id, 'member B cannot see member A notification');

  const forgedNotice = await memberA.client.from('user_notifications').insert({
    user_id: memberA.user.id, event_type: 'creator_reactivated', title: 'Forged notice', body: 'A member must not forge notices.',
  });
  assert(forgedNotice.error, 'members cannot forge notifications');
  const foreignRead = await memberA.client.rpc('mark_notification_read', { notification_id: noticeB.id });
  assert(foreignRead.error?.code === 'P0002', 'member A cannot mark member B notification as read');
  await must(await memberA.client.rpc('mark_notification_read', { notification_id: noticeA.id }), 'mark own notification read');
  const readBack = await must(await memberA.client.from('user_notifications').select('read_at').eq('id', noticeA.id).single(), 'verify own notification read state');
  assert(readBack.read_at, 'member A notification is marked read');

  console.log('PASS: authenticated member profile, saved-product, published-product, notification inbox and notification ownership journeys.');
} finally {
  if (createdProducts.length) await admin.from('products').delete().in('id', createdProducts);
  for (const id of createdUsers) await admin.auth.admin.deleteUser(id);
}
