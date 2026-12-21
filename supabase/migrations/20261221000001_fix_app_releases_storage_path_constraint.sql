-- =============================================================================
-- Fix overly-escaped dot regex in app_releases_storage_path_safe constraint
--
-- Root cause:
--   In PostgreSQL with standard_conforming_strings = on (default since 9.1),
--   `'^releases/[A-Za-z0-9._-]+\\.apk$'` matches a LITERAL backslash before
--   `apk` (`\.apk`), rejecting every valid path such as:
--   `releases/miee-v4.1.0-b5.apk`.
--
-- Fix:
--   Replace `\\.` with `\.` while preserving all path safety checks
--   (required `releases/` prefix, safe filename characters, `.apk` extension,
--   and no `..` path traversal).
-- =============================================================================

alter table public.app_releases
  drop constraint if exists app_releases_storage_path_safe;

alter table public.app_releases
  add constraint app_releases_storage_path_safe
  check (
    apk_storage_path ~ '^releases/[A-Za-z0-9._-]+\.apk$'
    and position('..' in apk_storage_path) = 0
  );
