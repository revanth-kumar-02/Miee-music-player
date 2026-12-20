-- =============================================================================
-- Miee Production Social & Friends System Migration
-- Zero destructive changes. Safe to review and apply via Supabase SQL Editor.
-- Compatible with existing public.profiles (uuid), public.rooms (text),
-- public.room_members (text room_id), and existing RLS architecture.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Listening Activity Privacy Preference on public.profiles
-- -----------------------------------------------------------------------------
alter table public.profiles
  add column if not exists share_listening_activity boolean not null default true;

create index if not exists idx_profiles_username_lower
  on public.profiles (lower(username))
  where username is not null;

-- -----------------------------------------------------------------------------
-- 2. Friendships (canonical ordering prevents duplicate / reversed pairs)
-- -----------------------------------------------------------------------------
create table if not exists public.friendships (
  id uuid primary key default gen_random_uuid(),
  user_a_id uuid not null references auth.users(id) on delete cascade,
  user_b_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  constraint chk_friendships_canonical_order check (user_a_id < user_b_id),
  constraint uq_friendships_pair unique (user_a_id, user_b_id)
);

create index if not exists idx_friendships_user_a on public.friendships (user_a_id);
create index if not exists idx_friendships_user_b on public.friendships (user_b_id);

alter table public.friendships enable row level security;

drop policy if exists "Users can view own friendships" on public.friendships;
create policy "Users can view own friendships"
  on public.friendships for select
  to authenticated
  using (auth.uid() = user_a_id or auth.uid() = user_b_id);

-- All mutations go through atomic SECURITY DEFINER RPCs below.
revoke insert, update, delete on public.friendships from authenticated, anon;

-- Helper: returns true iff two users are accepted friends.
create or replace function public.are_friends(p_u1 uuid, p_u2 uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.friendships f
    where f.user_a_id = least(p_u1, p_u2)
      and f.user_b_id = greatest(p_u1, p_u2)
  );
$$;

-- -----------------------------------------------------------------------------
-- 3. Friend Requests
-- -----------------------------------------------------------------------------
create table if not exists public.friend_requests (
  id uuid primary key default gen_random_uuid(),
  sender_id uuid not null references auth.users(id) on delete cascade,
  recipient_id uuid not null references auth.users(id) on delete cascade,
  status text not null default 'pending'
    check (status in ('pending', 'accepted', 'declined', 'cancelled')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint chk_friend_requests_not_self check (sender_id <> recipient_id)
);

-- Prevents duplicate pending requests in EITHER direction (simultaneous-safe).
create unique index if not exists uq_friend_requests_pending_pair
  on public.friend_requests (least(sender_id, recipient_id), greatest(sender_id, recipient_id))
  where status = 'pending';

create index if not exists idx_friend_requests_recipient_status
  on public.friend_requests (recipient_id, status, created_at desc);

create index if not exists idx_friend_requests_sender_status
  on public.friend_requests (sender_id, status, created_at desc);

alter table public.friend_requests enable row level security;

drop policy if exists "Users can view own friend requests" on public.friend_requests;
create policy "Users can view own friend requests"
  on public.friend_requests for select
  to authenticated
  using (auth.uid() = sender_id or auth.uid() = recipient_id);

revoke insert, update, delete on public.friend_requests from authenticated, anon;

-- -----------------------------------------------------------------------------
-- 4. Social Listening Activity (strictly isolated from private public.history)
-- -----------------------------------------------------------------------------
create table if not exists public.social_now_playing (
  user_id uuid primary key references auth.users(id) on delete cascade,
  track_id text not null,
  title text not null,
  artist text not null,
  image_url text default '',
  is_playing boolean not null default false,
  updated_at timestamptz not null default now()
);

alter table public.social_now_playing enable row level security;

drop policy if exists "Owner manages own social now playing" on public.social_now_playing;
create policy "Owner manages own social now playing"
  on public.social_now_playing for all
  to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

drop policy if exists "Accepted friends can view shared now playing" on public.social_now_playing;
create policy "Accepted friends can view shared now playing"
  on public.social_now_playing for select
  to authenticated
  using (
    public.are_friends(auth.uid(), user_id)
    and updated_at > now() - interval '10 minutes'
    and exists (
      select 1 from public.profiles p
      where p.id = social_now_playing.user_id
        and coalesce(p.share_listening_activity, true) = true
    )
  );

create table if not exists public.social_recent_tracks (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  track_id text not null,
  title text not null,
  artist text not null,
  image_url text default '',
  played_at timestamptz not null default now()
);

create index if not exists idx_social_recent_user_time
  on public.social_recent_tracks (user_id, played_at desc);

alter table public.social_recent_tracks enable row level security;

drop policy if exists "Owner manages own social recent tracks" on public.social_recent_tracks;
create policy "Owner manages own social recent tracks"
  on public.social_recent_tracks for all
  to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

drop policy if exists "Accepted friends can view shared recent tracks" on public.social_recent_tracks;
create policy "Accepted friends can view shared recent tracks"
  on public.social_recent_tracks for select
  to authenticated
  using (
    public.are_friends(auth.uid(), user_id)
    and exists (
      select 1 from public.profiles p
      where p.id = social_recent_tracks.user_id
        and coalesce(p.share_listening_activity, true) = true
    )
  );

-- -----------------------------------------------------------------------------
-- 5. Social Notifications (recipient-only read/mark-read; server-only insert)
-- -----------------------------------------------------------------------------
create table if not exists public.social_notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references auth.users(id) on delete cascade,
  actor_id uuid not null references auth.users(id) on delete cascade,
  event_type text not null
    check (event_type in (
      'friend_request_received',
      'friend_request_accepted',
      'room_invitation_received'
    )),
  entity_id text not null,
  title text not null,
  body text not null default '',
  is_read boolean not null default false,
  dedup_key text unique,
  created_at timestamptz not null default now()
);

