(() => {
 'use strict';
 const screen='daftraIssueInvoice', root=()=>document.getElementById('daftraInvoiceWorkspace');
 const profile=()=>window.CustomerAuth?.getState?.()?.profile, actor=()=>profile()?.id||null;
 const can=()=>Boolean(actor()&&profile()?.role==='super_admin'&&window.PermissionEngine?.can?.(screen,'view')&&window.PermissionEngine?.can?.('installationCompletion','view'));
 const online=()=>navigator.onLine!==false&&!window.CustomerAuth?.getState?.()?.offline;
 const words={title:['إنشاء فواتير دفترة','Daftra Invoice Creation'],notice:['الإصدار المالي مغلق. طلبات الإصدار المحفوظة منفصلة عن معاينة المواعيد غير المؤكدة. لا يتم إنشاء أي فاتورة أو تعديل موعد من هذه الشاشة حاليًا.','Financial dispatch is locked. Saved issue requests are separate from unconfirmed appointment previews. This screen does not issue invoices or change appointments.'],refresh:['تحديث','Refresh'],queue:['طلبات الإصدار المحفوظة','Saved issue requests'],preview:['معاينة قبل التأكيد','Before-confirmation preview'],emptyQueue:['لا توجد طلبات إصدار محفوظة. المواعيد القديمة لا تُدرج تلقائيًا.','No saved issue requests. Historical appointments are not automatically queued.'],emptyPreview:['لا توجد مجموعات متاحة للمعاينة.','No groups available for preview.'],search:['بحث برقم الطلب أو اسم العميل','Search request number or customer'],loading:['جارٍ التحميل…','Loading…'],failed:['تعذر تحميل البيانات. تحقق من تركيب SQL والصلاحيات والاتصال.','Unable to load. Check SQL installation, permissions and connectivity.'],offline:['الاتصال مطلوب؛ لم يتم حفظ بيانات مالية محليًا.','Online connection required; financial data is not cached locally.'],denied:['المراجعة الحالية متاحة لمدير النظام المصرح له فقط.','Current review is limited to authorized system administrators.'],manual:['وضع يدوي / محاكاة — الإصدار مغلق','Manual / simulation — dispatch locked'],request:['رقم الطلب','Request no.'],customer:['العميل','Customer'],date:['تاريخ التنفيذ','Execution date'],visits:['عدد الزيارات','Visits'],gross:['الإجمالي المعتمد محليًا','Locally confirmed gross'],net:['الصافي المحفوظ','Stored net'],status:['الحالة','Status'],waiting:['بانتظار الإصدار — غير معتمد ماليًا','Awaiting issue — not financially approved'],pending:['معاينة فقط — الكميات غير معتمدة','Preview only — quantities not final'],line:['الخدمة','Service'],qty:['الكمية','Quantity'],price:['سعر الوحدة المحفوظ','Stored unit price'],limit:['أول 50 سجلًا لكل قائمة؛ البحث داخل النتائج المعروضة فقط.','First 50 records per list; search covers displayed results only.'],locked:['الإصدار غير متاح','Issue unavailable']};
 Object.assign(words,{reviewIssue:['مراجعة تفاصيل الإصدار','Review issue details'],reviewTitle:['مراجعة طلب إصدار الفاتورة','Invoice issue request review'],reviewHold:['هذه نافذة مراجعة فقط. إصدار الفاتورة والتحصيل غير متاحين حتى اعتماد التنفيذ المالي.','Review only. Invoice and payment dispatch remain unavailable until financial execution is approved.'],vat:['فرق الضريبة المحفوظ','Stored VAT difference'],close:['إغلاق','Close'],currency:['ريال سعودي','SAR']});
 Object.assign(words,{
  execution:['حالة الإصدار','Issue status'],receipt:['التحصيل المسجل','Recorded receipts'],
  link:['ربط العميل','Customer link'],linked:['مرتبط محليًا','Local link found'],missing:['يحتاج مراجعة','Review needed'],
  none:['لا يوجد حجز مطابق','No matching reservation'],reserved:['محجوز','Reserved'],
  sent_unknown:['نتيجة الإرسال غير مؤكدة. راجع دفترة قبل أي إجراء','Uncertain delivery. Reconcile first'],
  hold:['معلّق للمراجعة','On hold'],remote_verified:['تم التحقق في دفترة. الإغلاق المحلي معلق','Verified remotely. Local closure pending'],
  complete:['مكتمل','Complete'],expired:['تاريخ التنفيذ مختلف عن اليوم','Execution date differs from today']
 });
 Object.assign(words,{
  probe:['اختبار اتصال دفترة للطلب','Test Daftra connection for this request'],
  probing:['جارٍ التحقق من دفترة…','Checking Daftra…'],
  noProbe:['تعذّر إكمال الفحص. الإصدار مغلق.','Check incomplete. Issuing is locked.'],
  readOK:['تمت قراءة موارد دفترة. الإصدار المالي مغلق.','Daftra resources read. Financial dispatch remains locked.'],
  clientCheck:['مراجعة العميل','Customer review'],duplicateCheck:['مراجعة التكرار','Duplicate review']
 });
 Object.assign(words,{
  completed:['الفواتير المكتملة','Completed invoices'],emptyCompleted:['لا توجد فواتير مكتملة مرتبطة بحسابك.','No completed invoices are linked to your account.'],
  audit:['التحقق من الفاتورة والتحصيل والقيود','Audit invoice, payment and journals'],recover:['مراجعة نتيجة إرسال غير مؤكدة','Review uncertain delivery'],planPreview:['معاينة الخطة المالية','Preview financial plan'],issueStatus:['حالة طلب الإصدار','Issue request status'],
  checking:['جارٍ التحقق…','Checking…'],held:['توقف الفحص الآمن. لا توجد صلاحية للإرسال.','Safe review stopped. Dispatch is not authorized.'],
  statusOK:['تمت قراءة الحالة من الخادم','Server status read'],planOK:['مطابقة شكل الخطة المالية — لم يتم إرسال فاتورة','Financial plan shape matched — no invoice sent'],
  auditOK:['نتيجة فحص المستندات موضحة أدناه. اعتماد الترحيل المالي النهائي غير متاح بعد.','Document review results are shown below. Final financial posting approval is not yet available.'],
  recoveryOK:['تمت قراءة نتيجة الاسترداد للمراجعة فقط. لا تعاود الإصدار.','Recovery review read only. Do not reissue.'],
  invoiceMatch:['مطابقة الفاتورة','Invoice match'],paymentMatch:['مطابقة التحصيل','Payment match'],electronicMatch:['حالة الفاتورة الإلكترونية','Electronic invoice status'],journalMatch:['مبالغ القيود المحاسبية','Journal arithmetic'],taxDetail:['تفاصيل الضريبة المستقلة','Independent tax detail'],accountMatch:['مطابقة الحسابات','Account mapping'],linkedMatch:['التغطية المستمرة للمستندات المرتبطة','Ongoing linked-document coverage'],linkedHistorical:['مطابقة المستندات مع سجل الإدارة الموثق','Historical admin baseline match'],branchRefunds:['مرتجعات الفرع المطابقة','Branch refund records'],branchCredits:['إشعارات الفرع الدائنة المطابقة','Branch credit-note records'],invoiceList:['قائمة الفواتير المستقلة','Independent invoice list'],paymentList:['قائمة التحصيل المستقلة','Independent payment list'],journalList:['القيود المرتبطة بالمستندات','Journal headers by source'],localLink:['ربط الفاتورة داخل بيتاتو','PETATOE local invoice link'],referenceMatch:['مطابقة المرجع عبر سجل العميل','Reference match in client history'],accountJournal:['مطابقة الحسابات مع القيود','Accounts matched to journal entries'],accountDetail:['مطابقة هوية الحسابات المستخدمة في القيود','Posted account identity match'],linkedVisible:['اكتمال الصفحات المرئية للمرتجعات','Visible refund/credit pages complete'],linkedCandidates:['مستندات مرتبطة محتملة','Possible linked documents'],
  pass:['مطابق','Matched'],notVerified:['غير مثبت','Not verified'],ownOnly:['التحقق العام متاح لصاحب طلب الإصدار المصرح له فقط.','General review is available only to the authorized issue owner.'],
  controlledNotice:['الإصدار يخضع لفحوصات الخادم. لا تعاود إرسال طلب غير مؤكد.','Dispatch is server-validated. Never resend an uncertain request.'],issueNow:['إصدار فاتورة دفترة','Issue Daftra invoice'],resumeNow:['استكمال الربط المحلي دون إعادة إرسال','Complete local link without resending'],writeConfirm:['تأكيد تنفيذ العملية المالية المحددة؟','Confirm the selected financial operation?'],readOnlyNotice:['هذه الأدوات للقراءة فقط. الإصدار الفعلي والإغلاق المالي مغلقان من الخادم.','These tools are read only. Financial dispatch and finalization are server-locked.']
 });
 const uuid=v=>typeof v==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(v);
 const state=r=>['none','reserved','sent_unknown','hold','remote_verified','complete'].includes(r.executionState)?t(r.executionState):t('missing');
 const t=k=>words[k]?.[document.documentElement.lang?.startsWith('en')?1:0]||k;
 let active=false,owner=null,seq=0,model=null,busy=false,failed=false,tab='queue',query='',reviewDialog=null;
 const el=(tag,text,cls)=>{const n=document.createElement(tag);if(text!==undefined)n.textContent=String(text??'—');if(cls)n.className=cls;return n;};
 const safeRow=(r,kind)=>r&&typeof r.requestNumber==='string'&&typeof r.customerName==='string'&&Number.isInteger(r.visitCount)&&r.visitCount>0&&typeof r.executionDate==='string'&&Array.isArray(r.lines)&&r.lines.length<=100&&r.lines.every(l=>typeof l.name==='string'&&(l.quantity===null||typeof l.quantity==='number')&&typeof l.unitPrice==='number')&&(kind==='preview'?r.status==='preview_only':r.status===(kind==='completed'?'complete':'awaiting_issue')&&Number.isFinite(r.gross)&&Number.isFinite(r.net)&&(kind!=='completed'||uuid(r.issueId)&&typeof r.verifiedNumber==='string')&&(r.issueId===undefined||uuid(r.issueId))&&(r.controlledLive===undefined||typeof r.controlledLive==='boolean'));
 const valid=d=>d?.code==='P0914_INVOICE_WORKSPACE'&&['manual','simulation','live'].includes(d.mode)&&Number.isSafeInteger(d.revision)&&d.dispatchAllowed===false&&Array.isArray(d.queue)&&d.queue.length<=50&&d.queue.every(r=>safeRow(r,'queue'))&&Array.isArray(d.preview)&&d.preview.length<=50&&d.preview.every(r=>safeRow(r,'preview'))&&Array.isArray(d.completed)&&d.completed.length<=50&&d.completed.every(r=>safeRow(r,'completed'));
 const current=(id,n)=>active&&owner===id&&id===actor()&&seq===n&&can()&&online();
 function closeReview(){const d=reviewDialog;reviewDialog=null;if(d?.open)d.close();d?.remove();}
 function clear(){closeReview();++seq;model=null;busy=false;failed=false;query='';tab='queue';}
 function detail(parent,key,value){const wrap=el('div');wrap.append(el('dt',t(key)),el('dd',value));parent.append(wrap);}
 function openReview(r,trigger){
  if(!active||owner!==actor()||!can()||!online()||busy||!(model?.queue.includes(r)||model?.completed.includes(r)))return;
  closeReview();const host=root();if(!host)return;
  const d=el('dialog',undefined,'diw-review-dialog');if(typeof d.showModal!=='function')return;
  d.setAttribute('aria-labelledby','diwReviewTitle');d.setAttribute('aria-describedby','diwReviewNotice');
  const title=el('h3',t('reviewTitle'));title.id='diwReviewTitle';
  const notice=el('p',r.status==='awaiting_issue'&&(model.mode==='live'||r.controlledLive===true||['sent_unknown','hold','remote_verified'].includes(r.executionState))?t('controlledNotice'):t('readOnlyNotice'),'daftra-foundation-warning');notice.id='diwReviewNotice';
  const details=el('dl',undefined,'diw-details');
  detail(details,'request',r.requestNumber);detail(details,'customer',r.customerName);detail(details,'date',r.executionDate);detail(details,'visits',r.visitCount);detail(details,'net',r.net.toFixed(2)+' '+t('currency'));detail(details,'vat',((Math.round(r.gross*100)-Math.round(r.net*100))/100).toFixed(2)+' '+t('currency'));detail(details,'gross',r.gross.toFixed(2)+' '+t('currency'));detail(details,'execution',state(r));
  if(r.verifiedNumber)detail(details,'complete',r.verifiedNumber);
  if(r.sameDay===false&&r.executionState==='none')notice.textContent+=' '+t('expired');
  const actions=el('div',undefined,'diw-review-actions'),result=el('div',undefined,'diw-audit-result');result.setAttribute('role','status');result.setAttribute('aria-live','polite');
  const close=el('button',t('close'),'secondary-btn');close.type='button';close.autofocus=true;close.addEventListener('click',closeReview);
  const locked=el('button',t('locked'),'secondary-btn');locked.type='button';locked.disabled=true;
  const id=owner,n=seq,revision=model.revision,mode=model.mode;
  const validView=()=>current(id,n)&&reviewDialog===d&&d.open&&model?.revision===revision&&model.mode===mode;
  let pending=false;const controls=[];
  async function invoke(action,event){
   if(!event.isTrusted||pending||!validView()||!uuid(r.issueId))return;
   const financial=['issue','resume'].includes(action);if(financial&&!window.confirm(t('writeConfirm')))return;
   pending=true;controls.forEach(x=>x.disabled=true);result.replaceChildren(el('p',t('checking')));
   try{
    const {data,error}=await window.customerSupabase.functions.invoke('daftra-execution',{body:{action,issueId:r.issueId,revision}});
    if(!validView())return;
    let x=data;
    if(error&&error.context&&typeof error.context.json==='function'){try{x=await error.context.json();}catch{throw Error('response');}}
    if(!validView())return;
    if(financial){if(x?.buildTag!=='P0915_GENERAL_EXECUTION'||!Number.isSafeInteger(x.writeAttempts)||x.writeAttempts<0||x.writeAttempts>1||x.dispatchAllowed!==false||x.retryAllowed!==false)throw Error('unsafe execution');if(x.status==='COMPLETE'){await load();return;}const reason=typeof x.reason==='string'&&/^[A-Z0-9_]{1,90}$/.test(x.reason)?x.reason:'';result.replaceChildren(el('p',t('held')+' — '+reason));for(const button of controls)button.disabled=true;return;}
    if(!x||!['P0913_EXECUTION_PREVIEW_V2','P0913_REMOTE_AUDIT_V3'].includes(x.buildTag)||x.writeAttempts!==0||x.dispatchAllowed!==false||x.retryAllowed!==false||x.localConfirmationAllowed!==false)throw Error('unsafe response');
    if(x.mode!==undefined&&x.mode!==mode||x.revision!==undefined&&x.revision!==revision)throw Error('scope changed');
    if(x.status==='HOLD'||error&&x.status!=='REVIEW_REQUIRED'){
     const reason=typeof x.reason==='string'&&/^[A-Z0-9_]{1,90}$/.test(x.reason)?' — '+x.reason:'';
     result.replaceChildren(el('p',t('held')+reason));return;
    }
    const titles={status:'statusOK',preview:'planOK',audit:'auditOK',recover:'recoveryOK'};
    const expected={status:['READ_ONLY'],preview:['PREVIEW_ONLY','COMPLETE_READ_ONLY'],audit:['REVIEW_REQUIRED'],recover:['REVIEW_REQUIRED']};
    if(!expected[action].includes(x.status)||x.mode!==mode||x.revision!==revision)throw Error('response mismatch');
    result.replaceChildren(el('p',t(titles[action])));
    if(action==='status'&&['none','reserved','sent_unknown','hold','remote_verified','complete'].includes(x.ledgerState))result.append(el('p',t(x.ledgerState)));
    if(action==='preview'&&x.payloadShapeVerified===true&&x.totals?.currency==='SAR'){
     const money=v=>typeof v==='string'&&/^\d{1,12}\.\d{2}$/.test(v);
     if(!['net','vat','gross'].every(k=>money(x.totals[k])))throw Error('totals');
     const totals=el('dl',undefined,'diw-details');for(const k of ['net','vat','gross'])detail(totals,k,x.totals[k]+' '+t('currency'));result.append(totals);
    }
    if(action==='audit'||action==='recover'){
     const flags=action==='audit'?[['invoiceContentMatch','invoiceMatch'],['paymentContentMatch','paymentMatch'],['electronicStatusValid','electronicMatch'],['journalArithmeticMatch','journalMatch'],['invoiceListMatch','invoiceList'],['paymentListMatch','paymentList'],['journalHeaderMatch','journalList'],['localLinkVerified','localLink'],['taxDetailMatch','taxDetail'],['accountMappingVerified','accountMatch'],['accountJournalMatch','accountJournal'],['accountDetailMatch','accountDetail'],['referenceSearchMatch','referenceMatch'],['linkedVisibleComplete','linkedVisible'],['linkedHistoricalCoverageMatch','linkedHistorical'],['linkedDocumentsVerified','linkedMatch']]:[['contentMatch','invoiceMatch'],['paymentContentMatch','paymentMatch'],['zatcaVerified','electronicMatch'],['linkedDocumentsVerified','linkedMatch']];
     const list=el('dl',undefined,'diw-details');for(const [k,label] of flags)detail(list,label,t(x[k]===true?'pass':'notVerified'));if(action==='audit'&&x.linkedVisibleComplete===true&&Number.isSafeInteger(x.linkedCandidateCount)&&x.linkedCandidateCount>=0)detail(list,'linkedCandidates',x.linkedCandidateCount);result.append(list);
     if(action==='audit'&&x.linkedHistoricalCoverageMatch===true){const counts=el('dl',undefined,'diw-details');detail(counts,'branchRefunds',x.branchRefundCount);detail(counts,'branchCredits',x.branchCreditCount);result.append(counts);}
     if(action==='audit'&&typeof x.linkedCoverageReason==='string'&&/^[A-Z0-9_]{1,90}$/.test(x.linkedCoverageReason))result.append(el('p',x.linkedCoverageReason,'diw-audit-code'));
     if(action==='audit'&&typeof x.extendedReviewReason==='string'&&/^[A-Z0-9_]{1,90}$/.test(x.extendedReviewReason))result.append(el('p',x.extendedReviewReason,'diw-audit-code'));
     if(action==='audit'&&x.accountMappingVerified!==true&&typeof x.accountNativeReason==='string'&&/^[A-Z0-9_]{1,90}$/.test(x.accountNativeReason))result.append(el('p',x.accountNativeReason,'diw-audit-code'));
     if(typeof x.reason==='string'&&/^[A-Z0-9_]{1,90}$/.test(x.reason))result.append(el('p',x.reason,'diw-audit-code'));
    }
   }catch{if(validView())result.replaceChildren(el('p',t('held')));}
   finally{pending=false;if(validView()&&!financial)controls.forEach(x=>x.disabled=false);}
  }
  if(uuid(r.issueId)){
   const choices=[['status','issueStatus'],['preview','planPreview']];
   if(r.status==='awaiting_issue'&&(mode==='live'||r.controlledLive===true)&&['none','reserved'].includes(r.executionState))choices.push(['issue','issueNow']);
   if(r.status==='awaiting_issue'&&['sent_unknown','hold','remote_verified'].includes(r.executionState))choices.push(['resume','resumeNow']);
   if(['complete','remote_verified'].includes(r.executionState))choices.push(['audit','audit']);
   if(['sent_unknown','hold','remote_verified'].includes(r.executionState))choices.push(['recover','recover']);
   for(const [action,label] of choices){const button=el('button',t(label),'secondary-btn');button.type='button';button.addEventListener('click',event=>invoke(action,event));controls.push(button);actions.append(button);}
  }else result.append(el('p',t('ownOnly')));
  if(!uuid(r.issueId)||r.status!=='awaiting_issue'||mode!=='live'&&r.controlledLive!==true&&!['sent_unknown','hold','remote_verified'].includes(r.executionState))actions.append(locked);actions.append(close);d.append(title,notice,details,result,actions);
  d.addEventListener('close',()=>{if(reviewDialog===d)reviewDialog=null;d.remove();if(trigger?.isConnected&&can()&&online())trigger.focus();});
  host.append(d);reviewDialog=d;try{d.showModal();close.focus();}catch{closeReview();}
 }

 function record(r){const box=el('details',undefined,'daftra-foundation-card diw-record');box.append(el('summary',`${r.requestNumber} — ${r.customerName} — ${r.executionState?state(r):t(r.status==='preview_only'?'pending':'waiting')}`));const info=el('dl',undefined,'diw-details');detail(info,'date',r.executionDate);detail(info,'visits',r.visitCount);if(r.status!=='preview_only'){detail(info,'net',r.net.toFixed(2));detail(info,'gross',r.gross.toFixed(2));}if(r.executionState==='complete'&&r.verifiedNumber)detail(info,'complete',r.verifiedNumber);box.append(info);const table=el('table',undefined,'daftra-engine-table'),head=el('thead'),hr=el('tr');for(const k of ['line','qty','price'])hr.append(el('th',t(k)));head.append(hr);table.append(head);const body=el('tbody');for(const line of r.lines){const row=el('tr');for(const value of [line.name,line.quantity,line.unitPrice.toFixed(2)])row.append(el('td',value));body.append(row);}table.append(body);const scroll=el('div',undefined,'daftra-engine-table-wrap');scroll.append(table);box.append(scroll);if(r.status==='awaiting_issue'||r.status==='complete'){const review=el('button',t('reviewIssue'),'secondary-btn diw-review-trigger');review.type='button';review.addEventListener('click',()=>openReview(r,review));box.append(review);}return box;}
 function renderRows(host){host.replaceChildren();if(!model)return;const list=model[tab],q=query.trim().toLocaleLowerCase();const filtered=list.filter(r=>`${r.requestNumber} ${r.customerName}`.toLocaleLowerCase().includes(q));if(!filtered.length){host.append(el('p',list.length?'—':t(tab==='queue'?'emptyQueue':tab==='completed'?'emptyCompleted':'emptyPreview')));return;}for(const r of filtered)host.append(record(r));}
 function render(){closeReview();const host=root();if(!host)return;host.replaceChildren();host.hidden=!active||owner!==actor()||!actor()||!window.PermissionEngine?.can?.(screen,'view');if(host.hidden)return;if(!can()){host.append(el('p',t('denied')));return;}const toolbar=el('div',undefined,'diw-toolbar');toolbar.append(el('h3',t('title')));const refresh=el('button',t('refresh'),'secondary-btn');refresh.type='button';refresh.disabled=busy||!online();refresh.addEventListener('click',load);toolbar.append(refresh);host.append(toolbar,el('p',t(model?.mode==='live'||model?.queue?.some(r=>r.controlledLive===true)?'controlledNotice':'notice'),'daftra-foundation-warning'));const state=el('p',!online()?t('offline'):busy?t('loading'):failed?t('failed'):t('manual'),'daftra-settings-status');state.setAttribute('role','status');host.append(state);if(!model||busy||failed||!online())return;
 const metrics=el('div',undefined,'diw-metrics');for(const k of ['queue','preview','completed']){const m=el('div',undefined,'daftra-foundation-card');m.append(el('p',t(k)),el('strong',model[k].length));metrics.append(m);}host.append(metrics,el('p',t('limit')));const tabs=el('div',undefined,'diw-tabs');for(const k of ['queue','preview','completed']){const b=el('button',t(k),'secondary-btn');b.type='button';b.setAttribute('aria-pressed',String(k===tab));b.addEventListener('click',()=>{tab=k;query='';render();});tabs.append(b);}host.append(tabs);const input=el('input',undefined,'diw-search');input.type='search';input.placeholder=t('search');input.setAttribute('aria-label',t('search'));input.value=query;const rows=el('div');input.addEventListener('input',()=>{query=input.value;renderRows(rows);});host.append(input,rows);renderRows(rows);}
 async function load(){if(!active||owner!==actor()||!can()||!online()||busy||!window.customerSupabase)return;const id=actor(),n=++seq;busy=true;model=null;failed=false;render();try{const {data,error}=await window.customerSupabase.rpc('daftra_p0914_workspace');if(!current(id,n))return;if(error||!valid(data))throw Error('WORKSPACE_INVALID');model=data;}catch{if(current(id,n)){failed=true;model=null;}}finally{if(current(id,n)){busy=false;render();}}}
 function onViewChanged(name){clear();active=name===screen;owner=actor();render();if(active&&can()&&online())void load();}
 window.addEventListener('petatoe-language-changed',render);window.addEventListener('customer-auth-ready',()=>onViewChanged(active?screen:''));window.addEventListener('kyum-navigation-permissions-applied',()=>{if(!active)return;if(owner!==actor()||!can()){clear();owner=actor();}render();});window.addEventListener('offline',()=>{clear();render();});window.addEventListener('online',render);window.addEventListener('pagehide',()=>onViewChanged(''));
 window.DaftraInvoiceWorkspace=Object.freeze({onViewChanged});
})();
