-- Cloud Library tables: saved_albums and followed_artists
-- Safe, idempotent migration with strict per-user RLS isolation.

create table if not exists public.saved_albums (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  album_key text not null,
  provider text not null default 'youtube',
  external_id text,
  title text not null,
  artists text[] not null default '{}',
  artwork_url text,
  release_year integer,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  constraint saved_albums_user_album_unique unique (user_id, album_key)
);

create index if not exists idx_saved_albums_user_created
  on public.saved_albums (user_id, created_at desc);

alter table public.saved_albums enable row level security;

drop policy if exists "Users can view own saved albums" on public.saved_albums;
create policy "Users can view own saved albums"
  on public.saved_albums for select
  using (auth.uid() = user_id);

drop policy if exists "Users can insert own saved albums" on public.saved_albums;
create policy "Users can insert own saved albums"
  on public.saved_albums for insert
  with check (auth.uid() = user_id);

drop policy if exists "Users can delete own saved albums" on public.saved_albums;
create policy "Users can delete own saved albums"
  on public.saved_albums for delete
  using (auth.uid() = user_id);

create table if not exists public.followed_artists (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  artist_key text not null,
  provider text not null default 'youtube',
  external_id text,
  name text not null,
  artwork_url text,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  constraint followed_artists_user_artist_unique unique (user_id, artist_key)
);

create index if not exists idx_followed_artists_user_created
  on public.followed_artists (user_id, created_at desc);

alter table public.followed_artists enable row level security;

drop policy if exists "Users can view own followed artists" on public.followed_artists;
create policy "Users can view own followed artists"
  on public.followed_artists for select
  using (auth.uid() = user_id);

drop policy if exists "Users can insert own followed artists" on public.followed_artists;
create policy "Users can insert own followed artists"
  on public.followed_artists for insert
  with check (auth.uid() = user_id);

drop policy if exists "Users can delete own followed artists" on public.followed_artists;
create policy "Users can delete own followed artists"
  on public.followed_artists for delete
  using (auth.uid() = user_id);