create index if not exists idx_social_notifications_recipient_created
  on public.social_notifications (recipient_id, is_read, created_at desc);

alter table public.social_notifications enable row level security;

drop policy if exists "Recipient can view own notifications" on public.social_notifications;
create policy "Recipient can view own notifications"
  on public.social_notifications for select
  to authenticated
  using (auth.uid() = recipient_id);

drop policy if exists "Recipient can mark own notifications read" on public.social_notifications;
create policy "Recipient can mark own notifications read"
  on public.social_notifications for update
  to authenticated
  using (auth.uid() = recipient_id)
  with check (auth.uid() = recipient_id);

drop policy if exists "Recipient can delete own notifications" on public.social_notifications;
create policy "Recipient can delete own notifications"
  on public.social_notifications for delete
  to authenticated
  using (auth.uid() = recipient_id);

-- Block direct client inserts so arbitrary users cannot spam notifications.
revoke insert on public.social_notifications from authenticated, anon;

-- -----------------------------------------------------------------------------
-- 6. Room Invitations (matches existing public.rooms.id text)
-- -----------------------------------------------------------------------------
create table if not exists public.room_invitations (
  id uuid primary key default gen_random_uuid(),
  room_id text not null references public.rooms(id) on delete cascade,
  host_id uuid not null references auth.users(id) on delete cascade,
  recipient_id uuid not null references auth.users(id) on delete cascade,
  status text not null default 'pending'
    check (status in ('pending', 'accepted', 'declined', 'expired')),
  expires_at timestamptz not null default (now() + interval '2 hours'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint chk_room_invitations_not_self check (host_id <> recipient_id)
);

create unique index if not exists uq_room_invitations_active_pending
  on public.room_invitations (room_id, recipient_id)
  where status = 'pending';

create index if not exists idx_room_invitations_recipient
  on public.room_invitations (recipient_id, status, expires_at desc);

alter table public.room_invitations enable row level security;

drop policy if exists "Host and recipient can view room invitations" on public.room_invitations;
create policy "Host and recipient can view room invitations"
  on public.room_invitations for select
  to authenticated
  using (auth.uid() = host_id or auth.uid() = recipient_id);

revoke insert, update, delete on public.room_invitations from authenticated, anon;

-- -----------------------------------------------------------------------------
-- 7. Atomic RPC Functions (SECURITY DEFINER with strict auth checks)
-- -----------------------------------------------------------------------------

-- 7a. Safe username search (never exposes email or private fields)
create or replace function public.search_miee_users(
  p_query text,
  p_limit integer default 20,
  p_offset integer default 0
)
returns table (
  id uuid,
  display_name text,
  username text,
  avatar_url text,
  relationship_status text,
  request_id uuid,
  is_incoming boolean
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_q text := lower(trim(coalesce(p_query, '')));
  v_lim integer := greatest(1, least(coalesce(p_limit, 20), 50));
  v_off integer := greatest(0, coalesce(p_offset, 0));
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if length(v_q) < 1 then
    return;
  end if;

  return query
  select
    p.id,
    coalesce(nullif(trim(p.display_name), ''), 'Miee Listener') as display_name,
    p.username,
    coalesce(p.avatar_url, '') as avatar_url,
    case
      when public.are_friends(v_uid, p.id) then 'accepted'
      when req.id is not null then 'pending'
      else 'none'
    end as relationship_status,
    req.id as request_id,
    coalesce(req.recipient_id = v_uid, false) as is_incoming
  from public.profiles p
  left join lateral (
    select r.id, r.recipient_id
    from public.friend_requests r
    where r.status = 'pending'
      and least(r.sender_id, r.recipient_id) = least(v_uid, p.id)
      and greatest(r.sender_id, r.recipient_id) = greatest(v_uid, p.id)
    limit 1
  ) req on true
  where p.id <> v_uid
    and (
      lower(coalesce(p.username, '')) like v_q || '%'
      or lower(coalesce(p.username, '')) like '%' || v_q || '%'
      or lower(coalesce(p.display_name, '')) like '%' || v_q || '%'
    )
  order by
    case when lower(coalesce(p.username, '')) = v_q then 0
         when lower(coalesce(p.username, '')) like v_q || '%' then 1
         else 2 end,
    p.display_name asc
  limit v_lim
  offset v_off;
end;
$$;

-- 7b. Send friend request (handles duplicate & simultaneous reverse request safely)
create or replace function public.send_friend_request(p_recipient_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_reverse public.friend_requests%rowtype;
  v_existing public.friend_requests%rowtype;
  v_new public.friend_requests%rowtype;
  v_actor_name text;
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if p_recipient_id is null or p_recipient_id = v_uid then
    raise exception 'You cannot send a friend request to yourself.' using errcode = '22023';
  end if;
  if not exists (select 1 from auth.users where id = p_recipient_id) then
    raise exception 'User not found.' using errcode = 'P0002';
  end if;
  if public.are_friends(v_uid, p_recipient_id) then
    return jsonb_build_object('status', 'already_friends');
  end if;

  select coalesce(nullif(trim(display_name), ''), username, 'Someone')
    into v_actor_name
  from public.profiles where id = v_uid;

  -- Check if recipient already sent us a pending request -> auto-accept atomically!
  select * into v_reverse
  from public.friend_requests
  where sender_id = p_recipient_id
    and recipient_id = v_uid
    and status = 'pending'
  for update;

  if found then
    update public.friend_requests
      set status = 'accepted', updated_at = now()
      where id = v_reverse.id;

    insert into public.friendships (user_a_id, user_b_id)
    values (least(v_uid, p_recipient_id), greatest(v_uid, p_recipient_id))
    on conflict (user_a_id, user_b_id) do nothing;

    insert into public.social_notifications (
      recipient_id, actor_id, event_type, entity_id, title, body, dedup_key
    ) values (
      p_recipient_id, v_uid, 'friend_request_accepted', v_uid::text,
      v_actor_name || ' accepted your friend request',
      'You are now friends on Miee.',
      'fr_accept:' || v_reverse.id::text
    ) on conflict (dedup_key) do nothing;

    return jsonb_build_object('status', 'accepted', 'request_id', v_reverse.id);
  end if;

  -- Check duplicate outgoing pending request
  select * into v_existing
  from public.friend_requests
  where sender_id = v_uid
    and recipient_id = p_recipient_id
    and status = 'pending';

  if found then
    return jsonb_build_object('status', 'pending', 'request_id', v_existing.id);
  end if;

  insert into public.friend_requests (sender_id, recipient_id, status)
  values (v_uid, p_recipient_id, 'pending')
  returning * into v_new;

  insert into public.social_notifications (
    recipient_id, actor_id, event_type, entity_id, title, body, dedup_key
  ) values (
    p_recipient_id, v_uid, 'friend_request_received', v_new.id::text,
    v_actor_name || ' sent you a friend request',
    'Accept to see each other''s music activity and join rooms.',
    'fr_recv:' || v_new.id::text
  ) on conflict (dedup_key) do nothing;

  return jsonb_build_object('status', 'pending', 'request_id', v_new.id);
end;
$$;

-- 7c. Respond to a friend request (accept / decline / cancel)
create or replace function public.respond_friend_request(
  p_request_id uuid,
  p_action text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_req public.friend_requests%rowtype;
  v_actor_name text;
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select * into v_req
  from public.friend_requests
  where id = p_request_id
  for update;

  if not found then
    raise exception 'Friend request not found.' using errcode = 'P0002';
  end if;
  if v_req.status <> 'pending' then
    return jsonb_build_object('status', v_req.status);
  end if;

  if p_action = 'cancel' then
    if v_req.sender_id <> v_uid then
      raise exception 'Only the sender can cancel this request.' using errcode = '42501';
    end if;
    update public.friend_requests set status = 'cancelled', updated_at = now() where id = v_req.id;
    return jsonb_build_object('status', 'cancelled');
  end if;

  if p_action not in ('accept', 'decline') then
    raise exception 'Invalid action.' using errcode = '22023';
  end if;
  if v_req.recipient_id <> v_uid then
    raise exception 'Only the recipient can respond to this request.' using errcode = '42501';
  end if;

  if p_action = 'decline' then
    update public.friend_requests set status = 'declined', updated_at = now() where id = v_req.id;
    return jsonb_build_object('status', 'declined');
  end if;

  -- Accept atomically
  update public.friend_requests set status = 'accepted', updated_at = now() where id = v_req.id;

  insert into public.friendships (user_a_id, user_b_id)
  values (least(v_req.sender_id, v_req.recipient_id), greatest(v_req.sender_id, v_req.recipient_id))
  on conflict (user_a_id, user_b_id) do nothing;

  select coalesce(nullif(trim(display_name), ''), username, 'Someone')
    into v_actor_name
  from public.profiles where id = v_uid;

  insert into public.social_notifications (
    recipient_id, actor_id, event_type, entity_id, title, body, dedup_key
  ) values (
    v_req.sender_id, v_uid, 'friend_request_accepted', v_uid::text,
    v_actor_name || ' accepted your friend request',
    'You are now friends on Miee.',
    'fr_accept:' || v_req.id::text
  ) on conflict (dedup_key) do nothing;

  return jsonb_build_object('status', 'accepted');
end;
$$;

-- 7d. Remove accepted friendship
create or replace function public.remove_friend(p_friend_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  delete from public.friendships
  where user_a_id = least(v_uid, p_friend_id)
    and user_b_id = greatest(v_uid, p_friend_id);

  return found;
end;
$$;

-- 7e. Get accepted friends list (safe public fields only — no emails)
create or replace function public.get_accepted_friends()
returns table (
  friend_id uuid,
  display_name text,
  username text,
  avatar_url text,
  share_listening_activity boolean,
  friends_since timestamptz
)
language sql
stable
security definer
set search_path = public
as $$
  select
    p.id as friend_id,
    coalesce(nullif(trim(p.display_name), ''), 'Miee Listener') as display_name,
    p.username,
    coalesce(p.avatar_url, '') as avatar_url,
    coalesce(p.share_listening_activity, true) as share_listening_activity,
    f.created_at as friends_since
  from public.friendships f
  join public.profiles p
    on p.id = case when f.user_a_id = auth.uid() then f.user_b_id else f.user_a_id end
  where auth.uid() is not null
    and (f.user_a_id = auth.uid() or f.user_b_id = auth.uid())
  order by p.display_name asc;
$$;

-- 7f. Publish social playback activity (respects user privacy toggle immediately)
create or replace function public.publish_social_playback(
  p_track_id text,
  p_title text,
  p_artist text,
  p_image_url text,
  p_is_playing boolean,
  p_record_recent boolean default false
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_share boolean;
begin
  if v_uid is null then
    return;
  end if;

  select coalesce(share_listening_activity, true)
    into v_share
  from public.profiles where id = v_uid;

  if not coalesce(v_share, true) or p_track_id is null or trim(p_track_id) = '' then
    delete from public.social_now_playing where user_id = v_uid;
    return;
  end if;

  insert into public.social_now_playing (
    user_id, track_id, title, artist, image_url, is_playing, updated_at
  ) values (
    v_uid, p_track_id, coalesce(p_title, 'Unknown'), coalesce(p_artist, 'Unknown'),
    coalesce(p_image_url, ''), coalesce(p_is_playing, false), now()
  )
  on conflict (user_id) do update set
    track_id = excluded.track_id,
    title = excluded.title,
    artist = excluded.artist,
    image_url = excluded.image_url,
    is_playing = excluded.is_playing,
    updated_at = now();

  if p_record_recent then
    insert into public.social_recent_tracks (user_id, track_id, title, artist, image_url, played_at)
    values (v_uid, p_track_id, coalesce(p_title, 'Unknown'), coalesce(p_artist, 'Unknown'), coalesce(p_image_url, ''), now());

    -- Keep at most 20 recent social entries per user
    delete from public.social_recent_tracks
    where user_id = v_uid
      and id not in (
        select id from public.social_recent_tracks
        where user_id = v_uid
        order by played_at desc
        limit 20
      );
  end if;
end;
$$;

-- 7g. Read friend listening activity (server-side friendship + privacy enforcement)
create or replace function public.get_friend_activity(p_friend_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_share boolean;
  v_now jsonb;
  v_recent jsonb;
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if not public.are_friends(v_uid, p_friend_id) then
    raise exception 'Not authorized to view this user''s activity.' using errcode = '42501';
  end if;

  select coalesce(share_listening_activity, true)
    into v_share
  from public.profiles where id = p_friend_id;

  if not coalesce(v_share, true) then
    return jsonb_build_object(
      'sharing_enabled', false,
      'now_playing', null,
      'recent_tracks', '[]'::jsonb
    );
  end if;

  select jsonb_build_object(
    'track_id', s.track_id,
    'title', s.title,
    'artist', s.artist,
    'image_url', s.image_url,
    'is_playing', s.is_playing,
    'updated_at', s.updated_at
  )
  into v_now
  from public.social_now_playing s
  where s.user_id = p_friend_id
    and s.updated_at > now() - interval '10 minutes';

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'track_id', r.track_id,
        'title', r.title,
        'artist', r.artist,
        'image_url', r.image_url,
        'played_at', r.played_at
      ) order by r.played_at desc
    ),
    '[]'::jsonb
  )
  into v_recent
  from (
    select track_id, title, artist, image_url, played_at
    from public.social_recent_tracks
    where user_id = p_friend_id
    order by played_at desc
    limit 10
  ) r;

  return jsonb_build_object(
    'sharing_enabled', true,
    'now_playing', v_now,
    'recent_tracks', v_recent
  );
end;
$$;

-- 7h. Room invitation RPCs (host-only, accepted friends only, expiry + capacity enforced)
create or replace function public.send_room_invitation(
  p_room_id text,
  p_recipient_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_existing public.room_invitations%rowtype;
  v_inv public.room_invitations%rowtype;
  v_host_name text;
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select * into v_room from public.rooms where id = p_room_id;
  if not found or v_room.status <> 'active' then
    raise exception 'Room is no longer active.' using errcode = 'P0002';
  end if;
  if v_room.host_id <> v_uid then
    raise exception 'Only the room host can invite friends.' using errcode = '42501';
  end if;
  if not public.are_friends(v_uid, p_recipient_id) then
    raise exception 'You can only invite accepted friends.' using errcode = '42501';
  end if;

  select * into v_existing
  from public.room_invitations
  where room_id = p_room_id
    and recipient_id = p_recipient_id
    and status = 'pending'
    and expires_at > now();

  if found then
    return jsonb_build_object('status', 'already_invited', 'invitation_id', v_existing.id);
  end if;

  insert into public.room_invitations (room_id, host_id, recipient_id, status)
  values (p_room_id, v_uid, p_recipient_id, 'pending')
  returning * into v_inv;

  select coalesce(nullif(trim(display_name), ''), username, 'A friend')
    into v_host_name
  from public.profiles where id = v_uid;

  insert into public.social_notifications (
    recipient_id, actor_id, event_type, entity_id, title, body, dedup_key
  ) values (
    p_recipient_id, v_uid, 'room_invitation_received', v_inv.id::text,
    v_host_name || ' invited you to "' || v_room.name || '"',
    'Tap to join the listening room.',
    'room_inv:' || v_inv.id::text
  ) on conflict (dedup_key) do nothing;

  return jsonb_build_object('status', 'sent', 'invitation_id', v_inv.id);
end;
$$;

create or replace function public.respond_room_invitation(
  p_invitation_id uuid,
  p_action text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_inv public.room_invitations%rowtype;
  v_room public.rooms%rowtype;
  v_member_count integer;
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  select * into v_inv from public.room_invitations where id = p_invitation_id for update;
  if not found or v_inv.recipient_id <> v_uid then
    raise exception 'Invitation not found.' using errcode = '42501';
  end if;

  if p_action = 'decline' then
    update public.room_invitations set status = 'declined', updated_at = now() where id = v_inv.id;
    return jsonb_build_object('status', 'declined');
  end if;

  if p_action <> 'accept' then
    raise exception 'Invalid action.' using errcode = '22023';
  end if;

  if v_inv.expires_at <= now() then
    update public.room_invitations set status = 'expired', updated_at = now() where id = v_inv.id;
    raise exception 'This room invitation has expired.' using errcode = '22023';
  end if;

  select * into v_room from public.rooms where id = v_inv.room_id;
  if not found or v_room.status <> 'active' then
    raise exception 'This room has ended.' using errcode = 'P0002';
  end if;

  select count(*) into v_member_count from public.room_members where room_id = v_room.id;
  if v_member_count >= v_room.capacity
     and not exists (select 1 from public.room_members where room_id = v_room.id and user_id = v_uid) then
    raise exception 'This room is currently full.' using errcode = '22023';
  end if;

  update public.room_invitations set status = 'accepted', updated_at = now() where id = v_inv.id;

  return jsonb_build_object(
    'status', 'accepted',
    'room_id', v_room.id,
    'join_code', v_room.join_code,
    'room_name', v_room.name
  );
end;
$$;

-- Realtime publication (safe idempotent registration)
do $$
begin
  alter publication supabase_realtime add table public.friend_requests;
exception when duplicate_object then null;
end $$;
do $$
begin
  alter publication supabase_realtime add table public.friendships;
exception when duplicate_object then null;
end $$;
do $$
begin
  alter publication supabase_realtime add table public.social_notifications;
exception when duplicate_object then null;
end $$;
do $$
begin
  alter publication supabase_realtime add table public.social_now_playing;
exception when duplicate_object then null;
end $$;
do $$
begin
  alter publication supabase_realtime add table public.room_invitations;
exception when duplicate_object then null;
end $$;
