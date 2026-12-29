import type { SupabaseClient } from '@supabase/supabase-js';
import type { LegStatus } from './deps.js';
import type { PushEnvironment, PushService } from './push.js';

/**
 * The order's live notification: the card on the Lock Screen and in the
 * Dynamic Island (owner, 2026-12-26), kept moving while the app is closed.
 *
 * `cardFor` is the whole of what a card may say. The app has the same rules in
 * Swift (LiveOrderPolicy) for the updates it makes while it is open; the two
 * must agree or the card flickers between two wordings. Same privacy line as
 * the app's: no address, courier name, phone or PIN, because a Lock Screen is
 * readable by whoever holds the phone.
 */
export type CardLeg = 'pickup' | 'ready' | 'delivery';

/** A delivery window offered on the "clothes ready" card. Epoch seconds. */
export interface Slot {
  start: number;
  end: number;
  day: string;
  hours: string;
  sky: 'morning' | 'afternoon' | 'evening';
}

/** Mirrors OrderActivityAttributes.ContentState, field for field. */
export interface CardState {
  leg: CardLeg;
  title: string;
  detail: string;
  step: number;
  finished: boolean;
  stage: number;
  slots: Slot[];
  booked: boolean;
}

export interface CardOrder {
  id: string;
  short_code: string;
  status: string;
  service_tier: string | null;
  pickup_window_start: string | null;
  return_window_start: string | null;
  return_window_end: string | null;
  ready_at: string | null;
  shop: string;
  pickup_spot?: { line1?: string } | null;
  return_spot?: { line1?: string } | null;
}

const HOUR = 3600_000;
const ZONE = 'America/New_York';

/** iOS ends a card after 8 hours, so an order ready longer than that has had its turn. */
const READY_CARD_MS = 8 * HOUR;

/** How far along a courier trip each leg status is, 0 to 1; half way is the handover. */
export const STAGE: Record<string, number> = {
  pending: 0.05,
  dispatching: 0.05,
  courier_assigned: 0.15,
  en_route_to_pickup: 0.3,
  at_pickup: 0.5,
  picked_up: 0.58,
  en_route_to_dropoff: 0.75,
  at_dropoff: 0.95,
  delivered: 1,
};

/** The app's own three delivery windows (ScheduleReturnView). */
const WINDOWS = [
  { from: 9, to: 12, sky: 'morning', hours: '9 AM–12 PM', today: 'This morning' },
  { from: 12, to: 17, sky: 'afternoon', hours: '12–5 PM', today: 'This afternoon' },
  { from: 17, to: 20, sky: 'evening', hours: '5–8 PM', today: 'Tonight' },
] as const;

function zoneParts(at: number) {
  const p = Object.fromEntries(
    new Intl.DateTimeFormat('en-US', {
      timeZone: ZONE, hourCycle: 'h23', year: 'numeric', month: 'numeric', day: 'numeric',
      hour: 'numeric', minute: 'numeric',
    }).formatToParts(at).map((x) => [x.type, x.value]),
  );
  return { y: +p.year, m: +p.month, d: +p.day, h: +p.hour, min: +p.minute };
}

/** The instant it is `hour`:00 in New York, `days` after the day `now` falls on. */
function nyHour(now: number, days: number, hour: number): number {
  const { y, m, d } = zoneParts(now);
  const guess = Date.UTC(y, m - 1, d + days, hour);
  const seen = zoneParts(guess);
  return guess - (Date.UTC(seen.y, seen.m - 1, seen.d, seen.h, seen.min) - guess);
}

function dayName(now: number, start: number, today: string): string {
  if (start < nyHour(now, 1, 0)) return today;
  if (start < nyHour(now, 2, 0)) return 'Tomorrow';
  return new Intl.DateTimeFormat('en-US', { timeZone: ZONE, weekday: 'long' }).format(start);
}

