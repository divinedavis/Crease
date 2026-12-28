'use client';

import { useState, useTransition } from 'react';
import { setBookingStatus } from './actions';

export interface WebBooking {
  id: string;
  created_at: string;
  name: string;
  phone: string;
  address: string;
  address_notes: string | null;
  service_tier: string;
  items_note: string | null;
  preferred_when: string | null;
  status: string;
}

const TIER: Record<string, string> = {
  round_trip: 'Round trip',
  pickup_only: 'Pickup only',
  return_only: 'Return only',
};

/**
 * Pickups asked for on creasenyc.com. Each one is a person who was told to
 * expect a text, so the phone number is the first thing you can tap.
 */
export function WebBookings({ rows }: { rows: WebBooking[] }) {
  const [pending, start] = useTransition();
  const [error, setError] = useState<string | null>(null);
  const mark = (id: string, status: string) =>
    start(async () => {
      setError(null);
      const result = await setBookingStatus(id, status);
      if (result?.error) setError(result.error);
    });

  return (
    <section className="panel" id="web-bookings" style={{ marginBottom: 16 }}>
      <h2>Website bookings · {rows.length}</h2>
      {error && <div className="notice danger">{error}</div>}
      <div className="queue">
        {rows.map((r) => (
          <div key={r.id} style={{ padding: '12px 16px' }}>
            <div className="who">{r.name}</div>
            <div className="sub">
              {r.address}
              {r.address_notes ? ` · ${r.address_notes}` : ''}
            </div>
            <div className="sub">
              {[TIER[r.service_tier] ?? r.service_tier, r.preferred_when, r.items_note].filter(Boolean).join(' · ')}
            </div>
            <div className="row-actions" style={{ marginTop: 8, flexWrap: 'wrap' }}>
              <a className="btn" href={`sms:${r.phone.replace(/[^\d+]/g, '')}`}>
                Text {r.phone}
              </a>
              {r.status === 'new' && (
                <button type="button" disabled={pending} onClick={() => mark(r.id, 'contacted')}>
                  Contacted
                </button>
              )}
              <button type="button" disabled={pending} onClick={() => mark(r.id, 'booked')}>
                Booked
              </button>
              <button type="button" disabled={pending} onClick={() => mark(r.id, 'declined')}>
                Can’t do it
              </button>
            </div>
          </div>
        ))}
      </div>
    </section>
  );
}
