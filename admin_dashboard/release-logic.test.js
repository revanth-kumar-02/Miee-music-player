const test = require('node:test');
const assert = require('node:assert/strict');
const { webcrypto } = require('node:crypto');
const {
  validateReleaseInput,
  executeReleasePublication,
  buildApkStoragePath,
} = require('./release-logic.js');

const sampleBytes = new TextEncoder().encode('MIEE-SIGNED-RELEASE-APK').buffer;

test('rejects invalid version code and downgrade attempts', () => {
  const res = validateReleaseInput(
    {
      versionName: '3.0.0',
      versionCode: 3,
      minimumSupportedVersion: 1,
      fileName: 'miee-3.0.0.apk',
      fileSize: 1024,
    },
    3,
  );
  assert.equal(res.valid, false);
  assert.match(res.errors[0], /greater than/i);
});

test('rejects non-APK files and minimum supported > version code', () => {
  const res = validateReleaseInput(
    {
      versionName: '3.1.0',
      versionCode: 4,
      minimumSupportedVersion: 5,
      fileName: 'notes.txt',
      fileSize: 100,
    },
    3,
  );
  assert.equal(res.valid, false);
  assert.equal(res.errors.length, 2);
});

test('unauthorized user is rejected before upload or insert', async () => {
  let uploaded = false;
  let inserted = false;
  await assert.rejects(
    () =>
      executeReleasePublication({
        input: {
          versionName: '3.1.0',
          versionCode: 4,
          minimumSupportedVersion: 1,
          releaseNotes: 'Fix',
          isMandatory: false,
          fileName: 'miee.apk',
          fileSize: sampleBytes.byteLength,
        },
        fileBytes: sampleBytes,
        currentActiveVersionCode: 3,
        publishNow: true,
        deps: {
          crypto: webcrypto,
          verifyAdmin: async () => false,
          uploadApk: async () => { uploaded = true; },
          insertRelease: async () => { inserted = true; },
          publishReleaseRpc: async () => {},
        },
      }),
    /Unauthorized/,
  );
  assert.equal(uploaded, false);
  assert.equal(inserted, false);
});

test('APK upload failure prevents metadata insert and activation', async () => {
  let inserted = false;
  let published = false;
  await assert.rejects(
    () =>
      executeReleasePublication({
        input: {
          versionName: '3.1.0',
          versionCode: 4,
          minimumSupportedVersion: 1,
          releaseNotes: 'Fix',
          isMandatory: false,
          fileName: 'miee.apk',
          fileSize: sampleBytes.byteLength,
        },
        fileBytes: sampleBytes,
        currentActiveVersionCode: 3,
        publishNow: true,
        deps: {
          crypto: webcrypto,
          verifyAdmin: async () => true,
          uploadApk: async () => { throw new Error('Storage upload failed'); },
          insertRelease: async () => { inserted = true; },
          publishReleaseRpc: async () => { published = true; },
        },
      }),
    /Storage upload failed/,
  );
  assert.equal(inserted, false);
  assert.equal(published, false);
});

test('metadata insert failure triggers orphan APK cleanup and skips activation', async () => {
  let removedPath = null;
  let published = false;
  await assert.rejects(
    () =>
      executeReleasePublication({
        input: {
          versionName: '3.1.0',
          versionCode: 4,
          minimumSupportedVersion: 1,
          releaseNotes: 'Fix',
          isMandatory: false,
          fileName: 'miee.apk',
          fileSize: sampleBytes.byteLength,
        },
        fileBytes: sampleBytes,
        currentActiveVersionCode: 3,
        publishNow: true,
        deps: {
          crypto: webcrypto,
          verifyAdmin: async () => true,
          uploadApk: async () => {},
          removeApk: async (p) => { removedPath = p; },
          insertRelease: async () => { throw new Error('DB insert failed'); },
          publishReleaseRpc: async () => { published = true; },
        },
      }),
    /DB insert failed/,
  );
  assert.equal(removedPath, buildApkStoragePath('3.1.0', 4));
  assert.equal(published, false);
});

test('successful publication uploads, saves draft, and activates via RPC', async () => {
  const steps = [];
  const res = await executeReleasePublication({
    input: {
      versionName: '3.1.0',
      versionCode: 4,
      minimumSupportedVersion: 2,
      releaseNotes: 'Playback fix\nUI polish',
      isMandatory: false,
      fileName: 'miee-3.1.0.apk',
      fileSize: sampleBytes.byteLength,
    },
    fileBytes: sampleBytes,
    currentActiveVersionCode: 3,
    publishNow: true,
    deps: {
      crypto: webcrypto,
      verifyAdmin: async () => true,
      uploadApk: async (p) => { steps.push(`upload:${p}`); },
      insertRelease: async (meta) => {
        steps.push(`insert:active=${meta.is_active}`);
        assert.equal(meta.is_active, false);
        assert.equal(meta.apk_sha256.length, 64);
        assert.deepEqual(meta.release_notes, ['Playback fix', 'UI polish']);
        return { id: 'rel-4', ...meta };
      },
      publishReleaseRpc: async (id) => {
        steps.push(`publish:${id}`);
        return { id, version_name: '3.1.0', version_code: 4, is_active: true };
      },
    },
  });

  assert.equal(res.activated, true);
  assert.deepEqual(steps, [
    'upload:releases/miee-v3.1.0-b4.apk',
    'insert:active=false',
    'publish:rel-4',
  ]);
});

test('buildApkStoragePath generates safe Postgres-compatible .apk paths', () => {
  assert.equal(buildApkStoragePath('4.1.0', 5), 'releases/miee-v4.1.0-b5.apk');
  assert.equal(buildApkStoragePath(' 4.1.0 beta ', 6), 'releases/miee-v4.1.0-beta-b6.apk');
});
