-- Where the customer walks to for one trip, when crossing the street saves the
-- courier a drive round the block (owner, 2026-12-28).
--
-- One column per trip, never the address: a round trip goes to the same door
-- twice, and a corner chosen for the pickup must not become where the clean
-- clothes are delivered two days later. Null = the door.
--
-- Written by the dispatcher only, after checking the spot is a short walk from
-- the address frozen at checkout (services/dispatch/src/meetingSpot.ts). A
-- customer-writable copy would undo what address_snapshot (0047) closed.
alter table public.orders
  add column if not exists pickup_spot jsonb,
  add column if not exists return_spot jsonb;

comment on column public.orders.pickup_spot is
  'Meeting spot for the pickup courier ({lat,lng,line1,postal_code}); null = the door. Written by the dispatcher (service role) only.';
comment on column public.orders.return_spot is
  'Meeting spot for the delivery courier ({lat,lng,line1,postal_code}); null = the door. Written by the dispatcher (service role) only.';

revoke insert (pickup_spot, return_spot), update (pickup_spot, return_spot)
  on public.orders from authenticated, anon;

notify pgrst, 'reload schema';
