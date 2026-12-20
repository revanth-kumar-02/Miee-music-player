-- Migration: Admin-Controlled In-App APK Release Management System
-- Created: 2026-12-20
-- Idempotent: safe to re-run without duplicating tables, indexes, functions, buckets, or policies.

-- 1. Dedicated admin authorization table (isolated from public.profiles so users
--    can never self-escalate via their own profile UPDATE policy).
--    Seed admins via Supabase SQL Editor (service role):
--      insert into public.app_admins (user_id, email) values ('<auth-uid>', '<admin-email>');
create table if not exists public.app_admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  email text,
  granted_at timestamptz not null default now(),
  granted_by text not null default 'service_role'
);

alter table public.app_admins enable row level security;

-- Users may only read their own admin membership row (used by the admin dashboard
-- to verify authorization alongside server-side RLS enforcement).
drop policy if exists "Admins can view own membership" on public.app_admins;
create policy "Admins can view own membership"
  on public.app_admins for select
  to authenticated
  using (auth.uid() = user_id);

-- No client-side INSERT / UPDATE / DELETE policies on app_admins.
-- Admin grants must happen strictly via service_role / Supabase SQL Editor.

-- 2. Security-definer helper for server-side admin verification in RLS & RPCs
create or replace function public.is_app_admin()
returns boolean
language sql
stable 
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.app_admins
    where user_id = auth.uid()
  );
$$;

revoke all on function public.is_app_admin() from public;
grant execute on function public.is_app_admin() to authenticated;

-- 3. Release metadata table
create table if not exists public.app_releases (
  id uuid primary key default gen_random_uuid(),
  version_name text not null,
  version_code integer not null unique,
  apk_storage_path text not null,
  release_notes jsonb not null default '[]'::jsonb,
  is_active boolean not null default false,
  is_mandatory boolean not null default false,
  minimum_supported_version integer not null default 1,
  apk_sha256 text not null,
  file_size bigint not null,
  created_at timestamptz not null default now(),
  published_at timestamptz,
  created_by uuid references auth.users(id) on delete set null default auth.uid(),

  constraint app_releases_version_name_nonempty
    check (btrim(version_name) <> ''),
  constraint app_releases_version_code_positive
    check (version_code > 0),
  constraint app_releases_min_supported_valid
    check (minimum_supported_version > 0 and minimum_supported_version <= version_code),
  constraint app_releases_file_size_positive
    check (file_size > 0 and file_size <= 209715200),
  constraint app_releases_sha256_hex
    check (apk_sha256 ~ '^[0-9a-fA-F]{64}$'),
  constraint app_releases_storage_path_safe
    check (
      apk_storage_path ~ '^releases/[A-Za-z0-9._-]+\\.apk$'
      and position('..' in apk_storage_path) = 0
    ),
  constraint app_releases_notes_is_array
    check (jsonb_typeof(release_notes) = 'array')
);

-- Guarantee at most ONE active release at any point in time
create unique index if not exists idx_app_releases_single_active
  on public.app_releases (is_active)
  where is_active = true;

create index if not exists idx_app_releases_version_code_desc
  on public.app_releases (version_code desc);

alter table public.app_releases enable row level security;

-- Active release metadata is readable by both authenticated and anonymous/guest
-- clients so update detection works during authentication-independent startup.
drop policy if exists "Anyone can read active release metadata" on public.app_releases;
create policy "Anyone can read active release metadata"
  on public.app_releases for select
  to anon, authenticated
  using (is_active = true);

-- Admins can read all releases (drafts, inactive history, and active).
drop policy if exists "Admins can read all releases" on public.app_releases;
create policy "Admins can read all releases"
  on public.app_releases for select
  to authenticated
  using (public.is_app_admin());

-- Only admins can insert, update, or delete release metadata.
drop policy if exists "Admins can insert releases" on public.app_releases;
create policy "Admins can insert releases"
  on public.app_releases for insert
  to authenticated
  with check (public.is_app_admin());

drop policy if exists "Admins can update releases" on public.app_releases;
create policy "Admins can update releases"
  on public.app_releases for update
  to authenticated
  using (public.is_app_admin())
  with check (public.is_app_admin());

