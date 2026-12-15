(() => {
  'use strict';
  const SCREEN = 'daftraSettings';
  const MODES = new Set(['manual', 'simulation']);
  const $ = id => document.getElementById(id);
  const t = key => window.PetatoeLocalization?.t?.('daftra.settings.' + key) || key;
  const can = action => Boolean(window.CustomerAuth?.getState?.().profile && window.PermissionEngine?.can?.(SCREEN, action));
  const identity = () => window.CustomerAuth?.getState?.().profile?.id || null;
  let active = false, sequence = 0, settings = null, busy = false, message = '', account = null;
  function status(key) {
    message = key;
    const node = $('daftraSettingsStatus');
    if (node) node.textContent = key ? t(key) : '';
  }
  function render() {
    const saved = $('daftraSavedMode'), select = $('daftraModeSelect'), save = $('daftraModeSave'), refresh = $('daftraModeRefresh');
    if (!saved || !select || !save || !refresh) return;
    const allowed = active && can('view');
    const edit = allowed && can('edit') && !window.CustomerAuth?.getState?.().offline;
    const mode = allowed && settings ? settings.requested_mode : 'unknown';
    saved.dataset.petatoeI18n = 'daftra.settings.' + mode;
    saved.textContent = t(mode);
    select.value = allowed && settings ? settings.requested_mode : 'manual';
    select.disabled = !edit || !settings || busy;
    save.hidden = !edit;
    save.disabled = !edit || !settings || busy;
    refresh.disabled = !allowed || busy;
    status(message);
  }
  function invalidate() { sequence++; settings = null; busy = false; message = ''; render(); }
  function valid(data) {
    return data && MODES.has(data.requested_mode) && data.effective_mode === 'manual' && data.live_ready === false && Number.isSafeInteger(data.revision) && data.revision >= 0;
  }
  function current(seq, user) { return active && seq === sequence && user === identity() && can('view'); }
  async function reload() {
    if (!active || !can('view') || busy) return;
    const seq = ++sequence, user = identity();
    settings = null; busy = true; message = 'loading'; render();
    try {
      if (!window.customerSupabase || window.CustomerAuth?.getState?.().offline) throw new Error('unavailable');
      const {data, error} = await window.customerSupabase.rpc('daftra_p09_get_settings');
      if (!current(seq, user)) return;
      if (error || !valid(data)) throw error || new Error('invalid response');
      settings = data; message = can('edit') ? '' : 'readOnly';
    } catch (_) { if (current(seq, user)) { settings = null; message = 'unavailable'; } }
    finally { if (current(seq, user)) { busy = false; render(); } }
  }
  async function save(event) {
    event?.preventDefault();
    if (!active || !can('view') || !can('edit') || window.CustomerAuth?.getState?.().offline || !settings || busy || account !== identity()) return;
    const mode = $('daftraModeSelect')?.value;
    if (!MODES.has(mode) || mode === settings.requested_mode) return;
    if (!window.confirm(t('confirm'))) return;
    const expected = settings.revision, seq = ++sequence, user = identity();
    busy = true; message = 'saving'; render();
    try {
      const {data, error} = await window.customerSupabase.rpc('daftra_p09_save_mode', {p_mode: mode, p_expected_revision: expected});
      if (!current(seq, user)) return;
      if (error) throw error;
      if (!valid(data) || data.requested_mode !== mode || data.revision !== expected + 1) throw new Error('invalid response');
      settings = data; message = 'saved';
    } catch (error) {
      if (current(seq, user)) { settings = null; message = error?.code === '40001' ? 'conflict' : 'saveFailed'; }
    } finally { if (current(seq, user)) { busy = false; render(); } }
  }
  function onViewChanged(name) {
    window.DaftraEngineUI?.onViewChanged?.(name);
    window.DaftraReadSyncUI?.onViewChanged?.(name);
    active = name === SCREEN;
    account = identity();
    invalidate();
    if (active) reload();
  }
  function bind() {
    $('daftraModeForm')?.addEventListener('submit', save);
    $('daftraModeRefresh')?.addEventListener('click', reload);
    window.addEventListener('petatoe-language-changed', () => { if (active) status(message); });
    window.addEventListener('customer-auth-ready', () => { if (active) onViewChanged(SCREEN); });
    window.addEventListener('kyum-navigation-permissions-applied', () => {
      if (!active) return;
      if (account !== identity()) { account = identity(); invalidate(); }
      if (!can('view')) invalidate(); else if (!busy) render();
    });
  }
  bind();
  window.DaftraFoundationUI = Object.freeze({onViewChanged});
})();