/** The next three windows with at least an hour left in them. */
export function nextSlots(now: number): Slot[] {
  const out: Slot[] = [];
  for (let day = 0; out.length < 3; day++) {
    for (const w of WINDOWS) {
      const start = nyHour(now, day, w.from);
      const end = nyHour(now, day, w.to);
      if (end - now < HOUR || out.length === 3) continue;
      out.push({ start: start / 1000, end: end / 1000, day: dayName(now, start, w.today), hours: w.hours, sky: w.sky });
    }
  }
  return out;
}

/** The window the customer booked, in the same words the buttons used. */
function bookedSlot(now: number, startIso: string, endIso: string | null): Slot {
  const start = Date.parse(startIso);
  const hour = zoneParts(start).h;
  const w = hour < 12 ? WINDOWS[0] : hour < 17 ? WINDOWS[1] : WINDOWS[2];
  const end = endIso ? Date.parse(endIso) : start + 2 * HOUR;
  return {
    start: Math.floor(start / 1000), end: Math.floor(end / 1000),
    day: dayName(now, start, w.today), hours: w.hours, sky: w.sky,
  };
}

/** Where to walk to, when they chose a meeting spot over their own door. */
function meetAt(spot: { line1?: string } | null | undefined): string | null {
  return spot?.line1 ? `Meet at ${spot.line1}` : null;
}

/** What the card says right now, or null when there is nothing worth one. */
export function cardFor(order: CardOrder, leg: LegStatus | undefined, now = Date.now()): CardState | null {
  const base = { finished: false, slots: [] as Slot[], booked: false };
  const stage = STAGE[leg ?? 'pending'] ?? 0.05;
  const moving = stage >= STAGE.en_route_to_pickup;
  const farOff = (iso: string | null) => !!iso && Date.parse(iso) - now > HOUR;

  switch (order.status) {
    case 'pickup_dispatched':
      // Booked with the carrier ahead of time: nobody is on the way yet.
      if (farOff(order.pickup_window_start) && !moving) return null;
      if (leg === 'at_pickup') {
        return { ...base, leg: 'pickup', title: 'Your driver is here', detail: meetAt(order.pickup_spot) ?? 'Time to hand over your bag', step: 0, stage };
      }
      return stage < STAGE.courier_assigned
        ? { ...base, leg: 'pickup', title: 'Finding your driver', detail: 'Have your bag ready', step: 0, stage }
        : { ...base, leg: 'pickup', title: 'Driver on the way', detail: meetAt(order.pickup_spot) ?? 'Have your bag ready', step: 0, stage };
    case 'in_transit_to_cleaner':
      return { ...base, leg: 'pickup', title: 'Bag picked up', detail: `On its way to ${order.shop}`, step: 0, stage: Math.max(stage, STAGE.picked_up) };
    case 'at_cleaner':
    case 'awaiting_approval':
    case 'cleaning':
      return { ...base, leg: 'pickup', title: `At ${order.shop}`, detail: 'Your bag reached the shop', step: 1, stage: 1, finished: true };
    case 'ready':
      // pickup_only is collected at the counter; there is no delivery to book.
      if (order.service_tier === 'pickup_only') return null;
      if (!order.ready_at || now - Date.parse(order.ready_at) > READY_CARD_MS) return null;
      return { ...base, leg: 'ready', title: 'Your clothes are ready', detail: 'Pick a delivery time', step: 3, stage: 0, slots: nextSlots(now) };
    case 'return_dispatched':
      if (farOff(order.return_window_start) && !moving) {
        return {
          ...base, leg: 'ready', title: 'Delivery booked', detail: `We'll bring your clothes from ${order.shop}`,
          step: 3, stage: 0, finished: true, booked: true,
          slots: [bookedSlot(now, order.return_window_start!, order.return_window_end)],
        };
      }
      return { ...base, leg: 'delivery', title: 'Collecting your clothes', detail: `Your driver is headed to ${order.shop}`, step: 3, stage };
    case 'in_transit_to_customer':
      return leg === 'at_dropoff'
        ? { ...base, leg: 'delivery', title: order.return_spot ? 'Your driver is here' : 'Your driver is outside', detail: meetAt(order.return_spot) ?? 'Your clothes are at the door', step: 3, stage }
        : { ...base, leg: 'delivery', title: 'Out for delivery', detail: meetAt(order.return_spot) ?? 'On the way to your door', step: 3, stage: Math.max(stage, STAGE.picked_up) };
    case 'delivered':
      return { ...base, leg: 'delivery', title: 'Delivered', detail: 'Your clothes are home', step: 4, stage: 1, finished: true };
    default:
      return null;
  }
}

