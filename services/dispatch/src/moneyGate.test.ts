import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { moneyRefusal, type GateOrder } from './moneyGate.js';

const order = (over: Partial<GateOrder> = {}): GateOrder => ({
  short_code: 'C1F53A', service_tier: 'round_trip', customer: { is_review_account: false }, ...over,
});
const paid = (status: string, cents: number) => ({ status, captured_cents: status === 'captured' ? cents : 0, authorized_cents: cents });
const review = order({ customer: { is_review_account: true } });

test('a customer who has not paid gets no courier, either way', () => {
  for (const leg of ['pickup', 'return'] as const) {
    assert.match(moneyRefusal(order(), leg, null)!, /no held funds/);
    assert.match(moneyRefusal(order(), leg, paid('pending', 9999))!, /no held funds/);
    assert.match(moneyRefusal(order({ customer: null }), leg, null)!, /no held funds/);
  }
});

test('the return waits for money taken, not just held', () => {
  assert.equal(moneyRefusal(order(), 'pickup', paid('authorized', 9999)), null);
  assert.match(moneyRefusal(order(), 'return', paid('authorized', 9999))!, /not been captured/);
  assert.equal(moneyRefusal(order(), 'return', paid('captured', 9999)), null);
});

test('paying for one leg does not buy two', () => {
  assert.match(moneyRefusal(order(), 'pickup', paid('captured', 1695))!, /repriced/);
});

test('the review account can bring its unpaid demo order home, but still pays for a pickup', () => {
  assert.equal(moneyRefusal(review, 'return', null), null);
  assert.match(moneyRefusal(review, 'pickup', null)!, /no held funds/);
});
