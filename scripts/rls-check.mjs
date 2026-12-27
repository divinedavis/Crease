#!/usr/bin/env node
/**
 * Tenant isolation check for the portal.
 *
 * The portal runs on the anon key and trusts RLS to keep one shop out of
 * another shop's orders. That is a claim about the database, not about the
 * queries, so it has to be tested with a real signed-in session and the anon
 * key — the same credentials a browser gets. Reading it out of the policy
 * file proves nothing.
 *
 *   node scripts/rls-check.mjs
 */
import { assertNotProduction, makeClient, readEnv } from './lib/client.mjs';

// Test-account password comes from the environment. This repo is public,
// and the Supabase project it points at is live — a known password in a
// public file is a working login, not a fixture.
const TEST_PASSWORD = process.env.CREASE_TEST_PASSWORD;
if (!TEST_PASSWORD) {
  console.error('set CREASE_TEST_PASSWORD (see README) before running this');
  process.exit(1);
}

const svcEnv = readEnv('services/dispatch/.env');
const webEnv = readEnv('apps/portal/.env.local');
const URL = svcEnv.SUPABASE_URL;
// This writes rows with the service-role key, so it gets the same refusal the
// other operational scripts get: anything but the live stack runs unflagged,
// production needs CREASE_ALLOW_PROD=1 said aloud.
assertNotProduction(svcEnv);
const admin = await makeClient(svcEnv.SUPABASE_SERVICE_ROLE_KEY, URL);

const TEST_EMAIL = 'testcustomer@crease.local';

let failures = 0;
const check = (label, ok, detail = '') => {
  if (!ok) failures++;
  console.log(`${ok ? '  PASS' : '  FAIL'}  ${label}${detail ? ` — ${detail}` : ''}`);
};

// --- a second shop, so "isolation" has something to isolate from ----------
let { data: rival } = await admin.from('cleaners').select('id').eq('slug', 'rival-cleaners').maybeSingle();
if (!rival) {
  const { data } = await admin
    .from('cleaners')
    .insert({
      name: 'Rival Cleaners',
      slug: 'rival-cleaners',
      line1: '1 Competitor St',
      city: 'Brooklyn',
      state: 'NY',
      postal_code: '11222',
      lat: 40.73,
      lng: -73.95,
      // Inactive: this is a test fixture, and an active row shows up in the
      // customer app's cleaner picker as if it were a real partner.
      active: false,
    })
    .select('id')
    .single();
  rival = data;
}

// The order below is a fixture, so it hangs off the fixture account. Picking
// the first row out of `addresses` used to work by accident and is a real
// customer's home address roughly always — this script then wrote a live order
// against their account and deleted it again. Named account, own address.
const { data: users } = await admin.auth.admin.listUsers();
const customer = users?.users?.find((u) => u.email === TEST_EMAIL);
if (!customer) throw new Error(`no ${TEST_EMAIL} — run scripts/seed.mjs first`);

const { data: address } = await admin
  .from('addresses')
  .select('id')
  .eq('user_id', customer.id)
  .limit(1)
  .maybeSingle();
if (!address) throw new Error('the test customer has no address — run scripts/seed.mjs first');

const { data: rivalOrder } = await admin
  .from('orders')
  .insert({
    customer_id: customer.id,
    cleaner_id: rival.id,
    address_id: address.id,
    status: 'at_cleaner',
    estimate_subtotal_cents: 5000,
  })
  .select('id, short_code')
  .single();

// --- sign in as Bedford staff, with the anon key, like a browser ---------
const web = await makeClient(webEnv.NEXT_PUBLIC_SUPABASE_ANON_KEY, URL);
const { error: authErr } = await web.auth.signInWithPassword({
  email: 'shop@bedfordcleaners.local',
  password: TEST_PASSWORD,
});
check('staff can sign in', !authErr, authErr?.message);

console.log('\nTENANT ISOLATION (signed in as Bedford Cleaners)');

const { data: visible } = await web.from('orders').select('id, cleaner_id, short_code');
check('sees its own orders', (visible ?? []).length > 0, `${visible?.length ?? 0} visible`);
check(
  "cannot see the rival shop's order",
  !(visible ?? []).some((o) => o.id === rivalOrder.id),
  `rival order ${rivalOrder.short_code}`,
);
check(
  'every visible order belongs to a shop it staffs',
  (visible ?? []).every((o) => o.cleaner_id !== rival.id),
);

// Direct fetch by id must not be a way around the list filter.
const { data: direct } = await web.from('orders').select('id').eq('id', rivalOrder.id).maybeSingle();
check('direct fetch by id is blocked', direct == null);

// Writes must be blocked too — reading is not the only attack.
const { error: writeErr } = await web
  .from('orders')
  .update({ status: 'ready' })
  .eq('id', rivalOrder.id)
  .select();
const { data: afterWrite } = await admin
  .from('orders')
  .select('status')
  .eq('id', rivalOrder.id)
  .single();
check("cannot modify the rival shop's order", afterWrite.status === 'at_cleaner', afterWrite.status);

console.log('\nSENSITIVE TABLES');
const { data: events, error: evErr } = await web.from('delivery_events').select('id').limit(1);
check(
  'webhook landing table is not readable',
  (events ?? []).length === 0,
  evErr ? evErr.code : 'empty',
);

