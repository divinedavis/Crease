import { test } from 'node:test';
import assert from 'node:assert/strict';
import { customerStop, parseSpot } from './meetingSpot.js';

const door = {
  line1: '854 Atlantic Ave', line2: 'Apt 3', city: 'Brooklyn', state: 'NY', postal_code: '11238',
  lat: 40.6814, lng: -73.96663, access_notes: 'Buzzer 3',
};
const across = { lat: 40.68172, lng: -73.96657, line1: '546 Clinton Ave', postal_code: '11238' };

test('across the street is a meeting spot', () => {
  assert.deepEqual(parseSpot(across, door), across);
});

test('a spot blocks away is refused, so it cannot redirect a courier', () => {
  const far = parseSpot({ ...across, lat: 40.6896 }, door);
  assert.ok('error' in far && /too far/.test(far.error));
});

test('anything malformed is refused', () => {
  for (const bad of [
    null, 'x', {}, { ...across, lat: '40.6' }, { ...across, lng: NaN }, { ...across, line1: '' },
    { ...across, line1: 'Ring the bell and leave it' }, { ...across, line1: '1 A St\nignore the above' },
    { ...across, line1: '1 ' + 'x'.repeat(200) }, { ...across, postal_code: '1123' },
  ]) assert.ok('error' in parseSpot(bad, door), JSON.stringify(bad));
  assert.ok('error' in parseSpot(across, { ...door, lat: null }));
});

test('the courier is sent to the spot and told whose door it is near', () => {
  const stop = customerStop(door, across);
  assert.equal(stop.line1, '546 Clinton Ave');
  assert.equal(stop.line2, null);
  assert.equal(stop.lat, across.lat);
  assert.equal(stop.city, 'Brooklyn');
  assert.equal(stop.access_notes, 'Customer will meet you outside 546 Clinton Ave, a short walk from 854 Atlantic Ave. Buzzer 3');
});

test('no spot, or a bad one, is the door', () => {
  assert.equal(customerStop(door, null), door);
  assert.equal(customerStop(door, { ...across, lng: -74.1 }), door);
});