drop policy if exists "Admins can delete inactive releases" on public.app_releases;
create policy "Admins can delete inactive releases"
  on public.app_releases for delete
  to authenticated
  using (public.is_app_admin() and is_active = false);

-- 4. Transactional release activation & deactivation RPCs
create or replace function public.publish_app_release(target_release_id uuid)
returns public.app_releases
language plpgsql
security definer
set search_path = public
as $$
declare
  v_target public.app_releases;
  v_current_active_code integer;
begin
  if not public.is_app_admin() then
    raise exception 'Unauthorized: admin privileges required to publish releases';
  end if;

  -- Lock table row updates to prevent concurrent activation races.
  lock table public.app_releases in share row exclusive mode;

  select * into v_target
  from public.app_releases
  where id = target_release_id;

  if not found then
    raise exception 'Release % not found', target_release_id;
  end if;

  select version_code into v_current_active_code
  from public.app_releases
  where is_active = true
  limit 1;

  if v_current_active_code is not null
     and v_target.version_code < v_current_active_code then
    raise exception 'Cannot activate version code % because active version code is % (downgrade blocked)',
      v_target.version_code, v_current_active_code;
  end if;

  -- Deactivate previous active release(s) first to satisfy partial unique index.
  update public.app_releases
  set is_active = false
  where is_active = true and id <> target_release_id;

  update public.app_releases
  set is_active = true,
      published_at = coalesce(published_at, now())
  where id = target_release_id
  returning * into v_target;

  return v_target;
end;
$$;

revoke all on function public.publish_app_release(uuid) from public;
grant execute on function public.publish_app_release(uuid) to authenticated;

create or replace function public.deactivate_app_release(target_release_id uuid)
returns public.app_releases
language plpgsql
security definer
set search_path = public
as $$
declare
  v_target public.app_releases;
begin
  if not public.is_app_admin() then
    raise exception 'Unauthorized: admin privileges required to deactivate releases';
  end if;

  update public.app_releases
  set is_active = false
  where id = target_release_id
  returning * into v_target;

  if not found then
    raise exception 'Release % not found', target_release_id;
  end if;

  return v_target;
end;
$$;

revoke all on function public.deactivate_app_release(uuid) from public;
grant execute on function public.deactivate_app_release(uuid) to authenticated;

-- 5. Dedicated Supabase Storage bucket 'app-releases' (150 MB limit, APK MIME)
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'app-releases',
  'app-releases',
  false,
  157286400,
  array['application/vnd.android.package-archive', 'application/octet-stream']
)
on conflict (id) do update set
  public = excluded.public,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

-- Storage RLS policies:
-- Clients download ONLY the APK referenced by the currently active release
-- via authenticated/anon SELECT (or signed URL generated by Supabase Storage).
drop policy if exists "Read active release APK" on storage.objects;
create policy "Read active release APK"
  on storage.objects for select
  to anon, authenticated
  using (
    bucket_id = 'app-releases'
    and (
      public.is_app_admin()
      or exists (
        select 1
        from public.app_releases r
        where r.is_active = true
          and r.apk_storage_path = storage.objects.name
      )
    )
  );

-- Only admins may upload, overwrite, or delete release APKs.
drop policy if exists "Admins can upload release APKs" on storage.objects;
create policy "Admins can upload release APKs"
  on storage.objects for insert
  to authenticated
  with check (
    bucket_id = 'app-releases'
    and public.is_app_admin()
    and (storage.foldername(name))[1] = 'releases'
  );

drop policy if exists "Admins can update release APKs" on storage.objects;
create policy "Admins can update release APKs"
  on storage.objects for update
  to authenticated
  using (bucket_id = 'app-releases' and public.is_app_admin())
  with check (bucket_id = 'app-releases' and public.is_app_admin());

drop policy if exists "Admins can delete release APKs" on storage.objects;
create policy "Admins can delete release APKs"
  on storage.objects for delete
  to authenticated
  using (
    bucket_id = 'app-releases'
    and public.is_app_admin()
    and not exists (
      select 1
      from public.app_releases r
      where r.is_active = true
        and r.apk_storage_path = storage.objects.name
    )
  );
