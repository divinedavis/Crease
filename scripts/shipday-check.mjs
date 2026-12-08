#!/usr/bin/env node
/**
 * Verify the Shipday adapter against the real API.
 *
 * Shipday has no sandbox: an assigned order is a real courier and a real bill.
 * By default this only lists the courier services on the account and prices a
 * Brooklyn leg. --create books the cheapest courier for real and cancels it
 * straight away (always, even if a check fails), to prove booking works; run it
 * only with the owner's OK, since Shipday may charge for the cancellation.
 *
 *   SHIPDAY_API_KEY=... node scripts/shipday-check.mjs [--create]
 */
import { ShipdayProvider } from '../packages/delivery/dist/index.js';

const apiKey = process.env.SHIPDAY_API_KEY;
if (!apiKey) {
  console.error('need SHIPDAY_API_KEY');
  process.exit(1);
}
const apiBase = process.env.SHIPDAY_API_BASE ?? 'https://api.shipday.com';
const CREATE = process.argv.includes('--create');
const provider = new ShipdayProvider({ apiKey, apiBase });
console.log(`\nShipday at ${apiBase}${CREATE ? '  *** BOOKS A REAL COURIER, THEN CANCELS ***' : ' (quotes only, never books)'}`);

let failures = 0;
const ok = (label, cond, detail = '') => {
  if (!cond) failures++;
  console.log(`  ${cond ? 'PASS' : 'FAIL'}  ${label}${detail ? ` — ${detail}` : ''}`);
};

console.log('\nSERVICES');
try {
  const res = await fetch(`${apiBase}/on-demand/services`, {
    headers: { authorization: `Basic ${apiKey}`, 'content-type': 'application/json' },
    signal: AbortSignal.timeout(20_000),
  });
  const text = await res.text();
  let list = [];
  try { list = JSON.parse(text); } catch { /* shown below */ }
  ok('the key is accepted', res.ok, `HTTP ${res.status}${res.ok ? '' : ` ${text.slice(0, 200)}`}`);
  if (Array.isArray(list)) {
    for (const s of list) console.log(`        ${s.name}: ${s.status ? 'on' : 'off'}${s.prod === false ? ' (not production)' : ''}`);
    ok('at least one courier service is on', list.some((s) => s.status), `${list.length} listed`);
  }
} catch (err) {
  ok('services call', false, err.message);
}

// A real Brooklyn trip about a mile long, with a 20 lb laundry bag on it.
const pickup = { name: 'Test Customer', phone: '+17185550123', address: '215 Bedford Ave, Brooklyn, NY 11211' };
const dropoff = { name: 'Bedford Cleaners', phone: '+17185550199', address: '404 Bedford Ave, Brooklyn, NY 11249' };
const manifest = { description: 'Laundry bag (wash & fold)', declaredValueCents: 20000, itemCount: 1, weightLbs: 20, requiresCar: true };

console.log('\nQUOTE');
try {
  const quote = await provider.quote({ pickup, dropoff, manifest });
  ok('a courier offered to take it', !quote.unavailableReason, quote.unavailableReason ?? quote.quoteId);
  ok('fee is plausible', quote.feeCents > 0 && quote.feeCents < 10_000, `$${(quote.feeCents / 100).toFixed(2)}`);
  if (quote.estimatedPickupAt) console.log(`        pickup by ${quote.estimatedPickupAt}, dropoff by ${quote.estimatedDropoffAt}`);
} catch (err) {
  ok('quote', false, err.message.slice(0, 400));
}

if (!CREATE) {
  console.log(failures === 0 ? '\nQUOTE PATH VERIFIED (nothing was booked)\n' : `\n${failures} CHECK(S) FAILED\n`);
  process.exit(failures === 0 ? 0 : 1);
}

console.log('\nBOOK');
const externalId = `crease-check-${Date.now()}`;
const req = {
  pickup,
  dropoff,
  manifest: { ...manifest, description: 'TEST - Crease booking check, cancelled at once' },
  externalId,
  orderReference: 'CHECK01',
};
try {
  const state = await provider.createDelivery(req);
  ok('courier booked', state.status !== 'cancelled' && state.status !== 'failed', `${state.status} (raw: ${state.providerStatus})`);
  if (state.trackingUrl) console.log(`        tracking ${state.trackingUrl}`);
  if (state.feeCents) console.log(`        fee $${(state.feeCents / 100).toFixed(2)}`);
  const again = await provider.createDelivery(req);
  ok('replaying the same leg books nothing new', again.providerDeliveryId === state.providerDeliveryId, again.providerDeliveryId);
} catch (err) {
  ok('booking', false, err.message.slice(0, 400));
} finally {
  console.log('\nCANCEL');
  // A real courier may be on the way: keep trying through rate limits (Shipday
  // answered the first cancel with a 429 on 2026-12-08) before giving up.
  for (let attempt = 1; ; attempt++) {
    try {
      const cancelled = await provider.cancelDelivery(externalId);
      ok('cancelled and removed', cancelled.status === 'cancelled', cancelled.providerStatus);
      break;
    } catch (err) {
      if (err.opts?.retryable && attempt < 6) {
        console.log(`        cancel try ${attempt}: ${err.message.slice(0, 120)}; retrying`);
        await new Promise((r) => setTimeout(r, 3000 * attempt));
        continue;
      }
      ok('cancel', false, `${err.message.slice(0, 400)} -- CANCEL BY HAND in the Shipday dashboard (order ${externalId})`);
      break;
    }
  }
}

console.log(failures === 0 ? '\nBOOKING PATH VERIFIED\n' : `\n${failures} CHECK(S) FAILED\n`);
process.exit(failures === 0 ? 0 : 1);
