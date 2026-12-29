#!/usr/bin/env node
/**
 * The button App Review is led to: "your clothes are ready, choose a time".
 *
 * The review account's ready order has no payment behind it, and the money
 * gate refused its courier with a 502 every time. This makes an order just
 * like it, signs in as that account, picks a time the way the phone does, and
 * checks that only the simulated courier was booked. It deletes what it made.
 *
 *   CREASE_TEST_PASSWORD=... node scripts/e2e-demo-return.mjs
 */
import { adminClient, makeClient, reviewAddress } from './lib/client.mjs';

const { env, db } = await adminClient();
const BASE = process.env.CREASE_BASE ?? env.PUBLIC_URL ?? 'http://localhost:8080';
const password = process.env.CREASE_TEST_PASSWORD;
if (!password) throw new Error('set CREASE_TEST_PASSWORD');

let failures = 0;
const check = (label, actual, expected) => {
  const ok = actual === expected;
  if (!ok) failures++;
  console.log(`  ${ok ? 'PASS' : 'FAIL'}  ${label}: ${actual}${ok ? '' : ` (expected ${expected})`}`);
};

const address = await reviewAddress(db);
const { data: cleaner } = await db.from('cleaners').select('id').eq('active', true).limit(1).single();
const { data: order, error } = await db.from('orders').insert({
  customer_id: address.user_id, cleaner_id: cleaner.id, address_id: address.id,
  status: 'ready', ready_at: new Date().toISOString(), service_tier: 'round_trip',
  estimate_subtotal_cents: 2400, subtotal_cents: 2400, delivery_fee_cents: 2995,
  pickup_window_start: new Date(Date.now() - 26 * 3600_000).toISOString(),
  pickup_window_end: new Date(Date.now() - 24 * 3600_000).toISOString(),
}).select('id').single();
if (error) throw error;

try {
  const phone = await makeClient(env.SUPABASE_ANON_KEY, env.SUPABASE_URL);
  const { data: auth, error: signInError } = await phone.auth.signInWithPassword({
    email: 'testcustomer@crease.local', password,
  });
  if (signInError) throw signInError;
  const start = new Date(Date.now() + 24 * 3600_000);
  const choose = (spot) => fetch(`${BASE}/v1/me/orders/${order.id}/dispatch-return`, {
    method: 'POST',
    headers: { authorization: `Bearer ${auth.session.access_token}`, 'content-type': 'application/json' },
    body: JSON.stringify({ start: start.toISOString(), end: new Date(+start + 3 * 3600_000).toISOString(), spot }),
  });
  // Meeting the driver across the street: a spot blocks away is refused before
  // any courier is booked, one across the street is where the courier goes.
  const { data: door } = await db.from('addresses').select('lat, lng, postal_code').eq('id', address.id).single();
  const across = { lat: door.lat + 0.0003, lng: door.lng, line1: '1 Test St', postal_code: door.postal_code.slice(0, 5) };
  check('a far-off meeting spot is refused', (await choose({ ...across, lat: door.lat + 0.02 })).status, 422);
  const { error: direct } = await phone.from('orders').update({ return_spot: across }).eq('id', order.id);
  check('and cannot be written around the server', Boolean(direct), true);
  const res = await choose(across);
  check('delivery time accepted', res.status, 200);
  const { data: legs } = await db.from('delivery_legs').select('leg, provider, dropoff_address, dropoff_lat').eq('order_id', order.id);
  check('one courier leg', legs?.length, 1);
  check('and it is the simulated one', legs?.[0]?.provider, 'mock');
  check('it goes to the meeting spot', legs?.[0]?.dropoff_address?.startsWith('1 Test St'), true);
  check('at its exact point', Math.abs((legs?.[0]?.dropoff_lat ?? 0) - across.lat) < 1e-6, true);
} finally {
  await fetch(`${BASE}/v1/orders/${order.id}/cancel`, {
    method: 'POST', headers: { 'x-crease-key': env.INTERNAL_API_KEY, 'content-type': 'application/json' }, body: '{}',
  });
  await db.from('delivery_legs').delete().eq('order_id', order.id);
  const { error: cleanup } = await db.from('orders').delete().eq('id', order.id);
  check('cleaned up', cleanup?.message ?? 'yes', 'yes');
}
console.log(failures === 0 ? '\nALL CHECKS PASSED\n' : `\n${failures} CHECK(S) FAILED\n`);
process.exit(failures === 0 ? 0 : 1);
