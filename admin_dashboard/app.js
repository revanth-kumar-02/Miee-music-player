(() => {
  const cfg = window.MIEE_ADMIN_CONFIG;
  const logic = window.module?.exports || {
    executeReleasePublication,
    formatBytes,
  };

  const MAX_APK_BYTES = 200 * 1024 * 1024;
  const PAGE_SIZE = 10;

  const els = {
    configWarning: document.getElementById('configWarning'),
    loginView: document.getElementById('loginView'),
    dashboardView: document.getElementById('dashboardView'),
    sessionBar: document.getElementById('sessionBar'),
    accountMenuBtn: document.getElementById('accountMenuBtn'),
    accountDropdown: document.getElementById('accountDropdown'),
    adminAvatar: document.getElementById('adminAvatar'),
    adminEmail: document.getElementById('adminEmail'),
    dropdownEmail: document.getElementById('dropdownEmail'),
    signOutBtn: document.getElementById('signOutBtn'),
    loginForm: document.getElementById('loginForm'),
    loginBtn: document.getElementById('loginBtn'),
    emailInput: document.getElementById('emailInput'),
    passwordInput: document.getElementById('passwordInput'),
    loginError: document.getElementById('loginError'),

    // Overview KPIs
    statActiveVersion: document.getElementById('statActiveVersion'),
    statActiveBuild: document.getElementById('statActiveBuild'),
    statTotalReleases: document.getElementById('statTotalReleases'),
    statDraftCount: document.getElementById('statDraftCount'),
    statLatestStatus: document.getElementById('statLatestStatus'),
    statLatestMeta: document.getElementById('statLatestMeta'),
    statDistStatus: document.getElementById('statDistStatus'),
    statDistMeta: document.getElementById('statDistMeta'),

    // Active release
    activeBadge: document.getElementById('activeBadge'),
    activeReleaseSummary: document.getElementById('activeReleaseSummary'),

    // Publish form
    releaseForm: document.getElementById('releaseForm'),
    versionNameInput: document.getElementById('versionNameInput'),
    versionCodeInput: document.getElementById('versionCodeInput'),
    minSupportedInput: document.getElementById('minSupportedInput'),
    versionHint: document.getElementById('versionHint'),
    apkFileInput: document.getElementById('apkFileInput'),
    dropzone: document.getElementById('dropzone'),
    dropzoneIdle: document.getElementById('dropzoneIdle'),
    dropzoneSelected: document.getElementById('dropzoneSelected'),
    selectedFileName: document.getElementById('selectedFileName'),
    selectedFileSize: document.getElementById('selectedFileSize'),
    replaceFileBtn: document.getElementById('replaceFileBtn'),
    removeFileBtn: document.getElementById('removeFileBtn'),
    uploadProgressWrap: document.getElementById('uploadProgressWrap'),
    uploadProgressLabel: document.getElementById('uploadProgressLabel'),
    uploadProgressPct: document.getElementById('uploadProgressPct'),
    uploadProgressFill: document.getElementById('uploadProgressFill'),
    releaseNotesInput: document.getElementById('releaseNotesInput'),
    notesMeta: document.getElementById('notesMeta'),
    mandatoryInput: document.getElementById('mandatoryInput'),
    publishStatus: document.getElementById('publishStatus'),
    publishError: document.getElementById('publishError'),
    publishNowBtn: document.getElementById('publishNowBtn'),
    saveDraftBtn: document.getElementById('saveDraftBtn'),

    // History table
    searchInput: document.getElementById('searchInput'),
    statusFilter: document.getElementById('statusFilter'),
    refreshBtn: document.getElementById('refreshBtn'),
    refreshIcon: document.getElementById('refreshIcon'),
    historyBody: document.getElementById('historyBody'),
    paginationBar: document.getElementById('paginationBar'),
    paginationInfo: document.getElementById('paginationInfo'),
    prevPageBtn: document.getElementById('prevPageBtn'),
    nextPageBtn: document.getElementById('nextPageBtn'),

    // Modals & Toasts
    confirmModal: document.getElementById('confirmModal'),
    confirmTitle: document.getElementById('confirmTitle'),
    confirmBody: document.getElementById('confirmBody'),
    confirmCloseBtn: document.getElementById('confirmCloseBtn'),
    confirmCancelBtn: document.getElementById('confirmCancelBtn'),
    confirmProceedBtn: document.getElementById('confirmProceedBtn'),

    detailsModal: document.getElementById('detailsModal'),
    detailsTitle: document.getElementById('detailsTitle'),
    detailsSubtitle: document.getElementById('detailsSubtitle'),
    detailsBody: document.getElementById('detailsBody'),
    detailsActions: document.getElementById('detailsActions'),
    detailsCloseBtn: document.getElementById('detailsCloseBtn'),

    toastContainer: document.getElementById('toastContainer'),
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

  let allReleases = [];
  let currentActiveVersionCode = 0;
  let selectedFile = null;
  let currentPage = 1;
  let confirmResolver = null;
  let isSubmitting = false;

  const show = (el) => el.classList.remove('hidden');
  const hide = (el) => el.classList.add('hidden');

  function escapeHtml(value) {
    return String(value ?? '')
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
  }

  function getInitials(email) {
    const local = String(email || 'A').split('@')[0];
    const parts = local.split(/[._-]+/).filter(Boolean);
    if (parts.length >= 2) return (parts[0][0] + parts[1][0]).toUpperCase();
    return local.slice(0, 2).toUpperCase();
  }

  function getReleaseStatus(release) {
    if (release.is_active) return 'active';
    if (!release.published_at) return 'draft';
    return 'inactive';
  }

  function formatDateShort(iso) {
    if (!iso) return '—';
    const d = new Date(iso);
    if (Number.isNaN(d.getTime())) return '—';
    return d.toLocaleDateString(undefined, {
      year: 'numeric',
      month: 'short',
      day: 'numeric',
    });
  }

  function formatDateFull(iso) {
    if (!iso) return 'Not published';
    const d = new Date(iso);
    if (Number.isNaN(d.getTime())) return '—';
    return d.toLocaleString(undefined, {
      year: 'numeric',
      month: 'short',
      day: 'numeric',
      hour: '2-digit',
      minute: '2-digit',
    });
  }

  function toast(message, type = 'info') {
    const node = document.createElement('div');
    node.className = `toast ${type === 'success' ? 'toast-success' : type === 'error' ? 'toast-error' : ''}`;
    node.innerHTML = `<span class="toast-dot" aria-hidden="true"></span><span>${escapeHtml(message)}</span>`;
    els.toastContainer.appendChild(node);
    setTimeout(() => {
      node.style.opacity = '0';
      node.style.transition = 'opacity 180ms ease';
      setTimeout(() => node.remove(), 200);
    }, 3400);
  }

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

  function setProgress(percent, label) {
    if (percent === null) {
      hide(els.uploadProgressWrap);
      els.uploadProgressFill.style.width = '0%';
      els.uploadProgressPct.textContent = '0%';
      return;
    }
    const clamped = Math.max(0, Math.min(100, Math.round(percent)));
    show(els.uploadProgressWrap);
    els.uploadProgressFill.style.width = `${clamped}%`;
    els.uploadProgressPct.textContent = `${clamped}%`;
    if (label) els.uploadProgressLabel.textContent = label;
  }

  async function copyToClipboard(text, label = 'SHA-256 checksum copied') {
    try {
      await navigator.clipboard.writeText(text);
      toast(label, 'success');
    } catch {
      toast('Could not copy to clipboard', 'error');
    }
  }

  function renderStatusBadge(status) {
    if (status === 'active') {
      return '<span class="badge badge-active"><span class="badge-dot"></span>Active</span>';
    }
    if (status === 'draft') {
      return '<span class="badge badge-draft">Draft</span>';
    }
    if (status === 'failed') {
      return '<span class="badge badge-failed">Failed</span>';
    }
    return '<span class="badge badge-neutral">Inactive</span>';
  }

  // Confirmation dialog helper
  function openConfirm({ title, bodyHtml, confirmLabel = 'Confirm', danger = false }) {
    els.confirmTitle.textContent = title;
    els.confirmBody.innerHTML = bodyHtml;
    els.confirmProceedBtn.textContent = confirmLabel;
    els.confirmProceedBtn.className = danger ? 'btn btn-danger-solid' : 'btn btn-primary';
    show(els.confirmModal);
    els.confirmProceedBtn.focus();

    return new Promise((resolve) => {
      confirmResolver = resolve;
    });
  }

  function closeConfirm(result) {
    hide(els.confirmModal);
    if (confirmResolver) {
      const fn = confirmResolver;
      confirmResolver = null;
      fn(result);
    }
  }

  // Release details dialog
  function openDetails(release) {
    const status = getReleaseStatus(release);
    els.detailsTitle.textContent = `Release v${release.version_name}`;
    els.detailsSubtitle.textContent = `Build ${release.version_code} · app.miee.music`;

    const notesHtml =
      Array.isArray(release.release_notes) && release.release_notes.length
        ? `<ul class="notes-list">${release.release_notes.map((n) => `<li>${escapeHtml(n)}</li>`).join('')}</ul>`
        : '<p class="muted-xs">No release notes recorded.</p>';

    els.detailsBody.innerHTML = `
      <div class="pill-row">
        ${renderStatusBadge(status)}
        ${
          release.is_mandatory
            ? '<span class="badge badge-mandatory">Mandatory update</span>'
            : '<span class="badge badge-neutral">Optional update</span>'
        }
      </div>
      <div class="modal-kv">
        <span class="modal-k">Version name</span>
        <span class="modal-v mono">${escapeHtml(release.version_name)}</span>
        <span class="modal-k">Version code</span>
        <span class="modal-v mono">${release.version_code}</span>
        <span class="modal-k">Min supported</span>
        <span class="modal-v mono">Build ${release.minimum_supported_version}</span>
        <span class="modal-k">APK size</span>
        <span class="modal-v mono">${logic.formatBytes(release.file_size)}</span>
        <span class="modal-k">Storage path</span>
        <span class="modal-v mono">${escapeHtml(release.apk_storage_path)}</span>
        <span class="modal-k">Published at</span>
        <span class="modal-v">${escapeHtml(formatDateFull(release.published_at))}</span>
        <span class="modal-k">Created at</span>
        <span class="modal-v">${escapeHtml(formatDateFull(release.created_at))}</span>
        <span class="modal-k">SHA-256</span>
        <span class="modal-v mono">${escapeHtml(release.apk_sha256)}</span>
      </div>
      <div>
        <div class="notes-heading">Release notes</div>
        ${notesHtml}
      </div>
    `;

    els.detailsActions.innerHTML = '';

    const copyBtn = document.createElement('button');
    copyBtn.type = 'button';
    copyBtn.className = 'btn btn-secondary';
    copyBtn.textContent = 'Copy SHA-256';
    copyBtn.addEventListener('click', () => copyToClipboard(release.apk_sha256));
    els.detailsActions.appendChild(copyBtn);

    if (release.is_active) {
      const deactBtn = document.createElement('button');
      deactBtn.type = 'button';
      deactBtn.className = 'btn btn-danger-outline';
      deactBtn.textContent = 'Deactivate';
      deactBtn.addEventListener('click', () => {
        hide(els.detailsModal);
        handleDeactivate(release);
      });
      els.detailsActions.appendChild(deactBtn);
    } else {
      const actBtn = document.createElement('button');
      actBtn.type = 'button';
      actBtn.className = 'btn btn-primary';
      actBtn.textContent = 'Activate release';
      actBtn.addEventListener('click', () => {
        hide(els.detailsModal);
        handleActivate(release);
      });
      els.detailsActions.appendChild(actBtn);
    }

    show(els.detailsModal);
  }

  // Auth & Session
  async function verifyAdmin() {
    const { data, error } = await supabase.rpc('is_app_admin');
    if (error) return false;
    return data === true;
  }

  function closeAccountMenu() {
    hide(els.accountDropdown);
    els.accountMenuBtn.setAttribute('aria-expanded', 'false');
  }

  async function renderSession(session) {
    closeAccountMenu();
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

    const email = session.user.email || '';
    els.adminEmail.textContent = email;
    els.dropdownEmail.textContent = email;
    els.adminAvatar.textContent = getInitials(email);
    hide(els.loginView);
    setError(els.loginError, '');
    show(els.sessionBar);
    show(els.dashboardView);
    await loadReleases();
  }

  // Overview KPIs
  function renderOverview(releases, active) {
    const publishedCount = releases.filter((r) => r.published_at || r.is_active).length;
    const draftCount = releases.filter((r) => !r.published_at && !r.is_active).length;
    const latest = releases[0] || null;

    if (active) {
      els.statActiveVersion.textContent = `v${active.version_name}`;
      els.statActiveBuild.textContent = `Build ${active.version_code} · ${logic.formatBytes(active.file_size)}`;
      els.statDistStatus.textContent = 'Live';
      els.statDistMeta.textContent = active.is_mandatory ? 'Mandatory enforcement on' : 'Serving optional updates';
    } else {
      els.statActiveVersion.textContent = '—';
      els.statActiveBuild.textContent = 'No active build';
      els.statDistStatus.textContent = 'Standby';
      els.statDistMeta.textContent = 'Bucket: app-releases';
    }

    els.statTotalReleases.textContent = String(publishedCount);
    els.statDraftCount.textContent = `${draftCount} ${draftCount === 1 ? 'draft' : 'drafts'} saved`;

    if (latest) {
      const st = getReleaseStatus(latest);
      els.statLatestStatus.textContent = st === 'active' ? 'Active' : st === 'draft' ? 'Draft' : 'Inactive';
      els.statLatestMeta.textContent = `v${latest.version_name} (build ${latest.version_code})`;
    } else {
      els.statLatestStatus.textContent = 'None';
      els.statLatestMeta.textContent = 'Awaiting first upload';
    }
  }

  // Active Production Release Card
  function renderActiveCard(active) {
    if (!active) {
      els.activeBadge.textContent = 'None';
      els.activeBadge.className = 'badge badge-neutral';
      els.activeReleaseSummary.innerHTML = `
        <div class="empty-state">
          <div class="empty-icon" aria-hidden="true">
            <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">
              <path d="M21 8a2 2 0 0 0-1-1.73l-7-4a2 2 0 0 0-2 0l-7 4A2 2 0 0 0 3 8v8a2 2 0 0 0 1 1.73l7 4a2 2 0 0 0 2 0l7-4A2 2 0 0 0 21 16Z" />
              <path d="m3.3 7 8.7 5 8.7-5M12 22V12" />
            </svg>
          </div>
          <h3>No production release published yet.</h3>
          <p>Upload your signed APK in the release form to publish the first version to Miee listeners.</p>
        </div>
      `;
      return;
    }

    els.activeBadge.innerHTML = '<span class="badge-dot"></span>Production';
    els.activeBadge.className = 'badge badge-active';

    const notesHtml =
      Array.isArray(active.release_notes) && active.release_notes.length
        ? `<div class="notes-box">
             <div class="notes-heading">Release notes</div>
             <ul class="notes-list">${active.release_notes.map((n) => `<li>${escapeHtml(n)}</li>`).join('')}</ul>
           </div>`
        : '';

    els.activeReleaseSummary.innerHTML = `
      <div class="active-hero">
        <div class="active-version-block">
          <span class="version-display mono">v${escapeHtml(active.version_name)}</span>
          <span class="version-code-chip mono">Build ${active.version_code}</span>
        </div>

        <div class="pill-row">
          <span class="badge badge-active"><span class="badge-dot"></span>Active in production</span>
          ${
            active.is_mandatory
              ? '<span class="badge badge-mandatory">Mandatory update</span>'
              : '<span class="badge badge-neutral">Optional update</span>'
          }
        </div>

        <div class="meta-grid">
          <div class="meta-cell">
            <span class="meta-k">APK size</span>
            <span class="meta-v mono">${logic.formatBytes(active.file_size)}</span>
          </div>
          <div class="meta-cell">
            <span class="meta-k">Published</span>
            <span class="meta-v">${escapeHtml(formatDateShort(active.published_at))}</span>
          </div>
          <div class="meta-cell">
            <span class="meta-k">Min supported</span>
            <span class="meta-v mono">Build ${active.minimum_supported_version}</span>
          </div>
          <div class="meta-cell">
            <span class="meta-k">Integrity</span>
            <span class="meta-v">SHA-256 verified</span>
          </div>
        </div>

        <div class="sha-row">
          <div class="sha-info" title="${escapeHtml(active.apk_sha256)}">
            <span class="sha-verified-dot" aria-hidden="true"></span>
            <span class="sha-text mono">${escapeHtml(active.apk_sha256.slice(0, 22))}…</span>
          </div>
          <button id="activeCopyShaBtn" class="copy-btn" type="button" aria-label="Copy full SHA-256 checksum" title="Copy SHA-256">
            <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
              <rect width="14" height="14" x="8" y="8" rx="2" ry="2" />
              <path d="M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2" />
            </svg>
          </button>
        </div>

        ${notesHtml}

        <div class="active-actions">
          <button id="activeViewDetailsBtn" class="btn btn-secondary btn-sm" type="button">View release details</button>
          <button id="activeDeactivateBtn" class="btn btn-danger-outline btn-sm" type="button">Deactivate release</button>
        </div>
      </div>
    `;

    document.getElementById('activeCopyShaBtn')?.addEventListener('click', () =>
      copyToClipboard(active.apk_sha256),
    );
    document.getElementById('activeViewDetailsBtn')?.addEventListener('click', () =>
      openDetails(active),
    );
    document.getElementById('activeDeactivateBtn')?.addEventListener('click', () =>
      handleDeactivate(active),
    );
  }

  // History Table Filtering & Pagination
  function getFilteredReleases() {
    const query = els.searchInput.value.trim().toLowerCase();
    const filter = els.statusFilter.value;

    return allReleases.filter((r) => {
      const status = getReleaseStatus(r);
      if (filter !== 'all' && status !== filter) return false;
      if (!query) return true;
      const notesStr = Array.isArray(r.release_notes) ? r.release_notes.join(' ') : '';
      const haystack = `${r.version_name} ${r.version_code} ${r.apk_sha256} ${notesStr}`.toLowerCase();
      return haystack.includes(query);
    });
  }

  function renderHistoryTable() {
    const filtered = getFilteredReleases();

    if (allReleases.length === 0) {
      hide(els.paginationBar);
      els.historyBody.innerHTML =
        '<tr><td colspan="7" class="table-empty">No releases uploaded yet. Publish your first signed APK above.</td></tr>';
      return;
    }

    if (filtered.length === 0) {
      hide(els.paginationBar);
      els.historyBody.innerHTML =
        '<tr><td colspan="7" class="table-empty">No releases match the current search or filter.</td></tr>';
      return;
    }

    const totalPages = Math.max(1, Math.ceil(filtered.length / PAGE_SIZE));
    if (currentPage > totalPages) currentPage = totalPages;
    const start = (currentPage - 1) * PAGE_SIZE;
    const pageRows = filtered.slice(start, start + PAGE_SIZE);

    els.historyBody.innerHTML = pageRows
      .map((r) => {
        const status = getReleaseStatus(r);
        const policyBadge = r.is_mandatory
          ? '<span class="badge badge-mandatory">Mandatory</span>'
          : '<span class="badge badge-neutral">Optional</span>';
        const pubDate = r.published_at ? formatDateShort(r.published_at) : '—';
        const toggleBtn = r.is_active
          ? `<button class="btn btn-danger-outline btn-sm" type="button" data-deactivate="${escapeHtml(r.id)}">Deactivate</button>`
          : `<button class="btn btn-secondary btn-sm" type="button" data-publish="${escapeHtml(r.id)}">Activate</button>`;

        return `
          <tr>
            <td>
              <div class="version-cell">
                <span class="version-name mono">v${escapeHtml(r.version_name)}</span>
                <span class="version-build mono">Build ${r.version_code}</span>
              </div>
            </td>
            <td>${renderStatusBadge(status)}</td>
            <td>${policyBadge}</td>
            <td class="mono muted">${logic.formatBytes(r.file_size)}</td>
            <td class="muted">${escapeHtml(pubDate)}</td>
            <td>
              <span class="hash-chip mono" title="${escapeHtml(r.apk_sha256)}">
                ${escapeHtml(r.apk_sha256.slice(0, 10))}…
                <button class="copy-btn" type="button" data-copy="${escapeHtml(r.apk_sha256)}" aria-label="Copy SHA-256 checksum" title="Copy full SHA-256">
                  <svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
                    <rect width="14" height="14" x="8" y="8" rx="2" ry="2" />
                    <path d="M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2" />
                  </svg>
                </button>
              </span>
            </td>
            <td class="td-actions">
              <div class="row-actions">
                <button class="btn btn-ghost btn-sm" type="button" data-details="${escapeHtml(r.id)}">Details</button>
                ${toggleBtn}
              </div>
            </td>
          </tr>
        `;
      })
      .join('');

    els.historyBody.querySelectorAll('[data-copy]').forEach((btn) => {
      btn.addEventListener('click', () => copyToClipboard(btn.dataset.copy));
    });
    els.historyBody.querySelectorAll('[data-details]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const found = allReleases.find((r) => r.id === btn.dataset.details);
        if (found) openDetails(found);
      });
    });
    els.historyBody.querySelectorAll('[data-publish]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const found = allReleases.find((r) => r.id === btn.dataset.publish);
        if (found) handleActivate(found);
      });
    });
    els.historyBody.querySelectorAll('[data-deactivate]').forEach((btn) => {
      btn.addEventListener('click', () => {
        const found = allReleases.find((r) => r.id === btn.dataset.deactivate);
        if (found) handleDeactivate(found);
      });
    });

    if (filtered.length > PAGE_SIZE) {
      show(els.paginationBar);
      els.paginationInfo.textContent = `Showing ${start + 1}–${Math.min(start + PAGE_SIZE, filtered.length)} of ${filtered.length} releases`;
      els.prevPageBtn.disabled = currentPage <= 1;
      els.nextPageBtn.disabled = currentPage >= totalPages;
    } else {
      hide(els.paginationBar);
    }
  }

  function updateVersionHint() {
    if (currentActiveVersionCode > 0) {
      const entered = Number(els.versionCodeInput.value);
      if (els.versionCodeInput.value && (!Number.isInteger(entered) || entered <= currentActiveVersionCode)) {
        els.versionHint.textContent = `Version code must be greater than the active build (${currentActiveVersionCode}).`;
        els.versionHint.classList.add('is-error');
        return;
      }
      els.versionHint.textContent = `Current production build is ${currentActiveVersionCode}. Enter ${currentActiveVersionCode + 1} or higher.`;
      els.versionHint.classList.remove('is-error');
    } else {
      els.versionHint.textContent = 'Build number must be a positive integer matching pubspec.yaml.';
      els.versionHint.classList.remove('is-error');
    }
  }

  function updateNotesMeta() {
    const raw = els.releaseNotesInput.value;
    const lines = raw.split('\n').filter((l) => l.trim().length > 0).length;
    els.notesMeta.textContent = `${lines} ${lines === 1 ? 'line' : 'lines'} · ${raw.length} chars`;
  }

  // APK Dropzone Management
  function clearSelectedFile() {
    selectedFile = null;
    els.apkFileInput.value = '';
    els.dropzone.classList.remove('is-selected', 'is-error');
    show(els.dropzoneIdle);
    hide(els.dropzoneSelected);
  }

  function selectFile(file) {
    setError(els.publishError, '');
    els.dropzone.classList.remove('is-error');

    if (!file) {
      clearSelectedFile();
      return;
    }
    if (!file.name.toLowerCase().endsWith('.apk')) {
      clearSelectedFile();
      els.dropzone.classList.add('is-error');
      setError(els.publishError, 'Invalid file type. Please select a signed .apk file.');
      return;
    }
    if (file.size <= 0) {
      clearSelectedFile();
      els.dropzone.classList.add('is-error');
      setError(els.publishError, 'Selected APK file is empty.');
      return;
    }
    if (file.size > MAX_APK_BYTES) {
      clearSelectedFile();
      els.dropzone.classList.add('is-error');
      setError(els.publishError, 'APK file exceeds the 200 MB upload limit.');
      return;
    }

    selectedFile = file;
    els.selectedFileName.textContent = file.name;
    els.selectedFileSize.textContent = logic.formatBytes(file.size);
    els.dropzone.classList.add('is-selected');
    hide(els.dropzoneIdle);
    show(els.dropzoneSelected);
  }

  // Data Loading
  async function loadReleases() {
    els.refreshBtn.disabled = true;
    els.refreshIcon.classList.add('is-spinning');

    const { data, error } = await supabase
      .from('app_releases')
      .select('*')
      .order('version_code', { ascending: false });

    els.refreshBtn.disabled = false;
    els.refreshIcon.classList.remove('is-spinning');

    if (error) {
      els.historyBody.innerHTML =
        `<tr><td colspan="7" class="table-empty" style="color:#f87171">${escapeHtml(error.message)}</td></tr>`;
      toast(`Failed to load releases: ${error.message}`, 'error');
      return;
    }

    allReleases = data || [];
    const active = allReleases.find((r) => r.is_active) || null;
    currentActiveVersionCode = active ? active.version_code : 0;

    renderOverview(allReleases, active);
    renderActiveCard(active);
    renderHistoryTable();
    updateVersionHint();
  }

  // Actions
  async function handleActivate(release) {
    const ok = await openConfirm({
      title: `Activate v${release.version_name}?`,
      bodyHtml: `
        <p>This will promote <strong>v${escapeHtml(release.version_name)}</strong> (build ${release.version_code}) to active production and automatically deactivate the previous active release.</p>
      `,
      confirmLabel: 'Activate release',
    });
    if (!ok) return;

    setError(els.publishError, '');
    setStatus(`Activating v${release.version_name}…`);
    const { error } = await supabase.rpc('publish_app_release', {
      target_release_id: release.id,
    });
    if (error) {
      setStatus('');
      setError(els.publishError, error.message);
      toast(error.message, 'error');
      return;
    }
    setStatus('');
    toast(`Activated v${release.version_name} in production`, 'success');
    await loadReleases();
  }

  async function handleDeactivate(release) {
    const ok = await openConfirm({
      title: `Deactivate v${release.version_name}?`,
      bodyHtml: `
        <p>Users will stop receiving <strong>v${escapeHtml(release.version_name)}</strong> (build ${release.version_code}) as an update until another release is activated.</p>
        <p class="muted-xs">Existing installs are not affected.</p>
      `,
      confirmLabel: 'Deactivate release',
      danger: true,
    });
    if (!ok) return;

    setError(els.publishError, '');
    setStatus(`Deactivating v${release.version_name}…`);
    const { error } = await supabase.rpc('deactivate_app_release', {
      target_release_id: release.id,
    });
    if (error) {
      setStatus('');
      setError(els.publishError, error.message);
      toast(error.message, 'error');
      return;
    }
    setStatus('');
    toast(`Deactivated v${release.version_name}`, 'success');
    await loadReleases();
  }

  async function handleSubmitRelease(publishNow) {
    if (isSubmitting) return;
    setError(els.publishError, '');
    setStatus('');

    const file = selectedFile || els.apkFileInput.files?.[0];
    if (!file) {
      els.dropzone.classList.add('is-error');
      setError(els.publishError, 'Please select or drop a signed .apk file.');
      return;
    }

    const versionName = els.versionNameInput.value.trim();
    const versionCode = els.versionCodeInput.value;
    const minSupported = els.minSupportedInput.value;
    const isMandatory = els.mandatoryInput.checked;

    if (!versionName) {
      setError(els.publishError, 'Version name is required (e.g. 3.1.0).');
      els.versionNameInput.focus();
      return;
    }

    if (publishNow) {
      const confirmed = await openConfirm({
        title: `Publish v${versionName} to production?`,
        bodyHtml: `
          <p>Review the release details before uploading and activating this APK for Android users.</p>
          <div class="modal-kv">
            <span class="modal-k">Version</span>
            <span class="modal-v mono">v${escapeHtml(versionName)} (build ${escapeHtml(versionCode || '—')})</span>
            <span class="modal-k">Min supported</span>
            <span class="modal-v mono">Build ${escapeHtml(minSupported || '1')}</span>
            <span class="modal-k">APK file</span>
            <span class="modal-v mono">${escapeHtml(file.name)} (${logic.formatBytes(file.size)})</span>
            <span class="modal-k">Update policy</span>
            <span class="modal-v">${isMandatory ? 'Mandatory (blocking below min build)' : 'Optional'}</span>
          </div>
        `,
        confirmLabel: 'Confirm & Publish',
      });
      if (!confirmed) return;
    }

    isSubmitting = true;
    els.publishNowBtn.disabled = true;
    els.saveDraftBtn.disabled = true;
    setProgress(15, 'Validating APK & calculating SHA-256…');
    setStatus('Validating APK & calculating SHA-256 checksum…');

    try {
      const fileBytes = await file.arrayBuffer();
      const result = await executeReleasePublication({
        input: {
          versionName,
          versionCode,
          minimumSupportedVersion: minSupported,
          releaseNotes: els.releaseNotesInput.value,
          isMandatory,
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
            setProgress(45, 'Uploading APK to Supabase Storage…');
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
            setProgress(80, 'Saving release metadata…');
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
            setProgress(95, 'Activating release transactionally…');
            setStatus('Activating release transactionally…');
            const { data, error } = await supabase.rpc('publish_app_release', {
              target_release_id: id,
            });
            if (error) throw error;
            return data;
          },
        },
      });

      setProgress(100, result.activated ? 'Published' : 'Draft saved');
      const msg = result.activated
        ? `Published v${result.release.version_name} (SHA-256: ${result.sha256.slice(0, 12)}…).`
        : `Saved draft v${result.release.version_name} (SHA-256: ${result.sha256.slice(0, 12)}…).`;
      setStatus(msg);
      toast(msg, 'success');

      els.releaseForm.reset();
      els.minSupportedInput.value = '1';
      clearSelectedFile();
      updateNotesMeta();
      await loadReleases();

      setTimeout(() => setProgress(null), 1200);
    } catch (err) {
      setProgress(null);
      setStatus('');
      const msg = err?.message || 'Release publication failed.';
      setError(els.publishError, msg);
      toast(msg, 'error');
    } finally {
      isSubmitting = false;
      els.publishNowBtn.disabled = false;
      els.saveDraftBtn.disabled = false;
    }
  }

  // Event Listeners
  els.accountMenuBtn.addEventListener('click', (e) => {
    e.stopPropagation();
    const isHidden = els.accountDropdown.classList.contains('hidden');
    if (isHidden) {
      show(els.accountDropdown);
      els.accountMenuBtn.setAttribute('aria-expanded', 'true');
    } else {
      closeAccountMenu();
    }
  });

  document.addEventListener('click', (e) => {
    if (!els.sessionBar.contains(e.target)) {
      closeAccountMenu();
    }
  });

  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') {
      closeAccountMenu();
      if (!els.confirmModal.classList.contains('hidden')) closeConfirm(false);
      if (!els.detailsModal.classList.contains('hidden')) hide(els.detailsModal);
    }
  });

  els.confirmCloseBtn.addEventListener('click', () => closeConfirm(false));
  els.confirmCancelBtn.addEventListener('click', () => closeConfirm(false));
  els.confirmProceedBtn.addEventListener('click', () => closeConfirm(true));
  els.confirmModal.addEventListener('click', (e) => {
    if (e.target === els.confirmModal) closeConfirm(false);
  });

  els.detailsCloseBtn.addEventListener('click', () => hide(els.detailsModal));
  els.detailsModal.addEventListener('click', (e) => {
    if (e.target === els.detailsModal) hide(els.detailsModal);
  });

  els.loginForm.addEventListener('submit', async (e) => {
    e.preventDefault();
    setError(els.loginError, '');
    els.loginBtn.disabled = true;
    els.loginBtn.textContent = 'Signing in…';
    const { data, error } = await supabase.auth.signInWithPassword({
      email: els.emailInput.value.trim(),
      password: els.passwordInput.value,
    });
    els.loginBtn.disabled = false;
    els.loginBtn.textContent = 'Sign in to console';
    if (error) {
      setError(els.loginError, error.message);
      return;
    }
    await renderSession(data.session);
  });

  els.signOutBtn.addEventListener('click', async () => {
    await supabase.auth.signOut();
    await renderSession(null);
    toast('Signed out');
  });

  // Dropzone events
  els.dropzone.addEventListener('click', (e) => {
    if (e.target.closest('#replaceFileBtn') || e.target.closest('#removeFileBtn')) return;
    if (selectedFile) return;
    els.apkFileInput.click();
  });
  els.dropzone.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' || e.key === ' ') {
      e.preventDefault();
      if (!selectedFile) els.apkFileInput.click();
    }
  });
  els.replaceFileBtn.addEventListener('click', () => els.apkFileInput.click());
  els.removeFileBtn.addEventListener('click', () => {
    clearSelectedFile();
    setError(els.publishError, '');
  });
  els.apkFileInput.addEventListener('change', () => {
    selectFile(els.apkFileInput.files?.[0] || null);
  });

  ['dragenter', 'dragover'].forEach((evt) => {
    els.dropzone.addEventListener(evt, (e) => {
      e.preventDefault();
      e.stopPropagation();
      els.dropzone.classList.add('is-dragover');
    });
  });
  ['dragleave', 'drop'].forEach((evt) => {
    els.dropzone.addEventListener(evt, (e) => {
      e.preventDefault();
      e.stopPropagation();
      els.dropzone.classList.remove('is-dragover');
    });
  });
  els.dropzone.addEventListener('drop', (e) => {
    const file = e.dataTransfer?.files?.[0] || null;
    selectFile(file);
  });

  // Form listeners
  els.versionCodeInput.addEventListener('input', updateVersionHint);
  els.releaseNotesInput.addEventListener('input', updateNotesMeta);

  els.releaseForm.addEventListener('submit', (e) => {
    e.preventDefault();
    handleSubmitRelease(true);
  });
  els.saveDraftBtn.addEventListener('click', () => handleSubmitRelease(false));

  // History controls
  els.searchInput.addEventListener('input', () => {
    currentPage = 1;
    renderHistoryTable();
  });
  els.statusFilter.addEventListener('change', () => {
    currentPage = 1;
    renderHistoryTable();
  });
  els.refreshBtn.addEventListener('click', () => loadReleases());
  els.prevPageBtn.addEventListener('click', () => {
    if (currentPage > 1) {
      currentPage--;
      renderHistoryTable();
    }
  });
  els.nextPageBtn.addEventListener('click', () => {
    currentPage++;
    renderHistoryTable();
  });

  // Boot
  updateNotesMeta();
  supabase.auth.getSession().then(({ data }) => renderSession(data.session));
})();
