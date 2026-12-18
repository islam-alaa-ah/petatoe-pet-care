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
  restricted:['التجربة المالية متاحة للطلب المعتمد وحده. باقي الطلبات للمراجعة فقط.','Only the approved pilot can issue. Other requests remain read-only.'],
  pilot:['فاتورة فعلية واحدة بقيمة 345 ريال شاملة الضريبة. تشمل تسجيل دفعة البطاقة المحصّلة مسبقًا في خزينة البنك السعودي الفرنسي، بلا خصم جديد من البطاقة.','One real SAR 345 invoice including VAT. Records the existing card receipt in the Banque Saudi Fransi treasury. No new card charge.'],
  prepare:['مراجعة الإصدار الفعلي','Review live issue'],send:['تأكيد إصدار الفاتورة وتسجيل 345 ريال','Confirm invoice and record SAR 345'],
  confirmPilot:['راجع اسم العميل والمبلغ والسيارة VAN B. التأكيد ينشئ مستندًا فعليًا في دفترة وقد يُرسل للهيئة. لا يمكن التراجع من هنا.','Check the customer, total and VAN B. Confirmation creates a real Daftra invoice that may be reported to ZATCA. You cannot undo it here.'],
  checkOnly:['تحقق من نتيجة الإصدار','Check issue result'],working:['جارٍ التحقق والتنفيذ. لا تكرر الضغط.','Processing. Do not resubmit.'],
  uncertain:['النتيجة غير مؤكدة. استخدم التحقق فقط ولا تصدر فاتورة يدوية.','Outcome uncertain. Verify only. Do not create another invoice.'],
  held:['توقف الفحص قبل الإصدار. راجع السبب.','Preflight stopped before issue. Check the reason.'],
  matched:['تطابقت الفاتورة والدفعة في دفترة. مراجعة القيد والهيئة والإغلاق المحلي ما زالت مطلوبة. رقم الفاتورة','Daftra invoice and payment matched. Journal, ZATCA and local closure still require review. Invoice'],
  checking:['جارٍ فحص الطلب في بيتاتو ودفترة…','Checking PETATOE and Daftra…']
 });
 const isPilot=r=>r.requestId==='d66d74e0-ec0d-445d-b20b-7213c4d101c2'&&r.visitId==='d06eb410-8dff-4d65-977e-25c72e3a7cca'&&r.requestNumber==='INS-2026-000746'&&r.executionDate==='2026-12-18'&&r.gross===345&&r.net===300&&r.receiptTotal===345&&r.customerLinked===true&&owner==='49d86d35-3cb9-49dd-9c59-ed6edcc8a3aa'&&window.PermissionEngine?.can?.('salesInvoices','add');
 const state=r=>['none','reserved','sent_unknown','hold','remote_verified','complete'].includes(r.executionState)?t(r.executionState):t('missing');
 const t=k=>words[k]?.[document.documentElement.lang?.startsWith('en')?1:0]||k;
 let active=false,owner=null,seq=0,model=null,busy=false,failed=false,tab='queue',query='',reviewDialog=null;
 const el=(tag,text,cls)=>{const n=document.createElement(tag);if(text!==undefined)n.textContent=String(text??'—');if(cls)n.className=cls;return n;};
 const safeRow=(r,kind)=>r&&typeof r.requestNumber==='string'&&typeof r.customerName==='string'&&Number.isInteger(r.visitCount)&&r.visitCount>0&&typeof r.executionDate==='string'&&Array.isArray(r.lines)&&r.lines.length<=100&&r.lines.every(l=>typeof l.name==='string'&&(l.quantity===null||typeof l.quantity==='number')&&typeof l.unitPrice==='number')&&(kind==='preview'?r.status==='preview_only':r.status==='awaiting_issue'&&typeof r.gross==='number'&&typeof r.net==='number');
 const valid=d=>d?.code==='P090607_INVOICE_WORKSPACE'&&['manual','simulation'].includes(d.mode)&&Number.isSafeInteger(d.revision)&&d.dispatchAllowed===false&&Array.isArray(d.queue)&&d.queue.length<=50&&d.queue.every(r=>safeRow(r,'queue'))&&Array.isArray(d.preview)&&d.preview.length<=50&&d.preview.every(r=>safeRow(r,'preview'));
 const current=(id,n)=>active&&owner===id&&id===actor()&&seq===n&&can()&&online();
 function closeReview(){const d=reviewDialog;reviewDialog=null;if(d?.open)d.close();d?.remove();}
 function clear(){closeReview();++seq;model=null;busy=false;failed=false;query='';tab='queue';}
 function detail(parent,key,value){const wrap=el('div');wrap.append(el('dt',t(key)),el('dd',value));parent.append(wrap);}
 function openReview(r,trigger){
  if(!active||owner!==actor()||!can()||!online()||busy||!model?.queue.includes(r)||r.status!=='awaiting_issue')return;
  closeReview();const host=root();if(!host)return;
  const d=el('dialog',undefined,'diw-review-dialog');if(typeof d.showModal!=='function')return;
  d.setAttribute('aria-labelledby','diwReviewTitle');d.setAttribute('aria-describedby','diwReviewNotice');
  const title=el('h3',t('reviewTitle'));title.id='diwReviewTitle';const notice=el('p',t('reviewHold'),'daftra-foundation-warning');notice.id='diwReviewNotice';
  const details=el('dl',undefined,'diw-details');detail(details,'request',r.requestNumber);detail(details,'customer',r.customerName);detail(details,'date',r.executionDate);detail(details,'visits',r.visitCount);detail(details,'net',r.net.toFixed(2)+' '+t('currency'));detail(details,'vat',(Math.round(r.gross*100)-Math.round(r.net*100))/100+' '+t('currency'));detail(details,'gross',r.gross.toFixed(2)+' '+t('currency'));
  if(r.executionState){
   detail(details,'execution',state(r));
   detail(details,'link',t(r.customerLinked===true?'linked':'missing'));
   if(Number.isFinite(r.receiptTotal))detail(details,'receipt',r.receiptTotal.toFixed(2)+' '+t('currency'));
   if(r.sameDay===false&&r.executionState==='none')notice.textContent+=' '+t('expired');
  }
  const actions=el('div',undefined,'diw-review-actions');const locked=el('button',t('locked'),'secondary-btn');locked.type='button';locked.disabled=true;const close=el('button',t('close'),'secondary-btn');close.type='button';close.autofocus=true;close.addEventListener('click',()=>closeReview());actions.append(locked,close);
  if(r.requestId&&r.visitId&&model.mode==='manual'&&model.revision===4){
   const probe=el('button',t('probe'),'secondary-btn diw-probe');
   probe.type='button';const result=el('p','');result.setAttribute('role','status');
   const id=owner,n=seq;
   probe.addEventListener('click',async()=>{
    const validView=()=>current(id,n)&&reviewDialog===d&&d.open;
    if(probe.disabled||!validView())return;
    probe.disabled=true;result.textContent=t('probing');
    try{
     const lines=[];
     for(const [action,expected,label] of [
      ['connection_check','P09_CONNECTION_CHECK_COMPLETE',null],
      ['customer_preflight','P09_CUSTOMER_PREFLIGHT_REVIEW','clientCheck'],
      ['remote_duplicate_preflight','P09_REMOTE_DUPLICATE_PREFLIGHT_REVIEW','duplicateCheck']]){
      if(!validView())return;
      const body=label?{action,requestId:r.requestId,visitId:r.visitId}:{action};
      const {data:x,error}=await window.customerSupabase.functions.invoke('daftra-connection',{body});
      if(!validView())return;
      if(error||x?.code!==expected||x.writeAttempts!==0||x.dispatchAllowed===true||x.mode!=='manual'||x.revision!==4||
       (label&&(x.requestId!==r.requestId||x.visitId!==r.visitId)))throw Error('CHECK');
      const message=[x.status,x.reason].filter(v=>typeof v==='string'&&/^[A-Z0-9_]{1,90}$/.test(v)).join(' / ');
      lines.push(label?t(label)+' — '+(message||t('missing')):t('readOK'));
      result.textContent=lines.join(' • ');
     }
    }catch{if(validView())result.textContent=t('noProbe');}
    finally{if(validView())probe.disabled=false;}
   });
   if(isPilot(r)){
    let action=r.executionState==='none'&&r.sameDay===true?'preview':'readback',pending=false,deadline=0;
    const ready=()=>current(id,n)&&reviewDialog===d&&d.open&&isPilot(r);
    const sync=()=>{locked.textContent=t(action==='preview'?'prepare':action==='issue_345'?'send':'checkOnly');locked.disabled=pending;};
    locked.className='primary-btn diw-pilot';
    notice.textContent=t(action==='readback'?'uncertain':'pilot');sync();
    locked.addEventListener('click',async event=>{
     if(!event.isTrusted||pending||!ready())return;
     if(action==='issue_345'&&Date.now()>deadline)action='preview';
     const submitted=action;
     pending=true;sync();result.textContent=t(submitted==='issue_345'?'working':'checking');
     if(submitted==='issue_345')action='readback';
     try{
      const {data:x,error}=await window.customerSupabase.functions.invoke('daftra-pilot',{body:{action:submitted}});
      if(!ready())return;
      if(error||x?.retryAllowed!==false)throw Error('HOLD');
      if(submitted==='preview'&&x.status==='READY_FOR_CONFIRMATION'&&x.reference===r.requestNumber&&x.amount===345){
       action='issue_345';deadline=Date.now()+60000;result.textContent=t('confirmPilot');close.focus();
      }else if(x.status==='DOCUMENTS_MATCHED'&&typeof x.number==='string'){
       action='readback';notice.textContent=t('matched')+' '+x.number;result.textContent='';
      }else{
       if(submitted!=='preview'||['RECONCILE_ONLY','SEND_UNKNOWN_READ_ONLY','REMOTE_CONFLICT','LOCAL_CONFLICT'].includes(x.reason))action='readback';
       result.textContent=t(action==='readback'?'uncertain':'held')+' '+(/^[A-Z_]{2,60}$/.test(x.reason)?x.reason:'');
      }
     }catch{if(ready())result.textContent=t(action==='readback'?'uncertain':'held');}
     finally{pending=false;if(ready())sync();}
    });
   }else actions.prepend(probe);
   d.append(title,notice,details,result,actions);
  }else d.append(title,notice,details,actions);d.addEventListener('close',()=>{if(reviewDialog===d)reviewDialog=null;d.remove();if(trigger?.isConnected&&can()&&online())trigger.focus();});
  host.append(d);reviewDialog=d;try{d.showModal();close.focus();}catch{closeReview();}
 }
 function record(r){const box=el('details',undefined,'daftra-foundation-card diw-record');box.append(el('summary',`${r.requestNumber} — ${r.customerName} — ${r.executionState?state(r):t(r.status==='preview_only'?'pending':'waiting')}`));const info=el('dl',undefined,'diw-details');detail(info,'date',r.executionDate);detail(info,'visits',r.visitCount);if(r.status!=='preview_only'){detail(info,'net',r.net.toFixed(2));detail(info,'gross',r.gross.toFixed(2));}if(r.executionState==='complete'&&r.verifiedNumber)detail(info,'complete',r.verifiedNumber);box.append(info);const table=el('table',undefined,'daftra-engine-table'),head=el('thead'),hr=el('tr');for(const k of ['line','qty','price'])hr.append(el('th',t(k)));head.append(hr);table.append(head);const body=el('tbody');for(const line of r.lines){const row=el('tr');for(const value of [line.name,line.quantity,line.unitPrice.toFixed(2)])row.append(el('td',value));body.append(row);}table.append(body);const scroll=el('div',undefined,'daftra-engine-table-wrap');scroll.append(table);box.append(scroll);if(r.status==='awaiting_issue'&&r.executionState!=='complete'){const review=el('button',t('reviewIssue'),'secondary-btn diw-review-trigger');review.type='button';review.addEventListener('click',()=>openReview(r,review));box.append(review);}return box;}
 function renderRows(host){host.replaceChildren();if(!model)return;const list=model[tab],q=query.trim().toLocaleLowerCase();const filtered=list.filter(r=>`${r.requestNumber} ${r.customerName}`.toLocaleLowerCase().includes(q));if(!filtered.length){host.append(el('p',list.length?'—':t(tab==='queue'?'emptyQueue':'emptyPreview')));return;}for(const r of filtered)host.append(record(r));}
 function render(){closeReview();const host=root();if(!host)return;host.replaceChildren();host.hidden=!active||owner!==actor()||!actor()||!window.PermissionEngine?.can?.(screen,'view');if(host.hidden)return;if(!can()){host.append(el('p',t('denied')));return;}const toolbar=el('div',undefined,'diw-toolbar');toolbar.append(el('h3',t('title')));const refresh=el('button',t('refresh'),'secondary-btn');refresh.type='button';refresh.disabled=busy||!online();refresh.addEventListener('click',load);toolbar.append(refresh);host.append(toolbar,el('p',t(model?.queue?.some(isPilot)?'restricted':'notice'),'daftra-foundation-warning'));const state=el('p',!online()?t('offline'):busy?t('loading'):failed?t('failed'):t('manual'),'daftra-settings-status');state.setAttribute('role','status');host.append(state);if(!model||busy||failed||!online())return;
 const metrics=el('div',undefined,'diw-metrics');for(const k of ['queue','preview']){const m=el('div',undefined,'daftra-foundation-card');m.append(el('p',t(k)),el('strong',model[k].length));metrics.append(m);}host.append(metrics,el('p',t('limit')));const tabs=el('div',undefined,'diw-tabs');for(const k of ['queue','preview']){const b=el('button',t(k),'secondary-btn');b.type='button';b.setAttribute('aria-pressed',String(k===tab));b.addEventListener('click',()=>{tab=k;query='';render();});tabs.append(b);}host.append(tabs);const input=el('input',undefined,'diw-search');input.type='search';input.placeholder=t('search');input.setAttribute('aria-label',t('search'));input.value=query;const rows=el('div');input.addEventListener('input',()=>{query=input.value;renderRows(rows);});host.append(input,rows);renderRows(rows);}
 async function load(){if(!active||owner!==actor()||!can()||!online()||busy||!window.customerSupabase)return;const id=actor(),n=++seq;busy=true;model=null;failed=false;render();try{const {data,error}=await window.customerSupabase.rpc('daftra_p09_workspace_r2');if(!current(id,n))return;if(error||!valid(data))throw Error('WORKSPACE_INVALID');model=data;}catch{if(current(id,n)){failed=true;model=null;}}finally{if(current(id,n)){busy=false;render();}}}
 function onViewChanged(name){clear();active=name===screen;owner=actor();render();if(active&&can()&&online())void load();}
 window.addEventListener('petatoe-language-changed',render);window.addEventListener('customer-auth-ready',()=>onViewChanged(active?screen:''));window.addEventListener('kyum-navigation-permissions-applied',()=>{if(!active)return;if(owner!==actor()||!can()){clear();owner=actor();}render();});window.addEventListener('offline',()=>{clear();render();});window.addEventListener('online',render);window.addEventListener('pagehide',()=>onViewChanged(''));
 window.DaftraInvoiceWorkspace=Object.freeze({onViewChanged});
})();
