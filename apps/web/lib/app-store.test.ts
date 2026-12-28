import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { appStoreUrl, listingFrom } from './app-store.ts';

const LISTED = { resultCount: 1, results: [{ trackId: 6797080792 }] };
const answers = (body: unknown, ok = true) =>
  (async () => ({ ok, status: ok ? 200 : 503, json: async () => body })) as unknown as typeof fetch;
const down = (async () => { throw new Error('timeout'); }) as unknown as typeof fetch;
const MIN = 60_000;

test('no link until Apple lists this app', () => {
  assert.equal(listingFrom({ resultCount: 0, results: [] }), null);
  assert.equal(listingFrom({ results: [{ trackId: 1 }] }), null);
  assert.equal(listingFrom(null), null);
  assert.equal(listingFrom(LISTED), 'https://apps.apple.com/us/app/id6797080792');
});

test('the link appears by itself, and an Apple hiccup does not take it away', async () => {
  delete process.env.CREASE_APP_STORE_URL;
  const t = 1_800_000_000_000;
  assert.equal(await appStoreUrl(answers({ results: [] }), t), null);
  assert.equal(await appStoreUrl(answers(LISTED), t + MIN), null, 'asked again too soon');
  const url = await appStoreUrl(answers(LISTED), t + 11 * MIN);
  assert.match(url!, /id6797080792$/);
  assert.equal(await appStoreUrl(down, t + 22 * MIN), url);
  assert.equal(await appStoreUrl(answers({}, false), t + 33 * MIN), url);
});

test('a link set by hand wins', async () => {
  process.env.CREASE_APP_STORE_URL = 'https://example.com/app';
  assert.equal(await appStoreUrl(down), 'https://example.com/app');
  delete process.env.CREASE_APP_STORE_URL;
});
