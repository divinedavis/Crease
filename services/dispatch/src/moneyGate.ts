import { deliveryFeeCents, fundsSecuredCents } from './pricing.js';

export interface GateOrder {
  short_code: string;
  service_tier?: string | null;
  customer?: { is_review_account?: boolean | null } | null;
}
export interface GatePayment {
  status: string;
  captured_cents: number | null;
  authorized_cents: number | null;
}

/**
 * Why this leg may not have a courier yet, or null when the money is in order.
 *
 * One exception. The App Review account's seeded orders were never paid for,
 * so choosing a delivery time on its "ready" order was refused every time, and
 * the "clothes ready" notification leads a reviewer straight to that button.
 * Its legs only ever go to the simulated courier (orders.ts: simulatedOnly),
 * so there is no real driver to pay for. `is_review_account` is not writable
 * by any customer (profiles column grants). Pickups keep the gate: a reviewer
 * booking one goes through checkout like anybody else.
 */
export function moneyRefusal(
  order: GateOrder,
  leg: 'pickup' | 'return',
  payment: GatePayment | null | undefined,
): string | null {
  if (leg === 'return' && order.customer?.is_review_account === true) return null;

  if (!payment || !['authorized', 'captured'].includes(payment.status)) {
    return `order ${order.short_code} has no held funds (payment status '${payment?.status ?? 'none'}') — refusing to dispatch a courier`;
  }

  // The return leg goes out after intake, and intake is what captures (the
  // portal settles before it can mark ready; a return-only order is settled
  // by its confirm step). A hold that was never captured at this point means
  // the bill was never settled — an approval still pending, a settle that
  // failed — and a courier bringing the clothes home would hand over goods
  // nobody has paid for. Only money actually taken releases leg 2.
  if (leg === 'return' && payment.status !== 'captured') {
    return `order ${order.short_code} has not been captured (payment status '${payment.status}') — refusing to dispatch the return`;
  }

  // Held funds are not the same as enough of them. The fee is priced once,
  // when the intent is created, from whatever tier the order carried at that
  // moment — and service_tier stays customer-writable while the order is a
  // draft. So paying as pickup_only and then flipping the row to round_trip
  // buys a second courier leg for nothing, and the status gate above waves it
  // through because the payment really is captured. Re-check the price of the
  // tier being dispatched against the money actually secured — the hold while
  // the row is 'authorized', the capture once intake has taken it.
  const tier = order.service_tier ?? 'round_trip';
  const paidCents = fundsSecuredCents(payment);
  const tierPriceCents = deliveryFeeCents(tier);
  if (tierPriceCents > paidCents) {
    return `order ${order.short_code} is ${tier} (${tierPriceCents}c) but only ${paidCents}c was taken — refusing to dispatch until it is repriced`;
  }
  return null;
}
