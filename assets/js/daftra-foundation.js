(() => {
  'use strict';
  const SCREEN = 'daftraSettings';
  const MODES = new Set(['manual', 'simulation', 'controlled']);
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
  const modeLabel=mode=>mode==='controlled'?tr('التكامل الفعلي — بتحكم يدوي','Live – Controlled'):t(mode);
  function renderReadiness(){
    const parent=$('daftraReadinessSummary');if(!parent)return;
    parent.replaceChildren();
    const allowed=active&&can('view')&&window.CustomerAuth?.getState?.()?.profile?.role==='super_admin';
    parent.hidden=!allowed;if(!allowed)return;
    const title=document.createElement('h4');title.textContent=tr('جاهزية الإصدار الفعلي','Live dispatch readiness');parent.append(title);
    const note=document.createElement('p');note.className='section-note';
    note.textContent=readinessBusy?tr('جارٍ قراءة الجاهزية…','Reading readiness…'):!readiness?tr('الجاهزية غير متاحة؛ الإصدار الفعلي مغلق.','Readiness unavailable; live dispatch is locked.'):settings?.controlled_enabled?tr('التكامل المتحكم فيه مفعل. كل إصدار يحتاج موافقة صريحة وفحوصًا حديثة.','Controlled live is enabled. Each issue requires explicit approval and fresh checks.'):tr('الإصدار الفعلي مغلق من الخادم. لا توجد موافقة تلقائية من هذه الشاشة.','Live dispatch is server-locked. No automatic approval is granted by this screen.');
    parent.append(note);
    if(!readiness)return;
    const rows=[[tr('نطاقات الخدمات المؤهلة','Scoped service contracts'),readiness.scopedContracts],[tr('طلبات الإصدار المعلقة','Pending issue requests'),readiness.pendingIssues],[tr('المواعيد بانتظار التأكيد','Appointments pending confirmation'),readiness.pendingAppointments],[tr('طلبات الإصدار المكتملة','Completed issue requests'),readiness.completedIssues]];
    for(const [label,value] of rows){const p=document.createElement('p');p.textContent=label+': '+String(value);parent.append(p);}
    const labels={DISPATCH_RUNTIME_NOT_VERIFIED:tr('مسار الإرسال الفعلي لم يُعتمد','Dispatch runtime not verified'),GENERAL_FINALIZATION_NOT_VERIFIED:tr('الإغلاق المالي العام لم يُعتمد','General financial finalization not verified'),LIVE_ACTIVATION_LOCKED:tr('تفعيل Live مغلق','Live activation locked')};
    if(settings?.controlled_enabled){const p=document.createElement('p');p.textContent=settings.coverage_fresh?tr('دليل الصلاحيات حديث وقت القراءة؛ تتم إعادة فحصه عند الإصدار.','Permission evidence was fresh at read time; it is checked again at issue.'):tr('يلزم تحديث دليل صلاحيات دفترة قبل أول إصدار. لا يتم إرسال أي فاتورة قبل نجاح الفحص.','Refresh independent Daftra permission evidence before issuing. No invoice is sent until checks pass.');parent.append(p);}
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
    const mode = allowed && settings ? settings.selected_mode : 'unknown';
    if(mode==='controlled')delete saved.dataset.petatoeI18n;else saved.dataset.petatoeI18n='daftra.settings.'+mode;
    saved.textContent=modeLabel(mode);
    const controlled=$('daftraControlledOption');if(controlled){controlled.textContent=modeLabel('controlled');controlled.disabled=window.CustomerAuth?.getState?.()?.profile?.role!=='super_admin';}
    const effective=$('daftraEffectiveMode');if(effective){effective.textContent=mode==='controlled'?modeLabel(mode):t('manual');}
    const warning=$('daftraControlledWarning');if(warning)warning.textContent=mode==='controlled'?tr('التكامل متاح للمواعيد المؤهلة فقط بعد موافقتك. الفوترة التلقائية العامة غير مفعلة.','Integration is available for eligible appointments only after explicit approval. Automatic mode is disabled.'):tr('الإصدار الفعلي مغلق؛ يستمر المسار اليدوي.','Live dispatch is locked; manual billing continues.');
    const help=$('daftraControlledHelp');if(help)help.textContent=tr('الفوترة اليدوية متاحة للمواعيد الأخرى.','Manual billing remains available for other appointments.');
    select.value = allowed && settings ? settings.selected_mode : 'manual';
    select.disabled = !edit || !settings || busy;
    save.hidden = !edit;
    save.disabled = !edit || !settings || busy;
    refresh.disabled = !allowed || busy;
    status(message);renderReadiness();
  }
  function invalidate() { sequence++; settings = null; readiness = null; readinessBusy = false; busy = false; message = ''; render(); }
  function valid(data) {
    return data && ['manual','simulation'].includes(data.requested_mode) && MODES.has(data.selected_mode) && typeof data.controlled_enabled==='boolean' && data.controlled_enabled===(data.selected_mode==='controlled') && (data.controlled_enabled?data.requested_mode==='manual':data.selected_mode===data.requested_mode) && data.effective_mode==='manual' && data.live_ready===false && data.automatic_enabled===false && typeof data.coverage_fresh==='boolean' && Number.isSafeInteger(data.controlled_generation) && data.controlled_generation>=0 && Number.isSafeInteger(data.revision) && data.revision>=0;
  }
  function current(seq, user) { return active && seq === sequence && user === identity() && can('view'); }
  async function reload() {
    if (!active || !can('view') || busy) return;
    const seq = ++sequence, user = identity();
    settings = null; readiness = null; readinessBusy = false; busy = true; message = 'loading'; render();
    try {
      if (!window.customerSupabase || window.CustomerAuth?.getState?.().offline) throw new Error('unavailable');
      const {data, error} = await window.customerSupabase.rpc('daftra_p0916_get_mode');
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
    if (!MODES.has(mode) || mode === settings.selected_mode || mode==='controlled'&&window.CustomerAuth?.getState?.()?.profile?.role!=='super_admin') return;
    if (!window.confirm(mode==='controlled'?tr('تفعيل التكامل المتحكم فيه؟ لن يتم إصدار أي فاتورة بمجرد التفعيل.','Enable controlled live? Enabling alone does not issue any invoices.'):t('confirm'))) return;
    const expected = settings.revision, generation=settings.controlled_generation, seq = ++sequence, user = identity();
    busy = true; readiness=null; readinessBusy=false; message = 'saving'; render();
    try {
      const {data, error} = await window.customerSupabase.rpc('daftra_p0916_save_mode', {p_mode: mode, p_expected_revision: expected,p_expected_generation:generation});
      if (!current(seq, user)) return;
      if (error) throw error;
      if (!valid(data) || data.selected_mode !== mode || ![expected,expected+1].includes(data.revision) || data.controlled_generation!==generation+1) throw new Error('invalid response');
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
    window.addEventListener('petatoe-language-changed', () => { if (active) {render();} });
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
