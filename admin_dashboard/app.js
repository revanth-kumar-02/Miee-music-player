(() => {
  const cfg = window.MIEE_ADMIN_CONFIG;
  const logic = window.module?.exports || {
    executeReleasePublication,
    formatBytes,
  };

  const els = {
    configWarning: document.getElementById('configWarning'),
    loginView: document.getElementById('loginView'),
    dashboardView: document.getElementById('dashboardView'),
    sessionBar: document.getElementById('sessionBar'),
    adminEmail: document.getElementById('adminEmail'),
    signOutBtn: document.getElementById('signOutBtn'),
    loginForm: document.getElementById('loginForm'),
    emailInput: document.getElementById('emailInput'),
    passwordInput: document.getElementById('passwordInput'),
    loginError: document.getElementById('loginError'),
    activeBadge: document.getElementById('activeBadge'),
    activeReleaseSummary: document.getElementById('activeReleaseSummary'),
    releaseForm: document.getElementById('releaseForm'),
    versionNameInput: document.getElementById('versionNameInput'),
    versionCodeInput: document.getElementById('versionCodeInput'),
    minSupportedInput: document.getElementById('minSupportedInput'),
    apkFileInput: document.getElementById('apkFileInput'),
    releaseNotesInput: document.getElementById('releaseNotesInput'),
    mandatoryInput: document.getElementById('mandatoryInput'),
    publishStatus: document.getElementById('publishStatus'),
    publishError: document.getElementById('publishError'),
    publishNowBtn: document.getElementById('publishNowBtn'),
    saveDraftBtn: document.getElementById('saveDraftBtn'),
    refreshBtn: document.getElementById('refreshBtn'),
    historyBody: document.getElementById('historyBody'),
  };

  const hasConfig =
    cfg &&
    cfg.supabaseUrl &&
    cfg.supabaseAnonKey &&
    !cfg.supabaseUrl.includes('YOUR_PROJECT_REF') &&
    !cfg.supabaseAnonKey.includes('YOUR_PUBLIC_ANON_KEY');

  if (!hasConfig) {
    els.configWarning.classList.remove('hidden');
    return;
  }

  const supabase = window.supabase.createClient(
    cfg.supabaseUrl,
    cfg.supabaseAnonKey,
  );

  let currentActiveVersionCode = 0;

  function show(el) { el.classList.remove('hidden'); }
  function hide(el) { el.classList.add('hidden'); }

  function setError(el, msg) {
    if (!msg) {
      el.textContent = '';
      hide(el);
      return;
    }
    el.textContent = msg;
    show(el);
  }

  function setStatus(msg) {
    if (!msg) {
      els.publishStatus.textContent = '';
      hide(els.publishStatus);
      return;
    }
    els.publishStatus.textContent = msg;
    show(els.publishStatus);
  }

  async function verifyAdmin() {
    const { data, error } = await supabase.rpc('is_app_admin');
    if (error) return false;
    return data === true;
  }

  async function renderSession(session) {
    if (!session) {
      hide(els.dashboardView);
      hide(els.sessionBar);
      show(els.loginView);
      return;
    }

    const isAdmin = await verifyAdmin();
    if (!isAdmin) {
      await supabase.auth.signOut();
      hide(els.dashboardView);
      hide(els.sessionBar);
      show(els.loginView);
      setError(
        els.loginError,
        'Access denied: this account is not authorized in public.app_admins.',
      );
      return;
    }

    els.adminEmail.textContent = session.user.email || '';
    hide(els.loginView);
    setError(els.loginError, '');
    show(els.sessionBar);
    show(els.dashboardView);
    await loadReleases();
  }

  async function loadReleases() {
    const { data, error } = await supabase
      .from('app_releases')
      .select('*')
      .order('version_code', { ascending: false });

    if (error) {
      els.historyBody.innerHTML =
        `<tr><td colspan="7" class="error">${escapeHtml(error.message)}</td></tr>`;
      return;
    }

    const releases = data || [];
    const active = releases.find((r) => r.is_active) || null;
    currentActiveVersionCode = active ? active.version_code : 0;

    if (active) {
      els.activeBadge.textContent = 'Active';
      els.activeBadge.className = 'badge badge-active';
      const notesHtml = Array.isArray(active.release_notes) && active.release_notes.length
        ? `<ul class="notes-list">${active.release_notes.map((n) => `<li>${escapeHtml(n)}</li>`).join('')}</ul>`
        : '<p class="muted">No release notes.</p>';
      els.activeReleaseSummary.innerHTML = `
        <div class="metric-big">v${escapeHtml(active.version_name)}</div>
        <p class="muted">Build ${active.version_code} · Min supported ${active.minimum_supported_version} · ${logic.formatBytes(active.file_size)}</p>
        <p class="muted">Published: ${active.published_at ? new Date(active.published_at).toLocaleString() : '—'}</p>
        <p class="mono muted">SHA-256: ${escapeHtml(active.apk_sha256.slice(0, 20))}…</p>
        ${notesHtml}
      `;
    } else {
      els.activeBadge.textContent = 'None';
      els.activeBadge.className = 'badge badge-muted';
      els.activeReleaseSummary.innerHTML = '<p class="muted">No active release published yet.</p>';
    }

    if (releases.length === 0) {
      els.historyBody.innerHTML =
        '<tr><td colspan="7" class="muted">No releases uploaded yet.</td></tr>';
      return;
    }

    els.historyBody.innerHTML = releases.map((r) => {
      const statusBadge = r.is_active
        ? '<span class="badge badge-active">Active</span>'
        : '<span class="badge badge-muted">Inactive</span>';
      const flags = r.is_mandatory
        ? '<span class="badge badge-warn">Mandatory</span>'
        : '<span class="muted">Optional</span>';
      const pubDate = r.published_at
        ? new Date(r.published_at).toLocaleDateString()
        : 'Draft';
      const actions = r.is_active
        ? `<button class="btn btn-danger" data-deactivate="${escapeHtml(r.id)}">Deactivate</button>`
        : `<button class="btn btn-ghost btn-sm" data-publish="${escapeHtml(r.id)}">Activate</button>`;
      return `
        <tr>
          <td><strong>v${escapeHtml(r.version_name)}</strong> <span class="muted">(${r.version_code})</span></td>
          <td>${statusBadge}</td>
          <td>${flags}</td>
          <td>${logic.formatBytes(r.file_size)}</td>
          <td>${escapeHtml(pubDate)}</td>
          <td class="mono muted" title="${escapeHtml(r.apk_sha256)}">${escapeHtml(r.apk_sha256.slice(0, 12))}…</td>
          <td>${actions}</td>
        </tr>
      `;
    }).join('');

    els.historyBody.querySelectorAll('[data-publish]').forEach((btn) => {
      btn.addEventListener('click', () => handleActivate(btn.dataset.publish));
    });
    els.historyBody.querySelectorAll('[data-deactivate]').forEach((btn) => {
      btn.addEventListener('click', () => handleDeactivate(btn.dataset.deactivate));
    });
  }

  async function handleActivate(id) {
    setError(els.publishError, '');
    setStatus('Activating release…');
    const { error } = await supabase.rpc('publish_app_release', { target_release_id: id });
    if (error) {
      setStatus('');
      setError(els.publishError, error.message);
      return;
    }
    setStatus('Release activated.');
    await loadReleases();
  }

  async function handleDeactivate(id) {
    setError(els.publishError, '');
    setStatus('Deactivating release…');
    const { error } = await supabase.rpc('deactivate_app_release', { target_release_id: id });
    if (error) {
      setStatus('');
      setError(els.publishError, error.message);
      return;
    }
    setStatus('Release deactivated.');
    await loadReleases();
  }

  async function handleSubmitRelease(publishNow) {
    setError(els.publishError, '');
    const file = els.apkFileInput.files?.[0];
    if (!file) {
      setError(els.publishError, 'Please select a signed .apk file.');
      return;
    }

    els.publishNowBtn.disabled = true;
    els.saveDraftBtn.disabled = true;
    setStatus('Validating APK & calculating SHA-256 checksum…');

    try {
      const fileBytes = await file.arrayBuffer();
      const result = await executeReleasePublication({
        input: {
          versionName: els.versionNameInput.value,
          versionCode: els.versionCodeInput.value,
          minimumSupportedVersion: els.minSupportedInput.value,
          releaseNotes: els.releaseNotesInput.value,
          isMandatory: els.mandatoryInput.checked,
          fileName: file.name,
          fileSize: file.size,
        },
        fileBytes,
        currentActiveVersionCode,
        publishNow,
        deps: {
          crypto: globalThis.crypto,
          verifyAdmin,
          uploadApk: async (storagePath, bytes) => {
            setStatus('Uploading APK to Supabase Storage…');
            const { error } = await supabase.storage
              .from('app-releases')
              .upload(storagePath, bytes, {
                contentType: 'application/vnd.android.package-archive',
                upsert: false,
              });
            if (error) throw error;
          },
          removeApk: async (storagePath) => {
            await supabase.storage.from('app-releases').remove([storagePath]);
          },
          insertRelease: async (metadata) => {
            setStatus('Saving release metadata…');
            const { data, error } = await supabase
              .from('app_releases')
              .insert(metadata)
              .select()
              .single();
            if (error) throw error;
            return data;
          },
          publishReleaseRpc: async (id) => {
            setStatus('Activating release transactionally…');
            const { data, error } = await supabase.rpc('publish_app_release', {
              target_release_id: id,
            });
            if (error) throw error;
            return data;
          },
        },
      });

      setStatus(
        result.activated
          ? `Published v${result.release.version_name} (SHA-256: ${result.sha256.slice(0, 12)}…).`
          : `Saved draft v${result.release.version_name} (SHA-256: ${result.sha256.slice(0, 12)}…).`,
      );
      els.releaseForm.reset();
      els.minSupportedInput.value = '1';
      await loadReleases();
    } catch (err) {
      setStatus('');
      setError(els.publishError, err?.message || 'Release publication failed.');
    } finally {
      els.publishNowBtn.disabled = false;
      els.saveDraftBtn.disabled = false;
    }
  }

  function escapeHtml(value) {
    return String(value ?? '')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
  }

  els.loginForm.addEventListener('submit', async (e) => {
    e.preventDefault();
    setError(els.loginError, '');
    const { data, error } = await supabase.auth.signInWithPassword({
      email: els.emailInput.value.trim(),
      password: els.passwordInput.value,
    });
    if (error) {
      setError(els.loginError, error.message);
      return;
    }
    await renderSession(data.session);
  });

  els.signOutBtn.addEventListener('click', async () => {
    await supabase.auth.signOut();
    await renderSession(null);
  });

  els.releaseForm.addEventListener('submit', (e) => {
    e.preventDefault();
    handleSubmitRelease(true);
  });

  els.saveDraftBtn.addEventListener('click', () => handleSubmitRelease(false));
  els.refreshBtn.addEventListener('click', () => loadReleases());

  supabase.auth.getSession().then(({ data }) => renderSession(data.session));
})();