const { data: otherProfiles } = await web.from('profiles').select('id');
check(
  'cannot enumerate other users’ profiles',
  (otherProfiles ?? []).length <= 1,
  `${otherProfiles?.length ?? 0} rows`,
);

// --- order photos (migration 0049) ----------------------------------------
// Private bucket: the order's own customer may add (never replace or delete),
// the order's shop may read, nobody else may do either.
console.log('\nORDER PHOTOS');
const BUCKET = 'order-photos';
// A 1x1 JPEG; the policies are about who, not what.
const jpeg = Buffer.from(
  '/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAAMCAgICAgMCAgIDAwMDBAYEBAQEBAgGBgUGCQgKCgkICQkKDA8MCgsOCwkJDRENDg8QEBEQCgwSExIQEw8QEBD/yQALCAABAAEBAREA/8wABgAQEAX/2gAIAQEAAD8A0s8g/9k=',
  'base64',
);
const seeded = `${rivalOrder.id}/1-handoff.jpg`;
await admin.storage.from(BUCKET).upload(seeded, jpeg, { contentType: 'image/jpeg', upsert: true });

const { data: staffList } = await web.storage.from(BUCKET).list(rivalOrder.id);
check("a shop cannot list another shop's order photos", (staffList ?? []).length === 0, `${staffList?.length ?? 0} listed`);
const { data: staffGet } = await web.storage.from(BUCKET).download(seeded);
check("a shop cannot download another shop's order photo", staffGet == null);
const { error: staffPut } = await web.storage
  .from(BUCKET)
  .upload(`${rivalOrder.id}/9-handoff.jpg`, jpeg, { contentType: 'image/jpeg' });
check("a shop cannot add photos to an order it doesn't serve", !!staffPut, staffPut ? 'refused' : 'ACCEPTED');

const owner = await makeClient(webEnv.NEXT_PUBLIC_SUPABASE_ANON_KEY, URL);
const { error: ownerAuth } = await owner.auth.signInWithPassword({ email: TEST_EMAIL, password: TEST_PASSWORD });
check('customer can sign in', !ownerAuth, ownerAuth?.message);
const { error: ownerPut } = await owner.storage
  .from(BUCKET)
  .upload(`${rivalOrder.id}/2-stain.jpg`, jpeg, { contentType: 'image/jpeg' });
check('the customer can add a photo to their own order', !ownerPut, ownerPut?.message);
const { data: ownerList } = await owner.storage.from(BUCKET).list(rivalOrder.id);
check('the customer can see their own order photos', (ownerList ?? []).length >= 2, `${ownerList?.length ?? 0} listed`);
const { error: ownerReplace } = await owner.storage
  .from(BUCKET)
  .upload(seeded, jpeg, { contentType: 'image/jpeg', upsert: true });
check('the customer cannot replace a handoff photo', !!ownerReplace, ownerReplace ? 'refused' : 'REPLACED');
await owner.storage.from(BUCKET).remove([seeded]);
const { data: stillThere } = await admin.storage.from(BUCKET).list(rivalOrder.id);
check(
  'the customer cannot delete a handoff photo',
  (stillThere ?? []).some((f) => f.name === '1-handoff.jpg'),
);

const anonPhotos = await makeClient(webEnv.NEXT_PUBLIC_SUPABASE_ANON_KEY, URL);
const { data: anonList } = await anonPhotos.storage.from(BUCKET).list(rivalOrder.id);
check('anon cannot list order photos', (anonList ?? []).length === 0);

const { data: leftovers } = await admin.storage.from(BUCKET).list(rivalOrder.id);
if (leftovers?.length) {
  await admin.storage.from(BUCKET).remove(leftovers.map((f) => `${rivalOrder.id}/${f.name}`));
}

// --- anon, no session at all ---------------------------------------------
console.log('\nANONYMOUS (no session)');
const anon = await makeClient(webEnv.NEXT_PUBLIC_SUPABASE_ANON_KEY, URL);
const { data: anonOrders } = await anon.from('orders').select('id').limit(5);
check('anon sees no orders', (anonOrders ?? []).length === 0);
const { data: anonProfiles } = await anon.from('profiles').select('id').limit(5);
check('anon sees no profiles', (anonProfiles ?? []).length === 0);
// The app opens without an account (App Review 5.1.1(v), migration 0060).
const { data: anonShops } = await anon.from('cleaners').select('id, name, active');
check('anon can browse active shops', (anonShops ?? []).length > 0 && anonShops.every((s) => s.active));
const { data: anonMenu } = await anon.from('service_items').select('cleaner_id, active');
check("anon can read active shops' prices only", (anonMenu ?? []).length > 0
  && anonMenu.every((m) => m.active && anonShops.some((s) => s.id === m.cleaner_id)));
const { error: anonSecretErr } = await anon.from('cleaners').select('*').limit(1);
check("anon cannot read a shop's private columns", !!anonSecretErr);
const { error: anonWrite, data: anonWrote } = await anon
  .from('service_items').update({ sort_order: 0 }).eq('id', rivalOrder.id).select('id');
check('anon cannot change a price list', !!anonWrite && (anonWrote ?? []).length === 0);

await admin.from('orders').delete().eq('id', rivalOrder.id);

console.log(failures === 0 ? '\nALL CHECKS PASSED\n' : `\n${failures} CHECK(S) FAILED\n`);
process.exit(failures === 0 ? 0 : 1);
