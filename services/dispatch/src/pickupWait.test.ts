import { test } from 'node:test';
import assert from 'node:assert/strict';
import { typicalWaitMinutes, type PickupLeg } from './pickupWait.js';

const door = { lat: 40.6896, lng: -73.9707 }; // 251 DeKalb Ave
const leg = (minutes: number, lat = door.lat, lng = door.lng): PickupLeg => ({
  dispatched_at: '2026-12-10T15:00:00Z',
  picked_up_at: new Date(Date.parse('2026-12-10T15:00:00Z') + minutes * 60000).toISOString(),
  pickup_lat: lat,
  pickup_lng: lng,
});

test('the middle wait of nearby pickups, to the nearest 5 minutes', () => {
  assert.deepEqual(typicalWaitMinutes([leg(12), leg(18), leg(22)], door), { minutes: 20, samples: 3 });
});

test('one very late courier does not move the typical wait', () => {
  assert.equal(typicalWaitMinutes([leg(14), leg(15), leg(16), leg(150)], door).minutes, 15);
});

test('too few trips nearby says nothing rather than guess', () => {
  assert.deepEqual(typicalWaitMinutes([leg(10), leg(12)], door), { minutes: null, samples: 2 });
});

test('pickups more than a mile away are another area', () => {
  const farAway = [leg(40, 40.6501, -73.9496), leg(40, 40.6501, -73.9496), leg(40, 40.6501, -73.9496)];
  assert.deepEqual(typicalWaitMinutes(farAway, door), { minutes: null, samples: 0 });
});

test('broken clocks and missing times are skipped, and the wait is never under 5', () => {
  const legs = [leg(-3), leg(600), { ...leg(10), picked_up_at: null }, leg(1), leg(2), leg(3)];
  assert.deepEqual(typicalWaitMinutes(legs, door), { minutes: 5, samples: 3 });
});
