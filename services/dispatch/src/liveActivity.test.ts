import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { LiveActivityService, cardFor, livePayload, nextSlots, type CardOrder } from './liveActivity.js';

const NOW = Date.parse('2026-12-28T15:00:00Z'); // Monday 10 AM in New York
const at = (h: number) => new Date(NOW + h * 3600_000).toISOString();
const order = (status: string, over: Partial<CardOrder> = {}): CardOrder => ({
  id: '11111111-1111-1111-1111-111111111111', short_code: 'A7C219', status, service_tier: 'round_trip',
  pickup_window_start: at(0), return_window_start: null, return_window_end: null, ready_at: at(-1), shop: 'Fulton Cleaners', ...over,
});

test('a card for each part of the trip, further along at each courier update', () => {
  const stages = [
    cardFor(order('pickup_dispatched'), 'courier_assigned', NOW),
    cardFor(order('pickup_dispatched'), 'at_pickup', NOW),
    cardFor(order('in_transit_to_cleaner'), 'en_route_to_dropoff', NOW),
    cardFor(order('at_cleaner'), 'delivered', NOW),
  ].map((c) => c!.stage);
  assert.deepEqual(stages, [...stages].sort((a, b) => a - b));
  assert.equal(cardFor(order('pickup_dispatched'), 'at_pickup', NOW)!.title, 'Your driver is here');
  assert.equal(cardFor(order('in_transit_to_customer'), 'picked_up', NOW)!.title, 'Out for delivery');
  assert.equal(cardFor(order('delivered'), 'delivered', NOW)!.finished, true);
});

test('a meeting spot is named on its own trip, instead of the door', () => {
  const spot = { line1: '546 Clinton Ave' };
  const pickup = order('pickup_dispatched', { pickup_spot: spot });
  assert.equal(cardFor(pickup, 'at_pickup', NOW)!.detail, 'Meet at 546 Clinton Ave');
  const home = order('in_transit_to_customer', { return_spot: spot });
  assert.equal(cardFor(home, 'at_dropoff', NOW)!.detail, 'Meet at 546 Clinton Ave');
  assert.equal(cardFor(home, 'at_dropoff', NOW)!.title, 'Your driver is here');
  // The pickup's spot says nothing about the delivery.
  const other = order('in_transit_to_customer', { pickup_spot: spot });
  assert.equal(cardFor(other, 'at_dropoff', NOW)!.detail, 'Your clothes are at the door');
});

test('no card when nothing is moving', () => {
  for (const s of ['draft', 'scheduled', 'cancelled', 'failed']) assert.equal(cardFor(order(s), undefined, NOW), null, s);
});

test('a pickup booked for tomorrow shows nothing until its driver sets off', () => {
  const later = order('pickup_dispatched', { pickup_window_start: at(24) });
  assert.equal(cardFor(later, 'dispatching', NOW), null);
  assert.equal(cardFor(later, 'en_route_to_pickup', NOW)!.leg, 'pickup');
});

test('ready offers the next three windows, but not to a customer who collects', () => {
  const card = cardFor(order('ready'), undefined, NOW)!;
  assert.deepEqual(card.slots.map((s) => `${s.day} ${s.hours}`), ['This morning 9 AM–12 PM', 'This afternoon 12–5 PM', 'Tonight 5–8 PM']);
  assert.equal(cardFor(order('ready', { service_tier: 'pickup_only' }), undefined, NOW), null);
  assert.equal(cardFor(order('ready', { ready_at: at(-9) }), undefined, NOW), null, 'its eight hours are over');
});

test('windows are New York hours, roll to tomorrow, and survive the clocks changing', () => {
  const night = Date.parse('2026-12-29T00:30:00Z'); // 7:30 PM: under an hour left tonight
  const slots = nextSlots(night);
  assert.deepEqual(slots.map((s) => s.day), ['Tomorrow', 'Tomorrow', 'Tomorrow']);
  assert.equal(new Date(slots[0].start * 1000).toISOString(), '2026-12-29T14:00:00.000Z');
  const beforeDst = Date.parse('2027-03-14T01:00:00Z'); // Saturday 8 PM; clocks go forward overnight
  assert.equal(new Date(nextSlots(beforeDst)[0].start * 1000).toISOString(), '2027-03-14T13:00:00.000Z');
});

test('a delivery booked for later says so and ends; one leaving now is a trip', () => {
  const booked = cardFor(order('return_dispatched', { return_window_start: '2026-12-29T14:00:00Z', return_window_end: '2026-12-29T17:00:00Z' }), 'dispatching', NOW)!;
  assert.equal(booked.booked && booked.finished, true);
  assert.deepEqual([booked.slots[0].day, booked.slots[0].hours], ['Tomorrow', '9 AM–12 PM']);
  assert.equal(cardFor(order('return_dispatched', { return_window_start: at(0) }), 'dispatching', NOW)!.leg, 'delivery');
});

