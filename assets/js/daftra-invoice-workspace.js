(() => {
 'use strict';
 const screen='daftraIssueInvoice', root=()=>document.getElementById('daftraInvoiceWorkspace');
 const profile=()=>window.CustomerAuth?.getState?.()?.profile, actor=()=>profile()?.id||null;
 const can=()=>Boolean(actor()&&window.PermissionEngine?.can?.(screen,'view')&&window.PermissionEngine?.can?.('installationCompletion','view'));
 const permit=(screen,action)=>window.PermissionEngine?.can?.(screen,action)===true;
 const canExecute=()=>can()&&permit('installationCompletion','edit')&&permit(screen,'add')&&permit('salesInvoices','add');
 const canCorrection=()=>canExecute()&&permit('salesInvoices','edit')&&permit('daftraCorrection','view')&&permit('daftraCorrection','add')&&permit('daftraCorrection','edit');
 const canLater=()=>canExecute()&&permit('salesInvoices','edit')&&permit(screen,'edit')&&permit('installationExecution','edit');
 const canRow=r=>canExecute()&&uuid(r?.issueId)&&(r.status==='awaiting_issue'||r.status==='complete'&&r.canExecute===true);
 const online=()=>navigator.onLine!==false&&!window.CustomerAuth?.getState?.()?.offline;
 const publishFinancialChange=(who,kind)=>{
  if(!who||actor()!==who||!['issue','refund','later_collection'].includes(kind))return;
  const actorId=window.CustomerAuth?.getState?.()?.user?.id||who;
  if(actorId!==who)return; // Profile and authenticated session must refer to the same account.
  window.dispatchEvent(new CustomEvent(kind==='refund'?'petatoe-refund-released':'petatoe-sales-financial-changed',{detail:{actorId,kind}}));
 };
 const words={title:['إنشاء فواتير دفترة','Daftra Invoice Creation'],notice:['تظهر خيارات الإصدار والاسترداد حسب حالة كل طلب وصلاحية المستخدم.','Issue and recovery actions depend on each request’s status and your permissions.'],refresh:['تحديث','Refresh'],queue:['طلبات الإصدار المحفوظة','Saved issue requests'],preview:['معاينة قبل التأكيد','Before-confirmation preview'],emptyQueue:['لا توجد طلبات إصدار محفوظة. المواعيد القديمة لا تُدرج تلقائيًا.','No saved issue requests. Historical appointments are not automatically queued.'],emptyPreview:['لا توجد مجموعات متاحة للمعاينة.','No groups available for preview.'],search:['بحث برقم الطلب أو اسم العميل','Search request number or customer'],loading:['جارٍ التحميل…','Loading…'],failed:['تعذر تحميل البيانات. تحقق من تركيب SQL والصلاحيات والاتصال.','Unable to load. Check SQL installation, permissions and connectivity.'],offline:['الاتصال مطلوب؛ لم يتم حفظ بيانات مالية محليًا.','Online connection required; financial data is not cached locally.'],denied:['تحتاج صلاحية عرض إنشاء فواتير دفترة وتأكيد المواعيد.','View permissions for Daftra invoices and appointment confirmation are required.'],scopedReadOnly:['تظهر الطلبات والفواتير ضمن نطاق بياناتك. إجراءات الإرسال والاسترداد تخضع للصلاحية ونطاق العملية.','Requests and invoices are shown within your data scope. Dispatch and recovery depend on permissions and operation scope.'],ready:['توجد طلبات جاهزة للإصدار','Requests are ready to issue'],request:['رقم الطلب','Request no.'],customer:['العميل','Customer'],date:['تاريخ التنفيذ','Execution date'],visits:['عدد الزيارات','Visits'],gross:['الإجمالي المعتمد محليًا','Locally confirmed gross'],net:['الصافي المحفوظ','Stored net'],status:['الحالة','Status'],waiting:['بانتظار الإصدار — غير معتمد ماليًا','Awaiting issue — not financially approved'],pending:['معاينة فقط — الكميات غير معتمدة','Preview only — quantities not final'],line:['الخدمة','Service'],qty:['الكمية','Quantity'],price:['سعر الوحدة المحفوظ','Stored unit price'],limit:['أول 50 سجلًا لكل قائمة؛ البحث داخل النتائج المعروضة فقط.','First 50 records per list; search covers displayed results only.'],locked:['الإصدار غير متاح','Issue unavailable']};
 Object.assign(words,{reviewIssue:['مراجعة تفاصيل الإصدار','Review issue details'],reviewTitle:['مراجعة طلب إصدار الفاتورة','Invoice issue request review'],reviewHold:['هذه نافذة مراجعة فقط. إصدار الفاتورة والتحصيل غير متاحين حتى اعتماد التنفيذ المالي.','Review only. Invoice and payment dispatch remain unavailable until financial execution is approved.'],vat:['فرق الضريبة المحفوظ','Stored VAT difference'],close:['إغلاق','Close'],currency:['ريال سعودي','SAR']});
 Object.assign(words,{
  execution:['حالة الإصدار','Issue status'],receipt:['التحصيل المسجل','Recorded receipts'],
  link:['ربط العميل','Customer link'],linked:['مرتبط محليًا','Local link found'],missing:['يحتاج مراجعة','Review needed'],
  none:['لا يوجد حجز مطابق','No matching reservation'],reserved:['محجوز','Reserved'],
  sent_unknown:['نتيجة الإرسال غير مؤكدة. راجع دفترة قبل أي إجراء','Uncertain delivery. Reconcile first'],
  hold:['معلّق للمراجعة','On hold'],remote_verified:['تم التحقق في دفترة. الإغلاق المحلي معلق','Verified remotely. Local closure pending'],
  complete:['مكتمل','Complete'],reversed:['ملغاة بمرتجع','Reversed by refund'],refundId:['معرّف المرتجع في دفترة','Daftra refund ID'],expired:['تاريخ التنفيذ مختلف عن اليوم','Execution date differs from today']
 });
 Object.assign(words,{
  probe:['اختبار اتصال دفترة للطلب','Test Daftra connection for this request'],
  probing:['جارٍ التحقق من دفترة…','Checking Daftra…'],
  noProbe:['تعذّر إكمال الفحص. الإصدار مغلق.','Check incomplete. Issuing is locked.'],
  readOK:['تمت قراءة موارد دفترة. الإصدار المالي مغلق.','Daftra resources read. Financial dispatch remains locked.'],
  clientCheck:['مراجعة العميل','Customer review'],duplicateCheck:['مراجعة التكرار','Duplicate review']
 });
 Object.assign(words,{
  completed:['الفواتير المكتملة','Completed invoices'],emptyCompleted:['لا توجد فواتير مكتملة ضمن نطاق صلاحياتك.','No completed invoices are within your permitted scope.'],
  audit:['التحقق من الفاتورة والتحصيل والقيود','Audit invoice, payment and journals'],recover:['مراجعة نتيجة إرسال غير مؤكدة','Review uncertain delivery'],planPreview:['معاينة الخطة المالية','Preview financial plan'],issueStatus:['حالة طلب الإصدار','Issue request status'],
  checking:['جارٍ التحقق…','Checking…'],held:['توقف الفحص الآمن. لا توجد صلاحية للإرسال.','Safe review stopped. Dispatch is not authorized.'],
  statusOK:['تمت قراءة الحالة من الخادم','Server status read'],planOK:['مطابقة شكل الخطة المالية — لم يتم إرسال فاتورة','Financial plan shape matched — no invoice sent'],
  auditOK:['نتيجة فحص المستندات موضحة أدناه. اعتماد الترحيل المالي النهائي غير متاح بعد.','Document review results are shown below. Final financial posting approval is not yet available.'],
  recoveryOK:['تمت قراءة نتيجة الاسترداد للمراجعة فقط. لا تعاود الإصدار.','Recovery review read only. Do not reissue.'],
  invoiceMatch:['مطابقة الفاتورة','Invoice match'],paymentMatch:['مطابقة التحصيل','Payment match'],electronicMatch:['حالة الفاتورة الإلكترونية','Electronic invoice status'],journalMatch:['مبالغ القيود المحاسبية','Journal arithmetic'],taxDetail:['تفاصيل الضريبة المستقلة','Independent tax detail'],accountMatch:['مطابقة الحسابات','Account mapping'],linkedMatch:['التغطية المستمرة للمستندات المرتبطة','Ongoing linked-document coverage'],linkedHistorical:['مطابقة المستندات مع سجل الإدارة الموثق','Historical admin baseline match'],branchRefunds:['مرتجعات الفرع المطابقة','Branch refund records'],branchCredits:['إشعارات الفرع الدائنة المطابقة','Branch credit-note records'],invoiceList:['قائمة الفواتير المستقلة','Independent invoice list'],paymentList:['قائمة التحصيل المستقلة','Independent payment list'],journalList:['القيود المرتبطة بالمستندات','Journal headers by source'],localLink:['ربط الفاتورة داخل بيتاتو','PETATOE local invoice link'],referenceMatch:['مطابقة المرجع عبر سجل العميل','Reference match in client history'],accountJournal:['مطابقة الحسابات مع القيود','Accounts matched to journal entries'],accountDetail:['مطابقة هوية الحسابات المستخدمة في القيود','Posted account identity match'],linkedVisible:['اكتمال الصفحات المرئية للمرتجعات','Visible refund/credit pages complete'],linkedCandidates:['مستندات مرتبطة محتملة','Possible linked documents'],
  pass:['مطابق','Matched'],notVerified:['غير مثبت','Not verified'],ownOnly:['التحقق العام متاح للمستخدم المصرح له ضمن نطاق الطلب.','General review is available to an authorized user within the request scope.'],
  controlledNotice:['الإصدار يخضع لفحوصات الخادم. لا تعاود إرسال طلب غير مؤكد.','Dispatch is server-validated. Never resend an uncertain request.'],issueNow:['إصدار فاتورة دفترة','Issue Daftra invoice'],resumeNow:['استكمال الربط المحلي دون إعادة إرسال','Complete local link without resending'],writeConfirm:['تأكيد تنفيذ العملية المالية المحددة؟','Confirm the selected financial operation?'],readOnlyNotice:['هذه الأدوات للقراءة فقط. الإصدار الفعلي والإغلاق المالي مغلقان من الخادم.','These tools are read only. Financial dispatch and finalization are server-locked.']
 });
 Object.assign(words,{flowTitle:['متابعة إصدار الفاتورة','Invoice execution progress'],flowSaved:['حفظ الموعد والكميات المعتمدة','Appointment and approved quantities saved'],flowCheck:['فحص العميل والأصناف والأسعار والضريبة والتحصيل','Check customer, items, prices, tax and receipts'],flowReserve:['حجز العملية والتحقق من عدم التكرار','Reserve operation and prevent duplicates'],flowSend:['إصدار الفاتورة أو البحث عن نتيجة الإرسال','Issue invoice or locate delivery result'],flowRead:['مطابقة الفاتورة والتحصيل والفاتورة الإلكترونية','Verify invoice, payment and electronic invoice'],flowPost:['التحقق من القيود المحاسبية للفاتورة والتحصيل','Verify invoice and payment journals'],flowLink:['الربط المحلي وإغلاق الطلب','Link locally and close request'],flowDone:['تم بنجاح','Completed'],flowRunning:['جاري التنفيذ…','In progress…'],flowWait:['في الانتظار','Waiting'],flowHold:['توقف للمراجعة — لا تعاود الإرسال','Review required — do not resend'],flowIdle:['آخر حالة محفوظة؛ لا يوجد تنفيذ مؤكد الآن','Last saved state; no confirmed active execution'],flowRecover:['استرداد تلقائي دون إعادة إرسال','Automatic reconciliation without resend'],flowUnavailable:['تعذر قراءة تقدم الخادم؛ لم يتم افتراض نجاح أي مرحلة.','Server progress unavailable; no stage was assumed successful.'],flowConfirmTitle:['تأكيد إصدار الفاتورة','Confirm invoice issuance'],flowConfirm:['تأكيد','Confirm'],flowCancel:['إلغاء','Cancel']});
 Object.assign(words,{laterRemote:['تحصيل إضافي مثبت في دفترة فقط — الربط المحلي متبقٍ','Additional payments verified in Daftra only — local binding pending'],laterCount:['عدد الدفعات الإضافية','Additional payments'],laterAmount:['إجمالي التحصيل الإضافي','Additional amount collected'],laterOutstanding:['الرصيد المتبقي في دفترة','Outstanding in Daftra']});
 Object.assign(words,{laterTitle:['التحصيل اللاحق — فاتورة صادرة','Post-issue collection — issued invoice'],laterCheck:['قراءة رصيد التحصيل اللاحق','Read post-issue collection balance'],laterReceipt:['مرجع القبض الفعلي (حروف إنجليزية وأرقام و - / _)','Actual receipt reference (English letters, digits, - / _)'],laterValue:['المبلغ المستلم فعليًا اليوم','Amount actually received today'],laterMethod:['طريقة القبض','Payment method'],laterCash:['نقدي','Cash'],laterBank:['تحويل بنكي','Bank transfer'],laterCard:['شبكة','Card'],laterSubmit:['تسجيل التحصيل وإرساله إلى دفترة','Record receipt and send to Daftra'],laterRecover:['استكمال ربط الدفعة دون إعادة إرسال','Reconcile payment without resending'],laterBalance:['المتبقي وفق سجل الربط المحلي','Outstanding according to local binding ledger'],laterPending:['دفعة غير مؤكدة — لا تعاود الإرسال','Unconfirmed payment — do not resend'],laterClosed:['مسار إرسال الدفعات مغلق أو لا يوجد متبقٍ','Payment dispatch is locked or there is no outstanding balance'],laterSuccess:['تم التحقق من الدفعة وربطها بالفاتورة الأصلية','Payment verified and bound to original invoice'],laterConfirm:['أؤكد استلام هذا المبلغ فعليًا اليوم وعدم تسجيله مسبقًا في دفترة. هل تريد الإرسال مرة واحدة؟','I confirm this amount was actually received today and has not already been recorded in Daftra. Send once?'],laterInvalid:['راجع المبلغ والمرجع وطريقة القبض.','Review amount, reference and payment method.'],laterUnavailable:['هذا المسار متاح للفواتير المكتملة بعقد V4 فقط، أو يلزم مراجعة الحالة.','Available only for completed V4 invoices, or scope requires review.']});
 Object.assign(words,{refundTitle:['المرتجعات وتصحيح الفاتورة','Returns and invoice correction'],refundCheck:['مراجعة المرتجع المرتبط','Review linked return'],refundReadOnly:['المراجعة للقراءة فقط حاليًا. إصدار المرتجع سيعكس جميع التحصيلات الأصلية على الخزنة أو البنك قبل فتح الموعد للتصحيح.','Review is read-only for now. Returns must reverse all original receipts against their treasuries before reopening the appointment.'],refundReady:['بيانات المرتجع الكامل مطابقة مبدئيًا؛ لم يتم الإرسال.','Full return review matched; nothing was sent.'],refundExisting:['توجد مستندات مرتبطة؛ يلزم مراجعتها قبل أي مرتجع جديد.','Linked documents exist; review them before any new return.'],refundOriginalDate:['تاريخ الفاتورة الأصلية','Original invoice date'],refundDate:['تاريخ إنشاء المرتجع المقترح','Proposed return issue date'],refundCollected:['المحصل الفعلي المثبت','Verified collected amount'],refundDue:['المتبقي غير المحصل','Uncollected balance'],refundCashCap:['الحد الأقصى للرد النقدي/البنكي (ليس أمر رد)','Maximum money return (not a refund instruction)'],refundStock:['يحتاج مراجعة الأثر المخزني','Inventory impact requires review'],refundCount:['عدد المرتجعات المرتبطة','Linked return receipts'],refundCreditCount:['عدد الإشعارات الدائنة المرتبطة','Linked credit notes'],refundObserved:['إجمالي المرتجعات المرصودة (دون إثبات القيود)','Observed return total (posting not verified)'],refundUnavailable:['تعذر اعتماد معاينة المرتجع؛ لا ترسل مستندًا آخر.','Return preview could not be verified; do not send another document.']});
 Object.assign(words,{refundPrepare:['تحضير مرتجع كامل دون رد أموال','Prepare full return without disbursement'],refundSend:['إصدار المرتجع مع إبقاء التحصيل في حساب العميل','Issue return and retain collection as customer credit'],refundReason:['سبب المرتجع / التصحيح','Reason for return / correction'],refundResume:['استرداد المرتجع دون إعادة إرسال','Reconcile return without resending'],refundConfirmed:['تم التحقق من المرتجع وقيده؛ التصحيح وإعادة الإصدار ما زالا قيد الاستكمال.','Return and journal verified; correction and replacement issuance are pending.'],refundPending:['نتيجة المرتجع غير مؤكدة — لا تعاود الإرسال.','Return delivery is uncertain — do not resend.'],refundConfirm:['أؤكد أن المرتجع كامل وأنه لم يتم رد أي مبلغ فعليًا، وأن المبلغ المحصل سيبقى في حساب العميل. لن يتم فتح الموعد للتصحيح تلقائيًا بعد هذه العملية. هل تريد إصدار المرتجع مرة واحدة؟','I confirm this is a full return, no money was actually returned, and the collected amount remains on the customer account. This will not automatically reopen the appointment. Issue the return once?'],refundRetained:['المبلغ المحتفظ به في حساب العميل','Amount retained on customer account'],refundRefresh:['دليل صلاحيات دفترة يحتاج تحديثًا. أعد التحضير بعد اكتمال القراءة.','Daftra permission evidence needs refreshing. Prepare again after readback.']});
 Object.assign(words,{correctionSend:['إصدار المرتجع الكامل وفتح الموعد للتصحيح','Issue full return and reopen appointment'],correctionReason:['سبب المرتجع (3–300 حرف)','Reason for return (3–300 characters)'],correctionConfirm:['أؤكد إصدار مرتجع كامل وعكس التحصيلات الأصلية محاسبيًا في الخزائن الأصلية، دون تنفيذ تحويل بنكي تلقائي. يُفتح الموعد للتصحيح فقط بعد إثبات المستند والقيود. هل تريد المتابعة؟','Confirm full return and accounting reversal of original receipts in their original treasuries; no automatic bank transfer. Reopen only after document and journal verification. Continue?'],correctionComplete:['تم إثبات المرتجع وعكس التحصيل وفتح الموعد للتصحيح. عد إلى شاشة التأكيد لتعديل البيانات وإصدار البديل.','Return and reversals verified; appointment reopened. Return to confirmation to edit and issue the replacement.'],correctionDisabled:['الإرسال غير مفعّل أو الحالة غير مؤهلة.','Dispatch is disabled or this case is not eligible.'],correctionReasonRequired:['أدخل سببًا صحيحًا للمرتجع.','Enter a valid return reason.']});
  Object.assign(words,{refundPaymentPreview:['معاينة عكس التحصيل بالكامل','Review full collection reversal'],refundPaymentVerified:['تطابقت الدفعات الأصلية وقيودها — معاينة فقط، لم يتم عكس أي مبلغ.','Original receipts and journals matched — preview only, no reversal posted.'],refundReversedTotal:['إجمالي التحصيل المطلوب عكسه','Total collection to reverse'],refundPaymentCount:['عدد الدفعات المطلوب عكسها','Number of payments to reverse'],refundLaterCount:['منها دفعات لاحقة','Including later receipts'],refundOriginalReceiptDate:['تاريخ القبض الأصلي','Original receipt date'],refundTreasury:['الخزنة الأصلية (المعرف)','Original treasury (ID)'],refundNoPayment:['لا توجد دفعات محصلة؛ لا قيد رد أموال.','No receipts collected; no money reversal.'],refundCorrectionLocked:['إرسال المرتجع وفتح الموعد للتصحيح غير متاحين بعد اكتمال المعاينة وحدها.','Preview alone cannot send a return or reopen the appointment.']});
 const uuid=v=>typeof v==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(v);
 const state=r=>['none','reserved','sent_unknown','hold','remote_verified','complete','reversed'].includes(r.executionState)?t(r.executionState):t('missing');
 const t=k=>words[k]?.[document.documentElement.lang?.startsWith('en')?1:0]||k;
 let active=false,owner=null,seq=0,model=null,busy=false,failed=false,tab='queue',query='',reviewDialog=null;
 let handoff=null,focusIssue=null,run=null,progress=null,progressUnavailable=false,pollTimer=null,pollBusy=false,confirmDialog=null;
 Object.assign(words,{renewalNotice:['سيتم تجديد اعتماد الطلب تلقائيًا عند طلب الإصدار. لن تُرسل الفاتورة قبل اكتمال فحوصات الخادم.','Authorization will refresh automatically when you request issuance. No invoice is sent until server checks pass.'],renewalPendingStatus:['طلب الإصدار محفوظ؛ يجري تجديد الاعتماد تلقائيًا دون إعادة إنشاء الطلب.','The saved issue is intact; authorization refreshes automatically without creating a new request.']});
 const autoRecoverySeen=new Set();
 const el=(tag,text,cls)=>{const n=document.createElement(tag);if(text!==undefined)n.textContent=String(text??'—');if(cls)n.className=cls;return n;};
 const safeRow=(r,kind)=>r&&typeof r.requestNumber==='string'&&typeof r.customerName==='string'&&Number.isInteger(r.visitCount)&&r.visitCount>0&&typeof r.executionDate==='string'&&Array.isArray(r.lines)&&r.lines.length<=100&&r.lines.every(l=>typeof l.name==='string'&&(l.quantity===null||typeof l.quantity==='number')&&typeof l.unitPrice==='number')&&(kind==='preview'?r.status==='preview_only':r.status===(kind==='completed'?'complete':'awaiting_issue')&&Number.isFinite(r.gross)&&Number.isFinite(r.net)&&(kind!=='completed'||uuid(r.issueId)&&typeof r.verifiedNumber==='string')&&(r.issueId===undefined||uuid(r.issueId))&&(r.controlledLive===undefined||typeof r.controlledLive==='boolean')&&(r.canExecute===undefined||typeof r.canExecute==='boolean'));
 const valid=d=>d?.code==='P0914_INVOICE_WORKSPACE'&&['manual','simulation','live'].includes(d.mode)&&Number.isSafeInteger(d.revision)&&d.dispatchAllowed===false&&Array.isArray(d.queue)&&d.queue.length<=50&&d.queue.every(r=>safeRow(r,'queue'))&&Array.isArray(d.preview)&&d.preview.length<=50&&d.preview.every(r=>safeRow(r,'preview'))&&Array.isArray(d.completed)&&d.completed.length<=50&&d.completed.every(r=>safeRow(r,'completed'));
 const current=(id,n)=>active&&owner===id&&id===actor()&&seq===n&&can()&&online();
 function confirmAction(message){
  if(confirmDialog||typeof message!=='string'||!message)return Promise.resolve(false);
  return new Promise(resolve=>{
   const d=el('dialog',undefined,'diw-confirm-dialog glass-dialog'),h=el('h3',t('flowConfirmTitle')),p=el('p',message),actions=el('div',undefined,'diw-confirm-actions'),yes=el('button',t('flowConfirm'),'primary-btn'),no=el('button',t('flowCancel'),'secondary-btn');
   h.id='diwConfirmTitle';p.id='diwConfirmText';d.setAttribute('aria-labelledby',h.id);d.setAttribute('aria-describedby',p.id);yes.type=no.type='button';no.autofocus=true;
   const previous=document.activeElement;let agreed=false,settled=false;
   const finish=()=>{if(settled)return;settled=true;if(confirmDialog===d)confirmDialog=null;d.remove();if(previous?.isConnected)previous.focus();resolve(agreed);};
   yes.addEventListener('click',e=>{if(!e.isTrusted)return;agreed=true;d.close();});no.addEventListener('click',()=>d.close());d.addEventListener('close',finish,{once:true});actions.append(yes,no);d.append(h,p,actions);document.body.append(d);confirmDialog=d;
   try{d.showModal();no.focus();}catch{finish();}
  });
 }
 const rowById=id=>model?.queue.find(r=>r.issueId===id)||model?.completed.find(r=>r.issueId===id);
 const recoverable=r=>r?.status==='awaiting_issue'&&['sent_unknown','hold','remote_verified'].includes(r.executionState);
 function validProgress(p,id){return p?.code==='P0922_PROGRESS'&&p.issueId===id&&Number.isInteger(p.stage)&&p.stage>=0&&p.stage<=7&&['idle','running','hold','complete'].includes(p.state)&&typeof p.fresh==='boolean'&&(p.reason===null||typeof p.reason==='string'&&/^[A-Z0-9_]{1,90}$/.test(p.reason));}
 function timeline(r){
  const host=el('section',undefined,'diw-flow');host.dataset.issueId=r.issueId;host.setAttribute('aria-label',t('flowTitle'));updateTimeline(host,r);return host;
 }
 function updateTimeline(host,r){
  host.replaceChildren();const p=progress?.issueId===r.issueId?progress:null,ownRun=run?.id===r.issueId&&run.actor===owner,complete=r.status==='complete'&&r.executionState==='complete';
  // Queue completion is authoritative; telemetry alone cannot mark an invoice complete.
  const stage=complete?7:Math.min(6,p?.stage??(recoverable(r)?3:r.executionState==='reserved'?2:0));
  const activeStage=!complete&&p?.state!=='hold'&&(ownRun||p?.state==='running'&&p.fresh)?Math.max(1,stage):null;
  const reason=ownRun&&run.reason?run.reason:p?.reason;
  const renewalWait=!complete&&renewalPending(model,r)&&(reason==='AUTOMATIC_AUTHORIZATION_PENDING'||(!reason&&p?.state!=='hold'&&(!ownRun||run.action==='issue')));
  const hold=!complete&&!renewalWait&&(p?.state==='hold'||ownRun&&run.reason||!ownRun&&recoverable(r)&&activeStage===null);
  const top=el('div',undefined,'diw-flow-heading');top.append(el('strong',t('flowTitle')),el('span',Math.round((complete?7:Math.max(1,stage))/7*100)+'%'));host.append(top);
  const bar=el('progress');bar.max=7;bar.value=complete?7:Math.max(1,stage);bar.setAttribute('aria-label',t('flowTitle'));host.append(bar);
  const list=el('ol',undefined,'diw-flow-list');
  for(const [i,key] of ['flowSaved','flowCheck','flowReserve','flowSend','flowRead','flowPost','flowLink'].entries()){
   const done=complete||i===0||i<stage,working=!done&&i===activeStage,stopped=!done&&hold&&i===Math.max(1,stage);
   const item=el('li',undefined,'diw-flow-step '+(done?'is-done':stopped?'is-held':working?'is-running':'is-waiting')),mark=el('span',done?'✓':stopped?'!':working?'':'·','diw-flow-mark'),body=el('div');mark.setAttribute('aria-hidden','true');body.append(el('strong',t(key)),el('small',t(done?'flowDone':stopped?'flowHold':working?'flowRunning':'flowWait')));item.append(mark,body);list.append(item);
  }
  host.append(list);
  if(complete&&r.verifiedNumber)host.append(el('p',t('complete')+' — '+r.verifiedNumber,'diw-flow-result'));
  else if(ownRun&&run.action==='resume')host.append(el('p',t('flowRecover'),'diw-flow-result'));
  if(renewalWait)host.append(el('p',t('renewalPendingStatus'),'diw-flow-result'));
  else if(hold)host.append(el('p',t('flowHold')+(reason?' — '+reason:''),'diw-flow-error'));
  else if(!complete&&!activeStage)host.append(el('p',t('flowIdle'),'diw-flow-result'));
  
  if(!complete&&progressUnavailable)host.append(el('p',t('flowUnavailable'),'diw-flow-error'));
 }
 function paintProgress(){const r=rowById(focusIssue);if(!r)return;for(const node of root()?.querySelectorAll('.diw-flow')||[])if(node.dataset.issueId===r.issueId)updateTimeline(node,r);}
 function stopPoll(){if(pollTimer!==null)clearTimeout(pollTimer);pollTimer=null;}
 function schedulePoll(ms=1800){stopPoll();if(!active||!canRow(rowById(focusIssue))||!online()||!focusIssue)return;pollTimer=setTimeout(()=>{pollTimer=null;void poll();},ms);}
 async function readWorkspace(){const {data,error}=await window.customerSupabase.rpc('daftra_p0914_workspace');if(error||!valid(data))throw Error('WORKSPACE_INVALID');return data;}
 async function poll(){
  if(pollBusy||!active||!canRow(rowById(focusIssue))||!online()||!focusIssue||busy){schedulePoll();return;}
  const id=focusIssue,who=owner,n=seq;pollBusy=true;
  try{
   const [{data,error},fresh]=await Promise.all([window.customerSupabase.rpc('daftra_p0922_progress_read',{p_issue:id}),readWorkspace()]);
   if(!current(who,n)||focusIssue!==id)return;
   const old=rowById(id),next=fresh.queue.find(r=>r.issueId===id)||fresh.completed.find(r=>r.issueId===id);
   if(!error&&validProgress(data,id)){progress=data;progressUnavailable=false;}else progressUnavailable=true;
   if(!reviewDialog){const changed=old?.status!==next?.status||old?.executionState!==next?.executionState||old?.controlledLive!==next?.controlledLive||old?.canExecute!==next?.canExecute||model.revision!==fresh.revision||model.mode!==fresh.mode||model.queue.length!==fresh.queue.length||model.completed.length!==fresh.completed.length;model=fresh;if(next?.status==='complete'&&tab==='queue'){tab='completed';query='';render();}else if(changed)render();else paintProgress();
    if(!run&&recoverable(next)&&!error&&validProgress(data,id)&&data.action==='issue'&&data.state==='hold'&&data.queueState==='awaiting_issue'&&fresh.revision===model.revision&&!autoRecoverySeen.has(who+':'+id)){
     autoRecoverySeen.add(who+':'+id);void runFinancial(id,fresh.revision,'resume');
    }
   }
  }catch{if(current(who,n)){progressUnavailable=true;paintProgress();}}
  finally{pollBusy=false;if(current(who,n)&&focusIssue===id&&rowById(id)?.status!=='complete'&&(run||progress?.state==='running'&&progress.fresh||rowById(id)?.controlledLive===false&&['none','reserved'].includes(rowById(id)?.executionState)))schedulePoll(run?1800:10000);}
 }
 function safeExecution(x){return x?.buildTag==='P0915_GENERAL_EXECUTION'&&['HOLD','COMPLETE'].includes(x.status)&&Number.isSafeInteger(x.writeAttempts)&&x.writeAttempts>=0&&x.writeAttempts<=1&&x.dispatchAllowed===false&&x.retryAllowed===false&&x.localConfirmationAllowed===false;}
 async function invokeFinancial(id,revision,action){
  const {data,error}=await window.customerSupabase.functions.invoke('daftra-execution',{body:{action,issueId:id,revision}});let x=data;
  if(error&&typeof error.context?.json==='function')try{x=await error.context.json();}catch{}
  return safeExecution(x)?x:null;
 }
 // A saved, explicitly confirmed request can wait for automatic authorization renewal.
 // Never submit a new issue on transport uncertainty or when the ledger has a send claim.
 const unsentIssue=r=>r?.status==='awaiting_issue'&&['none','reserved'].includes(r.executionState);
 const issueReady=(m,r)=>unsentIssue(r)&&(m.mode==='live'||m.mode==='manual'&&r.controlledLive===true);
 const renewalPending=(m,r)=>m.mode==='manual'&&unsentIssue(r)&&r.controlledLive===false;
 const canRequestIssue=(m,r)=>issueReady(m,r)||renewalPending(m,r);
 const renewalRetry=(x,m,r)=>x?.status==='HOLD'&&x.reason==='LIVE_NOT_AUTHORIZED'&&x.writeAttempts===0&&m.mode==='manual'&&unsentIssue(r);
 async function awaitIssueAuthorization({model:m,id,revision,same,read,wait=ms=>new Promise(resolve=>setTimeout(resolve,ms)),notify=()=>{}}){
  for(let n=0;n<=24;n++){
   if(!same()||m.revision!==revision)throw Error('P09_AUTHORIZATION_SCOPE_CHANGED');
   const r=m.queue.find(x=>x.issueId===id);
   if(!renewalPending(m,r)||n===24)return m;
   notify(m);await wait(10000);
   if(!same())throw Error('P09_AUTHORIZATION_SESSION_CHANGED');
   m=await read();
  }
  return m;
 }
 // One explicitly authorized issue; one proven pre-send authorization retry, or recovery without resend.
 async function runFinancial(id,revision,action){
  if(run||inlineRun||!active||!canRow(rowById(id))||!online()||owner!==actor()||model?.revision!==revision||!uuid(id))return;
  const r=rowById(id);if(!canRow(r)||r.status!=='awaiting_issue'||(action==='issue'?!canRequestIssue(model,r):!recoverable(r)))return;
  const op={id,actor:owner,action,reason:null};if(action==='resume')autoRecoverySeen.add(owner+':'+id);run=op;focusIssue=id;tab='queue';query='';progress=null;progressUnavailable=false;render();schedulePoll(0);
  const same=()=>run===op&&actor()===op.actor&&owner===op.actor&&active&&canExecute()&&online();
  try{
   let fresh=model,x=null;
   if(action==='issue'){
    fresh=await awaitIssueAuthorization({model:fresh,id,revision,same,read:readWorkspace,notify:m=>{model=m;render();}});if(!same())return;
    const waiting=fresh.queue.find(r=>r.issueId===id);
    if(!issueReady(fresh,waiting)){model=fresh;op.reason=renewalPending(fresh,waiting)?'AUTOMATIC_AUTHORIZATION_PENDING':'EXISTING_REQUEST_REVIEW';return;}
   }
   x=await invokeFinancial(id,revision,action);if(!same())return;
   fresh=await readWorkspace();if(!same())return;
   let row=fresh.queue.find(r=>r.issueId===id);
   if(action==='issue'&&fresh.revision===revision&&renewalRetry(x,fresh,row)){
    fresh=await awaitIssueAuthorization({model:fresh,id,revision,same,read:readWorkspace,notify:m=>{model=m;render();}});if(!same())return;
    row=fresh.queue.find(r=>r.issueId===id);
    if(fresh.revision===revision&&issueReady(fresh,row)){x=await invokeFinancial(id,revision,'issue');if(!same())return;fresh=await readWorkspace();if(!same())return;row=fresh.queue.find(r=>r.issueId===id);}
    else if(fresh.revision===revision&&renewalPending(fresh,row)){model=fresh;op.reason='AUTOMATIC_AUTHORIZATION_PENDING';return;}
   }
   // Only a definitive returned server result can start the one automatic recovery.
   // A transport timeout may leave the original invocation running; never overlap it.
   if(action==='issue'&&x?.status==='HOLD'&&fresh.revision===revision&&recoverable(row)){
    autoRecoverySeen.add(op.actor+':'+id);model=fresh;op.action='resume';progress=null;render();schedulePoll(0);
    x=await invokeFinancial(id,revision,'resume');if(!same())return;
    fresh=await readWorkspace();if(!same())return;
   }
   model=fresh;const done=fresh.completed.some(r=>r.issueId===id&&r.executionState==='complete');
   if(done){publishFinancialChange(op.actor,'issue');tab='completed';query='';}else op.reason=x?.reason&&/^[A-Z0-9_]{1,90}$/.test(x.reason)?x.reason:'RESULT_UNCONFIRMED';
   render();await poll();
  }catch{if(same()){op.reason='RESULT_UNCONFIRMED';paintProgress();}}
  finally{if(run===op){const last=op.reason;run=null;if(active&&owner===actor()){if(last&&rowById(id)?.status!=='complete'){progress={issueId:id,stage:Math.max(1,Math.min(6,progress?.stage??(recoverable(rowById(id))?3:1))),state:'hold',reason:last,fresh:false};}render();schedulePoll(0);}}}
 }

 // P09.31B: run the existing issue/reconciliation protocol inside confirmation.
 // No dependency on the invoice workspace being the active navigation view.
 let inlineRun=null;
 async function runInline({issueId:id,revision,actor:who,onProgress}={}){
  if(run||inlineRun||!uuid(id)||!Number.isSafeInteger(revision)||who!==actor()||!canExecute()||!online()||!window.PermissionEngine?.can?.(screen,'add'))throw Error('P0931_INLINE_DENIED');
  const op={id,who};inlineRun=op;
  const same=()=>inlineRun===op&&actor()===who&&canExecute()&&online()&&window.PermissionEngine?.can?.(screen,'add');
  const emit=value=>{if(same()&&typeof onProgress==='function'){try{onProgress(value)}catch{}}};
  let timer=null,reading=false,finished=false,lastStage=0;
  const completed=m=>m.completed.find(r=>r.issueId===id&&r.executionState==='complete'&&r.status==='complete'&&r.verifiedNumber);
  const outcome=(m,reason='RESULT_UNCONFIRMED')=>{const row=completed(m);if(row)publishFinancialChange(who,'issue');return row?{state:'complete',stage:7,invoiceNumber:row.verifiedNumber,issueId:id}:{state:'hold',stage:lastStage,reason,issueId:id}};
  async function readProgress(){
   if(finished||reading||!same())return;reading=true;
   try{const {data,error}=await window.customerSupabase.rpc('daftra_p0922_progress_read',{p_issue:id});
    if(!finished&&same()&&!error&&validProgress(data,id)){lastStage=Math.max(lastStage,Math.min(6,data.stage));emit({stage:Math.min(6,data.stage),state:data.state==='complete'?'running':data.state,fresh:data.fresh,reason:data.reason,issueId:id});}
   }catch{}finally{reading=false}
  }
  try{
   let fresh=await readWorkspace();if(!same()||fresh.revision!==revision)throw Error('P0931_INLINE_SCOPE_CHANGED');
   if(completed(fresh)){const done=outcome(fresh);emit(done);return done;}
   let row=fresh.queue.find(r=>r.issueId===id);
   if(renewalPending(fresh,row)){
    emit({state:'running',stage:2,issueId:id,authorizationRefreshing:true});
    fresh=await awaitIssueAuthorization({model:fresh,id,revision,same,read:readWorkspace});if(!same())throw Error('P0931_INLINE_SESSION_CHANGED');
    if(completed(fresh)){const done=outcome(fresh);emit(done);return done;}
    row=fresh.queue.find(r=>r.issueId===id);
   }
   if(!issueReady(fresh,row)){
    const held=outcome(fresh,renewalPending(fresh,row)?'AUTOMATIC_AUTHORIZATION_PENDING':'P0931_EXISTING_REQUEST_REVIEW');emit(held);return held;
   }
   emit({state:'running',stage:1,issueId:id});timer=setInterval(()=>void readProgress(),1800);void readProgress();
   let response=await invokeFinancial(id,revision,'issue');
   if(!same())throw Error('P0931_INLINE_SESSION_CHANGED');
   fresh=await readWorkspace();if(!same())throw Error('P0931_INLINE_SESSION_CHANGED');
   row=fresh.queue.find(r=>r.issueId===id);
   if(fresh.revision===revision&&renewalRetry(response,fresh,row)){
    emit({state:'running',stage:2,issueId:id,authorizationRefreshing:true});
    fresh=await awaitIssueAuthorization({model:fresh,id,revision,same,read:readWorkspace});if(!same())throw Error('P0931_INLINE_SESSION_CHANGED');
    row=fresh.queue.find(r=>r.issueId===id);
    if(fresh.revision===revision&&issueReady(fresh,row)){response=await invokeFinancial(id,revision,'issue');if(!same())throw Error('P0931_INLINE_SESSION_CHANGED');fresh=await readWorkspace();if(!same())throw Error('P0931_INLINE_SESSION_CHANGED');row=fresh.queue.find(r=>r.issueId===id);}
   else if(fresh.revision===revision&&renewalPending(fresh,row)){finished=true;const held=outcome(fresh,'AUTOMATIC_AUTHORIZATION_PENDING');emit(held);return held;}
   }
   // Only a definitive server HOLD permits the same existing one-time resume.
   // No issue retry after transport failure or an unconfirmed response.
   if(response?.status==='HOLD'&&fresh.revision===revision&&recoverable(row)){
    emit({state:'running',stage:Math.max(3,lastStage),issueId:id,recovering:true});
    response=await invokeFinancial(id,revision,'resume');if(!same())throw Error('P0931_INLINE_SESSION_CHANGED');
    fresh=await readWorkspace();if(!same())throw Error('P0931_INLINE_SESSION_CHANGED');
   }
   finished=true;const result=outcome(fresh,response?.reason&&/^[A-Z0-9_]{1,90}$/.test(response.reason)?response.reason:'RESULT_UNCONFIRMED');emit(result);return result;
  }catch{finished=true;const result={state:'hold',stage:lastStage,reason:'RESULT_UNCONFIRMED',issueId:id};emit(result);return result;}
  finally{finished=true;if(timer!==null)clearInterval(timer);if(inlineRun===op)inlineRun=null}
 }

 function beginHandoff(x){
  if(!uuid(x?.issueId)||!Number.isSafeInteger(x.revision)||x.actor!==actor()||!canExecute()||run||inlineRun)return false;
  if(x.reviewReturn===true&&(!canCorrection()||!uuid(x.localInvoiceId)||typeof x.requestNumber!=='string'||typeof x.verifiedNumber!=='string'||x.issue===true))return false;
  if(x.reviewSaved===true){if(x.issue!==false||x.reviewReturn===true)return false;autoRecoverySeen.add(x.actor+":"+x.issueId);}
  handoff={...x};focusIssue=x.issueId;progress=null;return true;
 }
 function exactReturnMatch(data,x){
  if(data?.code!=='P0914_RETURN_ROWS'||data.dispatchAllowed!==false||data.revision!==x.revision||!Array.isArray(data.completed)||data.completed.length!==1)return null;
  const r=data.completed[0];
  return safeRow(r,'completed')&&r.canExecute===true&&r.localInvoiceId===x.localInvoiceId&&r.issueId===x.issueId&&r.requestNumber===x.requestNumber&&r.verifiedNumber===x.verifiedNumber&&r.executionState==='complete'&&['nonstock','review_required'].includes(r.stockReturnState)?r:null;
 }
 async function openExactReturn(x){
  const who=owner,n=seq;
  if(!canCorrection()||!current(who,n)||model?.revision!==x.revision||x.actor!==who||!window.CustomerPermissions?.canAction?.('salesInvoices','edit'))return;
  busy=true;render();
  try{
   const {data,error}=await window.customerSupabase.rpc('daftra_p0914_return_rows',{p_invoice_ids:[x.localInvoiceId]});
   if(!current(who,n)||model?.revision!==x.revision)return;
   const r=!error&&exactReturnMatch(data,x);
   busy=false;
   if(!r){render();root()?.append(el('p',document.documentElement.lang?.startsWith('en')?'Verified return link is unavailable.':'تعذر التحقق من رابط المرتجع.','daftra-foundation-warning'));return;}
   model={...model,completed:[r,...model.completed.filter(z=>z.issueId!==r.issueId)].slice(0,50)};
   focusIssue=r.issueId;query='';tab='completed';render();openReview(r,null);schedulePoll(0);
  }catch{if(current(who,n)){busy=false;render();root()?.append(el('p',t('failed'),'daftra-foundation-warning'));}}
  finally{if(current(who,n)&&busy){busy=false;render();}}
 }
 function afterLoad(){
  if(!active||!can()||!online()||!model)return;
  if(!canExecute()){stopPoll();handoff=null;focusIssue=null;if(!model[tab]?.length){tab=['queue','preview','completed'].find(k=>model[k].length)||'queue';render();}return;}
  if(handoff&&handoff.actor===owner){
   const x=handoff;handoff=null;focusIssue=x.issueId;query='';
   if(x.reviewReturn===true){void openExactReturn(x);return;}
   if(x.reviewSaved===true){
    const r=rowById(x.issueId);tab=model.completed.some(z=>z.issueId===x.issueId)?'completed':'queue';render();
    if(model.revision===x.revision&&canRow(r)){openReview(r,null);schedulePoll(0);}
    else root()?.append(el('p',document.documentElement.lang?.startsWith('en')?'Saved issue not available in the current list. Refresh or check permissions; do not reissue.':'الطلب المحفوظ غير متاح في القائمة الحالية؛ حدّث القائمة أو راجع الصلاحيات ولا تعد الإصدار.','daftra-foundation-warning'));
    return;
   }
   tab=model.completed.some(r=>r.issueId===x.issueId)?'completed':'queue';render();
   if(x.issue===true&&model.revision===x.revision&&model.queue.some(r=>r.issueId===x.issueId))void runFinancial(x.issueId,x.revision,'issue');else schedulePoll(0);return;
  }
  if(!focusIssue||!canRow(rowById(focusIssue))){focusIssue=model.queue.find(canRow)?.issueId||model.completed.find(canRow)?.issueId||null;progress=null;if(focusIssue&&model.queue.length===0&&tab==='queue')tab='completed';render();}
  schedulePoll(0);
 }
 function closeReview(){const d=reviewDialog;reviewDialog=null;if(d?.open)d.close();d?.remove();}
 function clear(){closeReview();if(confirmDialog?.open)confirmDialog.close();stopPoll();++seq;model=null;busy=false;failed=false;query='';tab='queue';progress=null;progressUnavailable=false;if(handoff?.actor!==actor())handoff=null;if(!handoff&&!run)focusIssue=null;}
 function detail(parent,key,value){const wrap=el('div');wrap.append(el('dt',t(key)),el('dd',value));parent.append(wrap);}
 function openReview(selected,trigger){
  const r=uuid(selected.issueId)?rowById(selected.issueId):selected;
  if(!canRow(r)||!active||owner!==actor()||!online()||busy||run||!(model?.queue.includes(r)||model?.completed.includes(r)))return;
  closeReview();const host=root();if(!host)return;
  const d=el('dialog',undefined,'diw-review-dialog');if(typeof d.showModal!=='function')return;
  d.setAttribute('aria-labelledby','diwReviewTitle');d.setAttribute('aria-describedby','diwReviewNotice');
  const title=el('h3',t('reviewTitle'));title.id='diwReviewTitle';
  const requestIssue=canRequestIssue(model,r),recoverIssue=recoverable(r);
  const notice=el('p',renewalPending(model,r)?t('renewalNotice'):requestIssue||recoverIssue?t('controlledNotice'):t('readOnlyNotice'),'daftra-foundation-warning');notice.id='diwReviewNotice';
  const details=el('dl',undefined,'diw-details');
  detail(details,'request',r.requestNumber);detail(details,'customer',r.customerName);detail(details,'date',r.executionDate);detail(details,'visits',r.visitCount);detail(details,'net',r.net.toFixed(2)+' '+t('currency'));detail(details,'vat',((Math.round(r.gross*100)-Math.round(r.net*100))/100).toFixed(2)+' '+t('currency'));detail(details,'gross',r.gross.toFixed(2)+' '+t('currency'));detail(details,'execution',state(r));
  if(r.verifiedNumber)detail(details,'complete',r.verifiedNumber);
  if(r.stockReturnState==='review_required')notice.textContent+=' '+(document.documentElement.lang?.startsWith('en')?'Stock reversal evidence must be reviewed before dispatch.':'يلزم التحقق من عكس المخزون قبل إرسال المرتجع.');
  if(r.sameDay===false&&r.executionState==='none')notice.textContent+=' '+t('expired');
  const actions=el('div',undefined,'diw-review-actions'),result=el('div',undefined,'diw-audit-result');result.setAttribute('role','status');result.setAttribute('aria-live','polite');
  const close=el('button',t('close'),'secondary-btn');close.type='button';close.autofocus=true;close.addEventListener('click',closeReview);
  const locked=el('button',t('locked'),'secondary-btn');locked.type='button';locked.disabled=true;
  const id=owner,n=seq,revision=model.revision,mode=model.mode;
  const validView=()=>current(id,n)&&canRow(rowById(r.issueId))&&reviewDialog===d&&d.open&&model?.revision===revision&&model.mode===mode;
  let pending=false;const controls=[];
  async function invoke(action,event){
   if(!event.isTrusted||pending||!validView()||!uuid(r.issueId))return;
   const financial=['issue','resume'].includes(action);if(financial){pending=true;const accepted=await confirmAction(t('writeConfirm'));pending=false;if(accepted&&validView()){closeReview();void runFinancial(r.issueId,revision,action);}return;}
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
     if(action==='audit'&&x.laterCollectionRemoteVerified===true&&x.localReceiptBindingVerified===false&&Number.isSafeInteger(x.laterPaymentCount)&&x.laterPaymentCount>0&&x.laterPaymentCount<=20&&[x.laterCollected,x.remoteOutstanding].every(v=>typeof v==='string'&&/^\d{1,12}\.\d{2}$/.test(v))){result.append(el('p',t('laterRemote'),'daftra-foundation-warning'));const later=el('dl',undefined,'diw-details');detail(later,'laterCount',x.laterPaymentCount);detail(later,'laterAmount',x.laterCollected+' '+t('currency'));detail(later,'laterOutstanding',x.remoteOutstanding+' '+t('currency'));result.append(later);}
     if(action==='audit'&&x.linkedHistoricalCoverageMatch===true){const counts=el('dl',undefined,'diw-details');detail(counts,'branchRefunds',x.branchRefundCount);detail(counts,'branchCredits',x.branchCreditCount);result.append(counts);}
     if(action==='audit'&&typeof x.linkedCoverageReason==='string'&&/^[A-Z0-9_]{1,90}$/.test(x.linkedCoverageReason))result.append(el('p',x.linkedCoverageReason,'diw-audit-code'));
     if(action==='audit'&&typeof x.extendedReviewReason==='string'&&/^[A-Z0-9_]{1,90}$/.test(x.extendedReviewReason))result.append(el('p',x.extendedReviewReason,'diw-audit-code'));
     if(action==='audit'&&x.accountMappingVerified!==true&&typeof x.accountNativeReason==='string'&&/^[A-Z0-9_]{1,90}$/.test(x.accountNativeReason))result.append(el('p',x.accountNativeReason,'diw-audit-code'));
     if(typeof x.reason==='string'&&/^[A-Z0-9_]{1,90}$/.test(x.reason))result.append(el('p',x.reason,'diw-audit-code'));
    }
   }catch{if(validView())result.replaceChildren(el('p',t('held')));}
   finally{pending=false;if(validView()&&!financial)controls.forEach(x=>x.disabled=false);}
  }
  if(canCorrection()&&uuid(r.issueId)&&r.status==='complete'&&r.executionState==='complete'){
   const section=el('section',undefined,'daftra-foundation-card'),check=el('button',t('refundCheck'),'secondary-btn'),out=el('div',undefined,'diw-audit-result');out.setAttribute('role','status');out.setAttribute('aria-live','polite');check.type='button';section.append(el('h4',t('refundTitle')),el('p',t('refundCorrectionLocked')),check,out);controls.push(check);
   check.addEventListener('click',async event=>{
    if(!event.isTrusted||pending||!validView())return;
    pending=true;controls.forEach(x=>x.disabled=true);out.replaceChildren(el('p',t('checking')));
    try{
     const {data,error}=await window.customerSupabase.functions.invoke('daftra-execution',{body:{action:'refund_review',issueId:r.issueId,revision}});
     if(!validView())return;
     if(error||data?.buildTag!=='P0929_REFUND_REVIEW'||data.writeAttempts!==0||data.dispatchAllowed!==false||data.retryAllowed!==false||data.localConfirmationAllowed!==false||data.refundPostingVerified!==false||data.unlockAllowed!==false)throw Error('unsafe response');
     const code=typeof data.reason==='string'&&/^[A-Z0-9_]{1,90}$/.test(data.reason)?data.reason:'';
     const money=v=>typeof v==='string'&&/^\d{1,12}\.\d{2}$/.test(v),day=v=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(v),count=v=>Number.isInteger(v)&&v>=0&&v<=100;
     if(!['PREVIEW_ONLY','REVIEW_REQUIRED'].includes(data.status)||!day(data.invoiceDate)||!day(data.proposedRefundDate)||!money(data.gross)||!count(data.refundCount)||!count(data.creditCount)){out.replaceChildren(el('p',t('refundUnavailable')+' '+code));return;}
     const list=el('dl',undefined,'diw-details');detail(list,'refundOriginalDate',data.invoiceDate);detail(list,'refundDate',data.proposedRefundDate);detail(list,'gross',data.gross+' '+t('currency'));detail(list,'refundCount',data.refundCount);detail(list,'refundCreditCount',data.creditCount);
     if(data.status==='PREVIEW_ONLY'&&data.originalFinancialReviewMatched===true&&data.refundCount===0&&data.creditCount===0&&[data.collected,data.outstanding,data.maximumCashReturn].every(money)&&typeof data.stockReviewRequired==='boolean'){
      detail(list,'refundCollected',data.collected+' '+t('currency'));detail(list,'refundDue',data.outstanding+' '+t('currency'));detail(list,'refundCashCap',data.maximumCashReturn+' '+t('currency'));out.replaceChildren(el('p',t('refundReady')),list);if(data.stockReviewRequired)out.append(el('p',t('refundStock'),'daftra-foundation-warning'));
     }else if(data.status==='REVIEW_REQUIRED'&&(data.refundCount+data.creditCount)>0&&money(data.observedRefundTotal)){
      detail(list,'refundObserved',data.observedRefundTotal+' '+t('currency'));out.replaceChildren(el('p',t('refundExisting'),'daftra-foundation-warning'),list);
     }else out.replaceChildren(el('p',t('refundUnavailable')+' '+code));
    }catch{if(validView())out.replaceChildren(el('p',t('refundUnavailable')));}
    finally{pending=false;if(validView())controls.forEach(x=>x.disabled=false);}
   });
   const reversePreview=el('button',t('refundPaymentPreview'),'secondary-btn'),reverseOut=el('div',undefined,'diw-audit-result');
   reversePreview.type='button';reverseOut.setAttribute('role','status');reverseOut.setAttribute('aria-live','polite');section.append(reversePreview,reverseOut);controls.push(reversePreview);
   reversePreview.addEventListener('click',async event=>{
    if(!event.isTrusted||pending||!validView())return;pending=true;controls.forEach(x=>x.disabled=true);reverseOut.replaceChildren(el('p',t('checking')));
    try{
     const {data,error}=await window.customerSupabase.functions.invoke('daftra-execution',{body:{action:'correction_refund_prepare',issueId:r.issueId,revision}});
     if(!validView())return;
     const money=v=>typeof v==='string'&&/^\d{1,12}\.\d{2}$/.test(v),day=v=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(v),count=v=>Number.isInteger(v)&&v>=0&&v<=40,methods={cash:'laterCash',bank:'laterBank',manual_payment_20:'laterCard'};
     if(error||data?.buildTag!=='P0929D3_CORRECTION_REFUND'||data.writeAttempts!==0||data.dispatchAllowed!==false||data.retryAllowed!==false||data.localConfirmationAllowed!==false||data.unlockAllowed!==false||typeof data.canSend!=='boolean')throw Error('unsafe');
     const code=typeof data.reason==='string'&&/^[A-Z0-9_]{1,90}$/.test(data.reason)?data.reason:'';
     if(data.status!=='PREVIEW_ONLY'||data.paymentEvidenceMatched!==true||![data.gross,data.reversedTotal,data.uncollected].every(money)||!day(data.proposedDate)||!count(data.paymentCount)||!count(data.laterPaymentCount)||data.laterPaymentCount>data.paymentCount||typeof data.stockReviewRequired!=='boolean'||!Array.isArray(data.payments)||data.payments.length!==data.paymentCount||!data.payments.every(x=>money(x.amount)&&Number(x.amount)>0&&Object.hasOwn(methods,x.method)&&x.treasuryId===(x.method==='cash'?'1':'2')&&day(x.date))){reverseOut.replaceChildren(el('p',(code==='REFUND_FRESH_COVERAGE_HOLD'?t('refundRefresh'):t('refundUnavailable'))+' '+code));return;}
     const cent=x=>BigInt(x.replace('.',''));if(cent(data.gross)!==cent(data.reversedTotal)+cent(data.uncollected)||data.payments.reduce((a,x)=>a+cent(x.amount),0n)!==cent(data.reversedTotal))throw Error('total');
     const dl=el('dl',undefined,'diw-details');detail(dl,'gross',data.gross+' '+t('currency'));detail(dl,'refundReversedTotal',data.reversedTotal+' '+t('currency'));detail(dl,'refundDue',data.uncollected+' '+t('currency'));detail(dl,'refundPaymentCount',data.paymentCount);detail(dl,'refundLaterCount',data.laterPaymentCount);detail(dl,'refundDate',data.proposedDate);
     reverseOut.replaceChildren(el('p',t('refundPaymentVerified')),dl);
     if(data.paymentCount===0)reverseOut.append(el('p',t('refundNoPayment')));
     for(const [index,x] of data.payments.entries()){const receipt=el('dl',undefined,'diw-details');detail(receipt,'refundCollected',(index+1)+'. '+x.amount+' '+t('currency')+' — '+t(methods[x.method]));detail(receipt,'refundTreasury',x.treasuryId);detail(receipt,'refundOriginalReceiptDate',x.date);reverseOut.append(receipt);}
     if(data.stockReviewRequired)reverseOut.append(el('p',t('refundStock'),'daftra-foundation-warning'));
     if(data.canSend!==true||data.stockReviewRequired!==false){reverseOut.append(el('p',t('correctionDisabled'),'daftra-foundation-warning'));return;}
      const reason=el('textarea'),label=el('label'),send=el('button',t('correctionSend'),'secondary-btn');
      reason.maxLength=300;reason.rows=3;label.append(el('span',t('correctionReason')),reason);send.type='button';reverseOut.append(label,send);
      send.addEventListener('click',async ev=>{
       if(!ev.isTrusted||pending||!validView()||!send.isConnected||send.disabled)return;
       const why=reason.value.trim();if(why.length<3||why.length>300||/[<>\x00-\x1f]/.test(why)){reason.setCustomValidity(t('correctionReasonRequired'));reason.reportValidity();return;}
       reason.setCustomValidity('');pending=true;controls.forEach(x=>x.disabled=true);send.disabled=true;
       try{
        const accepted=await confirmAction(t('correctionConfirm'));if(!validView()||!accepted){send.disabled=false;return;}
        reverseOut.replaceChildren(el('p',t('checking')));
        const {data:reply,error:failure}=await window.customerSupabase.functions.invoke('daftra-execution',{body:{action:'correction_refund_send',issueId:r.issueId,revision,confirmFullReversal:true,date:data.proposedDate,expectedGross:data.gross,expectedReversed:data.reversedTotal,reason:why}});
        if(!validView())return;
        if(failure||reply?.buildTag!=='P0929D3_CORRECTION_REFUND'||![0,1].includes(reply.writeAttempts)||reply.dispatchAllowed!==false||reply.retryAllowed!==false)throw Error('unsafe');
        if(reply.status==='COMPLETE'&&reply.released===true&&reply.financialVerified===true&&reply.unlockAllowed===true){publishFinancialChange(owner,'refund');closeReview();await load();return;}
        const code=typeof reply.reason==='string'&&/^[A-Z0-9_]{1,90}$/.test(reply.reason)?reply.reason:'';
        reverseOut.replaceChildren(el('p',t(reply.pending||reply.claimRecorded?'refundPending':'refundUnavailable')+' '+code,'daftra-foundation-warning'));
       }catch{if(validView())reverseOut.replaceChildren(el('p',t('refundPending'),'daftra-foundation-warning'));}
       finally{pending=false;if(validView())controls.forEach(x=>x.disabled=false);}
      });reason.addEventListener('input',()=>reason.setCustomValidity(''));
    }catch{if(validView())reverseOut.replaceChildren(el('p',t('refundUnavailable')));}
    finally{pending=false;if(validView())controls.forEach(x=>x.disabled=false);}
   });
   const resume=el('button',t('refundResume'),'secondary-btn'),stateOut=el('div',undefined,'diw-audit-result');
   resume.type='button';stateOut.setAttribute('role','status');stateOut.setAttribute('aria-live','polite');section.append(resume,stateOut);controls.push(resume);
   resume.addEventListener('click',async event=>{
    if(!event.isTrusted||pending||!validView())return;pending=true;controls.forEach(x=>x.disabled=true);stateOut.replaceChildren(el('p',t('checking')));
    try{
     const {data,error}=await window.customerSupabase.functions.invoke('daftra-execution',{body:{action:'correction_refund_recover',issueId:r.issueId,revision}});
     if(!validView())return;
     if(error||data?.buildTag!=='P0929D3_CORRECTION_REFUND'||data.writeAttempts!==0||data.dispatchAllowed!==false||data.retryAllowed!==false)throw Error('unsafe');
     const code=typeof data.reason==='string'&&/^[A-Z0-9_]{1,90}$/.test(data.reason)?data.reason:'';
     if(data.status==='COMPLETE'&&data.released===true&&data.financialVerified===true&&data.unlockAllowed===true){publishFinancialChange(owner,'refund');closeReview();await load();return;}const recoveryCode=typeof data.recoveryReason==='string'&&/^[A-Z0-9_]{1,90}$/.test(data.recoveryReason)?data.recoveryReason:code;const recoveryStage=typeof data.recoveryStage==='string'&&/^[A-Z_]{1,40}$/.test(data.recoveryStage)?data.recoveryStage:'';stateOut.replaceChildren(el('p',data.pending===true||data.claimRecorded===true?t('refundPending'):t('refundUnavailable')));if(recoveryCode)stateOut.append(el('p',[recoveryCode,recoveryStage].filter(Boolean).join(' · ')));
    }catch{if(validView())stateOut.replaceChildren(el('p',t('refundUnavailable')));}
    finally{pending=false;if(validView())controls.forEach(x=>x.disabled=false);}
   });
   d.append(section);
  }
  if(canLater()&&uuid(r.issueId)&&r.status==='complete'&&r.executionState==='complete'){
   const panel=el('section',undefined,'daftra-foundation-card'),heading=el('h4',t('laterTitle')),out=el('p');out.setAttribute('role','status');const check=el('button',t('laterCheck'),'secondary-btn');check.type='button';
   const amount=el('input'),reference=el('input'),method=el('select'),submit=el('button',t('laterSubmit'),'secondary-btn'),recover=el('button',t('laterRecover'),'secondary-btn');
   amount.type='number';amount.min='0.01';amount.step='0.01';amount.inputMode='decimal';reference.type='text';reference.maxLength=96;reference.autocomplete='off';method.append(new Option('—',''));for(const [v,k] of [['cash','laterCash'],['bank','laterBank'],['manual_payment_20','laterCard']])method.append(new Option(t(k),v));submit.type=recover.type='button';submit.disabled=true;recover.disabled=true;
   const label=(k,input)=>{const l=el('label');l.append(el('span',t(k)),input);return l;};const fields=el('div',undefined,'diw-details');fields.hidden=true;fields.append(label('laterValue',amount),label('laterReceipt',reference),label('laterMethod',method),submit);
   recover.hidden=true;panel.append(heading,check,out,fields,recover);let state=null;
   const paint=()=>{const ready=state?.canSend===true&&!state.pending;fields.hidden=!ready;submit.disabled=!ready;recover.hidden=state?.pending!==true;recover.disabled=state?.pending!==true;if(state?.outstanding)amount.max=state.outstanding;};
   async function later(action,event,payload={}){
    if(!event.isTrusted||pending||!validView())return;
    pending=true;check.disabled=submit.disabled=recover.disabled=true;controls.forEach(x=>x.disabled=true);out.textContent=t('checking');
    try{
     const {data,error}=await window.customerSupabase.functions.invoke('daftra-execution',{body:{action,issueId:r.issueId,revision,...payload}});if(!validView())return;
     if(error||data?.buildTag!=='P0928_LATER_COLLECTION'||data.dispatchAllowed!==false||data.retryAllowed!==false||data.localConfirmationAllowed!==false||!Number.isInteger(data.writeAttempts)||data.writeAttempts<0||data.writeAttempts>1)throw Error('response');
     if(action==='later_status'&&data.status==='READ_ONLY'&&typeof data.outstanding==='string'&&/^\d{1,12}\.\d{2}$/.test(data.outstanding)&&typeof data.pending==='boolean'&&typeof data.canSend==='boolean'){
      state=data;out.textContent=t('laterBalance')+': '+data.outstanding+' '+t('currency')+' — '+(data.pending?t('laterPending'):data.canSend?'':t('laterClosed'));
     }else if(data.status==='COMPLETE'&&['later_collect','later_recover'].includes(action)&&data.reason==='LATER_RECEIPT_LINKED'&&data.pending===false&&typeof data.outstanding==='string'&&/^\d{1,12}\.\d{2}$/.test(data.outstanding)){state={canSend:false,pending:false};out.textContent=t('laterSuccess')+' — '+t('laterBalance')+': '+data.outstanding+' '+t('currency');amount.value=reference.value='';method.value='';publishFinancialChange(owner,'later_collection');}
     else{state={canSend:false,pending:data.pending===true};out.textContent=(data.pending?t('laterPending'):t('laterUnavailable'))+(typeof data.reason==='string'&&/^[A-Z0-9_]{1,90}$/.test(data.reason)?' — '+data.reason:'');}
    }catch{if(validView()){state={canSend:false,pending:false};out.textContent=t('laterUnavailable');}}
    finally{pending=false;if(validView()){check.disabled=false;controls.forEach(x=>x.disabled=false);paint();}}
   }
   check.addEventListener('click',e=>later('later_status',e));recover.addEventListener('click',e=>later('later_recover',e));
   submit.addEventListener('click',async e=>{if(!e.isTrusted||pending||!validView()||state?.canSend!==true)return;const raw=amount.value.trim(),value=Number(raw),ref=reference.value.trim().toLowerCase(),m=method.value;if(!/^\d{1,8}(?:\.\d{1,2})?$/.test(raw)||!Number.isFinite(value)||value<=0||value>Number(state.outstanding)||!['cash','bank','manual_payment_20'].includes(m)||!/^[a-z0-9/_-]{3,96}$/.test(ref)){out.textContent=t('laterInvalid');return;}if(!window.confirm(t('laterConfirm')))return;const date=new Date(Date.now()+10800000).toISOString().slice(0,10);await later('later_collect',e,{amount:value.toFixed(2),date,method:m,receiptReference:ref});});
   d.append(panel);
  }
  if(uuid(r.issueId)){
   const choices=[['status','issueStatus'],['preview','planPreview']];
   if(requestIssue)choices.push(['issue','issueNow']);
   if(recoverIssue)choices.push(['resume','resumeNow']);
   if(['complete','remote_verified'].includes(r.executionState))choices.push(['audit','audit']);
   if(['sent_unknown','hold','remote_verified'].includes(r.executionState))choices.push(['recover','recover']);
   for(const [action,label] of choices){const button=el('button',t(label),'secondary-btn');button.type='button';button.addEventListener('click',event=>invoke(action,event));controls.push(button);actions.append(button);}
  }else result.append(el('p',t('ownOnly')));
  if(!uuid(r.issueId)||(!requestIssue&&!recoverIssue))actions.append(locked);actions.append(close);d.prepend(title,notice,details);d.append(result,actions);
  d.addEventListener('close',()=>{if(reviewDialog===d)reviewDialog=null;d.remove();if(trigger?.isConnected&&can()&&online())trigger.focus();});
  host.append(d);reviewDialog=d;try{d.showModal();close.focus();}catch{closeReview();}
 }

 function record(r){const box=el('details',undefined,'daftra-foundation-card diw-record');box.append(el('summary',`${r.requestNumber} — ${r.customerName} — ${r.executionState?state(r):t(r.status==='preview_only'?'pending':'waiting')}`));const info=el('dl',undefined,'diw-details');detail(info,'date',r.executionDate);detail(info,'visits',r.visitCount);if(r.status!=='preview_only'){detail(info,'net',r.net.toFixed(2));detail(info,'gross',r.gross.toFixed(2));}if(['complete','reversed'].includes(r.executionState)&&r.verifiedNumber)detail(info,r.executionState==='reversed'?'reversed':'complete',r.verifiedNumber);if(r.executionState==='reversed'&&r.refundId)detail(info,'refundId',String(r.refundId));box.append(info);const table=el('table',undefined,'daftra-engine-table'),head=el('thead'),hr=el('tr');for(const k of ['line','qty','price'])hr.append(el('th',t(k)));head.append(hr);table.append(head);const body=el('tbody');for(const line of r.lines){const row=el('tr');for(const value of [line.name,line.quantity,line.unitPrice.toFixed(2)])row.append(el('td',value));body.append(row);}table.append(body);const scroll=el('div',undefined,'daftra-engine-table-wrap');scroll.append(table);box.append(scroll);if(canRow(r)&&r.executionState!=='reversed'&&(r.status==='awaiting_issue'||r.status==='complete')){box.append(timeline(r));box.open=r.issueId===focusIssue;box.addEventListener('toggle',()=>{if(box.open&&focusIssue!==r.issueId&&!run){focusIssue=r.issueId;progress=null;schedulePoll(0);}});}if(canRow(r)&&r.executionState!=='reversed'&&(r.status==='awaiting_issue'||r.status==='complete')){const review=el('button',t('reviewIssue'),'secondary-btn diw-review-trigger');review.type='button';review.disabled=Boolean(run);review.addEventListener('click',()=>openReview(r,review));box.append(review);}return box;}
 function renderRows(host){host.replaceChildren();if(!model)return;const list=model[tab],q=query.trim().toLocaleLowerCase();const filtered=list.filter(r=>`${r.requestNumber} ${r.customerName}`.toLocaleLowerCase().includes(q));if(!filtered.length){host.append(el('p',list.length?'—':t(tab==='queue'?'emptyQueue':tab==='completed'?'emptyCompleted':'emptyPreview')));return;}for(const r of filtered)host.append(record(r));}
 function render(){closeReview();const host=root();if(!host)return;host.replaceChildren();host.hidden=!active||owner!==actor()||!actor()||!window.PermissionEngine?.can?.(screen,'view');if(host.hidden)return;if(!can()){host.append(el('p',t('denied')));return;}const toolbar=el('div',undefined,'diw-toolbar');toolbar.append(el('h3',t('title')));const refresh=el('button',t('refresh'),'secondary-btn');refresh.type='button';refresh.disabled=busy||Boolean(run)||!online();refresh.addEventListener('click',load);toolbar.append(refresh);const ready=canExecute()&&model?.queue.some(r=>uuid(r.issueId)&&['none','reserved'].includes(r.executionState)&&(model.mode==='live'||r.controlledLive===true));host.append(toolbar,el('p',canExecute()?t(ready?'controlledNotice':'notice'):t('scopedReadOnly'),'daftra-foundation-warning'));const state=el('p',!online()?t('offline'):busy?t('loading'):failed?t('failed'):ready?t('ready'):'','daftra-settings-status');state.hidden=!state.textContent;state.setAttribute('role','status');host.append(state);if(!model||busy||failed||!online())return;
 const metrics=el('div',undefined,'diw-metrics');for(const k of ['queue','preview','completed']){const m=el('div',undefined,'daftra-foundation-card');m.append(el('p',t(k)),el('strong',model[k].length));metrics.append(m);}host.append(metrics,el('p',t('limit')));const tabs=el('div',undefined,'diw-tabs');for(const k of ['queue','preview','completed']){const b=el('button',t(k),'secondary-btn');b.type='button';b.setAttribute('aria-pressed',String(k===tab));b.addEventListener('click',()=>{if(run)return;tab=k;query='';render();});b.disabled=Boolean(run);tabs.append(b);}host.append(tabs);const input=el('input',undefined,'diw-search');input.type='search';input.placeholder=t('search');input.setAttribute('aria-label',t('search'));input.value=query;input.disabled=Boolean(run);const rows=el('div');input.addEventListener('input',()=>{query=input.value;renderRows(rows);});host.append(input,rows);renderRows(rows);}
 async function load(){if(!active||owner!==actor()||!can()||!online()||busy||!window.customerSupabase)return;const id=actor(),n=++seq;busy=true;model=null;failed=false;render();try{const {data,error}=await window.customerSupabase.rpc('daftra_p0914_workspace');if(!current(id,n))return;if(error||!valid(data))throw Error('WORKSPACE_INVALID');model=data;}catch{if(current(id,n)){failed=true;model=null;}}finally{if(current(id,n)){busy=false;render();if(model)afterLoad();}}}
 function onViewChanged(name){const next=name===screen;if(next&&active&&owner===actor()&&model&&can()){render();afterLoad();return;}clear();active=next;owner=actor();if(!active){handoff=null;}render();if(active&&can()&&online())void load();}
 window.addEventListener('petatoe-language-changed',render);window.addEventListener('customer-auth-ready',()=>onViewChanged(active?screen:''));window.addEventListener('kyum-navigation-permissions-applied',()=>{if(!active)return;if(owner!==actor()||!can()||!canExecute()){clear();owner=actor();render();if(can()&&online())void load();return;}render();});window.addEventListener('offline',()=>{clear();render();});window.addEventListener('online',()=>{render();if(active&&can())void load();});window.addEventListener('pagehide',()=>onViewChanged(''));
 window.DaftraInvoiceWorkspace=Object.freeze({onViewChanged,beginHandoff,runInline,confirm:confirmAction,buildTag:'P0922_R2'});
})();
