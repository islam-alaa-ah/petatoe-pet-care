(() => {
  'use strict';
  const SCREEN = 'daftraSettings';
  const MODES = new Set(['manual', 'simulation']);
  const $ = id => document.getElementById(id);
  const t = key => window.PetatoeLocalization?.t?.('daftra.settings.' + key) || key;
  const can = action => Boolean(window.CustomerAuth?.getState?.().profile && window.PermissionEngine?.can?.(SCREEN, action));
  const identity = () => window.CustomerAuth?.getState?.().profile?.id || null;
  let active = false, sequence = 0, settings = null, busy = false, message = '', account = null, readiness = null, readinessBusy = false;
  function status(key) {
    message = key;
    const node = $('daftraSettingsStatus');
    if (node) node.textContent = key ? t(key) : '';
  }
  const ar=()=>!document.documentElement.lang?.startsWith('en');
  const tr=(a,b)=>ar()?a:b;
  function renderReadiness(){
    const parent=$('daftraReadinessSummary');if(!parent)return;
    parent.replaceChildren();
    const allowed=active&&can('view')&&window.CustomerAuth?.getState?.()?.profile?.role==='super_admin';
    parent.hidden=!allowed;if(!allowed)return;
    const title=document.createElement('h4');title.textContent=tr('جاهزية الإصدار الفعلي','Live dispatch readiness');parent.append(title);
    const note=document.createElement('p');note.className='section-note';
    note.textContent=readinessBusy?tr('جارٍ قراءة الجاهزية…','Reading readiness…'):!readiness?tr('الجاهزية غير متاحة؛ الإصدار الفعلي مغلق.','Readiness unavailable; live dispatch is locked.'):tr('الإصدار الفعلي مغلق من الخادم. لا توجد موافقة تلقائية من هذه الشاشة.','Live dispatch is server-locked. No automatic approval is granted by this screen.');
    parent.append(note);
    if(!readiness)return;
    const rows=[[tr('نطاقات الخدمات المؤهلة','Scoped service contracts'),readiness.scopedContracts],[tr('طلبات الإصدار المعلقة','Pending issue requests'),readiness.pendingIssues],[tr('المواعيد بانتظار التأكيد','Appointments pending confirmation'),readiness.pendingAppointments],[tr('طلبات الإصدار المكتملة','Completed issue requests'),readiness.completedIssues]];
    for(const [label,value] of rows){const p=document.createElement('p');p.textContent=label+': '+String(value);parent.append(p);}
    const labels={DISPATCH_RUNTIME_NOT_VERIFIED:tr('مسار الإرسال الفعلي لم يُعتمد','Dispatch runtime not verified'),GENERAL_FINALIZATION_NOT_VERIFIED:tr('الإغلاق المالي العام لم يُعتمد','General financial finalization not verified'),LIVE_ACTIVATION_LOCKED:tr('تفعيل Live مغلق','Live activation locked')};
    const blockers=document.createElement('ul');for(const k of readiness.blockers){const li=document.createElement('li');li.textContent=labels[k]||tr('تحتاج مراجعة','Review required');blockers.append(li);}parent.append(blockers);
  }
  async function readReadiness(seq,user){
    if(!current(seq,user)||window.CustomerAuth?.getState?.()?.profile?.role!=='super_admin')return;
    readiness=null;readinessBusy=true;renderReadiness();
    try{
      const {data,error}=await window.customerSupabase.rpc('daftra_p0914_readiness');
      if(!current(seq,user))return;
      if(error||data?.code!=='P0914_READINESS'||data.mode!==settings?.requested_mode||data.revision!==settings?.revision||data.activationEnabled!==false||data.liveReady!==false||data.dispatchAllowed!==false||!['scopedContracts','pendingIssues','pendingAppointments','completedIssues'].every(k=>Number.isSafeInteger(data[k])&&data[k]>=0)||!Array.isArray(data.blockers)||data.blockers.length>10)throw Error('readiness');
      readiness=data;
    }catch{if(current(seq,user))readiness=null;}
    finally{if(current(seq,user)){readinessBusy=false;renderReadiness();}}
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
    status(message);renderReadiness();
  }
  function invalidate() { sequence++; settings = null; readiness = null; readinessBusy = false; busy = false; message = ''; render(); }
  function valid(data) {
    return data && MODES.has(data.requested_mode) && data.effective_mode === 'manual' && data.live_ready === false && Number.isSafeInteger(data.revision) && data.revision >= 0;
  }
  function current(seq, user) { return active && seq === sequence && user === identity() && can('view'); }
  async function reload() {
    if (!active || !can('view') || busy) return;
    const seq = ++sequence, user = identity();
    settings = null; readiness = null; readinessBusy = false; busy = true; message = 'loading'; render();
    try {
      if (!window.customerSupabase || window.CustomerAuth?.getState?.().offline) throw new Error('unavailable');
      const {data, error} = await window.customerSupabase.rpc('daftra_p09_get_settings');
      if (!current(seq, user)) return;
      if (error || !valid(data)) throw error || new Error('invalid response');
      settings = data; message = can('edit') ? '' : 'readOnly'; await readReadiness(seq,user);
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
    busy = true; readiness=null; readinessBusy=false; message = 'saving'; render();
    try {
      const {data, error} = await window.customerSupabase.rpc('daftra_p09_save_mode', {p_mode: mode, p_expected_revision: expected});
      if (!current(seq, user)) return;
      if (error) throw error;
      if (!valid(data) || data.requested_mode !== mode || data.revision !== expected + 1) throw new Error('invalid response');
      settings = data; message = 'saved'; await readReadiness(seq,user);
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
    window.addEventListener('petatoe-language-changed', () => { if (active) {status(message);renderReadiness();} });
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
