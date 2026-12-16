-- Migration: Shared Annual Calendar-Based Miee Wrapped System
-- Idempotent: safe to re-run without destructive schema changes.

-- 1. Durable per-user listening events for annual Wrapped & recommendations
create table if not exists public.listening_events (
  id uuid primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  track_id text not null,
  title text not null,
  artist text not null,
  album_name text,
  image_url text default '',
  duration text default '0:00',
  file_path text,
  listened_sec integer not null check (listened_sec >= 0),
  duration_sec integer not null default 0 check (duration_sec >= 0),
  completion_ratio double precision not null default 0.0,
  source text not null default 'local',
  language text default 'Unknown',
  played_at timestamptz not null,
  created_at timestamptz not null default now()
);

alter table public.listening_events enable row level security;

drop policy if exists "Users can view own listening events" on public.listening_events;
create policy "Users can view own listening events"
  on public.listening_events for select
  using (auth.uid() = user_id);

drop policy if exists "Users can insert own listening events" on public.listening_events;
create policy "Users can insert own listening events"
  on public.listening_events for insert
  with check (auth.uid() = user_id);

drop policy if exists "Users can delete own listening events" on public.listening_events;
create policy "Users can delete own listening events"
  on public.listening_events for delete
  using (auth.uid() = user_id);

create index if not exists idx_listening_events_user_played
  on public.listening_events(user_id, played_at desc);

-- 2. Shared annual Wrapped edition schedule (same dates for all users)
create table if not exists public.wrapped_editions (
  year integer primary key,
  period_start timestamptz not null,
  period_end timestamptz not null,
  aggregation_at timestamptz not null,
  release_at timestamptz not null,
  status text not null default 'collecting'
    check (status in ('collecting', 'aggregating', 'released')),
  updated_at timestamptz not null default now()
);

alter table public.wrapped_editions enable row level security;

drop policy if exists "Anyone can read wrapped editions" on public.wrapped_editions;
create policy "Anyone can read wrapped editions"
  on public.wrapped_editions for select
  using (true);

-- Seed 2026 & 2027 annual schedules idempotently (UTC calendar boundaries, Dec Week 1 prep, Dec Week 2 release)
insert into public.wrapped_editions (year, period_start, period_end, aggregation_at, release_at, status)
values
  (
    2026,
    '2026-01-01T00:00:00Z',
    '2027-01-01T00:00:00Z',
    '2026-12-01T00:00:00Z',
    '2026-12-08T00:00:00Z',
    'released'
  ),
  (
    2027,
    '2027-01-01T00:00:00Z',
    '2028-01-01T00:00:00Z',
    '2027-12-01T00:00:00Z',
    '2027-12-08T00:00:00Z',
    'collecting'
  )
on conflict (year) do nothing;

-- 3. Immutable / versioned per-user annual Wrapped snapshots
create table if not exists public.user_wrapped_reports (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  year integer not null,
  summary_json jsonb not null,
  is_finalized boolean not null default false,
  generated_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, year)
);

alter table public.user_wrapped_reports enable row level security;

drop policy if exists "Users can view own wrapped reports" on public.user_wrapped_reports;
create policy "Users can view own wrapped reports"
  on public.user_wrapped_reports for select
  using (auth.uid() = user_id);

drop policy if exists "Users can insert own wrapped reports" on public.user_wrapped_reports;
create policy "Users can insert own wrapped reports"
  on public.user_wrapped_reports for insert
  with check (auth.uid() = user_id);

drop policy if exists "Users can update own non-finalized wrapped reports" on public.user_wrapped_reports;
create policy "Users can update own non-finalized wrapped reports"
  on public.user_wrapped_reports for update
  using (auth.uid() = user_id and is_finalized = false)
  with check (auth.uid() = user_id);

create index if not exists idx_user_wrapped_reports_user_year
  on public.user_wrapped_reports(user_id, year desc);