/** The app's Order.journeySteps. */
function stepLabels(tier: string | null): string[] {
  return [tier === 'return_only' ? 'Drop off' : 'Pickup', 'At cleaner', 'Cleaning', tier === 'pickup_only' ? 'Collect' : 'Return'];
}

/** The two moments the customer has to stand up for. Everything else moves quietly. */
function speaksUp(state: CardState): boolean {
  return !state.finished && (state.stage === STAGE.at_pickup || state.stage === STAGE.at_dropoff);
}

export function livePayload(event: 'start' | 'update' | 'end', order: CardOrder, state: CardState | null, now = Date.now()): string {
  const seconds = Math.floor(now / 1000);
  const aps: Record<string, unknown> = { timestamp: seconds, event };
  if (state) aps['content-state'] = state;
  // Past its first window the offers are wrong, and the card stops showing them.
  if (state?.leg === 'ready' && !state.finished) aps['stale-date'] = state.slots[0].end;
  if (event === 'end') aps['dismissal-date'] = state ? seconds + 15 * 60 : seconds;
  if (event === 'start') {
    aps['attributes-type'] = 'OrderActivityAttributes';
    aps.attributes = { orderId: order.id, shortCode: order.short_code, shopName: order.shop, stepLabels: stepLabels(order.service_tier) };
  }
  // Apple requires an alert to start a card.
  if (state && (event === 'start' || speaksUp(state))) {
    aps.alert = speaksUp(state)
      ? { title: state.title, body: state.detail, sound: 'default' }
      : { title: state.title, body: state.detail };
  }
  return JSON.stringify({ aps });
}

interface TokenRow {
  id: string;
  token: string;
  environment: PushEnvironment;
  last_state: string | null;
}

const MAX_TOKENS_PER_USER = 20;

export class LiveActivityService {
  /** One order at a time: two webhooks must not race each other to one card. */
  private readonly queue = new Map<string, Promise<void>>();

  constructor(
    private readonly db: SupabaseClient,
    private readonly push: Pick<PushService, 'sendLive'>,
    private readonly log: { info: Function; warn: Function; error: Function },
    /**
     * How long a start waits. An order placed in the app starts its own card,
     * and that card's token needs a moment to arrive before we conclude there
     * is none and start a second.
     */
    private readonly startDelayMs = 10_000,
  ) {}

  /** Something about this order changed. Never throws and never blocks the caller. */
  changed(orderId: string): void {
    void this.enqueue(orderId, () => this.sync(orderId, false));
  }

  private enqueue(orderId: string, work: () => Promise<void>): Promise<void> {
    const next = (this.queue.get(orderId) ?? Promise.resolve())
      .then(work)
      .catch((err) => { this.log.error({ err, orderId }, 'live activity not updated'); });
    this.queue.set(orderId, next);
    void next.then(() => { if (this.queue.get(orderId) === next) this.queue.delete(orderId); });
    return next;
  }

  async register(userId: string, kind: 'start' | 'update', token: string, environment: PushEnvironment, orderId: string | null) {
    const { error } = await this.db.from('live_activity_tokens').upsert(
      { user_id: userId, kind, token, environment, order_id: orderId, last_state: null, last_seen_at: new Date().toISOString() },
      { onConflict: 'token' },
    );
    if (error) throw new Error(`could not register live token: ${error.message}`);

    // Same cap, same reason, as push.ts: a caller inventing tokens must not
    // turn one order event into thousands of requests to Apple.
    const { data: rows } = await this.db.from('live_activity_tokens').select('id')
      .eq('user_id', userId).order('last_seen_at', { ascending: false });
    const surplus = (rows ?? []).slice(MAX_TOKENS_PER_USER).map((r: { id: string }) => r.id);
    if (surplus.length) await this.db.from('live_activity_tokens').delete().in('id', surplus);

    // A card that was started a few seconds ago may already be behind.
    if (orderId) this.changed(orderId);
  }

