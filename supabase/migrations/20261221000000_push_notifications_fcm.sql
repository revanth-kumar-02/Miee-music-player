-- =============================================================================
-- Miee Android Push Notifications (FCM HTTP v1) Migration
-- Non-destructive, additive only. Requires zero changes to existing tables.
--
-- Companion Edge Function: supabase/functions/send-social-push/index.ts
-- Pair with a Supabase Database Webhook on INSERT -> public.social_notifications
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Registered Device Tokens (supports multiple Android devices per account)
-- -----------------------------------------------------------------------------
create table if not exists public.user_device_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  fcm_token text not null unique,
  platform text not null default 'android' check (platform in ('android')),
  device_label text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now()
);

create index if not exists idx_user_device_tokens_user_active
  on public.user_device_tokens (user_id, is_active)
  where is_active = true;

alter table public.user_device_tokens enable row level security;

-- Owner-only read/delete; writes go through SECURITY DEFINER RPCs below so
-- token rotation and logout/account-switch never leave stale cross-user rows.
drop policy if exists "Users can view own device tokens" on public.user_device_tokens;
create policy "Users can view own device tokens"
  on public.user_device_tokens for select
  to authenticated
  using (auth.uid() = user_id);

drop policy if exists "Users can delete own device tokens" on public.user_device_tokens;
create policy "Users can delete own device tokens"
  on public.user_device_tokens for delete
  to authenticated
  using (auth.uid() = user_id);

revoke insert, update on public.user_device_tokens from authenticated, anon;

-- -----------------------------------------------------------------------------
-- 2. Push Delivery Log (idempotency & observability — service_role only)
-- -----------------------------------------------------------------------------
create table if not exists public.push_delivery_log (
  notification_id uuid primary key references public.social_notifications(id) on delete cascade,
  status text not null check (status in ('processing', 'sent', 'skipped', 'failed')),
  tokens_attempted integer not null default 0,
  tokens_succeeded integer not null default 0,
  tokens_removed integer not null default 0,
  last_error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.push_delivery_log enable row level security;
revoke all on public.push_delivery_log from authenticated, anon;

-- -----------------------------------------------------------------------------
-- 3. Secure Device Token RPCs
-- -----------------------------------------------------------------------------

-- Registers or refreshes an FCM token for the authenticated user.
-- If the physical device was previously signed into another account, ownership
-- is safely reassigned to auth.uid() so the previous user stops getting pushes.
create or replace function public.register_device_token(
  p_token text,
  p_platform text default 'android',
  p_device_label text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_token text := trim(coalesce(p_token, ''));
begin
  if v_uid is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;
  if length(v_token) < 20 then
    raise exception 'Invalid device token.' using errcode = '22023';
  end if;
  if p_platform <> 'android' then
    raise exception 'Unsupported platform.' using errcode = '22023';
  end if;

  insert into public.user_device_tokens (
    user_id, fcm_token, platform, device_label, is_active, updated_at, last_seen_at
  ) values (
    v_uid, v_token, p_platform, nullif(trim(coalesce(p_device_label, '')), ''), true, now(), now()
  )
  on conflict (fcm_token) do update set
    user_id = v_uid,
    platform = excluded.platform,
    device_label = coalesce(excluded.device_label, public.user_device_tokens.device_label),
    is_active = true,
    updated_at = now(),
    last_seen_at = now();
end;
$$;

-- Unregisters an FCM token on logout so signed-out devices stop receiving pushes.
create or replace function public.unregister_device_token(p_token text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_token text := trim(coalesce(p_token, ''));
begin
  if v_uid is null or v_token = '' then
    return;
  end if;

  delete from public.user_device_tokens
  where user_id = v_uid
    and fcm_token = v_token;
end;
$$;

revoke all on function public.register_device_token(text, text, text) from anon;
revoke all on function public.unregister_device_token(text) from anon;
grant execute on function public.register_device_token(text, text, text) to authenticated;
grant execute on function public.unregister_device_token(text) to authenticated;