test('the payload is what iOS decodes, and only arrivals make a sound', () => {
  const o = order('pickup_dispatched');
  const start = JSON.parse(livePayload('start', o, cardFor(o, 'courier_assigned', NOW), NOW)).aps;
  assert.equal(start['attributes-type'], 'OrderActivityAttributes');
  assert.deepEqual(Object.keys(start.attributes).sort(), ['orderId', 'shopName', 'shortCode', 'stepLabels']);
  assert.deepEqual(Object.keys(start['content-state']).sort(), ['booked', 'detail', 'finished', 'leg', 'slots', 'stage', 'step', 'title']);
  assert.ok(start.alert && !start.alert.sound);
  assert.equal(JSON.parse(livePayload('update', o, cardFor(o, 'en_route_to_pickup', NOW), NOW)).aps.alert, undefined);
  assert.equal(JSON.parse(livePayload('update', o, cardFor(o, 'at_pickup', NOW), NOW)).aps.alert.sound, 'default');
});

/** Just enough of supabase-js for the service: filters, upsert, update, delete. */
function fakeDb(tables: Record<string, any[]>) {
  return { from(name: string) {
    const rows = (tables[name] ??= []);
    const tests: ((r: any) => boolean)[] = [];
    let run = (): any => rows.filter((r) => tests.every((t) => t(r)));
    const q: any = {
      select: () => q, order: () => q, limit: () => q,
      eq: (k: string, v: any) => (tests.push((r) => r[k] === v), q),
      in: (k: string, v: any[]) => (tests.push((r) => v.includes(r[k])), q),
      maybeSingle: async () => ({ data: run()[0] ?? null, error: null }),
      upsert: (row: any, o: any) => {
        const keys = o.onConflict.split(',');
        run = () => {
          const old = rows.find((r) => keys.every((k: string) => r[k] === row[k]));
          if (old && o.ignoreDuplicates) return [];
          if (old) return [Object.assign(old, row)];
          rows.push({ id: String(rows.length + 1), ...row });
          return [row];
        };
        return q;
      },
      update: (v: any) => { const hit = run; run = () => hit().map((r: any) => Object.assign(r, v)); return q; },
      delete: () => { const hit = run; run = () => { const gone = hit(); for (const g of gone) rows.splice(rows.indexOf(g), 1); return gone; }; return q; },
      then: (ok: any, no: any) => Promise.resolve({ data: run(), error: null }).then(ok, no),
    };
    return q;
  } } as any;
}

function rig(status: string, leg: string) {
  const tables: Record<string, any[]> = {
    orders: [{ ...order(status), customer_id: 'me', pickup_window_start: null, cleaner: { name: 'Fulton Cleaners' } }],
    delivery_legs: [{ order_id: order(status).id, leg: 'pickup', status: leg }],
    live_activity_tokens: [{ id: 'p', kind: 'start', user_id: 'me', token: 'phone', environment: 'production', order_id: null }],
  };
  const sent: { to: string[]; aps: any }[] = [];
  const push = { sendLive: async (_t: string, rows: any[], payload: string) => {
    sent.push({ to: rows.map((r) => r.token), aps: JSON.parse(payload).aps });
    return { delivered: rows.map((r) => r.token) };
  } };
  const quiet = { info() {}, warn() {}, error(e: any) { throw e.err ?? e; } };
  return { tables, sent, live: new LiveActivityService(fakeDb(tables), push as any, quiet, 0), id: order(status).id };
}

test('a closed app gets one card, however many times the webhook repeats', async () => {
  const { live, sent, id } = rig('pickup_dispatched', 'courier_assigned');
  await live.sync(id, true);
  await live.sync(id, true);
  assert.deepEqual(sent.map((s) => [s.aps.event, s.to]), [['start', ['phone']]]);
});

test('a card is moved, not restarted; repeats are silent; the last word ends it', async () => {
  const { live, sent, id, tables } = rig('pickup_dispatched', 'courier_assigned');
  tables.live_activity_tokens.push({ id: 'c', kind: 'update', user_id: 'me', token: 'card', environment: 'production', order_id: id, last_state: null });
  await live.sync(id, true);
  await live.sync(id, true);
  tables.orders[0].status = 'at_cleaner';
  await live.sync(id, true);
  assert.deepEqual(sent.map((s) => [s.aps.event, s.to]), [['update', ['card']], ['end', ['card']]]);
  assert.deepEqual(tables.live_activity_tokens.map((t) => t.token), ['phone']);
  // Swiped away or finished, that part of the journey does not come back.
  tables.orders[0].status = 'pickup_dispatched';
  await live.sync(id, true);
  assert.equal(sent.length, 2);
});

test('a cancelled order takes its card down', async () => {
  const { live, sent, id, tables } = rig('cancelled', 'cancelled');
  tables.live_activity_tokens.push({ id: 'c', kind: 'update', user_id: 'me', token: 'card', environment: 'production', order_id: id, last_state: null });
  await live.sync(id, false);
  assert.equal(sent[0].aps.event, 'end');
});

test('forgetting touches only your own tokens', async () => {
  const { live, tables } = rig('ready', 'delivered');
  await live.forget('someone-else', ['phone']);
  assert.equal(tables.live_activity_tokens.length, 1);
  await live.forget('me', ['phone']);
  assert.equal(tables.live_activity_tokens.length, 0);
});
