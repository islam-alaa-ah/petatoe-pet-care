(() => {
  'use strict';
  const SCREEN = 'daftraSettings';
  const MODES = new Set(['manual', 'simulation', 'controlled']);
  const $ = id => document.getElementById(id);
  const t = key => window.PetatoeLocalization?.t?.('daftra.settings.' + key) || key;
  const can = action => Boolean(window.CustomerAuth?.getState?.().profile && window.PermissionEngine?.can?.(SCREEN, action));
  const identity = () => window.CustomerAuth?.getState?.().profile?.id || null;
  let active = false, sequence = 0, settings = null, busy = false, message = '', account = null, readiness = null, readinessBusy = false;
  let confirmation=null;
  function status(key) {
    message = key;
    const node = $('daftraSettingsStatus');
    const labels={saveRejected:tr('لم يتغير وضع التشغيل إلى الوضع المطلوب. تم تحديث الحالة المحفوظة.','Requested mode was not confirmed. Saved status has been refreshed.'),saveUnverified:tr('تعذر تأكيد نتيجة الحفظ أو إعادة قراءة الحالة. اضغط تحديث قبل أي محاولة أخرى.','Could not confirm the save or reread the state. Refresh before trying again.'),saveRecovered:tr('تم التحقق من حفظ الوضع بإعادة القراءة من الخادم.','Mode saved and verified by rereading the server.')};
    if (node) node.textContent = key ? labels[key]||t(key) : '';
  }
  const ar=()=>!document.documentElement.lang?.startsWith('en');
  const tr=(a,b)=>ar()?a:b;
  const modeLabel=mode=>mode==='controlled'?tr('التكامل الفعلي — بتحكم يدوي','Live – Controlled'):t(mode);
  function node(tag,content,cls){const n=document.createElement(tag);if(content!==undefined)n.textContent=content;if(cls)n.className=cls;return n;}
  function stateRow(label,value,kind){
    const r=node('div',undefined,'df-status-row'),text=node('span',label,'df-status-label'),v=node('span',value,'df-state df-state-'+kind);
    r.append(text,v);return r;
  }
  function renderOverview(){
    const parent=$('daftraModeOverview');if(!parent)return;
    parent.replaceChildren();
    const allowed=active&&can('view');parent.hidden=!allowed;if(!allowed)return;
    const known=!!settings,enabled=settings?.controlled_enabled===true;
    const h=node('div',undefined,'df-overview-heading');
    const a=node('div');a.append(node('h4',known?modeLabel(settings.selected_mode):tr('حالة التكامل','Integration status')),node('p','PETATOE × Daftra'));
    h.append(a,node('span',!known?tr('غير متاح','Unavailable'):enabled?tr('مفعّل','Enabled'):tr('غير مفعل','Disabled'),'df-state df-state-'+(!known?'unknown':enabled?'on':'off')));parent.append(h);
    const rows=node('div',undefined,'df-status-list');
    const on=tr('مفعّل','Enabled'),off=tr('غير مفعل','Disabled'),unknown=tr('غير متاح','Unavailable');
    const label=tr('التكامل الفعلي المتحكم فيه','Controlled live integration');
    const controlRow=node('div',undefined,'df-status-row');
    const controlLabel=node('span',label,'df-status-label');
    controlLabel.id='daftraControlledSwitchLabel';
    const toggle=node('button',undefined,'df-control-toggle '+(!known?'df-control-unknown':enabled?'df-control-on':'df-control-off'));
    toggle.id='daftraControlledSwitch';toggle.type='button';toggle.setAttribute('role','switch');
    toggle.setAttribute('aria-labelledby',controlLabel.id);toggle.setAttribute('aria-checked',String(enabled));
    toggle.disabled=!known||busy||!!confirmation||!can('edit')||window.CustomerAuth?.getState?.()?.profile?.role!=='super_admin'||!!window.CustomerAuth?.getState?.()?.offline;
    const mark=node('span',undefined,'df-switch df-switch-'+(!known?'unknown':enabled?'on':'off'));mark.setAttribute('aria-hidden','true');
    toggle.append(mark,node('span',!known?unknown:enabled?on:off));
    toggle.addEventListener('click',()=>{if(!toggle.disabled&&settings&&parent.contains(toggle))return saveMode(settings.controlled_enabled?'manual':'controlled');});
    controlRow.append(controlLabel,toggle);rows.append(controlRow);
    for(const [name,value] of [[tr('الفوترة اليدوية للمواعيد الأخرى','Manual billing for other appointments'),true],[tr('التأكيد بدون فاتورة','Confirm without invoice'),true],[tr('الفوترة التلقائية العامة','General automatic invoicing'),settings?.automatic_enabled===true]])rows.append(stateRow(name,!known?unknown:value?on:off,!known?'unknown':value?'on':'off'));
    parent.append(rows,node('p',tr('مفتاح التكامل يغيّر وضع التشغيل بعد تأكيد الحفظ. إيقافه يعيد التشغيل اليدوي، ويمكن اختيار المحاكاة أدناه. بقية البنود تعرض الحالة فقط.','The integration switch changes the operating mode after confirmation. Turning it off returns to Manual; select Simulation below. Other rows display status only.'),'df-status-note'));
  }
  function renderReadiness(){
    const parent=$('daftraReadinessSummary');if(!parent)return;
    parent.replaceChildren();
    const allowed=active&&can('view')&&window.CustomerAuth?.getState?.()?.profile?.role==='super_admin';
    parent.hidden=!allowed;if(!allowed)return;
    parent.append(node('h4',tr('الجاهزية الفنية والمالية','Technical and financial readiness')));
    parent.append(node('p',readinessBusy?tr('جارٍ قراءة الجاهزية…','Reading readiness…'):!readiness?tr('تعذر التحقق من الجاهزية الحالية؛ لا تعتمد على هذه الشاشة للسماح بالإصدار.','Current readiness unavailable; do not rely on this screen to authorize dispatch.'):tr('تُفحص أهلية الموعد وصلاحياته عند كل إصدار.','Appointment eligibility and permissions are checked at each issue.'),'df-status-note'));
    if(!readiness||!settings)return;
    const metrics=node('div',undefined,'df-readiness-metrics');
    const rows=[[tr('نطاقات الخدمات المؤهلة','Scoped service contracts'),readiness.scopedContracts],[tr('طلبات الإصدار المعلقة','Pending issue requests'),readiness.pendingIssues],[tr('المواعيد بانتظار التأكيد','Appointments pending confirmation'),readiness.pendingAppointments],[tr('طلبات الإصدار المكتملة','Completed issue requests'),readiness.completedIssues]];
    for(const [label,value] of rows){const m=node('div',undefined,'df-metric');m.append(node('span',label),node('strong',String(value)));metrics.append(m);}parent.append(metrics);
    const status=node('div',undefined,'df-status-list');
    const blocks=new Set(readiness.blockers);
    status.append(stateRow(tr('دليل صلاحيات دفترة (وقت القراءة)','Daftra permission evidence (at read time)'),settings.coverage_fresh?tr('حديث','Fresh'):tr('يحتاج تحديثًا','Refresh required'),settings.coverage_fresh?'on':'warn'));
    status.append(stateRow(tr('مسار الإرسال المالي','Financial dispatch path'),blocks.has('DISPATCH_RUNTIME_NOT_VERIFIED')?tr('منشور؛ اختبار فعلي معلق','Deployed; live test pending'):tr('لا يوجد مانع مسجل','No recorded blocker'),blocks.has('DISPATCH_RUNTIME_NOT_VERIFIED')?'warn':'unknown'));
    status.append(stateRow(tr('الإغلاق المالي العام','General financial finalization'),blocks.has('GENERAL_FINALIZATION_NOT_VERIFIED')?tr('اختبار فعلي معلق','Live test pending'):tr('لا يوجد مانع مسجل','No recorded blocker'),blocks.has('GENERAL_FINALIZATION_NOT_VERIFIED')?'warn':'unknown'));
    status.append(stateRow(tr('التكامل المتحكم فيه','Controlled live'),settings.controlled_enabled?tr('مفعّل','Enabled'):tr('غير مفعل','Disabled'),settings.controlled_enabled?'on':'off'));
    status.append(stateRow(tr('التشغيل التلقائي العام','General automatic mode'),settings.automatic_enabled?tr('مفعّل','Enabled'):tr('غير مفعل','Disabled'),settings.automatic_enabled?'on':'off'));
    for(const k of blocks){if(!['DISPATCH_RUNTIME_NOT_VERIFIED','GENERAL_FINALIZATION_NOT_VERIFIED','LIVE_ACTIVATION_LOCKED'].includes(k))status.append(stateRow(tr('مانع إضافي من الخادم','Additional server blocker'),tr('تحتاج مراجعة','Review required'),'warn'));}
    parent.append(status);
    parent.append(node('p',settings.coverage_fresh?tr('النتيجة حديثة وقت آخر قراءة فقط. يعيد الخادم الفحص قبل الإرسال.','Evidence was fresh at the last read only. The server rechecks before dispatch.'):tr('يلزم تحديث الدليل الإداري المستقل قبل الإصدار. زر تحديث الحالة يقرأ البيانات فقط ولا يجدد الدليل.','Refresh independent administrator evidence before dispatch. Refresh status reads data only; it does not renew evidence.'),'df-status-note'));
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
    const effective=$('daftraEffectiveMode');if(effective){effective.textContent=mode==='unknown'?t('unknown'):mode==='controlled'?modeLabel(mode):t('manual');}
    const warning=$('daftraControlledWarning');if(warning)warning.textContent=mode==='unknown'?tr('حالة التشغيل غير معروفة؛ أعد قراءة الإعدادات.','Operating mode unknown; refresh settings.'):mode==='controlled'?tr('التكامل متاح للمواعيد المؤهلة فقط بعد موافقتك. الفوترة التلقائية العامة غير مفعلة.','Integration is available for eligible appointments only after explicit approval. Automatic mode is disabled.'):tr('الإصدار الفعلي مغلق؛ يستمر المسار اليدوي.','Live dispatch is locked; manual billing continues.');
    const help=$('daftraControlledHelp');if(help)help.textContent=tr('الفوترة اليدوية متاحة للمواعيد الأخرى.','Manual billing remains available for other appointments.');
    const unknown=$('daftraUnknownOption');if(unknown)unknown.textContent=t('unknown');
    select.value = allowed && settings ? settings.selected_mode : '';
    select.disabled = !edit || !settings || busy || !!confirmation;
    save.hidden = !edit;
    save.disabled = !edit || !settings || busy || !!confirmation || select.value===settings.selected_mode;
    refresh.disabled = !allowed || busy;
    status(message);renderOverview();renderReadiness();
  }
  function invalidate() { finishConfirmation(false); sequence++; settings = null; readiness = null; readinessBusy = false; busy = false; message = ''; render(); }
  function valid(data) {
    return data && ['manual','simulation'].includes(data.requested_mode) && MODES.has(data.selected_mode) && typeof data.controlled_enabled==='boolean' && data.controlled_enabled===(data.selected_mode==='controlled') && (data.controlled_enabled?data.requested_mode==='manual':data.selected_mode===data.requested_mode) && data.effective_mode==='manual' && data.live_ready===false && data.automatic_enabled===false && typeof data.coverage_fresh==='boolean' && Number.isSafeInteger(data.controlled_generation) && data.controlled_generation>=0 && Number.isSafeInteger(data.revision) && data.revision>=0;
  }
  function current(seq, user) { return active && seq === sequence && user === identity() && can('view'); }
  async function reload() {
    if (!active || !can('view') || busy || confirmation) return;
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
  function finishConfirmation(value){
    const pending=confirmation;confirmation=null;
    const dialog=$('daftraModeConfirmDialog');
    if(dialog?.open)dialog.close();
    if(pending)pending.resolve(value);
  }
  function confirmMode(mode){
    const dialog=$('daftraModeConfirmDialog');
    if(!dialog||typeof dialog.showModal!=='function'||confirmation)return Promise.resolve(false);
    $('daftraModeConfirmTitle').textContent=tr('تأكيد تغيير وضع التشغيل','Confirm operating mode change');
    $('daftraModeConfirmText').textContent=tr('سيتم حفظ وضع التشغيل التالي دون إرسال أي فاتورة إلى دفترة.','The following operating mode will be saved without sending any invoice to Daftra.');
    $('daftraModeConfirmValue').textContent=modeLabel(mode);
    $('daftraModeConfirmCancel').textContent=tr('إلغاء','Cancel');
    $('daftraModeConfirmApply').textContent=tr('تأكيد الحفظ','Confirm save');
    return new Promise(resolve=>{
      confirmation={resolve,mode};
      try{dialog.showModal();$('daftraModeConfirmCancel').focus();}catch{finishConfirmation(false);}
    });
  }
  async function rereadAfterSave(seq,user,mode,expected,generation){
    const {data,error}=await window.customerSupabase.rpc('daftra_p0916_get_mode');
    if(!current(seq,user))return;
    if(error||!valid(data))throw Error('unverified');
    settings=data;
    message=data.selected_mode===mode&&[expected,expected+1].includes(data.revision)&&data.controlled_generation===generation+1?'saveRecovered':'saveRejected';
    await readReadiness(seq,user);
  }
  async function save(event) {
    event?.preventDefault();
    return saveMode($('daftraModeSelect')?.value);
  }
  async function saveMode(mode) {
    if (!active || !can('view') || !can('edit') || window.CustomerAuth?.getState?.().offline || !settings || busy || confirmation || account !== identity()) return;
    if (!MODES.has(mode) || mode === settings.selected_mode || mode==='controlled'&&window.CustomerAuth?.getState?.()?.profile?.role!=='super_admin') return;
    const before=settings,requestSeq=sequence,user=identity();
    if(!await confirmMode(mode)){if(current(requestSeq,user))render();return;}
    if(!current(requestSeq,user)||!can('edit')||window.CustomerAuth?.getState?.()?.offline||busy||settings!==before||account!==identity()||mode==='controlled'&&window.CustomerAuth?.getState?.()?.profile?.role!=='super_admin')return;
    const expected = before.revision, generation=before.controlled_generation, seq = ++sequence;
    busy = true; readiness=null; readinessBusy=false; message = 'saving'; render();
    try {
      const {data, error} = await window.customerSupabase.rpc('daftra_p0916_save_mode', {p_mode: mode, p_expected_revision: expected,p_expected_generation:generation});
      if (!current(seq, user)) return;
      if (error) throw error;
      if (!valid(data) || data.selected_mode !== mode || ![expected,expected+1].includes(data.revision) || data.controlled_generation!==generation+1) throw new Error('invalid response');
      settings = data; message = 'saved'; await readReadiness(seq,user);
    } catch (error) {
      if (current(seq, user)) { settings=null;readiness=null;try{await rereadAfterSave(seq,user,mode,expected,generation);}catch{if(current(seq,user)){settings=null;readiness=null;message='saveUnverified';}} }
    } finally { if (current(seq, user)) { busy = false; render(); } }
  }
  // P09.27C: financial completion creates independent warehouse work. This
  // workspace reads verified invoice links only; it cannot post stock.
  const warehouseScreen='daftraInventory', warehouseLimit=50;
  const warehouseDetailCache=new Map(),warehouseWorkflowCache=new Map();let warehouseDetailBusy=null,warehouseDetailSerial=0,warehouseWorkflowBusy=false,warehouseWorkflowSerial=0;
  let warehouseActive=false,warehouseOwner=null,warehouseSeq=0,warehouseRows=null,warehouseBusy=false,warehouseOffset=0,warehouseError=false;
  const warehouseAuth=()=>window.CustomerAuth?.getState?.();
  const warehouseCan=()=>Boolean(identity()&&window.PermissionEngine?.can?.(warehouseScreen,'view')&&!warehouseAuth()?.offline);
  const warehouseCurrent=(seq,owner)=>warehouseActive&&warehouseSeq===seq&&warehouseOwner===owner&&identity()===owner&&warehouseCan();
  const warehouseClear=()=>{warehouseSeq++;warehouseDetailSerial++;warehouseWorkflowSerial++;warehouseDetailCache.clear();warehouseWorkflowCache.clear();warehouseDetailBusy=null;warehouseWorkflowBusy=false;warehouseRows=null;warehouseBusy=false;warehouseError=false;warehouseOffset=0;};
  const warehouseValidRow=r=>r&&typeof r.invoiceNumber==='string'&&/^[A-Za-z0-9/_-]{1,64}$/.test(r.invoiceNumber)&&typeof r.remoteInvoice==='string'&&/^[1-9][0-9]{0,14}$/.test(r.remoteInvoice)&&['2','3'].includes(r.storeId)&&['pending','review_required','posted_verified'].includes(r.dispatchState)&&Array.isArray(r.lines)&&r.lines.length>=1&&r.lines.length<=100&&r.lines.every(l=>l&&typeof l.name==='string'&&/^[1-9][0-9]{0,14}$/.test(l.productId)&&Number.isSafeInteger(l.quantity)&&l.quantity>0);
  const warehouseIssueId=x=>typeof x==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
  const warehouseDetailNumber=v=>v===null||typeof v==='number'&&Number.isFinite(v);
  function warehouseDetailValid(d,r){
    if(d?.code!=='P0927_WAREHOUSE_DETAIL'||d.writeAllowed!==false||d.writeAttempts!==0||!['review_required','posted_verified','posted_review','balance_unknown','insufficient_on_hand','pending_review'].includes(d.state))return false;
    if(d.issueId===undefined)return d.state==='review_required'&&d.balances===undefined;
    if(d.issueId!==r.issueId||d.remoteInvoice!==r.remoteInvoice||d.storeId!==r.storeId||!/^\d{1,15}$/.test(d.requisitionId??'')||!Array.isArray(d.balances)||d.balances.length>100)return false;
    const ids=new Set(r.lines.map(l=>l.productId));
    return d.balances.every(b=>ids.has(b.productId)&&Number.isSafeInteger(b.required)&&b.required>0&&warehouseDetailNumber(b.onHand)&&warehouseDetailNumber(b.shortage)&&Array.isArray(b.stores)&&b.stores.length===3&&new Set(b.stores.map(s=>s.storeId)).size===3&&b.stores.every(s=>['1','2','3'].includes(s.storeId)&&warehouseDetailNumber(s.onHand)&&warehouseDetailNumber(s.available)&&(s.pending===undefined||warehouseDetailNumber(s.pending))));
  }
  async function warehouseDetailLoad(r){
    if(!warehouseActive||!warehouseCan()||warehouseOwner!==identity()||warehouseBusy||warehouseDetailBusy||warehouseWorkflowBusy||!warehouseIssueId(r.issueId)||!warehouseRows?.includes(r))return;
    const seq=warehouseSeq,owner=warehouseOwner,serial=++warehouseDetailSerial;warehouseDetailBusy=r.issueId;warehouseDetailCache.delete(r.issueId);warehouseRender();
    try{const {data,error}=await window.customerSupabase.functions.invoke('daftra-execution',{body:{action:'warehouse_detail',issueId:r.issueId}});
      if(!warehouseCurrent(seq,owner)||serial!==warehouseDetailSerial)return;
      if(error||!warehouseDetailValid(data,r))throw Error('warehouse detail');
      warehouseDetailCache.set(r.issueId,{data,time:new Date().toISOString()});
    }catch{if(warehouseCurrent(seq,owner)&&serial===warehouseDetailSerial)warehouseDetailCache.set(r.issueId,{error:true});}
    finally{if(warehouseCurrent(seq,owner)&&serial===warehouseDetailSerial){warehouseDetailBusy=null;warehouseRender();}}
  }
  function warehouseDetailRender(card,r){
    if(!warehouseIssueId(r.issueId))return;
    const btn=node('button',warehouseDetailBusy===r.issueId?tr('جارٍ الفحص…','Checking…'):tr('فحص إذن الصرف والأرصدة','Check requisition and balances'),'secondary-btn');btn.type='button';btn.disabled=!!warehouseDetailBusy||warehouseWorkflowBusy;btn.addEventListener('click',()=>warehouseDetailLoad(r));card.append(btn);
    const result=warehouseDetailCache.get(r.issueId);if(!result)return;
    if(result.error){card.append(node('p',tr('تعذر الفحص؛ لم يتم تغيير الفاتورة أو المخزون.','Check failed; invoice and inventory were not changed.'),'daftra-settings-status'));return;}
    const d=result.data,states={review_required:tr('تحتاج مراجعة الإذن','Requisition requires review'),posted_verified:tr('الصرف والقيد مطابقان وقت القراءة','Dispatch and journal matched at read time'),posted_review:tr('الإذن معتمد؛ القيد يحتاج تحققًا','Requisition accepted; posting needs verification'),balance_unknown:tr('لم يتم الصرف — الرصيد غير مثبت','Not dispatched — balance unverified'),insufficient_on_hand:tr('لم يتم الصرف — عجز بالرصيد الفعلي','Not dispatched — on-hand shortage'),pending_review:tr('لم يتم الصرف — راجع الرصيد المتاح قبل الاعتماد','Not dispatched — verify available stock before approval')};
    card.append(stateRow(tr('نتيجة الفحص المباشر','Direct check'),states[d.state],d.state==='posted_verified'?'on':'warn'),node('p',tr('وقت القراءة: ','Read at: ')+new Date(result.time).toLocaleString('en-GB',{timeZone:'Asia/Riyadh'})));
    if(d.requisitionId)card.append(stateRow(tr('إذن دفترة الأصلي','Original Daftra requisition'),d.requisitionId,'unknown'));
    if(d.stockJournalId)card.append(stateRow(tr('قيد المخزون','Stock journal'),String(d.stockJournalId),'unknown'));
    const stores={'1':tr('الرئيسي','Main'),'2':'VAN A','3':'VAN B'},fmt=x=>x===null?tr('غير مثبت','Unverified'):String(x);
    for(const b of d.balances||[]){const item=node('div',undefined,'daftra-foundation-card');
      item.append(node('h4',r.lines.find(x=>x.productId===b.productId)?.name||b.productId),stateRow(tr('الكمية المطلوبة','Required'),String(b.required),'unknown'),stateRow(tr('العجز من الرصيد الفعلي','On-hand shortage'),fmt(b.shortage),b.shortage>0?'warn':'unknown'));
      for(const s of b.stores){item.append(stateRow(stores[s.storeId]+' — '+tr('فعلي','On hand'),fmt(s.onHand),'unknown'),stateRow(stores[s.storeId]+' — '+tr('معلق','Pending'),fmt(s.pending??null),'unknown'),stateRow(stores[s.storeId]+' — '+tr('متاح','Available'),fmt(s.available),s.available!==null&&s.available<0?'warn':'unknown'));}
      if(b.stores.some(s=>s.available===null))item.append(node('p',tr('المتاح بعد الحجوزات غير مثبت؛ لا يُعتمد تحويل أو صرف من هذه الأرقام وحدها.','Available after reservations is unverified; these figures alone cannot authorize transfer or dispatch.')));card.append(item);
    }
  }
  const warehousePermit=(screen,action)=>window.PermissionEngine?.can?.(screen,'view')===true&&window.PermissionEngine?.can?.(screen,action)===true;
  const warehouseActionAllowed=action=>warehouseCan()&&(action==='warehouse_workflow'||(['warehouse_request_transfer','warehouse_request_dispatch'].includes(action)?warehousePermit('daftraStockRequest','add'):['warehouse_approve_action','warehouse_cancel_action','warehouse_create_transfer'].includes(action)?warehousePermit('daftraStockApprove','edit'):['warehouse_verify_transfer','warehouse_verify_dispatch'].includes(action)?warehousePermit('daftraStockReceive','edit'):false));
  const warehouseEdit=()=>['warehouse_request_dispatch','warehouse_approve_action','warehouse_verify_dispatch'].some(warehouseActionAllowed);
  const warehouseActionValid=(a,r)=>a&&warehouseIssueId(a.id)&&['transfer','dispatch'].includes(a.kind)&&['requested','approved','verified','cancelled'].includes(a.state)&&a.plan?.destinationStore===r.storeId&&/^\d{1,15}$/.test(a.plan.requisitionId??'')&&(a.kind==='dispatch'||(['1','2','3'].includes(a.plan.sourceStore)&&a.plan.sourceStore!==r.storeId&&a.reference==='PETATOE-TRANSFER-'+a.id&&Array.isArray(a.plan.lines)&&a.plan.lines.length>=1&&a.plan.lines.length<=100&&a.plan.lines.every(l=>r.lines.some(x=>x.productId===l.productId&&l.quantity<=x.quantity)&&Number.isSafeInteger(l.quantity)&&l.quantity>0)));
  async function warehouseWorkflowRun(r,action,extra={}){
    if(!warehouseActive||!warehouseCan()||warehouseOwner!==identity()||warehouseBusy||warehouseDetailBusy||warehouseWorkflowBusy||!warehouseIssueId(r.issueId)||!warehouseRows?.includes(r)||!warehouseActionAllowed(action))return;
    const seq=warehouseSeq,owner=warehouseOwner,serial=++warehouseWorkflowSerial;warehouseWorkflowBusy=true;warehouseRender();
    const current=()=>warehouseCurrent(seq,owner)&&serial===warehouseWorkflowSerial&&warehouseActionAllowed(action);
    try{
      if(action==='warehouse_approve_action'||action==='warehouse_create_transfer'){
        const approve=window.DaftraInvoiceWorkspace?.confirm;
        const prompt=action==='warehouse_create_transfer'?tr('إنشاء إذن التحويل المعتمد في دفترة الآن؟ سيتم الإرسال مرة واحدة فقط بعد فحص الرصيد المتاح؛ عند غموض النتيجة لا تكرر العملية.','Create the approved transfer requisition in Daftra now? One submission only after available-stock checks; do not repeat an uncertain result.'):tr('اعتماد الخطة المحلية فقط؟ لا يعني الاعتماد تنفيذ حركة مخزنية.','Approve the local plan only? Approval is not a stock movement.');
        if(typeof approve!=='function'||!await approve(prompt)||!current())return;
      }
      const {data,error}=await window.customerSupabase.functions.invoke('daftra-execution',{body:{action,issueId:r.issueId,...extra}});
      if(!current())return;
      if(error||data?.code!=='P0927_WAREHOUSE_WORKFLOW'||data.remoteWriteAllowed!==false||!(data.writeAttempts===0||action==='warehouse_create_transfer'&&data.writeAttempts===1))throw Error('warehouse workflow');
      if(data.state==='review_required'){
        const prev=warehouseWorkflowCache.get(r.issueId);warehouseWorkflowCache.set(r.issueId,{data:prev?.data??null,error:true});return;
      }
      if(!['pending','posted_verified'].includes(data.state)||!Array.isArray(data.actions)||data.actions.length>100||!data.actions.every(a=>warehouseActionValid(a,r)))throw Error('warehouse workflow response');
      warehouseWorkflowCache.set(r.issueId,{data,error:false});
      if(data.state==='posted_verified'&&r.dispatchState!=='posted_verified'){warehouseWorkflowBusy=false;await warehouseLoad(warehouseOffset);return;}
      if(action==='warehouse_verify_transfer'||action==='warehouse_create_transfer'){warehouseDetailCache.delete(r.issueId);}
    }catch{if(current()){const prev=warehouseWorkflowCache.get(r.issueId);warehouseWorkflowCache.set(r.issueId,{data:prev?.data??null,error:true});}}
    finally{if(warehouseCurrent(seq,owner)&&serial===warehouseWorkflowSerial){warehouseWorkflowBusy=false;warehouseRender();}}
  }
  function warehouseWorkflowRender(card,r){
    if(!warehouseIssueId(r.issueId))return;
    const wrap=node('div',undefined,'daftra-settings-actions'),busy=warehouseWorkflowBusy||!!warehouseDetailBusy;
    const button=(label,action,extra={},disabled=false)=>{const b=node('button',label,'secondary-btn');b.type='button';b.hidden=!warehouseActionAllowed(action);b.disabled=busy||disabled||b.hidden;b.addEventListener('click',()=>warehouseWorkflowRun(r,action,extra));return b;};
    wrap.append(button(tr('إجراءات الصرف والتحويل','Dispatch and transfer workflow'),'warehouse_workflow'));card.append(wrap);
    const result=warehouseWorkflowCache.get(r.issueId);if(!result)return;
    if(result.error)card.append(node('p',tr('لم يكتمل الإجراء المحلي أو التحقق. أعد قراءة الحالة؛ لا تكرر أي حركة في دفترة.','Local action or verification did not complete. Refresh state; do not repeat a Daftra movement.'),'daftra-settings-status'));
    const data=result.data;if(!data)return;
    const active=data.actions.find(a=>['requested','approved'].includes(a.state));
    const d=warehouseDetailCache.get(r.issueId)?.data,edit=warehouseEdit();
    const states={requested:tr('بانتظار الموافقة المحلية','Awaiting local approval'),approved:tr('خطة معتمدة — بانتظار التنفيذ في دفترة','Approved plan — awaiting Daftra execution'),verified:tr('تم التحقق من الحركة والقيد','Movement and journal verified'),cancelled:tr('ملغى قبل الإرسال','Cancelled before submission')};
    const names={'1':tr('الرئيسي','Main'),'2':'VAN A','3':'VAN B'};
    card.append(node('p',tr('اعتماد الخطة لا ينفذ حركة. إنشاء إذن التحويل من بيتاتو متاح عند تحقق الرصيد والوحدات؛ تأكيد الإذن الأصلي في دفترة ثم التحقق هنا ما زال مطلوبًا.','Approval does not move stock. Transfer creation in PETATOE requires verified availability and units; original requisition confirmation in Daftra and subsequent verification are still required.'),'section-note'));
    if(active){
      const item=node('article',undefined,'daftra-foundation-card');item.append(node('h4',active.kind==='transfer'?tr('طلب تحويل مخزني','Transfer request'):tr('طلب اعتماد إذن الصرف الأصلي','Original dispatch request')),stateRow(tr('الحالة','Status'),states[active.state],'warn'),stateRow(tr('إذن الصرف الأصلي','Original requisition'),active.plan.requisitionId,'unknown'));
      if(active.kind==='transfer'){item.append(stateRow(tr('من مخزن','From'),names[active.plan.sourceStore],'unknown'),stateRow(tr('إلى مخزن','To'),names[active.plan.destinationStore],'unknown'));
        const list=node('ul');for(const l of active.plan.lines)list.append(node('li',(r.lines.find(x=>x.productId===l.productId)?.name||l.productId)+' × '+String(l.quantity)));item.append(list);}
      if(active.state==='requested'&&edit){item.append(button(tr('اعتماد الخطة المحلية','Approve local plan'),'warehouse_approve_action',{actionId:active.id}),button(tr('إلغاء الطلب قبل الاعتماد','Cancel unapproved request'),'warehouse_cancel_action',{actionId:active.id}));}
      if(active.state==='approved'){
        if(active.kind==='transfer'){
          const ref=node('p',tr('مرجع إذن التحويل: ','Transfer reference: ')+active.reference);item.append(ref);
          if(active.remoteClaim===true)item.append(node('p',tr('تم استهلاك محاولة الإرسال. ابحث عن المرجع في دفترة وتحقق من الإذن الأصلي؛ لا تنشئ تحويلًا ثانيًا ولا تعاود الإرسال حتى لو لم تظهر نتيجة.','Submission attempt consumed. Find this reference in Daftra and verify the original transfer; never create or resend a second transfer even if the outcome is unclear.'),'daftra-settings-status'));
          else if(edit)item.append(button(tr('إنشاء إذن التحويل في دفترة','Create transfer requisition in Daftra'),'warehouse_create_transfer',{actionId:active.id}),button(tr('إلغاء خطة تحويل لم تُرسل','Cancel unsent transfer plan'),'warehouse_cancel_action',{actionId:active.id}));
        }
        const link=node('a',tr('فتح حساب دفترة','Open Daftra account'),'secondary-btn');link.href='https://petatoecare.daftra.com/';link.target='_blank';link.rel='noopener noreferrer';item.append(link);
        if(edit)item.append(button(active.kind==='transfer'?tr('تحقق من التحويل والقيد','Verify transfer and journal'):tr('تحقق من الصرف والقيد','Verify dispatch and journal'),active.kind==='transfer'?'warehouse_verify_transfer':'warehouse_verify_dispatch',active.kind==='transfer'?{actionId:active.id}:{}));
      }card.append(item);
    }else if(data.state!=='posted_verified'&&edit){
      if(d?.state==='insufficient_on_hand'){
        for(const source of ['1','2','3'].filter(s=>s!==r.storeId&&d.balances.some(b=>{const row=b.stores.find(x=>x.storeId===s),n=Number.isFinite(row?.available)?Math.min(row.onHand,row.available):row?.onHand;return b.shortage>0&&Number.isFinite(n)&&n>=1;}))){
          card.append(button(tr('طلب تحويل من ','Request transfer from ')+names[source],'warehouse_request_transfer',{sourceStore:source}));
        }
      }else if(d?.state==='pending_review')card.append(button(tr('طلب اعتماد إذن الصرف الأصلي','Request original requisition approval'),'warehouse_request_dispatch'));
      else card.append(node('p',tr('أعد فحص الإذن والأرصدة لتحديد الإجراء المناسب.','Check the requisition and balances again before choosing an action.')));
      card.append(button(tr('تحقق من صرف تم في دفترة','Verify dispatch already done in Daftra'),'warehouse_verify_dispatch'));
    }
    const history=data.actions.filter(a=>['verified','cancelled'].includes(a.state));if(history.length){const list=node('ul');for(const a of history)list.append(node('li',(a.kind==='transfer'?tr('تحويل','Transfer'):tr('صرف','Dispatch'))+' — '+states[a.state]+(a.remoteRequisition?' — '+a.remoteRequisition:'')));card.append(list);}
  }
  function warehouseRender(){
    const host=$('daftraInventoryWorkspace');if(!host)return;
    host.replaceChildren();host.hidden=!warehouseActive||warehouseOwner!==identity()||!warehouseCan();if(host.hidden)return;
    const title=node('h4',tr('الفواتير والصرف المخزني','Invoice warehouse dispatch'));
    const actions=node('div',undefined,'daftra-settings-actions');
    const button=(label,fn,disabled=false)=>{const b=node('button',label,'secondary-btn');b.type='button';b.disabled=disabled;b.addEventListener('click',fn);return b;};
    actions.append(button(tr('تحديث','Refresh'),()=>warehouseLoad(warehouseOffset),warehouseBusy));
    host.append(title,node('p',tr('إصدار الفاتورة مستقل عن الصرف. تظهر هنا الفواتير المرتبطة التي تحتوي أصنافًا مخزنية فقط. حالة القائمة كما رُصدت عند الربط؛ استخدم فحص إذن الصرف والأرصدة لقراءة دفترة مباشرة.','Invoicing is independent of warehouse dispatch. Only linked invoices containing stock items appear here. The list shows status observed at linking; check requisition and balances to read Daftra directly.'),'section-note'),actions);
    const status=node('p',warehouseBusy?tr('جارٍ تحميل الفواتير…','Loading invoices…'):warehouseError?tr('تعذر قراءة الفواتير. أعد المحاولة.','Could not read invoices. Try again.'):warehouseRows?.length===0?tr('لا توجد فواتير مخزنية مرتبطة في هذه الصفحة.','No linked stock invoices on this page.'):tr('طلبات واعتمادات محلية، إنشاء تحويل مشروط والتحقق من دفترة؛ التأكيد المباشر للإذن غير مفعّل.','Local requests, approvals, conditional transfer creation and Daftra verification; direct confirmation disabled.'),'daftra-settings-status');status.setAttribute('role','status');host.append(status);
    if(warehouseBusy||warehouseError||!warehouseRows)return;
    const grid=node('div',undefined,'daftra-foundation-grid');
    const labels={pending:tr('لم يتم الصرف','Not dispatched'),review_required:tr('حالة الصرف تحتاج مراجعة','Dispatch needs review'),posted_verified:tr('تم الصرف — متحقق','Dispatched — verified')};
    for(const r of warehouseRows){
      const card=node('article',undefined,'daftra-foundation-card');
      card.append(node('h4',tr('فاتورة ','Invoice ')+r.invoiceNumber),stateRow(tr('حالة الصرف','Dispatch status'),labels[r.dispatchState],r.dispatchState==='posted_verified'?'on':'warn'),
        stateRow(tr('الموعد','Appointment'),String(r.requestNumber??'—'),'unknown'),
        stateRow(tr('تاريخ الفاتورة','Invoice date'),String(r.invoiceDate??'—'),'unknown'),
        stateRow(tr('السيارة / المخزن','Vehicle / store'),String(r.routeName??r.storeId),'unknown'));
      if(r.observedAt)card.append(node('p',tr('وقت الرصد: ','Observed: ')+new Date(r.observedAt).toLocaleString('en-GB',{timeZone:'Asia/Riyadh'})));
      const list=node('ul');for(const l of r.lines)list.append(node('li',l.name+' × '+String(l.quantity)));card.append(list);
      if(r.requisitionId)card.append(stateRow(tr('إذن الصرف','Requisition'),String(r.requisitionId),'unknown'));
      if(r.stockJournalId)card.append(stateRow(tr('قيد المخزون','Stock journal'),String(r.stockJournalId),'unknown'));
      warehouseDetailRender(card,r);
      warehouseWorkflowRender(card,r);
      grid.append(card);
    }
    host.append(grid);
    const paging=node('div',undefined,'daftra-settings-actions');
    paging.append(button(tr('السابق','Previous'),()=>warehouseLoad(Math.max(0,warehouseOffset-warehouseLimit)),warehouseOffset===0),button(tr('التالي','Next'),()=>warehouseLoad(warehouseOffset+warehouseLimit),warehouseRows.length<warehouseLimit||warehouseOffset>=100000));host.append(paging);
  }
  async function warehouseLoad(offset=0){
    if(!warehouseActive||!warehouseCan()||warehouseOwner!==identity()||warehouseBusy)return;
    const seq=++warehouseSeq,owner=warehouseOwner;warehouseDetailSerial++;warehouseWorkflowSerial++;warehouseDetailCache.clear();warehouseWorkflowCache.clear();warehouseDetailBusy=null;warehouseWorkflowBusy=false;warehouseRows=null;warehouseError=false;warehouseBusy=true;warehouseOffset=offset;warehouseRender();
    try{const {data,error}=await window.customerSupabase.rpc('daftra_p0927_inventory_workspace',{p_limit:warehouseLimit,p_offset:offset});
      if(!warehouseCurrent(seq,owner))return;
      if(error||data?.code!=='P0927_INVENTORY_WORKSPACE'||data.writeAllowed!==false||data.limit!==warehouseLimit||data.offset!==offset||!Array.isArray(data.rows)||data.rows.length>warehouseLimit||!data.rows.every(warehouseValidRow))throw Error('warehouse read');
      warehouseRows=data.rows;
    }catch{if(warehouseCurrent(seq,owner))warehouseError=true;}
    finally{if(warehouseCurrent(seq,owner)){warehouseBusy=false;warehouseRender();}}
  }
  function warehouseOnView(name){
    warehouseActive=name===warehouseScreen;warehouseOwner=identity();warehouseClear();warehouseRender();if(warehouseActive&&warehouseCan())return warehouseLoad(0);
  }
  function onViewChanged(name) {
    try { window.PetatoeExecutiveUI?.onViewChanged?.(name); } catch (_) { /* BI must not interrupt existing integration views. */ }
    try { window.PetatoeReconciliationUI?.onViewChanged?.(name); } catch (_) { /* preserve integration controls */ }
    warehouseOnView(name);
    window.DaftraEngineUI?.onViewChanged?.(name);
    window.DaftraReadSyncUI?.onViewChanged?.(name);
    active = name === SCREEN;
    account = identity();
    invalidate();
    if (active) reload();
  }
  function bind() {
    $('daftraModeForm')?.addEventListener('submit', save);
    $('daftraModeConfirmCancel')?.addEventListener('click',()=>finishConfirmation(false));
    $('daftraModeConfirmApply')?.addEventListener('click',()=>finishConfirmation(true));
    $('daftraModeConfirmDialog')?.addEventListener('cancel',e=>{e.preventDefault();finishConfirmation(false);});
    $('daftraModeConfirmDialog')?.addEventListener('close',()=>{if(confirmation&&!$('daftraModeConfirmDialog')?.open)finishConfirmation(false);});
    $('daftraModeSelect')?.addEventListener('change',()=>{const select=$('daftraModeSelect'),save=$('daftraModeSave');if(save)save.disabled=!active||!can('view')||!can('edit')||!settings||busy||window.CustomerAuth?.getState?.()?.offline||!MODES.has(select?.value)||select.value===settings.selected_mode;});
    $('daftraModeRefresh')?.addEventListener('click', reload);
    window.addEventListener('petatoe-language-changed', () => { if (active) {render();} if(warehouseActive)warehouseRender(); });
    window.addEventListener('customer-auth-ready', () => { if (active) onViewChanged(SCREEN); else if(warehouseActive)warehouseOnView(warehouseScreen); });
    window.addEventListener('offline',()=>{if(warehouseActive){warehouseClear();warehouseRender();}});
    window.addEventListener('online',()=>{if(warehouseActive)warehouseOnView(warehouseScreen);});
    window.addEventListener('kyum-navigation-permissions-applied', () => {
      if(warehouseActive){if(warehouseOwner!==identity()||!warehouseCan())warehouseOnView(warehouseScreen);else if(!warehouseBusy&&warehouseRows===null)warehouseLoad(warehouseOffset);else warehouseRender();}
      if (!active) return;
      if (account !== identity()) { account = identity(); invalidate(); }
      if (!can('view')) invalidate(); else if (!busy) render();
    });
  }
  bind();
  window.DaftraFoundationUI = Object.freeze({onViewChanged});
})();