  /** Sign-out, or the app lock turned on: this phone gets no more cards. */
  async forget(userId: string, tokens: string[]) {
    const { error } = await this.db.from('live_activity_tokens').delete().eq('user_id', userId).in('token', tokens);
    if (error) throw new Error(`could not forget live tokens: ${error.message}`);
  }

  private async load(orderId: string) {
    const { data: order } = await this.db.from('orders')
      .select('id, short_code, status, service_tier, customer_id, pickup_window_start, return_window_start, return_window_end, ready_at, pickup_spot, return_spot, cleaner:cleaners(name)')
      .eq('id', orderId).maybeSingle();
    if (!order) return null;
    const o = order as any;
    const side = ['ready', 'return_dispatched', 'in_transit_to_customer', 'delivered'].includes(o.status) ? 'return' : 'pickup';
    const { data: legs } = await this.db.from('delivery_legs').select('status, created_at')
      .eq('order_id', orderId).eq('leg', side).order('created_at', { ascending: false }).limit(1);
    const card: CardOrder = { ...o, shop: o.cleaner?.name ?? 'your cleaner' };
    return { card, customerId: o.customer_id as string, state: cardFor(card, legs?.[0]?.status) };
  }

  private async claim(orderId: string, leg: CardLeg): Promise<boolean> {
    const { data, error } = await this.db.from('live_activity_starts')
      .upsert({ order_id: orderId, leg }, { onConflict: 'order_id,leg', ignoreDuplicates: true }).select('leg');
    if (error) throw new Error(`live start ledger unavailable: ${error.message}`);
    return !!data?.length;
  }

  async sync(orderId: string, mayStart: boolean): Promise<void> {
    const found = await this.load(orderId);
    if (!found) return;
    const { card, customerId, state } = found;

    const { data } = await this.db.from('live_activity_tokens').select('id, token, environment, last_state')
      .eq('kind', 'update').eq('order_id', orderId);
    const cards = (data ?? []) as TokenRow[];

    if (cards.length) {
      const ending = !state || state.finished;
      const shown = JSON.stringify(state);
      const behind = cards.filter((c) => ending || c.last_state !== shown);
      if (!behind.length) return;
      // However it was started, this part of the journey has had its card.
      if (state && !ending) await this.claim(orderId, state.leg);
      const { delivered } = await this.push.sendLive('live_activity_tokens', behind, livePayload(ending ? 'end' : 'update', card, state));
      if (ending) {
        await this.db.from('live_activity_tokens').delete().in('id', behind.map((c) => c.id));
      } else if (delivered.length) {
        await this.db.from('live_activity_tokens').update({ last_state: shown }).in('token', delivered);
      }
      this.log.info({ orderId, title: state?.title ?? null, cards: delivered.length, ending }, 'live activity moved');
      return;
    }

    if (!state || state.finished) return;
    if (!mayStart) {
      const timer = setTimeout(() => { void this.enqueue(orderId, () => this.sync(orderId, true)); }, this.startDelayMs);
      timer.unref();
      return;
    }

    const { data: phones } = await this.db.from('live_activity_tokens').select('id, token, environment, last_state')
      .eq('kind', 'start').eq('user_id', customerId);
    if (!phones?.length) return;
    if (!(await this.claim(orderId, state.leg))) return;
    const { delivered } = await this.push.sendLive('live_activity_tokens', phones as TokenRow[], livePayload('start', card, state));
    this.log.info({ orderId, leg: state.leg, phones: delivered.length }, 'live activity started');
  }
}
