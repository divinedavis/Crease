-- A pickup requested on creasenyc.com was saved and nobody was told: the form
-- promises a text back, and the row sat in this table with no page and no
-- message pointing at it. scripts/booking_alerts.py emails each one and stamps
-- it here, so a failed send is retried and a sent one is never repeated.
--
-- No new grants: service_role already has the table, and staff update only
-- their own shop's rows (0041).
alter table public.pickup_requests add column if not exists alerted_at timestamptz;
comment on column public.pickup_requests.alerted_at is
  'When the booking alert email went out. Null = not told anybody yet.';

create index if not exists pickup_requests_unalerted_idx
  on public.pickup_requests(created_at) where alerted_at is null;

-- Everything up to now is spam already dealt with (0048).
update public.pickup_requests set alerted_at = now() where alerted_at is null;

notify pgrst, 'reload schema';
