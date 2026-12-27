-- Apple rejected 1.0 (74) on 2026-12-26 under 5.1.1(v): the app asked people
-- to register before they could see services and prices. The app now opens to
-- anyone, so a signed-out visitor needs the shop list and its price list.
--
-- Read only, active shops only, and only what the shop picker shows. The
-- payout, commission and Stripe columns of cleaners stay unreadable, exactly
-- as they are for signed-in customers (0024).

grant select (id, name, phone, line1, city, state, turnaround_hours, lat, lng, notes_language, active)
  on public.cleaners to anon;

create policy cleaners_browse on public.cleaners
  for select to anon using (active);

-- anon has had the table grant since 0014; with no policy it read nothing.
create policy service_items_browse on public.service_items
  for select to anon
  using (active and exists (select 1 from public.cleaners c where c.id = cleaner_id and c.active));

notify pgrst, 'reload schema';
