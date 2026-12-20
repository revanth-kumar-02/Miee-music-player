/**
 * Pure validation & release-workflow logic for the Miee Release Admin Dashboard.
 * Kept framework-free so it can run in both the browser and `node --test`.
 */

const SHA256_RE = /^[0-9a-f]{64}$/i;
const STORAGE_PATH_RE = /^releases\/[A-Za-z0-9._-]+\.apk$/;
const MAX_APK_BYTES = 200 * 1024 * 1024; // 200 MB

/**
 * Normalizes newline-separated release notes into a trimmed string array.
 */
function parseReleaseNotes(raw) {
  if (Array.isArray(raw)) {
    return raw.map((n) => String(n ?? '').trim()).filter(Boolean);
  }
  return String(raw ?? '')
    .split('\n')
    .map((line) => line.replace(/^[-*•]\s*/, '').trim())
    .filter(Boolean);
}

/**
 * Builds a deterministic, path-traversal-safe Supabase Storage key.
 */
function buildApkStoragePath(versionName, versionCode) {
  const safeVersion = String(versionName ?? '')
    .trim()
    .replace(/[^A-Za-z0-9._-]+/g, '-')
    .replace(/^-+|-+$/g, '');
  const code = Number(versionCode);
  if (!safeVersion || !Number.isInteger(code) || code <= 0) {
    throw new Error('Valid version name and positive integer version code are required.');
  }
  return `releases/miee-v${safeVersion}-b${code}.apk`;
}

/**
 * Validates draft/publish release form fields against the current active release.
 * Returns `{ valid: boolean, errors: string[] }`.
 */
function validateReleaseInput(input, currentActiveVersionCode = 0) {
  const errors = [];
  const versionName = String(input.versionName ?? '').trim();
  const versionCode = Number(input.versionCode);
  const minSupported = Number(input.minimumSupportedVersion ?? 1);
  const fileSize = Number(input.fileSize ?? 0);
  const fileName = String(input.fileName ?? '').trim();

  if (!versionName) {
    errors.push('Version name is required (e.g. 3.1.0).');
  }
  if (!Number.isInteger(versionCode) || versionCode <= 0) {
    errors.push('Version code must be a positive integer.');
  } else if (
    currentActiveVersionCode > 0 &&
    versionCode <= currentActiveVersionCode
  ) {
    errors.push(
      `Version code (${versionCode}) must be greater than the active production version code (${currentActiveVersionCode}).`,
    );
  }
  if (!Number.isInteger(minSupported) || minSupported <= 0) {
    errors.push('Minimum supported version code must be a positive integer.');
  } else if (Number.isInteger(versionCode) && minSupported > versionCode) {
    errors.push(
      `Minimum supported version (${minSupported}) cannot exceed version code (${versionCode}).`,
    );
  }
  if (!fileName || !fileName.toLowerCase().endsWith('.apk')) {
    errors.push('A valid Android .apk file is required.');
  }
  if (!Number.isFinite(fileSize) || fileSize <= 0) {
    errors.push('Selected APK file is empty.');
  } else if (fileSize > MAX_APK_BYTES) {
    errors.push('APK file exceeds the 200 MB limit.');
  }

  return { valid: errors.length === 0, errors };
}

/**
 * Computes lowercase hex SHA-256 checksum of an ArrayBuffer / Uint8Array.
 */
async function computeSha256Hex(bytes, cryptoObj = globalThis.crypto) {
  if (!cryptoObj?.subtle) {
    throw new Error('Web Crypto API is unavailable for SHA-256 calculation.');
  }
  const digest = await cryptoObj.subtle.digest('SHA-256', bytes);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

/**
 * Transactional publish orchestration:
 *   1. Validate input & version code > current active.
 *   2. Compute SHA-256.
 *   3. Upload APK to `app-releases` storage bucket.
 *   4. Insert metadata row (`is_active: false` first).
 *   5. If `publishNow === true`, call `publish_app_release(id)` RPC to
 *      atomically deactivate the previous release and activate the new one.
 *
 * If upload or metadata insert fails, activation is NEVER invoked.
 */
async function executeReleasePublication({
  input,
  fileBytes,
  currentActiveVersionCode,
  publishNow,
  deps,
}) {
  const validation = validateReleaseInput(input, currentActiveVersionCode);
  if (!validation.valid) {
    throw new Error(validation.errors.join(' '));
  }

  const isAdmin = await deps.verifyAdmin();
  if (!isAdmin) {
    throw new Error('Unauthorized: admin privileges are required.');
  }

  const storagePath = buildApkStoragePath(input.versionName, input.versionCode);
  if (!STORAGE_PATH_RE.test(storagePath)) {
    throw new Error(`Invalid storage path generated: ${storagePath}`);
  }

  const sha256 = await computeSha256Hex(fileBytes, deps.crypto);
  if (!SHA256_RE.test(sha256)) {
    throw new Error('Failed to compute a valid 64-character SHA-256 checksum.');
  }

  // Step 3: Upload APK before inserting metadata
  await deps.uploadApk(storagePath, fileBytes);

  // Step 4: Save metadata as draft first (never active until RPC succeeds)
  const metadata = {
    version_name: String(input.versionName).trim(),
    version_code: Number(input.versionCode),
    apk_storage_path: storagePath,
    release_notes: parseReleaseNotes(input.releaseNotes),
    is_active: false,
    is_mandatory: Boolean(input.isMandatory),
    minimum_supported_version: Number(input.minimumSupportedVersion ?? 1),
    apk_sha256: sha256,
    file_size: Number(input.fileSize),
  };

  let inserted;
  try {
    inserted = await deps.insertRelease(metadata);
  } catch (err) {
    // Best-effort orphan cleanup so failed metadata doesn't leave stray APK
    if (typeof deps.removeApk === 'function') {
      try {
        await deps.removeApk(storagePath);
      } catch (_) {}
    }
    throw err;
  }

  // Step 5: Atomically activate via RPC if requested
  if (publishNow) {
    const activated = await deps.publishReleaseRpc(inserted.id);
    return { release: activated, sha256, storagePath, activated: true };
  }

  return { release: inserted, sha256, storagePath, activated: false };
}

function formatBytes(bytes) {
  const n = Number(bytes ?? 0);
  if (!n || n <= 0) return '0 MB';
  const mb = n / (1024 * 1024);
  if (mb >= 1) return `${mb.toFixed(1)} MB`;
  return `${(n / 1024).toFixed(0)} KB`;
}

if (typeof module !== 'undefined' && module.exports) {
  module.exports = {
    parseReleaseNotes,
    buildApkStoragePath,
    validateReleaseInput,
    computeSha256Hex,
    executeReleasePublication,
    formatBytes,
  };
}
