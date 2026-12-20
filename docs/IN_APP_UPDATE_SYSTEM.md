# Miee In-App APK Update System

Production-ready, admin-controlled Android APK update pipeline for `app.miee.music` backed by **Supabase Database + Storage + Auth + RLS**, a native **Kotlin verification/installer bridge**, and a separate **Web Admin Console**.

---

## 1. Architecture Overview

- **Supabase Backend:** `supabase/migrations/20261220000000_app_releases_system.sql`
  - `public.app_admins` — dedicated admin allow-list (isolated from `public.profiles` so users cannot self-escalate).
  - `public.is_app_admin()` — `SECURITY DEFINER` helper used by RLS policies and RPCs.
  - `public.app_releases` — versioned release metadata with constraints enforcing positive integer `version_code`, safe `releases/<file>.apk` storage paths, 64-hex `apk_sha256`, `minimum_supported_version <= version_code`, and a partial unique index guaranteeing **at most one active release**.
  - `public.publish_app_release(uuid)` / `public.deactivate_app_release(uuid)` — transactional RPCs requiring admin privileges and blocking downgrades.
  - `app-releases` Storage bucket — private bucket (`150 MB` limit) where `anon`/`authenticated` can read **only** the APK referenced by the currently active release, and only admins can insert/update/delete.
- **Flutter Module:** `lib/features/updates/`
  - `domain/app_release.dart` — strict JSON validation, integer `versionCode` comparison, `UpdateAvailability`, `AppUpdateState`.
  - `data/app_update_platform_bridge.dart` — `MethodChannel('app.miee.music/app_update')`.
  - `data/app_update_repository.dart` — active release fetch, 6h Hive metadata cache, dismissal persistence, signed-URL `Dio` download to app-private `<appSupportDir>/updates/`, streaming SHA-256 + size verification.
  - `providers/app_update_providers.dart` — Riverpod `AppUpdateNotifier` (session-scoped check, duplicate-download guard, cancel/retry, permission check).
  - `presentation/widgets/app_update_card.dart` — `AppUpdateCard` (Home + Settings) and `MandatoryUpdateGate` (blocking screen when installed `versionCode < minimum_supported_version`).
- **Android Native Bridge:**
  - `android/app/src/main/kotlin/app/miee/music/update/AppUpdateInstaller.kt`
  - `android/app/src/main/res/xml/update_file_paths.xml`
  - `AndroidManifest.xml`: `REQUEST_INSTALL_PACKAGES` permission + scoped `FileProvider` (`app.miee.music.update_fileprovider`).
  - Verifies package identity (`app.miee.music`), prevents downgrades, checks signing certificate SHA-256 continuity, and launches the standard Android installer (`Intent.ACTION_VIEW` with `content://` URI).
- **Separate Web Admin Dashboard:** `admin_dashboard/`
  - Framework-free ES modules (`index.html`, `styles.css`, `app.js`, `release-logic.js`, `config.example.js`).
  - Uses ONLY the public Supabase anon key + Supabase Auth (never the service-role key).

---

## 2. One-Time Manual Setup

1. **Apply SQL Migration:**
   Run `supabase/migrations/20261220000000_app_releases_system.sql` in the Supabase SQL Editor (or `supabase db push`).
2. **Grant Admin Access:**
   ```sql
   insert into public.app_admins (user_id, email)
   values ('<YOUR_AUTH_USER_UUID>', '<YOUR_ADMIN_EMAIL>');
   ```
3. **Configure Admin Dashboard:**
   Copy `admin_dashboard/config.example.js` to `admin_dashboard/config.js` (git-ignored) and set `supabaseUrl` and `supabaseAnonKey`.
4. **Deploy Dashboard:**
   Serve `admin_dashboard/` as a static site (Netlify, Cloudflare Pages, Vercel, or locally via `npx serve admin_dashboard`).

---

## 3. Publishing a New Miee Release

1. Increment `version:` in `pubspec.yaml` (e.g. `3.0.0+3` → `3.1.0+4`). **Always increment the integer build number (`versionCode`).**
2. Build the signed release APK using the **same production keystore** (`app.miee.music` certificate continuity is enforced natively before install):
   ```powershell
   flutter build apk --release
   ```
3. Open the **Miee Release Console** and sign in with your admin account.
4. Fill in:
   - Version name (e.g. `3.1.0`)
   - Version code (e.g. `4` — must be `>` active production code)
   - Minimum supported build (users below this build see a blocking update screen)
   - Select `build/app/outputs/flutter-apk/app-release.apk`
   - Release notes (one bullet per line)
   - Optional **Mandatory update** checkbox
5. Click **Publish release** (or **Save draft**).
   The console calculates SHA-256 locally, uploads the APK to `app-releases/releases/...`, saves metadata as inactive, and then calls `publish_app_release` to atomically deactivate the previous release and activate the new one.

---

## 4. Android Permissions & Signing Notes

- Android requires user confirmation through the system package installer (silent installs are forbidden for ordinary apps).
- On first update, users will be prompted to allow **Install unknown apps** for Miee.
- **Never** uninstall Miee before upgrading — the installer performs an in-place upgrade that preserves Hive libraries, preferences, and sign-in state.
- **Never** rotate the signing keystore without planning a full migration; `AppUpdateInstaller.kt` intentionally rejects any APK whose signing certificate SHA-256 does not match the installed app.

---

## 5. Troubleshooting

- **Admin login says "Access denied":** Confirm the user's `auth.users.id` is inserted into `public.app_admins`.
- **Checksum mismatch on device:** Re-upload the exact built APK; ensure no proxy/compression altered bytes during upload.
- **Signature mismatch:** Verify `android/key.properties` points to the same `miee-release.jks` keystore used for the installed APK.
- **Update card does not appear:** Check that `is_active = true` and `version_code > installedVersionCode`. If ignored earlier, open **Settings → App Updates**.
