-- Live notifications that move while Crease is closed (owner, 2026-12-26).
--
-- Two kinds of token, both minted by iOS and both useless to anyone without
-- our APNs key: a 'start' token per phone, which lets the dispatcher put a new
-- card on the Lock Screen, and an 'update' token per card, which moves it.
--
-- Not columns on device_tokens: these rotate on their own schedule, belong to
-- an order rather than a person, and are deleted the moment a card ends.

create table public.live_activity_tokens (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references auth.users on delete cascade,
  kind         text not null check (kind in ('start', 'update')),
  -- Set for a card, null for a phone.
  order_id     uuid references public.orders on delete cascade,
  -- Unique on the token, as in 0017: a phone that changes hands moves.
  token        text not null unique,
  environment  text not null check (environment in ('sandbox', 'production')),
  -- What this card last showed, so a repeated webhook sends nothing.
  last_state   text,
  created_at   timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  check ((kind = 'update') = (order_id is not null))
);

create index live_activity_tokens_user_idx on public.live_activity_tokens(user_id);
create index live_activity_tokens_order_idx on public.live_activity_tokens(order_id);

-- One card per order per part of the journey. Claimed before the card is
-- started, so a retried webhook cannot stack a second one and a card the
-- customer swiped away does not come back.
create table public.live_activity_starts (
  order_id   uuid not null references public.orders on delete cascade,
  leg        text not null check (leg in ('pickup', 'ready', 'delivery')),
  created_at timestamptz not null default now(),
  primary key (order_id, leg)
);

alter table public.live_activity_tokens enable row level security;
alter table public.live_activity_starts enable row level security;

-- No policies: default-deny. Only the dispatcher reads or writes either one,
-- so nothing is granted to a client role.
revoke all on public.live_activity_tokens from anon, authenticated;
revoke all on public.live_activity_starts from anon, authenticated;
grant select, insert, update, delete on public.live_activity_tokens to service_role;
grant select, insert, update, delete on public.live_activity_starts to service_role;

notify pgrst, 'reload schema';
