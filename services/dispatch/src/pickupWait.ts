import type { SupabaseClient } from '@supabase/supabase-js';
import { milesBetween, type Point } from './serviceArea.js';

/**
 * How long customers near a door have recently waited for a courier.
 *
 * Checkout's "Now" card (owner, 2026-12-14: "Instead of standard can we have
 * something like 'now' and it show average wait times for that area for
 * instant pickup?"). The wait is from booking the courier to the courier
 * collecting the bag, on real pickups (never the simulator's) near this door
 * in the last month. The middle value rather than the mean, so one courier who
 * got lost for an hour does not tell everyone on the block to expect forty
 * minutes.
 *
 * Too few trips nearby to say anything honest returns null, and the app keeps
 * its own fixed estimate instead.
 */
export const WAIT_RADIUS_MILES = 1;
export const WAIT_LOOKBACK_DAYS = 30;
export const WAIT_MIN_SAMPLES = 3;

export interface PickupLeg {
  dispatched_at: string | null;
  picked_up_at: string | null;
  pickup_lat: number | null;
  pickup_lng: number | null;
}

/** Minutes, rounded to the nearest 5 (never under 5), or null if too few trips. */
export function typicalWaitMinutes(legs: PickupLeg[], door: Point): { minutes: number | null; samples: number } {
  const waits: number[] = [];
  for (const leg of legs) {
    if (leg.pickup_lat == null || leg.pickup_lng == null || !leg.dispatched_at || !leg.picked_up_at) continue;
    if (milesBetween(door, { lat: leg.pickup_lat, lng: leg.pickup_lng }) > WAIT_RADIUS_MILES) continue;
    const minutes = (Date.parse(leg.picked_up_at) - Date.parse(leg.dispatched_at)) / 60000;
    // A clock that ran backwards, or a bag that sat half a day: neither is a wait.
    if (!Number.isFinite(minutes) || minutes <= 0 || minutes > 180) continue;
    waits.push(minutes);
  }
  if (waits.length < WAIT_MIN_SAMPLES) return { minutes: null, samples: waits.length };
  waits.sort((a, b) => a - b);
  const mid = waits.length / 2;
  const median = waits.length % 2 ? waits[Math.floor(mid)] : (waits[mid - 1] + waits[mid]) / 2;
  return { minutes: Math.max(5, Math.round(median / 5) * 5), samples: waits.length };
}

export async function pickupWait(db: SupabaseClient, door: Point, now = new Date()) {
  const since = new Date(now.getTime() - WAIT_LOOKBACK_DAYS * 864e5).toISOString();
  const { data, error } = await db
    .from('delivery_legs')
    .select('dispatched_at,picked_up_at,pickup_lat,pickup_lng')
    .eq('leg', 'pickup')
    .neq('provider', 'mock')
    .gte('dispatched_at', since)
    .not('picked_up_at', 'is', null)
    .order('dispatched_at', { ascending: false })
    .limit(1000);
  if (error) throw error;
  return typicalWaitMinutes((data ?? []) as PickupLeg[], door);
}
