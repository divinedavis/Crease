import { milesBetween } from './serviceArea.js';

/**
 * Meeting the courier across the street (owner, 2026-12-28).
 *
 * On a wide or one-way street the courier can lose minutes going round the
 * block to reach the customer's side. The app offers the other side when it
 * saves real time; what it sends is checked here, because it moves where a
 * paid courier goes. The point has to be a short walk from the door the order
 * was priced and area-checked against, so it cannot be used to redirect one.
 */
export const MAX_SPOT_METERS = 150;
const METERS_PER_MILE = 1609.344;

export interface MeetingSpot {
  lat: number;
  lng: number;
  line1: string;
  postal_code: string;
}

interface Door {
  line1?: string | null;
  line2?: string | null;
  city?: string | null;
  state?: string | null;
  postal_code?: string | null;
  lat?: number | null;
  lng?: number | null;
  access_notes?: string | null;
}

/** The spot as it may be stored, or why it may not be. */
export function parseSpot(raw: unknown, door: Door | null | undefined): MeetingSpot | { error: string } {
  const refused = { error: 'That meeting spot could not be used. Please choose it again.' };
  if (!raw || typeof raw !== 'object') return refused;
  const { lat, lng, line1, postal_code } = raw as Record<string, unknown>;
  if (typeof lat !== 'number' || typeof lng !== 'number' || !Number.isFinite(lat) || !Number.isFinite(lng)) return refused;
  if (typeof line1 !== 'string' || typeof postal_code !== 'string') return refused;
  // Goes to the courier as the street address: one plain line, a house number
  // and a street, nothing that could pass for an instruction.
  const street = line1.trim();
  if (!/^\d[\p{L}\p{N} .,'’&/#-]{2,79}$/u.test(street)) return refused;
  if (!/^\d{5}$/.test(postal_code)) return refused;
  if (door?.lat == null || door?.lng == null) return refused;
  const meters = milesBetween({ lat: door.lat, lng: door.lng }, { lat, lng }) * METERS_PER_MILE;
  if (meters > MAX_SPOT_METERS) return { error: 'That meeting spot is too far from your address.' };
  return { lat, lng, line1: street, postal_code };
}

/**
 * The address the courier is given for one trip: the meeting spot when a valid
 * one was chosen, else the door. Checked again here because this is the last
 * read before a courier is bought, and a bad spot falls back to the door
 * rather than stopping somebody's clothes.
 */
export function customerStop<T extends Door>(door: T, spot: unknown): T {
  if (!spot) return door;
  const good = parseSpot(spot, door);
  if ('error' in good) return door;
  const meet = `Customer will meet you outside ${good.line1}, a short walk from ${door.line1 ?? 'their door'}.`;
  return {
    ...door,
    line1: good.line1,
    // The flat belongs to the door, not to the pavement opposite.
    line2: null,
    postal_code: good.postal_code,
    lat: good.lat,
    lng: good.lng,
    access_notes: [meet, door.access_notes?.trim()].filter(Boolean).join(' '),
  };
}
