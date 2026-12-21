-- =============================================================================
-- Ensure Supabase Storage RLS reliably allows anon/authenticated clients
-- to generate signed URLs / download ONLY the currently active release APK.
--
-- Why:
--   When `storage.objects` SELECT policy runs an inline subquery against
--   `public.app_releases`, nested RLS evaluation can deny access and cause
--   Supabase Storage to return HTTP 404 (`Object not found`) even when the
--   APK object exists at `releases/miee-v<version>-b<code>.apk`.
--
-- Fix:
--   Wrap the active-release lookup in a narrow SECURITY DEFINER helper
--   `public.is_active_release_apk(text)` that returns only a boolean.
-- =============================================================================

create or replace function public.is_active_release_apk(p_object_name text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.app_releases r
    where r.is_active = true
      and r.apk_storage_path = p_object_name
  );
$$;

grant execute on function public.is_active_release_apk(text) to anon, authenticated;

drop policy if exists "Read active release APK" on storage.objects;
create policy "Read active release APK"
  on storage.objects for select
  to anon, authenticated
  using (
    bucket_id = 'app-releases'
    and (
      public.is_app_admin()
      or public.is_active_release_apk(name)
    )
  );
