import {calendarRange,moveCalendar,calendarEntries,observedConflict} from './contracts-calendar.mjs';
import {ContractCore} from './contracts-core.mjs';
function contractReconciliationRows(b,r){
 const money=v=>{const s=String(v);if(v===null||!/^\d{1,10}(?:\.\d{1,2})?$/.test(s))throw Error("P10_RECON_MONEY");const [a,d=""]=s.split(".");return Number(a)*100+Number(d.padEnd(2,"0"))};
 let m;
 try{
  if(b?.state!=="calculated"||b.source!=="petatoe_contract"||b.dispatch_allowed!==false)throw Error("P10_RECON_LOCAL");
  m=Object.fromEntries(["contract_value","received","receipt_matched","receipt_pending","billed","applied","remaining_credit","invoice_due","remaining_contract_payments","unbilled"].map(k=>[k,money(b[k])]));
  if(m.receipt_matched+m.receipt_pending!==m.received||m.applied!==Math.min(m.received,m.billed)||m.remaining_credit!==m.received-m.applied||m.invoice_due!==m.billed-m.applied||m.remaining_contract_payments+m.received!==m.contract_value||m.unbilled+m.billed!==m.contract_value||![b.invoice_count,b.pending_issue_count].every(v=>Number.isSafeInteger(v)&&v>=0))throw Error("P10_RECON_LOCAL");
 }catch{return {state:"hold",rows:[]}}
 const local=[["receipts",m.received,null],["invoices",m.billed,null],["applied",m.applied,null],["remaining",m.remaining_credit,null],["due",m.invoice_due,null],["contract_due",m.remaining_contract_payments,null],["contract_value",m.contract_value,m.contract_value],["unbilled",m.unbilled,null]];
 const fallback={state:"local_only",rows:local,m,invoiceCount:b.invoice_count};
 try{
  if(r?.ledgerOnly===true){
   if(r.state!=="review"||r.observed!==true||r.reason!=="P10_OPENING_CREDIT_LEDGER_OBSERVED"||r.writeAttempts!==0||r.availableCredit!==null||r.refundDue!==null||["allocationAllowed","refundAllowed","financialPostingVerified","dispatchAllowed","retryAllowed"].some(k=>r[k]!==false)||typeof r.singleActiveContract!=="boolean"||!Number.isFinite(Date.parse(r.asOf)))return fallback;
   const ledger={credit:money(r.customerLedger?.credit),debit:money(r.customerLedger?.debit)};
   if(ledger.credit!==0&&ledger.debit!==0)return fallback;
   const rows=local.map(x=>x[0]==="remaining"&&r.singleActiveContract?[x[0],x[1],ledger.credit]:x);
   const ledgerDelta=r.singleActiveContract?ledger.credit-ledger.debit-(m.remaining_credit-m.invoice_due):null;
   const review=!r.singleActiveContract||b.pending_issue_count>0||m.receipt_pending>0;
   return {state:review?"ledger_review":ledgerDelta===0?"ledger_match":"ledger_difference",rows,m,invoiceCount:b.invoice_count,ledger,ledgerDelta,asOf:r.asOf,ledgerOnly:true};
  }
  if(r?.state!=="review"||r.observed!==true||r.writeAttempts!==0||r.availableCredit!==null||r.refundDue!==null||["allocationAllowed","refundAllowed","financialPostingVerified","dispatchAllowed","retryAllowed"].some(k=>r[k]!==false)||!["P10_POOLED_DOCUMENTS_OBSERVED","P10_POOLED_PENDING_LOCAL_EVIDENCE"].includes(r.reason)||!Number.isFinite(Date.parse(r.asOf)))return fallback;
  const q=Object.fromEntries(["contractReceiptTotal","sessionGross","sessionCredit","sessionOutstanding","otherCredit","otherOutstanding"].map(k=>[k,money(r[k])]));
  if(q.sessionCredit+q.sessionOutstanding!==q.sessionGross||![r.pendingReceiptCount,r.reviewCount,r.linkedCount,r.unissuedCount].every(v=>Number.isSafeInteger(v)&&v>=0))return fallback;
  const values=[q.contractReceiptTotal,q.sessionGross,q.sessionCredit,q.contractReceiptTotal>=q.sessionCredit?q.contractReceiptTotal-q.sessionCredit:null,q.sessionOutstanding,m.contract_value>=q.contractReceiptTotal?m.contract_value-q.contractReceiptTotal:null,m.contract_value,m.contract_value>=q.sessionGross?m.contract_value-q.sessionGross:null];
  const rows=local.map((x,i)=>[x[0],x[1],values[i]]);
  let ledger=null;
  if(r.customerLedger){const credit=money(r.customerLedger.credit),debit=money(r.customerLedger.debit);if(credit===0||debit===0)ledger={credit,debit}}
  const ledgerDelta=ledger&&values[3]!==null?ledger.credit-ledger.debit-(values[3]-values[4]):null;
  const review=ledgerDelta!==0||r.pendingReceiptCount>0||r.reviewCount>0||b.pending_issue_count>0||m.receipt_pending>0||q.otherCredit>0||q.otherOutstanding>0||!ledger||values.some(v=>v===null)||r.linkedCount!==b.invoice_count;
  return {state:review?"review":rows.every(x=>x[1]===x[2])?"observed":"difference",rows,m,invoiceCount:b.invoice_count,ledger,ledgerDelta,asOf:r.asOf,otherCredit:q.otherCredit,otherOutstanding:q.otherOutstanding};
 }catch{return fallback}
}
function filterContractRows(items,query,status){
 const q=String(query??"").trim().toLocaleLowerCase();
 return items.filter(c=>(!status||c.status===status)&&(!q||[c.contract_number,c.contract_type,c.customer_name,c.status].some(v=>String(v??"").toLocaleLowerCase().includes(q))));
}
function contractSessionIdentity(c,s,total){
 const n=String(c?.number??"");
 const request=String(s?.request_number??"").trim();
 return {contractNumber:/^CTR-[0-9]{4}-[0-9]{7,12}$/.test(n)?n:"—",appointmentNumber:request&&!/^[0-9a-f-]{36}$/i.test(request)?request:"—",session:String(s.ordinal)+"/"+String(total)};
}
function openingCreditDisplayModel(f){
 const amount=v=>{if(!["number","string"].includes(typeof v)||!/^\d{1,12}(?:\.\d{1,2})?$/.test(String(v)))throw Error("P10_OPENING_CREDIT_DISPLAY");const [a,d=""]=String(v).split(".");const n=Number(a)*100+Number(d.padEnd(2,"0"));if(!Number.isSafeInteger(n))throw Error("P10_OPENING_CREDIT_DISPLAY");return n};
 try{
  const total=amount(f?.opening_credit_total??0),evidence=f?.opening_credit_evidence??[];
  if(!Array.isArray(evidence)||evidence.length>1000)return null;
  const seen=new Set(),rows=evidence.map(x=>{const kind=x.source_kind,no=String(x.source_number??""),journal=String(x.journal_number??""),date=String(x.source_date??""),v=amount(x.amount);if(!["income","refund_receipt"].includes(kind)||!/^\d+$/.test(no)||!/^\d+$/.test(journal)||!/^\d{4}-\d{2}-\d{2}$/.test(date)||seen.has(journal)||v<=0||!Number.isFinite(Date.parse(x.approved_at)))throw Error("P10_OPENING_CREDIT_DISPLAY");seen.add(journal);return {kind,no,journal,date,amount:v,approvedAt:x.approved_at}});
  if(rows.reduce((n,x)=>n+x.amount,0)!==total)return null;
  return {amount:total,rows};
 }catch{return null}
}
function contractInvoiceDisplayRows(detail,remoteRows){
 const amount=v=>{if(!["number","string"].includes(typeof v)||!/^\d{1,10}(?:\.\d{1,2})?$/.test(String(v)))throw Error("P10_INVOICE_DISPLAY");const [a,b=""]=String(v).split(".");return Number(a)*100+Number(b.padEnd(2,"0"))};
 if(!Array.isArray(detail?.invoices)||!Array.isArray(detail?.sessions))return [];
 return detail.invoices.filter(i=>i.status==="صادرة").map(i=>{
  const sessions=detail.sessions.filter(s=>s.request_id===i.request_id),ordinal=sessions.length===1?sessions[0].ordinal:null;
  let total=null;try{total=amount(i.amount)}catch{}
  const row={ordinal,number:String(i.number??"—"),date:String(i.date??"—"),total,paid:null,credit:null,due:null,id:null,state:"unknown"};
  try{const hits=Array.isArray(remoteRows)?remoteRows.filter(r=>r.ordinal===ordinal&&String(r.number)===row.number):[];if(hits.length!==1)return row;const r=hits[0],paid=amount(r.paid),due=amount(r.due),credit=amount(r.credit);
   if(total===null||amount(r.total)!==total||r.date!==row.date||paid+due!==total||credit>paid||!/^[1-9]\d{0,14}$/.test(String(r.id))||remoteRows.filter(x=>String(x.id)===String(r.id)).length!==1)return row;
   return {...row,paid,credit,due,id:String(r.id),state:due===0?"paid":paid===0?"unpaid":"partial"};
  }catch{return row}
 });
}
function contractStatusTone(status){
 const s=String(status??"").trim().toLowerCase();
 if(["مكتمل","مكتملة","نشط","مسددة","paid","completed","active"].includes(s))return "green";
 if(["مسند","assigned"].includes(s))return "blue";
 if(["قيد التنفيذ","in progress","in_progress"].includes(s))return "teal";
 if(["مؤجل","مسدد جزئيًا","partial","postponed"].includes(s))return "orange";
 if(["ملغي","ملغى","مرفوض","غير مسددة","unpaid","cancelled","canceled","rejected"].includes(s))return "red";
 if(["بحاجة للمراجعة","review","غير متحقق"].includes(s))return "purple";
 if(["بانتظار التأكيد","pending confirmation"].includes(s))return "gold";
 return "gray";
}
function dashboardExceptions(contracts,sessions,today,remote){
 const by=new Map(contracts.map(c=>[c.id,c])),active=s=>by.get(s.contract_id)?.status==="نشط"&&!s.paused&&!["مكتمل","ملغي","ملغى","مرفوض"].includes(s.status);
 const result={late:[],invoice:[],pending:[],payment:[],difference:[],expiring:[],unassigned:[],unknown:[]};
 for(const s of sessions){
  if(active(s)&&s.date&&s.date<today)result.late.push(s);
  if(active(s)&&(!s.team_id||!s.date||!s.time))result.unassigned.push(s);
  if(s.pending===true)result.pending.push(s);
  if(s.status==="مكتمل"&&s.issued===false&&s.pending===false)result.invoice.push(s);
 }
 const end=new Date(today+"T00:00:00Z");end.setUTCDate(end.getUTCDate()+14);const horizon=end.toISOString().slice(0,10);
 for(const c of contracts){
  if(c.status==="نشط"&&c.end_date&&c.end_date<=horizon)result.expiring.push(c);
  const x=remote[c.id];if(x?.difference===true)result.difference.push(c);
  for(const inv of x?.unpaid??[])result.payment.push({...inv,contract_id:c.id});
  if(x?.verified!==true)result.unknown.push(c);
 }
 return result;
}
function init(core){
 const labels={group:["العقود والاشتراكات","Contracts & subscriptions"],contractsDashboard:["لوحة تحكم العقود","Contracts dashboard"],contractsNew:["إنشاء عقد جديد","New contract"],contractsList:["إدارة العقود","Manage contracts"],hold:["نسخة تطوير: المسودات فقط، الحجز والتحصيل غير مفعلين.","Development: drafts only; booking and receipts disabled."],loading:["جار التحميل…","Loading…"],reload:["تحديث","Refresh"],denied:["غير مصرح","Not authorized"],new:["مسودة جديدة","New draft"],name:["اسم العقد","Contract name"],customer:["العميل","Customer"],area:["الحي","Neighborhood"],start:["البداية","Start"],end:["النهاية","End"],map:["رابط الموقع","Map URL"],notes:["ملاحظات","Notes"],service:["الخدمة","Service"],qty:["الكمية","Quantity"],price:["سعر الوحدة شامل الضريبة","VAT-inclusive unit price"],discount:["الخصم","Discount"],duration:["المدة بالدقائق","Duration in minutes"],date:["التاريخ","Date"],time:["الوقت","Time"],team:["السيارة / الفرقة","Vehicle / team"],add:["إضافة جلسة","Add session"],addLine:["إضافة خدمة","Add service"],remove:["حذف","Remove"],copy:["نسخ","Copy"],save:["حفظ المسودة","Save draft"],saved:["تم حفظ المسودة، دون حجز أو تحصيل.","Draft saved; no booking or receipt."],total:["الإجمالي شامل الضريبة","VAT-inclusive total"],drafts:["المسودات","Drafts"],contracts:["العقود المعتمدة","Approved contracts"],sessions:["الجلسات","Sessions"],edit:["فتح","Open"],none:["اختر","Select"],review:["مراجعة الجدولة","Review schedule"],selected:["حدد الجلسات لتطبيق التغيير","Select sessions to apply changes"],applyDay:["تطبيق يوم الأسبوع","Apply weekday"],applyTime:["تطبيق الوقت","Apply time"],applyTeam:["تطبيق السيارة والفرقة","Apply vehicle/team"],step1:["العميل والعقد","Customer & contract"],step2:["السداد","Payment"],step3:["الجلسات والخدمات","Sessions & services"],step4:["الجدولة","Schedule"],step5:["المراجعة","Review"],step6:["النتيجة","Result"],next:["التالي","Next"],back:["السابق","Back"],noReceipt:["لن تُسجل دفعة في هذه النسخة المرشحة. لا يشترط السداد لإنشاء العقد.","No receipt in this candidate. Payment is not required to create a contract."],notVerified:["المواعيد مقترحة فقط؛ لم يتم التحقق من توفرها.","Proposed slots only; availability is unverified."],approve:["إنشاء واعتماد العقد","Create and approve contract"],savedFirst:["احفظ المسودة أولاً","Save draft first"]};
 const en=()=>document.documentElement.lang.toLowerCase().startsWith("en"),t=k=>labels[k]?.[en()?1:0]??k;
 Object.assign(labels,{contractsTemplates:["قوالب العقود والباقات","Contract templates"],contractsSessions:["متابعة الجلسات","Sessions"],contractsReports:["تقارير العقود","Contract reports"],contractsSettings:["إعدادات العقود","Contract settings"],apply:["استخدام القالب","Use template"],archive:["أرشفة","Archive"],templateFromDraft:["حفظ الجلسات كقالب","Save sessions as template"],templateSaved:["تم حفظ القالب فقط","Template saved only"],completed:["الجلسات المكتملة","Completed sessions"],contracted:["القيمة التعاقدية وليست إيرادًا","Contracted value, not revenue"],receiptHold:["التكامل المالي غير مفعل","Financial integration disabled"],calendar:["التقويم","Calendar"],listMode:["القائمة","List"],confirmArchive:["أرشفة القالب؟","Archive template?"],request:["معرف الموعد","Appointment ID"],version:["الإصدار","Version"],templatePending:["تحقق من قائمة القوالب قبل إعادة الحفظ","Check template list before retrying"],limit:["عرض أحدث 1000 جلسة؛ الإجماليات من الخادم لجميع العقود.","Latest 1000 sessions; aggregate totals include all contracts."]});
 Object.assign(labels,{contractsReceipts:["التحصيل والاستحقاقات","Receipts & dues"],contractsRenewals:["تجديد العقود","Renewals"],contractsSettlements:["الإلغاءات والتسويات","Cancellations & settlements"],details:["تفاصيل العقد","Contract details"],invoices:["الفواتير","Invoices"],history:["سجل التغييرات","Change log"],unknown:["غير متحقق","Not verified"],due:["الاستحقاقات المخططة فقط","Planned dues only"],amount:["المبلغ","Amount"],addDue:["إضافة استحقاق","Add due"],saveDue:["حفظ خطة الاستحقاقات","Save due plan"],dueSaved:["تم حفظ خطة الاستحقاقات دون أي قبض","Due plan saved; no receipt"],renew:["إنشاء مسودة تجديد","Create renewal draft"],renewed:["تم إنشاء مسودة تجديد دون حجز أو تحصيل","Renewal draft created, no bookings or receipts"],extend:["تمديد تاريخ النهاية","Extend end date"],reschedule:["إعادة الجدولة","Reschedule"],changed:["تم التحقق من التغيير","Change verified"],print:["طباعة ملخص العقد","Print contract summary"],localOnly:["إجراءات التشغيل مقيدة ببوابة التفعيل؛ لا دفعات أو رد أموال في هذه النسخة.","Operational actions gated; no payments or refunds in this candidate."],settlement:["معاينة الإلغاء فقط — لا تعتبر تسوية مالية أو رصيدًا مستردًا.","Cancellation preview only — not a financial settlement or refund."],protected:["جلسات محمية / بدأت أو لها مستندات","Protected / started or documented sessions"],future:["جلسات لم يبدأ تنفيذها","Unstarted sessions"],uncertain:["لم يتم التحقق من نتيجة العملية؛ أعد فتح التفاصيل قبل المحاولة.","Outcome not verified; reopen detail before retrying."],pickContract:["اختر العقد","Select contract"],pendingAction:["إعادة تحقق من العملية","Recheck operation"],clearDue:["حذف خطة الاستحقاقات","Clear due plan"],confirmDue:["حفظ خطة الاستحقاقات؟ لا يسجل ذلك دفعة.","Save planned dues? This records no payment."],confirmExtend:["تمديد العقد دون تعديل مواعيده؟","Extend contract without changing appointments?"],confirmReschedule:["تعديل الموعد المرتبط؟","Reschedule linked appointment?"],confirmRenew:["إنشاء مسودة جديدة دون حجز؟","Create new draft without booking?"]});
 Object.assign(labels,{receiptEvidence:["إثبات قبض محلي — غير مرسل لدفترة","Local receipt evidence — not sent to Daftra"],declared:["مبالغ أفاد المستخدم باستلامها","Declared received amounts"],unverified:["السداد المؤكد في دفترة: غير متحقق","Verified Daftra receipts: not verified"],remainingDeclared:["متبقي مقابل القبض المعلن فقط","Remaining against declarations only"],receiptDate:["تاريخ الدفعة (الاستلام الفعلي)","Payment date (actual receipt)"],receiptDateHint:["اختر تاريخ استلام المبلغ أو التحويل الفعلي؛ يمكن اختيار تاريخ سابق لتاريخ العقد، بشرط أن تكون الفترة المالية مفتوحة في دفترة. لا يتم تغييره إلى تاريخ اليوم عند الإرسال.","Use the actual receipt or transfer date, including a date before the contract if the Daftra financial period is open. The dispatch does not change it to today."],receiptDateError:["أدخل تاريخ دفعة صحيحًا لا يتجاوز اليوم.","Enter a valid payment date no later than today."],method:["طريقة السداد","Payment method"],reference:["مرجع القبض الفريد","Unique receipt reference"],treasury:["الخزنة / الحساب المعتمد","Approved treasury / account"],routeRequired:["اختر طريقة سداد مرتبطة بخزنة معتمدة.","Choose a payment method linked to an approved treasury."],receiptSave:["حفظ إثبات القبض فقط","Save receipt evidence only"],actual:["أؤكد استلام المبلغ فعليًا","I confirm actual funds were received"],captureHold:["تسجيل إثبات القبض مقفول لحين اعتماد المسار؛ لا إرسال لدفترة.","Receipt evidence capture is gated; no Daftra dispatch."],cash:["نقدي","Cash"],bank:["تحويل بنكي","Bank transfer"],card:["بطاقة / شبكة","Card"],online:["دفع إلكتروني","Online"],cheque:["شيك","Cheque"],reviewRequest:["طلب مراجعة تشغيلية / مالية","Operational / financial review request"],reviewReason:["سبب الطلب","Reason"],reviewKind:["نوع الطلب","Request type"],pause:["إيقاف مؤقت","Pause"],cancel:["إلغاء","Cancel"],amend:["ملحق تعديل","Amendment"],reviewSave:["حفظ طلب المراجعة فقط","Save review request only"],reviewWithdraw:["سحب طلب المراجعة","Withdraw review request"],reviewOpen:["طلب مراجعة مفتوح — لم يُنفذ","Open review — not executed"],reviewClosed:["طلب مسحوب","Withdrawn request"],confirmEvidence:["تأكيد حفظ إثبات قبض حقيقي فقط دون إرسال لدفترة؟","Save evidence of actual receipt only, without Daftra dispatch?"],confirmReview:["حفظ طلب مراجعة دون إلغاء موعد أو رد مبلغ؟","Save a review request without cancelling appointments or refunding?"],confirmWithdraw:["سحب الطلب دون أي أثر مالي أو تشغيلي؟","Withdraw request with no financial or operational effect?"],noFinancialProof:["لا يوجد رصيد مؤكد أو مبلغ استرداد معتمد؛ لا تعتمد على الأرقام المعلنة كتسوية.","No verified balance or authorised refund; declarations are not a settlement."]});
 Object.assign(labels,{operationalHold:["الحالة التشغيلية","Operational state"],paused:["موقوف مؤقتًا — الحجز محفوظ","Paused — reservations retained"],cancelled:["ملغى تشغيليًا","Operationally cancelled"],resume:["استئناف العقد","Resume contract"],executeReview:["تنفيذ الطلب المؤهل","Execute eligible review"],reviewResolved:["طلب منفذ تشغيليًا","Operational review resolved"],operationalGated:["التنفيذ مقيد ببوابة الاختبار؛ الحالات المالية والمنفذة تحتاج تسوية مستقلة.","Execution gated; financial and started cases require separate settlement."],confirmOperate:["تنفيذ الطلب التشغيلي دون رد أموال؟","Execute operational request without refund?"],confirmResume:["استئناف العقد بنفس المواعيد المحجوزة؟","Resume with the existing bookings?"]});
 Object.assign(labels,{alerts:["تنبيهات العقود","Contract alerts"],expiring:["عقد يقترب من النهاية","Contract nearing expiry"],planned_due:["موعد استحقاق مخطط — ليس إثبات مديونية","Planned due date — not verified debt"],receipt_unknown:["دفعة تحتاج مطابقة","Receipt requires reconciliation"],receipt_not_dispatched:["إثبات قبض لم يرسل","Receipt evidence not dispatched"],open_review:["طلب مراجعة مفتوح","Open review"],missed_unstarted:["جلسة تجاوزت موعدها ولم تبدأ","Unstarted session past scheduled date"],schedule_amended:["تم تعديل الجدولة","Schedule amended"],scheduleAmend:["ملحق تعديل مواعيد فقط","Schedule-only amendment"],confirmAmend:["اعتماد تغيير المواعيد المحددة دون تغيير القيمة أو الدفعات؟","Approve selected schedule changes without changing value or receipts?"]});
 Object.assign(labels,{calendarDay:["يوم","Day"],calendarWeek:["أسبوع","Week"],calendarMonth:["شهر","Month"],calendarPrev:["السابق","Previous"],calendarNext:["التالي","Next"],allTeams:["كل الفرق المتاحة","All visible teams"],calendarDraft:["جلسة مقترحة","Proposed session"],calendarBusy:["موعد قائم","Existing appointment"],calendarConflict:["تعارض ظاهر — راجع الموعد","Observed overlap — review slot"],calendarHint:["العرض للقراءة فقط؛ عدم ظهور موعد لا يعني توفر الحجز. التحقق النهائي من المحرك الحالي.","Read-only; no visible booking does not mean availability. Final validation uses existing scheduler."],calendarTruncated:["النتائج غير مكتملة — ضيّق الفترة.","Results incomplete — narrow the range."],calendarEmpty:["لا توجد جلسات ظاهرة في الفترة","No visible sessions in range"],calendarPaused:["موقوف","Paused"]});
 Object.assign(labels,{animals:["الحيوانات في الجلسة","Session pets"],petName:["اسم الحيوان","Pet name"],petType:["النوع","Type"],breed:["السلالة","Breed"],petSize:["الحجم","Size"],addPet:["إضافة حيوان","Add pet"],valueAmend:["ملحق تعديل الخدمات والقيمة","Services and value amendment"],value_amended:["تم تعديل الخدمات والقيمة","Services and value amended"],valueAmendHold:["التعديل المالي للعقود المسددة أو المنفذة أو ذات جدول استحقاقات يحتاج تسوية مستقلة. لا رد أموال تلقائي.","Paid, started, invoiced or payment-plan contracts require separate settlement. No automatic refunds."],confirmValueAmend:["اعتماد القيمة الجديدة والخدمات للجلسة المختارة؟ لا يصدر قبض أو فاتورة أو رد مبلغ.","Approve the selected session changes and revised contract value? No receipt, invoice or refund is created."]});
 Object.assign(labels,{holdSettlement:["إيقاف الجلسات المتبقية لحين التسوية","Hold future sessions pending settlement"],confirmHoldSettlement:["إيقاف الجلسات غير المبدوءة فقط لحين التسوية؟ الحجوزات محفوظة ولا يتم رد مبلغ أو إلغاء العقد.","Hold unstarted future sessions pending settlement? Reservations remain; no refund or final cancellation."],heldSessions:["الجلسات الموقوفة","Held sessions"],settlementPending:["التسوية مفتوحة — لم يتم الإلغاء المالي","Settlement open — no financial cancellation"],futureOnly:["يتم إيقاف الجلسات المستقبلية المؤهلة فقط. الجلسات التي بدأت أو صدرت لها فواتير تظل محمية.","Only eligible future sessions are held; started or invoiced sessions are preserved."]});
 Object.assign(labels,{settlementEvidence:["مراجعة التسوية من السجلات","Settlement evidence"],futureAgreed:["القيمة المتفق عليها للجلسات المستقبلية المؤهلة","Agreed value of eligible future sessions"],protectedAgreed:["القيمة المتفق عليها للجلسات المحمية","Agreed value of protected sessions"],previouslyMatched:["قبض سبق مطابقته — ليس رصيدًا متاحًا","Previously matched receipts — not available credit"],unknownDispatch:["قبض مجهول نتيجة الإرسال","Receipt dispatch outcome unknown"],unsentReceipt:["قبض محلي لم يرسل","Unsent local receipt evidence"],issueHistory:["طلبات إصدار سابقة","Invoice issue history"],invoiceHistory:["مستندات الفواتير المسجلة","Recorded invoice documents"],settlementBlocked:["التسوية المالية مقيدة — لا مبلغ استرداد معتمد","Financial settlement held — no approved refund"],sessionMismatch:["إجمالي الجلسات لا يطابق قيمة العقد — يلزم المراجعة","Session total differs from contract value — review required"]});
 Object.assign(labels,{empty:["لا توجد بيانات لعرضها","No records to display"],bookingGate:["جاهزية الحجز","Booking readiness"],financialGate:["جاهزية التكامل المالي","Financial readiness"],gateOn:["متاح","Available"],gateOff:["غير مفعّل","Not enabled"],role:["الصلاحية","Role"],adminRole:["مدير النظام","System administrator"],prepareOnly:["وضع التجهيز — الإرسال المالي غير مفعّل.","Preparation mode — financial dispatch is not enabled."],operationalOnly:["الحجز وإدارة العقود والتسجيل المحلي للدفعات متاحة؛ إصدار فواتير الجلسات وإرسال الدفعات ورد الأموال إلى دفترة غير مفعّل.","Booking, contract management and local receipt evidence are available; session invoices, receipt dispatch and refunds in Daftra are not enabled."],calendarOnly:["تقويم الجلسات — راجع حالة الجلسة والإصدار المالي قبل التنفيذ.","Session calendar — review session and financial issuance status before execution."],captureReady:["يسجل إثبات القبض محليًا بتاريخ الاستلام الفعلي؛ لا يُرسل مبلغ إلى دفترة.","Records local receipt evidence at the actual collection date; no funds are sent to Daftra."],financialReady:["التكامل المالي متاح للعمليات المؤهلة؛ تحقق من حالة كل عملية.","Financial integration available for eligible operations; verify each operation status."]});
 const keys=new Set(["contractsDashboard","contractsNew","contractsList","contractsTemplates","contractsReports","contractsSettings","contractsReceipts","contractsRenewals","contractsSettlements"]);
 let view="",owner=null,serial=0,data=null,cat=null,admin=null,draft=null,step=0,selected=new Set(),notice="",busy=false,calendar=false,detail=null,detailId="",dueRows=null,pendingChange=null,pendingView="",finance=null,operational=null,detailSerial=0,calData=null,calMode="week",calAnchor="",calTeam="",calSeq=0;
 const uid=()=>window.CustomerAuth?.getState?.().user?.id??null;
 const isAdmin=()=>window.CustomerPermissions?.currentRole?.()==="super_admin";
 const scopedViews=new Set(["contractsDashboard","contractsReports"]);
 const permit=(k,a)=>Boolean(window.PermissionEngine?.canView?.(k)&&window.PermissionEngine?.can?.(k,a));
 const canNew=()=>permit("contractsNew","add");
 const canRemoteReceipt=()=>permit("contractsReceipts","add")&&permit("contractsReceipts","edit");
 const canPooledAudit=()=>permit("contractsSettlements","view");
 const canRefundAudit=()=>permit("contractsSettlements","edit");
 const canApprove=()=>canNew()&&permit("installationRequestNew","add")&&permit("installationSchedule","edit");
 const canDraft=d=>permit("contractsNew",Number(d?.revision||0)>0?"edit":"add");
 const canTemplate=p=>permit("contractsTemplates",p?.template_id||p?.revision?"edit":"add");
 const canChange=k=>({reschedule:()=>permit("contractsList","edit")&&permit("installationSchedule","edit"),extend:()=>permit("contractsRenewals","edit"),renewal_draft:()=>permit("contractsRenewals","add")&&canNew(),due_plan:()=>permit("contractsReceipts","edit"),receipt_evidence:()=>permit("contractsReceipts","add"),settlement_review:()=>permit("contractsSettlements","add"),withdraw_review:()=>permit("contractsSettlements","edit"),execute_review:()=>permit("contractsSettlements","edit")&&permit("installationSchedule","edit"),resume:()=>permit("contractsSettlements","edit")&&permit("installationSchedule","edit"),hold_for_settlement:()=>permit("contractsSettlements","edit")&&permit("installationSchedule","edit"),schedule_amended:()=>permit("contractsSettlements","edit")&&permit("contractsList","edit")&&permit("installationSchedule","edit"),value_amended:()=>permit("contractsSettlements","edit")&&permit("installationRequests","edit")}[k]?.()===true);
 let templateEdit=null,listSearch="",listStatus="",listDetailDialog=null,listDetailRequested=false;
 let dashRemote={},dashFilter="",dashQuery="",dashboardCalendar=false,dashChecking=false,dashCheckedAt="";
 const allowed=()=>Boolean(uid()&&uid()===owner&&window.PermissionEngine?.canView?.(view)&&keys.has(view));
 const captureView=()=>{const a=owner,v=view,n=serial;return ()=>a===owner&&a===uid()&&v===view&&n===serial&&allowed();};
 function renderScoped(h){
  h.append(el("p",en()?"Scoped contract information; financial changes require the applicable workflow.":"بيانات العقود ضمن نطاق صلاحياتك؛ التعديلات المالية تخضع لمسارها المعتمد.","p10-warning"),button(t("reload"),()=>activate(view)));
  if(!data){h.append(el("p",t("loading")));return}
  const c=data.counts;h.append(row(card(t("contracts"),el("strong",c.contracts)),card(t("sessions"),el("strong",c.sessions)),card(t("completed"),el("strong",c.completed)),card(t("contracted"),el("strong",c.contracted_value+" SAR"))));

 }
 const root=()=>document.querySelector('[data-p10-root="'+view+'"]');
 function el(tag,text,cls){const a=document.createElement(tag);if(text!==undefined)a.textContent=String(text);if(cls)a.className=cls;return a}
 function button(label,fn,primary=false){const b=el("button",label,primary?"primary-btn":"secondary-btn");b.type="button";b.addEventListener("click",()=>{const current=captureView();Promise.resolve().then(()=>{if(current())return fn()}).catch(e=>{if(current()){notice=String(e.message??e);render()}})});return b}
 function row(...items){const a=el("div",undefined,"p10-row");a.append(...items);return a}
 function card(title,...items){const a=el("section",undefined,"p10-card");a.append(el("h3",title),...items);return a}
 function field(label,value,fn,type="text"){const l=el("label",undefined,"p10-field"),i=el("input");i.type=type;i.value=value??"";i.addEventListener("input",()=>{fn(i.value)});l.append(el("span",label),i);return l}
 function receiptDateField(value,fn){
  const label=field(t("receiptDate"),value,fn,"date"),input=label.querySelectorAll("input")[0];
  input.required=true;input.min="2000-01-01";input.max=serviceToday();return label
 }
 function validateReceiptDate(value){try{return core.receiptDate(value,serviceToday())}catch{throw Error(t("receiptDateError"))}}
 function sel(label,value,opts,fn,refresh=true){const l=el("label",undefined,"p10-field"),s=el("select"),empty=el("option",t("none"));empty.value="";s.append(empty);for(const o of opts){const a=el("option",o.label);a.value=o.value;s.append(a)}s.value=value??"";s.addEventListener("change",()=>{try{fn(s.value)}catch(e){notice=e.message}if(refresh)render()});l.append(el("span",label),s);return l}
 function approvedReceiptRoutes(){return Array.isArray(cat?.receipt_routes)?cat.receipt_routes.filter(r=>["cash","bank","card","online","cheque"].includes(r?.method)&&typeof r.treasury_label==="string"&&r.treasury_label.trim()):[]}
 function approvedReceiptRoute(method,treasury){return approvedReceiptRoutes().some(r=>r.method===method&&r.treasury_label===treasury)}
 function receiptRouteFields(form,onChange=()=>{}){
  const routes=approvedReceiptRoutes(),treasury=el("label",undefined,"p10-field"),input=el("input");
  input.type="text";input.readOnly=true;input.value=approvedReceiptRoute(form.method,form.treasury_label)?form.treasury_label:"";
  treasury.append(el("span",t("treasury")),input);
  const method=sel(t("method"),input.value?form.method:"",routes.map(r=>({value:r.method,label:t(r.method)})),v=>{
   const r=routes.find(x=>x.method===v);form.method=r?.method??"";form.treasury_label=r?.treasury_label??"";input.value=form.treasury_label;onChange();
  },false);
  return {method,treasury};
 }
 function reset(){dashRemote={};dashFilter=dashQuery=dashCheckedAt="";dashboardCalendar=dashChecking=false;discardListDetail();templateEdit=null;listSearch="";listStatus="";data=cat=admin=draft=detail=null;detailId="";dueRows=null;pendingChange=null;pendingView="";finance=null;operational=null;detailSerial++;calData=null;calAnchor="";calTeam="";calSeq++;step=0;calendar=false;selected.clear();notice="";busy=false;document.querySelectorAll("[data-p10-root]").forEach(h=>h.replaceChildren())}
 function fresh(){const d=new Intl.DateTimeFormat("en-CA",{timeZone:"Asia/Riyadh",year:"numeric",month:"2-digit",day:"2-digit"}).format(new Date());draft={id:crypto.randomUUID(),revision:0,dirty:true,payload:{name:"",customer_id:"",neighborhood_id:"",start_date:d,end_date:core.addDays(d,90),map_url:"",notes:"",sessions:[],expected_total:"0.00"}};step=0;selected.clear();notice=""}
 function changed(){draft.dirty=true}
 function set(k,v){draft.payload[k]=v;changed()}
 function opts(xs){return xs.map(x=>({value:x.id,label:x.name}))}
 function teamOpts(){return cat.teams.map(x=>({value:x.id,label:x.name+" / "+x.car_name}))}
 function setTeam(s,v){s.team_id=v;s.car_id=cat.teams.find(x=>x.id===v)?.car_id??"";changed()}
 function setGross(l,v){l.gross_price=v;l.unit_price=core.grossToNet(v,Number(l.quantity))??"";changed()}
 function calc(){try{let sum=0;for(const s of draft.payload.sessions)sum+=core.sessionValue(s).total;draft.payload.expected_total=core.decimal(sum);return draft.payload.expected_total}catch{return "—"}}
 async function rpc(name,args={}){if(!allowed()||navigator.onLine===false)throw Error("P10_ACCESS_OR_NETWORK");const id=owner;const {data:d,error}=await window.customerSupabase.rpc(name,args);if(id!==uid()||!allowed())throw Error("P10_SESSION_CHANGED");if(error)throw Error(error.message);return d}
 // Receipt actions never auto-dispatch from a local capture or contract approval.
 async function accountRefundAudit(){
  const requestView=view,actor=owner,seq=serial,ds=detailSerial,id=detailId;
  if(!canRefundAudit()||busy||pendingChange||requestView!=="contractsSettlements"||!allowed()||navigator.onLine===false||!detail||!id)return;
  const current=()=>requestView===view&&actor===owner&&actor===uid()&&seq===serial&&ds===detailSerial&&id===detailId&&allowed();
  busy=true;render();
  try{
   const {data:r,error}=await window.customerSupabase.functions.invoke("daftra-execution",{body:{action:"contract_account_refund_audit",contractId:id}});
   if(!current())return;
   if(error||r?.state!=="review"||r.availableCredit!==null||r.refundDue!==null||r.dispatchAllowed!==false||r.retryAllowed!==false||r.refundAllowed!==false||r.financialPostingVerified!==false||r.writeAttempts!==0)throw Error("P10_REFUND_REVIEW_READBACK");
   if(r.status==="document_observed"&&r.observed===true&&r.saved===true){notice=en()?"Refund document and journal matched twice and evidence saved. No financial settlement approved.":"تمت مطابقة سند الصرف والقيد مرتين وحفظ الدليل. لم تعتمد التسوية المالية.";await loadDetail(id);}
   else if(r.status==="observation_save_hold"&&r.observed===true)notice=en()?"Document observed, but evidence was not saved. Refresh and review; do not pay again.":"تمت قراءة المستند لكن لم يتأكد حفظ الدليل؛ حدّث وراجع ولا تكرر الصرف.";
   else if(r.status==="not_registered"&&r.observed===false)notice=en()?"No refund review operation is registered for this contract.":"لا توجد عملية مراجعة رد رصيد مسجلة لهذا العقد.";
   else notice=en()?"Refund review remains on hold; no money was sent.":"مراجعة رد الرصيد معلقة؛ لم يتم إرسال أي مبلغ.";
  }catch{if(current())notice=en()?"Refund review could not be verified.":"تعذر التحقق من مراجعة رد الرصيد."}
  finally{if(owner===actor&&uid()===actor){busy=false;render()}}
 }
 async function pooledCreditAudit(){
  const requestView=view,actor=owner,seq=serial,ds=detailSerial,id=detailId;
  if(!canPooledAudit()||busy||pendingChange||requestView!=="contractsSettlements"||!allowed()||navigator.onLine===false||!detail||!id)return;
  const current=()=>requestView===view&&actor===owner&&actor===uid()&&seq===serial&&ds===detailSerial&&id===detailId&&allowed();
  busy=true;render();
  try{
   const {data:r,error}=await window.customerSupabase.functions.invoke("daftra-execution",{body:{action:"contract_pooled_credit_audit",contractId:id}});
   if(!current())return;
   if(error||r?.state!=="review"||r.writeAttempts!==0||r.availableCredit!==null||r.refundDue!==null||r.allocationAllowed!==false||r.refundAllowed!==false||r.financialPostingVerified!==false||r.dispatchAllowed!==false||typeof r.reason!=="string")throw Error("P10_POOLED_READBACK");
   if(r.observed===true){
    const values=["matchedReceipts","contractReceiptTotal","sessionGross","sessionOutstanding","sessionCredit","otherOutstanding","otherCredit"];
    const counts=["linkedCount","unissuedCount","reviewCount","pendingReceiptCount","knownReceiptCount","otherReceiptCount"];
    if(values.some(k=>typeof r[k]!=="string"||!/^\d{1,16}\.\d{2}$/.test(r[k]))||counts.some(k=>!Number.isSafeInteger(r[k])||r[k]<0))throw Error("P10_POOLED_READBACK");
    notice=(en()?"Observed documents only — ":"مستندات مرصودة فقط — ")+(en()?"Matched receipts for customer: ":"قبض مطابق للعميل: ")+r.matchedReceipts+" SAR · "+(en()?"Matched receipts for this contract: ":"قبض مطابق لهذا العقد: ")+r.contractReceiptTotal+" SAR · "+(en()?"Credit applied to session invoices: ":"رصيد مطبق على فواتير الجلسات: ")+r.sessionCredit+" SAR · "+(en()?"Session invoices outstanding: ":"متبقي فواتير الجلسات: ")+r.sessionOutstanding+" SAR · "+(en()?"Credit applied to other invoices: ":"رصيد مطبق على فواتير أخرى: ")+r.otherCredit+" SAR · "+(en()?"Other invoices outstanding: ":"متبقي الفواتير الأخرى: ")+r.otherOutstanding+" SAR · "+(en()?"Pending receipt / invoice evidence: ":"إثباتات قبض / فواتير معلقة: ")+r.pendingReceiptCount+"/"+r.reviewCount+" · "+(en()?"Available credit and refund not established.":"الرصيد المتاح والرد غير مثبتين.");
    if(r.balance?.state==="estimate"){
     const b=r.balance,fields=["contractRemaining","protectedValue","priorObservedRefund","contractRefundEstimate","customerDebit","customerCredit","proposedRefund"];
     if(fields.some(k=>typeof b[k]!=="string"||!/^\d{1,16}\.\d{2}$/.test(b[k])))throw Error("P10_BALANCE_READBACK");
     notice+=" · "+(en()?"Remaining contract: ":"متبقي العقد: ")+b.contractRemaining+" SAR · "+(en()?"Protected services: ":"الجلسات المحمية: ")+b.protectedValue+" SAR · "+(en()?"Prior matched refund: ":"رد سابق مطابق: ")+b.priorObservedRefund+" SAR · "+(en()?"Customer ledger credit: ":"رصيد العميل الدائن: ")+b.customerCredit+" SAR · "+(en()?"Customer ledger debit: ":"رصيد العميل المدين: ")+b.customerDebit+" SAR · "+(en()?"Proposed refund ceiling (not payout authority): ":"الحد المقترح للرد (ليس إذن صرف): ")+b.proposedRefund+" SAR";
    }else if(r.balance?.state==="hold")notice+=" · "+(en()?"Balance estimate held: ":"تعذر حساب الرد المقترح: ")+String(r.balance.reason);

   }else notice=(en()?"Credit review incomplete: ":"مراجعة الرصيد غير مكتملة: ")+r.reason;
  }catch(e){if(current())notice=en()?"Credit review could not be verified.":"تعذر التحقق من مراجعة الرصيد.";}
  finally{if(owner===actor&&uid()===actor){busy=false;render()}}
 }
 async function receiptAction(receiptId,action){
  const audit=action==="contract_receipt_audit",requestView=view;
  if(!canRemoteReceipt()||busy||pendingChange||!(requestView==="contractsReceipts"||(audit&&requestView==="contractsSettlements"))||!allowed()||navigator.onLine===false||!detail||!finance||!data)return;
  const actor=owner,contractId=detail.contract.id,seq=serial,ds=detailSerial;
  const current=()=>actor===owner&&actor===uid()&&seq===serial&&ds===detailSerial&&view===requestView&&allowed()&&detail?.contract?.id===contractId;
  const local=finance.dispatch.receipts.find(x=>x.id===receiptId);
  if(!local||!finance.receipts.some(x=>x.id===receiptId)||!["contract_receipt_status","contract_receipt_preflight","contract_receipt_audit","contract_receipt_send","contract_receipt_recover","contract_receipt_customer_prepare","contract_receipt_customer_create"].includes(action))return;
  if(action==="contract_receipt_send"&&(local.state!=="not_dispatched"||finance.dispatch.ready!==true||data.financial_ready!==true))return;
  if(action==="contract_receipt_recover"&&local.state!=="sent_unknown")return;
  if(["contract_receipt_preflight","contract_receipt_customer_prepare","contract_receipt_customer_create"].includes(action)&&local.state!=="not_dispatched")return;
  if(audit&&!["verified","sent_unknown"].includes(local.state))return;
  const invoke=async a=>{
   if(!current())throw Error("P10_SESSION_CHANGED");
   const {data:r,error}=await window.customerSupabase.functions.invoke("daftra-execution",{body:{action:a,receiptId}});
   if(!current())throw Error("P10_SESSION_CHANGED");
   if(error||!r||!["not_dispatched","sent_unknown","verified","held","review"].includes(r.state)||typeof r.reason!=="string"||r.retryAllowed!==false||r.financialPostingVerified!==false)throw Error("P10_RECEIPT_RUNTIME_READBACK");
   return r;
  };
  busy=true;render();
  let result=null;
  try{
   if(action==="contract_receipt_customer_create"){
    if(!window.confirm(en()?"Create this customer as an individual in Daftra only if no matching record exists? If a creation attempt is already recorded, only reconcile; never resend. No receipt will be issued.":"تأكيد أن العميل فرد؟ يُنشأ في دفترة فقط إذا لم يوجد تطابق مؤكد. عند وجود محاولة سابقة يتم الاسترداد فقط دون إعادة الإنشاء. لن يُصدر سند قبض."))return;
    result=await invoke(action);
    if(result.customerCreation!==true||result.financialWrites!==0||![0,1].includes(result.customerWrites)||result.writeAttempts!==result.customerWrites||result.dispatchAllowed!==false)throw Error("P10_CUSTOMER_CREATE_READBACK");
    const labels=en()?{P10_CUSTOMER_ALREADY_LINKED:"Customer already linked",P10_CUSTOMER_CREATED_LINKED:"Customer created and linked",P10_CUSTOMER_RECOVERED_LINKED:"Customer link recovered",P10_CUSTOMER_INDEPENDENT_REFERENCE_HOLD:"Independent customer coverage / permission evidence needs renewal",P10_CUSTOMER_RECOVERY_REFERENCE_HOLD:"Customer recovery requires fresh independent evidence",P10_CUSTOMER_USE_MATCH_OR_REVIEW:"Use existing customer match or review duplicates",P10_CUSTOMER_CREATE_RECOVERY_ONLY:"Customer creation uncertain — reconcile, do not resend"}:{P10_CUSTOMER_ALREADY_LINKED:"العميل مرتبط مسبقًا",P10_CUSTOMER_CREATED_LINKED:"تم إنشاء العميل وربطه",P10_CUSTOMER_RECOVERED_LINKED:"تم استرداد ربط العميل",P10_CUSTOMER_INDEPENDENT_REFERENCE_HOLD:"يجب تجديد دليل تغطية العملاء وصلاحية الإنشاء المستقل",P10_CUSTOMER_RECOVERY_REFERENCE_HOLD:"يتطلب استرداد العميل دليلًا مستقلًا حديثًا",P10_CUSTOMER_USE_MATCH_OR_REVIEW:"استخدم فحص وربط العميل الموجود أو راجع التكرار",P10_CUSTOMER_CREATE_RECOVERY_ONLY:"نتيجة إنشاء العميل غير مؤكدة — استكمل المطابقة دون إعادة الإنشاء"};
    if(current())notice=(labels[result.reason]??result.reason)+(en()?" — No financial document issued.":" — لم يُصدر مستند مالي.");
    return;
   }
   if(action==="contract_receipt_customer_prepare"){
    result=await invoke(action);
    if(result.customerPreparation!==true||result.remoteWrites!==0||result.writeAttempts!==0||result.dispatchAllowed!==false)throw Error("P10_CUSTOMER_PREPARATION_READBACK");
    const labels=en()?{P10_CUSTOMER_LINK_VERIFIED:"Existing customer link verified",P10_CUSTOMER_MATCH_LINKED:"Existing Daftra customer matched and linked",P10_CUSTOMER_CREATION_REQUIRED:"No matching customer visible; customer creation requires a separate verified path",P10_CUSTOMER_DUPLICATE_REVIEW:"Customer identity or duplicate needs review"}:{P10_CUSTOMER_LINK_VERIFIED:"تم التحقق من ربط العميل الحالي",P10_CUSTOMER_MATCH_LINKED:"تمت مطابقة العميل الموجود في دفترة وربطه",P10_CUSTOMER_CREATION_REQUIRED:"لا يظهر عميل مطابق؛ يلزم مسار إنشاء عميل متحقق",P10_CUSTOMER_DUPLICATE_REVIEW:"هوية العميل أو التكرار يحتاج مراجعة"};
    if(current())notice=(labels[result.reason]??result.reason)+(en()?" — No receipt issued.":" — لم يتم إصدار سند قبض.");
    return;
   }
   if(audit){
    result=await invoke(action);
    const metrics=[result.openSalesInvoices,result.outsideKnownReceipts,result.knownReceiptMismatches];
    const validCount=x=>Number.isSafeInteger(x)&&x>=0;
    if(result.audit!==true||result.state!=="review"||result.writeAttempts!==0||result.ready!==false||result.dispatchAllowed!==false||result.allocationAllowed!==false||result.refundAllowed!==false||result.availableCredit!==null||!["matched","absent","conflict","unknown"].includes(result.receiptMatch)||(result.receiptMatch==="unknown"?!metrics.every(x=>x===null):!metrics.every(validCount)))throw Error("P10_RECEIPT_AUDIT_READBACK");
    if(!["not_checked","scope_hold","account_hold","read_hold","not_visible","conflict","structure_match"].includes(result.journalStatus)||(result.journalStatus==="structure_match"?(!Number.isSafeInteger(result.journalId)||result.journalId<=0||result.receiptMatch!=="matched"):result.journalId!==null))throw Error("P10_RECEIPT_JOURNAL_READBACK");
    const labels=en()?{matched:"Receipt document matches",absent:"Receipt not visible",conflict:"Receipt mismatch",unknown:"Read not verified"}:{matched:"مستند القبض مطابق",absent:"سند القبض غير ظاهر",conflict:"اختلاف في سند القبض",unknown:"لم يتم التحقق من القراءة"};
    const evidence=finance.receipts.find(x=>x.id===receiptId);
    if(current())notice=evidence.reference+" · "+labels[result.receiptMatch]+(result.receiptMatch==="unknown"?"":(en()?" · Open sales invoices: ":" · فواتير مبيعات مستحقة: ")+metrics[0]+(en()?" · Receipts outside matched evidence: ":" · سندات خارج الإثباتات المطابقة: ")+metrics[1]+(en()?" · Previously known receipts not matched: ":" · سندات معروفة لم تتطابق: ")+metrics[2])+" · "+(en()?{not_checked:"Journal not checked",scope_hold:"Journal scope not verified",account_hold:"Account mapping not verified",read_hold:"Journal read unavailable",not_visible:"Candidate journal not visible",conflict:"Journal structure mismatch",structure_match:"Candidate journal structure matches #"+result.journalId}:{not_checked:"لم يُفحص القيد",scope_hold:"نطاق القيد غير متحقق",account_hold:"حسابات القيد غير متحققة",read_hold:"تعذرت قراءة القيد",not_visible:"القيد المرشح غير ظاهر",conflict:"عدم تطابق بنية القيد",structure_match:"بنية القيد المرشح مطابقة رقم "+result.journalId})[result.journalStatus]+(en()?" · Not financial acceptance or proof of refundable credit.":" · ليس اعتمادًا ماليًا أو إثباتًا للرصيد المسترد.");
    return;
   }
   const status=await invoke("contract_receipt_status");
   result=status;
   if(action==="contract_receipt_send"&&status.state==="not_dispatched"&&status.ready===true){
    const evidence=finance.receipts.find(x=>x.id===receiptId);
    const date=validateReceiptDate(evidence.received_date);
    const summary=t("receiptDate")+": "+date+" · "+String(evidence.amount)+" SAR · "+t(evidence.method);
    if(!window.confirm((en()?"Send this receipt once to the customer's general Daftra credit? Daftra may use it for other outstanding invoices. This is not a tax invoice or a refund.":"إرسال إثبات القبض مرة واحدة إلى الرصيد العام للعميل في دفترة؟ قد يُستخدم لسداد فواتير مستحقة أخرى. هذا ليس فاتورة ضريبية أو رد مبلغ.")+"\n"+summary))return;
    result=await invoke(action);
   }else if(action==="contract_receipt_preflight"&&status.state==="not_dispatched"){
    result=await invoke(action);
    if(result.diagnostic!==true||result.writeAttempts!==0||result.ready!==false||result.dispatchAllowed!==false||typeof result.remoteChecksPassed!=="boolean")throw Error("P10_RECEIPT_DIAGNOSTIC_READBACK");
   }else if(action==="contract_receipt_recover"&&status.state==="sent_unknown"){
    result=await invoke(action);
   }
   if(current())notice=(en()?"Receipt status: ":"حالة القبض: ")+result.reason+(result.diagnostic===true?(en()?" — read-only diagnostic; not financial approval.":" — فحص للقراءة فقط، وليس اعتمادًا ماليًا."):(en()?" — re-reading local evidence.":" — إعادة قراءة سجل الإثبات."));
  }catch(e){
   if(current())notice=(en()?"Receipt outcome not confirmed. Check status; do not resend.":"لم تتأكد نتيجة القبض. افحص الحالة ولا تعد الإرسال.")+" · "+String(e.message);
  }finally{
   if(current()){
    try{await loadDetail(contractId)}catch(e){finance=null;notice=(en()?"Receipt readback failed. Refresh before any further action.":"فشلت إعادة قراءة القبض. حدّث الشاشة قبل أي إجراء آخر.")+" · "+String(e.message)}
   }
   if(actor===owner&&actor===uid()){busy=false;render()}
  }
 }
 const go=k=>window.KYUMNavigation?.open?.(k);
 async function loadDetail(id){const requestView=view,actor=owner,seq=serial,ds=++detailSerial;detailId=id;detail=null;finance=null;operational=null;dueRows=null;render();const financial=isAdmin()||["contractsReceipts","contractsSettlements"].includes(requestView),settlement=isAdmin()||requestView==="contractsSettlements";const [result,f,o,dispatch,valueAmend,settlementEvidence,refundDraft]=await Promise.all([rpc("p10_contract_detail",{p_contract:id}),financial?rpc("p10_contract_financial_read",{p_contract:id}):Promise.resolve({contract_id:id,receipts:[],reviews:[]}),settlement?rpc("p10_contract_operational_read",{p_contract:id}):Promise.resolve({contract_id:id}),financial?rpc("p10_receipt_dispatch_read",{p_contract:id}):Promise.resolve({contract_id:id,receipts:[]}),settlement?rpc("p10_contract_value_amend_read",{p_contract:id}):Promise.resolve({contract_id:id}),requestView==="contractsSettlements"?rpc("p10_contract_settlement_evidence",{p_contract:id}):Promise.resolve(null),requestView==="contractsSettlements"?rpc("p10_account_refund_draft",{p_contract:id,p_action:"status"}).catch(()=>null):Promise.resolve(null)]);if(requestView!==view||actor!==owner||actor!==uid()||!allowed()||seq!==serial||ds!==detailSerial)return;if(result?.contract?.id!==id||!Array.isArray(result.sessions)||!Array.isArray(result.due_plan)||f?.contract_id!==id||!Array.isArray(f.receipts)||!Array.isArray(f.reviews))throw Error("P10_DETAIL_READBACK");if(o?.contract_id!==id)throw Error("P10_OPERATIONAL_READBACK");if(dispatch?.contract_id!==id||!Array.isArray(dispatch.receipts)||dispatch.receipts.length!==f.receipts.length||new Set(dispatch.receipts.map(x=>x.id)).size!==dispatch.receipts.length||new Set(f.receipts.map(x=>x.id)).size!==f.receipts.length||f.receipts.some(r=>!dispatch.receipts.some(x=>x.id===r.id&&["not_dispatched","sent_unknown","verified"].includes(x.state))))throw Error("P10_DISPATCH_READBACK");if(requestView==="contractsSettlements"&&(settlementEvidence?.contract_id!==id||settlementEvidence.financial_state!=="review_required"||settlementEvidence.refund_allowed!==false))throw Error("P10_SETTLEMENT_EVIDENCE_READBACK");if(valueAmend?.contract_id!==id)throw Error('P10_VALUE_AMEND_READBACK');if(!Array.isArray(result.invoices)||!Array.isArray(result.changes))throw Error("P10_DETAIL_READBACK");detailId=id;detail=result;finance={...f,dispatch,settlementEvidence,refundDraft};operational={...o,valueAmend};dueRows=result.due_plan.map(x=>({date:x.date,amount:String(x.amount)}));render()}
 function refundDraftValid(r,id){return r?.contractId===id&&["not_registered","review_hold","stale_review","review_withdrawn"].includes(r.state)&&r.dispatchAllowed===false&&r.refundAllowed===false&&r.availableCredit===null&&(r.state==="not_registered"||typeof r.reviewId==="string"&&typeof r.operationId==="string"&&r.reviewId===r.operationId)&&(!["review_hold","stale_review"].includes(r.state)||typeof r.amount==="string"&&/^\d{1,12}\.\d{2}$/.test(r.amount)&&r.currency==="SAR"&&/^\d{4}-\d{2}-\d{2}$/.test(r.date))}
 async function refundDraftAction(action,reviewId,form){
  if(!canRefundAudit()||busy||pendingChange||view!=="contractsSettlements"||!allowed()||!detail||!finance||navigator.onLine===false)return;
  const id=detailId,actor=owner,ds=detailSerial,seq=serial;
  const current=()=>view==="contractsSettlements"&&owner===actor&&uid()===actor&&ds===detailSerial&&seq===serial&&id===detailId&&allowed();
  const args={p_contract:id,p_action:action,p_review:reviewId};
  if(action==="register"){
   if(!/^(?:0|[1-9]\d{0,11})(?:\.\d{1,2})?$/.test(form.amount)||Number(form.amount)<=0||!approvedReceiptRoute(form.method,form.treasury_label))throw Error(en()?"Enter a positive proposed amount and select a treasury.":"أدخل مبلغًا مقترحًا موجبًا واختر الخزينة.");
   Object.assign(args,{p_amount:form.amount,p_method:form.method,p_treasury_label:form.treasury_label});
   if(!window.confirm(en()?"Register a local refund review only? No balance or payout is approved.":"تسجيل طلب مراجعة رد رصيد محلي فقط؟ لا يعتمد هذا الإجراء الرصيد أو الصرف."))return;
  }else if(action==="withdraw"){
   if(!window.confirm(en()?"Withdraw the local review only? This does not reverse any Daftra document or payment.":"سحب طلب المراجعة المحلي فقط؟ لا يعكس هذا الإجراء أي مستند أو مبلغ في دفترة."))return;
  }else return;
  busy=true;render();
  try{
   const r=await rpc("p10_account_refund_draft",args);
   if(!current())return;
   if(!refundDraftValid(r,id)||r.state!==(action==="register"?"review_hold":"review_withdrawn")||r.reviewId!==reviewId)throw Error("P10_REFUND_DRAFT_READBACK");
   notice=action==="register"?(en()?"Local refund review registered; no money sent.":"تم تسجيل طلب المراجعة المحلي؛ لم يصرف أي مبلغ."):(en()?"Local review withdrawn; no money moved.":"تم سحب طلب المراجعة المحلي؛ لم تتحرك أي أموال.");
   await loadDetail(id);
  }catch(e){if(current()){notice=(en()?"Refund review result uncertain. Refresh before retrying. ":"نتيجة المراجعة غير مؤكدة؛ حدّث الشاشة قبل إعادة المحاولة. ")+String(e.message);await loadDetail(id).catch(()=>{});}}
  finally{if(owner===actor&&uid()===actor){busy=false;render()}}
 }
 function refundDraftPanel(f,open){
  const a=card(en()?"Local account refund review":"طلب مراجعة رد رصيد الحساب",el("p",en()?"Proposed amount only. No refundable balance or payout authorization.":"المبلغ مقترح للمراجعة فقط، ولا يمثل رصيدًا متاحًا أو إذن صرف."));
  const r=f.refundDraft;
  if(!refundDraftValid(r,detailId)){a.append(el("p",en()?"Review status unavailable. Refresh.":"حالة المراجعة غير متاحة؛ حدّث الشاشة."));return a}
  if(["review_hold","stale_review"].includes(r.state)){
   a.append(el("p",(en()?"Proposed refund: ":"مبلغ الرد المقترح: ")+r.amount+" SAR"),el("p",(en()?"Review date: ":"تاريخ المراجعة: ")+r.date),el("p",r.state==="stale_review"?(en()?"Original review closed; withdraw this draft before a new review.":"أُغلقت المراجعة الأصلية؛ اسحب هذا الطلب قبل مراجعة جديدة."):(en()?"Awaiting verified balance; payout disabled.":"بانتظار إثبات الرصيد؛ الصرف غير متاح.")));
   if(r.documentObserved===true){a.append(el("p",en()?"A matching document was recorded. Withdrawal disabled pending financial reconciliation.":"تم حفظ مطابقة مستند صرف؛ لا يمكن سحب الطلب قبل المراجعة المالية."));return a}
   const b=button(en()?"Withdraw local draft":"سحب الطلب المحلي",()=>refundDraftAction("withdraw",r.reviewId));b.disabled=busy||Boolean(pendingChange);a.append(b);return a;
  }
  if(r.state==="review_withdrawn"&&open?.id===r.reviewId){a.append(el("p",en()?"This local draft was withdrawn. Close the original settlement review before opening a new one.":"تم سحب هذا الطلب المحلي. أغلق مراجعة التسوية الأصلية قبل فتح مراجعة جديدة."));return a}
  if(!open||!["cancel","amend"].includes(open.kind)){a.append(el("p",en()?"Open a cancellation or amendment review first.":"افتح مراجعة إلغاء أو تعديل أولًا."));return a}
  const form={amount:"",method:"",treasury_label:""};
  const routeFields=receiptRouteFields(form);a.append(field(en()?"Proposed amount (SAR)":"المبلغ المقترح (ريال)",form.amount,v=>form.amount=v,"number"),routeFields.method,routeFields.treasury);
  const b=button(en()?"Register local review":"تسجيل طلب مراجعة محلي",()=>refundDraftAction("register",open.id,form),true);b.disabled=busy||Boolean(pendingChange);a.append(b);return a;
 }
 async function change(kind,input,confirmLabel){
  if(busy||!detail||!canChange(kind)) return;
  if(pendingChange)throw Error(t("uncertain"));
  if(confirmLabel&&!window.confirm(t(confirmLabel)))return;
  const op={p_op:crypto.randomUUID(),p_contract:detail.contract.id,p_kind:kind,p_input:JSON.parse(JSON.stringify(input))};pendingChange=op;pendingView=view;await sendChange(op)
 }
 async function sendChange(op){
  if(busy||pendingChange!==op||pendingView!==view||!allowed()||!canChange(op.p_kind))return;const activeOwner=owner,current=captureView();busy=true;render();
  try{const financial=["receipt_evidence","settlement_review","withdraw_review"].includes(op.p_kind);const operating=["execute_review","resume","hold_for_settlement"].includes(op.p_kind);const amendment=op.p_kind==="schedule_amended"||op.p_kind==="value_amended";const r=await rpc(op.p_kind==="value_amended"?"p10_contract_value_amend":amendment?"p10_contract_schedule_amend":operating?"p10_contract_operational_submit":financial?"p10_contract_financial_submit":"p10_contract_change",amendment?{p_op:op.p_op,p_contract:op.p_contract,p_input:op.p_input}:op);const expected={reschedule:"rescheduled",extend:"extended",renewal_draft:"renewal_draft",due_plan:"due_plan_saved",receipt_evidence:"receipt_evidence_saved",settlement_review:"review_saved",withdraw_review:"review_withdrawn",schedule_amended:"schedule_amended",value_amended:"value_amended"}[op.p_kind];if(operating?(op.p_kind==="resume"?r?.state!=="resumed":!["paused","cancelled"].includes(r?.state)):r?.state!==expected)throw Error("P10_CHANGE_READBACK");if(activeOwner!==owner||activeOwner!==uid()||pendingChange!==op)return;pendingChange=null;pendingView="";if(!current())return;notice=op.p_kind==="receipt_evidence"?(en()?"Receipt saved locally. Use step 2 to send it to Daftra.":"تم حفظ الدفعة محليًا. استخدم الخطوة 2 لإرسال سند القبض إلى دفترة."):t(op.p_kind==="due_plan"?"dueSaved":op.p_kind==="renewal_draft"?"renewed":"changed");if(op.p_kind==="renewal_draft"){await activate("contractsRenewals");}else await loadDetail(op.p_contract)}
  catch(e){if(current()&&pendingChange===op)notice=t("uncertain")+" · "+String(e.message)}finally{if(activeOwner===owner&&activeOwner===uid()){busy=false;render()}}
 }
 function contractPicker(h){h.append(sel(t("pickContract"),detailId,data.contracts.map(c=>({value:c.id,label:c.contract_number+" · "+c.contract_type})),v=>{if(v){const current=captureView();void loadDetail(v).catch(e=>{if(current()&&detailId===v){notice=e.message;render()}})}else{detail=null;detailId="";dueRows=null;finance=null;operational=null;detailSerial++;render()}}))}
 function printSummary(){if(!detail||!allowed())return;const frame=window.open("","_blank","noopener=false");if(!frame)throw Error("P10_PRINT_BLOCKED");try{frame.opener=null;const d=frame.document;d.title=t("details");d.documentElement.dir=en()?"ltr":"rtl";d.body.style.fontFamily="Arial,sans-serif";const append=(tag,value)=>{const a=d.createElement(tag);a.textContent=String(value);d.body.append(a)};append("h1","PETATOE · "+detail.contract.number);append("h2",detail.contract.name);append("p",detail.contract.customer_name+" · "+detail.contract.start+" — "+detail.contract.end);append("p",t("total")+": "+detail.contract.value+" SAR");for(const s of detail.sessions)append("p",t("sessions")+" "+s.ordinal+" · "+(s.date??"—")+" "+(s.time??"—")+" · "+s.agreed_value+" SAR");append("p",t("localOnly"));frame.print()}catch(e){frame.close();throw e}}
 function openingCreditCard(f){
  const model=openingCreditDisplayModel(f);
  if(!model)return card(listText("الرصيد المرحّل","Opening credit"),el("p",listText("دليل الرصيد المرحّل يحتاج مراجعة.","Opening credit evidence requires review."),"p10-warning"));
  if(!model.amount)return null;
  const panel=card(listText("أرصدة سابقة معتمدة من دفترة","Approved historical Daftra credits"),el("strong",displayMoney(model.amount)),contractTable([listText("المستند","Document"),listText("رقم القيد","Journal"),t("date"),t("amount")],model.rows.map(x=>[(x.kind==="income"?listText("سند قبض سابق","Prior receipt"):listText("فاتورة مرتجعة","Return"))+" "+x.no,x.journal,x.date,displayMoney(x.amount)])),el("small",listText("هذه مبالغ موجودة مسبقًا في دفترة، رُبطت بالعقد دون إنشاء قبض جديد. الأدلة محفوظة وقت الاعتماد وليست قراءة لحظية للرصيد.","These amounts were already recorded in Daftra and linked without a new receipt. Evidence reflects approval time, not a live balance.")));
  return panel;
 }
 function localContractBalanceCard(b,compact=false){
  const loc=(ar,enText)=>en()?enText:ar;
  const title=loc("رصيد العقد في بيتاتو","PETATOE contract balance");
  const hold=()=>card(title,el("p",loc("بيانات الرصيد تحتاج مراجعة؛ لا يوجد مبلغ معتمد للصرف أو التسوية.","Balance requires review; no amount is approved for payout or settlement."),"p10-warning"));
  try{
   if(b?.state!=="calculated"||b.source!=="petatoe_contract"||b.dispatch_allowed!==false)return hold();
   const keys=["contract_value","received","receipt_matched","receipt_pending","billed","applied","remaining_credit","invoice_due","remaining_contract_payments","unbilled"];
   const m=Object.fromEntries(keys.map(k=>[k,core.minor(b[k])]));
   if(m.receipt_matched+m.receipt_pending!==m.received||m.applied!==Math.min(m.received,m.billed)||m.remaining_credit!==m.received-m.applied||m.invoice_due!==m.billed-m.applied||m.remaining_contract_payments+m.received!==m.contract_value||m.unbilled+m.billed!==m.contract_value||![b.invoice_count,b.pending_issue_count].every(x=>Number.isSafeInteger(x)&&x>=0))return hold();
   const line=(key,ar,enText)=>compact?listMetric(loc(ar,enText),displayMoney(m[key])):el("p",loc(ar,enText)+": "+core.decimal(m[key])+" SAR");
   const panel=card(title,line("received","إجمالي الدفعات والأرصدة المعتمدة","Recorded receipts and approved credits"),line("billed","صافي فواتير الجلسات المعتمدة","Net finalized session invoices"),line("applied","المستخدم من دفعات العقد","Applied locally"),line("remaining_credit","الرصيد المتبقي للعقد","Remaining contract credit"),line("invoice_due","متبقي الفواتير الصادرة","Issued invoice dues"),line("remaining_contract_payments","المتبقي من قيمة العقد مقابل الدفعات","Remaining contract payments"),line("unbilled","قيمة الجلسات غير المفوترة","Unbilled contract value"),line("receipt_matched","دفعات وأرصدة سبق التحقق منها","Previously verified receipts and credits"),line("receipt_pending","دفعات لم تكتمل مطابقتها في دفترة","Receipts awaiting Daftra matching"),el("small",loc("هذا حساب داخلي للعقد من الدفعات والأرصدة المرحّلة والفواتير المعتمدة، وليس الرصيد العام في دفترة ولا إذنًا لرد مبلغ. دفعات الجلسات لا تُسجل مرة أخرى.","This is a local contract calculation from receipts, opening credits and finalized invoices, not general Daftra credit or refund authorization. Session receipts are not duplicated.")));
   if(compact)panel.classList.add("p10-detail-balance");
   if(b.pending_issue_count>0)panel.append(el("p",loc("طلبات إصدار لم تكتمل: ","Pending invoice issues: ")+b.pending_issue_count,"p10-warning"));
   return panel;
  }catch{return hold()}
 }
 function detailPanel(h,mode){
  if(!detail||!finance||!operational)return;const d=detail,c=d.contract,f=finance,o=operational;
  const panel=card(c.number,el("h4",c.name),el("p",c.customer_name+" · "+c.start+" — "+c.end),el("strong",t("total")+": "+c.value+" SAR"),el("p",c.status),el("p",t(data?.financial_ready===true?"financialReady":"receiptHold")));
  if(mode==="contractsReceipts")panel.classList.add("p10-receipts-detail");
  if(f.local_contract_balance){const balance=localContractBalanceCard(f.local_contract_balance);if(mode==="contractsReceipts")balance.classList.add("p10-receipt-balance");panel.append(balance)}
  const openingCard=openingCreditCard(f);if(openingCard)panel.append(openingCard);
  if(mode==="contractsReceipts"){
   const summary=card(en()?"Receipt summary":"ملخص الدفعات",el("p",t("declared")+": "+f.declared_received+" SAR"),el("p",t("remainingDeclared")+": "+f.remaining_against_declarations+" SAR"),el("small",t("noFinancialProof")));summary.classList.add("p10-receipt-summary");panel.append(summary);
    const receipts=card(en()?"2. Send and track receipts in Daftra":"2. إرسال ومتابعة سندات القبض في دفترة");receipts.classList.add("p10-receipt-history");if(!f.receipts.length)receipts.append(el("p",listText("لا توجد سندات قبض جديدة لهذا العقد.","No new receipts recorded for this contract."),"p10-empty"));
    for(const r of f.receipts){
     const entry=f.dispatch.receipts.find(x=>x.id===r.id);
     const state=entry?.state;
     const label=state==="verified"?(en()?"Previously matched: ":"سبق مطابقتها: ")+entry.remote_id:state==="sent_unknown"?(en()?"Reconciliation required — do not resend":"تحتاج مطابقة دون إعادة إرسال"):state==="not_dispatched"?(en()?"Not dispatched":"لم ترسل"):t("unknown");
     const item=card(r.reference,el("p",r.received_date+" · "+r.amount+" SAR · "+t(r.method)),el("p",label));item.classList.add("p10-receipt-item");
     if(canRemoteReceipt()&&entry&&["not_dispatched","sent_unknown","verified"].includes(state)){
      const status=button(en()?"Check status":"فحص حالة القبض",()=>receiptAction(r.id,"contract_receipt_status"));
      item.append(status);
      if(["verified","sent_unknown"].includes(state))item.append(button(en()?"Check receipt and journal (read-only)":"فحص سند دفترة والقيد المحاسبي (قراءة فقط)",()=>receiptAction(r.id,"contract_receipt_audit")));
      if(state==="not_dispatched"){
       item.append(button(en()?"Verify / link Daftra customer":"فحص وربط العميل بدفترة",()=>receiptAction(r.id,"contract_receipt_customer_prepare")),button(en()?"Create / recover individual customer":"إنشاء / استرداد عميل فردي",()=>receiptAction(r.id,"contract_receipt_customer_create")));
       item.append(button(en()?"Check Daftra readiness (read-only)":"فحص جاهزية دفترة (قراءة فقط)",()=>receiptAction(r.id,"contract_receipt_preflight")));
       const send=button(en()?"Send receipt to Daftra":"إرسال سند القبض إلى دفترة",()=>receiptAction(r.id,"contract_receipt_send"),true);
       send.disabled=f.dispatch.ready!==true||data.financial_ready!==true;
       item.append(send);
      }else if(state==="sent_unknown"){
       item.append(button(en()?"Reconcile without resending":"استكمال المطابقة دون إعادة إرسال",()=>receiptAction(r.id,"contract_receipt_recover"),true));
      }
     }
     receipts.append(item);
    }
    receipts.append(el("small",en()?"A matched receipt is not proof of journal posting, tax compliance or available contract credit.":"مطابقة سند القبض لا تثبت القيد المحاسبي أو الالتزام الضريبي أو الرصيد المتاح للعقد."));
   const form={amount:"",received_date:new Intl.DateTimeFormat("en-CA",{timeZone:"Asia/Riyadh",year:"numeric",month:"2-digit",day:"2-digit"}).format(new Date()),method:"",reference:"",treasury_label:"",note:"",actual_received:false};
   const acknowledged=el("input");acknowledged.type="checkbox";acknowledged.addEventListener("change",()=>form.actual_received=acknowledged.checked);const ack=el("label",undefined,"p10-receipt-ack");ack.append(acknowledged,el("span",t("actual")));
   const routeFields=receiptRouteFields(form);const submit=button(t("receiptSave"),()=>{if(!form.actual_received)throw Error(t("actual"));if(!approvedReceiptRoute(form.method,form.treasury_label))throw Error(t("routeRequired"));core.minor(form.amount);validateReceiptDate(form.received_date);return change("receipt_evidence",form,"confirmEvidence")},true);submit.disabled=Number(f.remaining_against_declarations)===0||!canChange("receipt_evidence")||!f.capture_ready||f.reviews.some(x=>!x.withdrawn_at&&!x.resolved_at)||!["نشط","منتهي"].includes(c.status);
   if(canChange("receipt_evidence")){const formCard=card(en()?"1. Record actual contract payment":"1. تسجيل الدفعة الفعلية للعقد",row(field(t("amount"),form.amount,v=>form.amount=v,"number"),receiptDateField(form.received_date,v=>form.received_date=v),routeFields.method),row(field(t("reference"),form.reference,v=>form.reference=v),routeFields.treasury),field(t("notes"),form.note,v=>form.note=v),ack,el("small",t("receiptDateHint")),el("p",t(f.capture_ready?"captureReady":"captureHold")),row(submit));formCard.classList.add("p10-receipt-form");panel.append(formCard)}
   panel.append(receipts);
   const list=card(t("due"));list.classList.add("p10-receipt-dues");for(const [i,r] of (dueRows??[]).entries())list.append(row(field(t("date"),r.date,v=>r.date=v,"date"),field(t("amount"),r.amount,v=>r.amount=v,"number"),button(t("remove"),()=>{dueRows.splice(i,1);render()})));if(canChange("due_plan"))list.append(row(button(t("addDue"),()=>{dueRows.push({date:c.end,amount:""});render()}),button(t("saveDue"),()=>change("due_plan",{rows:dueRows},"confirmDue"),true)));else list.querySelectorAll("button,input,select").forEach(x=>x.disabled=true);panel.append(list)
  }
  if(mode==="contractsRenewals"){
   let end=core.addDays(c.end,30),start=core.addDays(c.end,1);
   if(canChange("extend"))panel.append(card(t("extend"),field(t("end"),end,v=>end=v,"date"),button(t("extend"),()=>change("extend",{end_date:end},"confirmExtend"),true)));if(canChange("renewal_draft"))panel.append(card(t("renew"),field(t("start"),start,v=>start=v,"date"),button(t("renew"),()=>change("renewal_draft",{start_date:start},"confirmRenew"),true)));
  }
  if(mode==="contractsSettlements"){
   const ev=f.settlementEvidence;if(!ev)throw Error("P10_SETTLEMENT_EVIDENCE_REQUIRED");
   const future=d.sessions.filter(s=>ev.sessions.some(x=>x.id===s.id&&x.category==="eligible_future")),protectedSessions=d.sessions.filter(s=>!future.some(x=>x.id===s.id));
   const summary=card(t("settlementEvidence"),el("p",t("settlementBlocked")));for(const [key,value] of [["futureAgreed",ev.future_agreed_value],["protectedAgreed",ev.protected_agreed_value],["declared",ev.declared_received],["previouslyMatched",ev.previously_matched_received],["unknownDispatch",ev.unknown_dispatch_amount],["unsentReceipt",ev.unsent_amount]])summary.append(el("p",t(key)+": "+value+" SAR"));summary.append(el("p",t("invoiceHistory")+": "+ev.invoice_history_count),el("p",t("issueHistory")+": "+ev.issue_history_count));if(!ev.session_total_matches)summary.append(el("p",t("sessionMismatch"),"p10-warning"));if(canPooledAudit())summary.append(button(en()?"Review pooled customer credit (read-only)":"مراجعة الرصيد العام للعميل (قراءة فقط)",pooledCreditAudit));if(canRefundAudit())summary.append(button(en()?"Match refund document and save evidence (no payout)":"مطابقة سند رد الرصيد وحفظ الدليل (دون صرف)",accountRefundAudit));panel.append(summary);
   const receiptsReview=card(en()?"Daftra receipt review":"مراجعة سندات القبض في دفترة",el("p",en()?"Recheck previous receipts without posting, allocating or refunding. Credit belongs to the customer account, not an individual contract; these observations do not prove the available balance.":"أعد فحص السندات السابقة دون ترحيل أو تخصيص أو رد. الرصيد عام للعميل وليس محجوزًا للعقد؛ ولا تثبت هذه المؤشرات الرصيد المتاح."));
   for(const r of f.receipts){
    const entry=f.dispatch.receipts.find(x=>x.id===r.id);
    const item=card(r.reference,el("p",r.received_date+" · "+r.amount+" SAR · "+t(r.method)),el("p",entry?.state==="verified"?(en()?"Previously matched":"سبق مطابقته"):entry?.state==="sent_unknown"?(en()?"Dispatch uncertain":"نتيجة الإرسال غير مؤكدة"):(en()?"Not dispatched":"لم يرسل")));
    if(canRemoteReceipt()&&["verified","sent_unknown"].includes(entry?.state))item.append(button(en()?"Check receipt and journal (read-only)":"فحص سند دفترة والقيد المحاسبي (قراءة فقط)",()=>receiptAction(r.id,"contract_receipt_audit")));
    receiptsReview.append(item);
   }
   panel.append(receiptsReview);
   panel.append(el("p",t("settlement")),card(t("future"),el("strong",future.length),...future.map(s=>el("p",t("sessions")+" "+s.ordinal+" · "+s.date+" · "+s.agreed_value+" SAR"))),card(t("protected"),el("strong",protectedSessions.length),...protectedSessions.map(s=>el("p",t("sessions")+" "+s.ordinal+" · "+s.status))),el("p",t("unknown")+" · "+t("receiptHold")));
   panel.append(card(t("reviewRequest"),el("p",t("noFinancialProof")),el("p",t("declared")+": "+f.declared_received+" SAR")));const open=f.reviews.find(x=>!x.withdrawn_at&&!x.resolved_at);
   if(o.hold!=="none"){panel.append(card(t("operationalHold"),el("p",t(o.hold)),el("p",t("heldSessions")+": "+o.held_session_count),...(o.settlement_pending?[el("p",t("settlementPending"))]:[])));if(o.hold==="paused"&&canChange("resume")){const resume=button(t("resume"),()=>change("resume",{},"confirmResume"),true);resume.disabled=!o.ready||o.settlement_pending;panel.append(resume)}}
   if(canRefundAudit())panel.append(refundDraftPanel(f,open));
   if(open?.kind==="amend"&&o.hold==="none"&&canChange("value_amended"))panel.append(valueAmendPanel(d,open));
   if(open?.kind==="amend"&&o.hold==="none"&&canChange("schedule_amended")){const choices=new Map();const editor=card(t("scheduleAmend"),el("p",en()?"Select future unstarted sessions; only schedule changes are supported.":"حدد الجلسات غير المبدوءة؛ الملحق يغير المواعيد فقط دون الأسعار أو الدفعات."));for(const s of d.sessions.filter(x=>x.unstarted)){const slot={session_id:s.id,date:s.date,time:String(s.time??"12:00").slice(0,5),team_id:s.team_id??"",car_id:cat.teams.find(x=>x.id===s.team_id)?.car_id??""};const ck=el("input");ck.type="checkbox";ck.addEventListener("change",()=>{if(ck.checked)choices.set(s.id,slot);else choices.delete(s.id)});const label=el("label");label.append(ck,el("span",t("sessions")+" "+s.ordinal));editor.append(row(label,field(t("date"),slot.date,v=>slot.date=v,"date"),sel(t("time"),slot.time,core.slots.map(v=>({value:v,label:v})),v=>slot.time=v,false),sel(t("team"),slot.team_id,teamOpts(),v=>{slot.team_id=v;slot.car_id=cat.teams.find(x=>x.id===v)?.car_id??""},false)))}const submit=button(t("scheduleAmend"),()=>{if(!choices.size)throw Error(t("none"));return change("schedule_amended",{review_id:open.id,rows:[...choices.values()]},"confirmAmend")},true);submit.disabled=!o.ready||busy||Boolean(pendingChange);editor.append(submit);panel.append(editor)}
   if(open){const approve=button(t("executeReview"),()=>change("execute_review",{review_id:open.id},"confirmOperate"),true);approve.disabled=!canChange("execute_review")||!o.ready||o.hold!=="none"||!["pause","cancel"].includes(open.kind)||(open.kind==="pause"&&o.eligible_future_count===0)||(open.kind==="cancel"&&(!o.all_unstarted||o.has_declared_receipts));panel.append(card(t("reviewOpen"),el("p",t(open.kind)+" · "+open.reason),el("p",t("operationalGated")),approve,...(canChange("withdraw_review")?[button(t("reviewWithdraw"),()=>change("withdraw_review",{review_id:open.id},"confirmWithdraw"))]:[])));if(open.kind==="cancel"&&o.hold==="none"&&canChange("hold_for_settlement")){const hold=button(t("holdSettlement"),()=>change("hold_for_settlement",{review_id:open.id},"confirmHoldSettlement"),true);hold.disabled=!o.ready||o.eligible_future_count===0;panel.append(card(t("holdSettlement"),el("p",t("futureOnly")),el("p",String(o.eligible_future_count)),hold))}}
   else if(c.status==="نشط"&&o.hold==="none"&&canChange("settlement_review")){let kind="cancel",reason="";panel.append(card(t("reviewRequest"),sel(t("reviewKind"),kind,["pause","cancel","amend"].map(v=>({value:v,label:t(v)})),v=>kind=v,false),field(t("reviewReason"),reason,v=>reason=v),button(t("reviewSave"),()=>change("settlement_review",{kind,reason},"confirmReview"),true)))}
   for(const r of f.reviews.filter(x=>x.resolved_at))panel.append(card(t("reviewResolved"),el("p",t(r.resolution)+" · "+r.reason)));for(const r of f.reviews.filter(x=>x.withdrawn_at))panel.append(card(t("reviewClosed"),el("p",t(r.kind)+" · "+r.reason+" · "+r.withdrawn_at)));
  }
  h.append(panel)
 }
 async function saveTemplate(){
  if(busy||!canTemplate(draft?.payload))return;const d=draft,p=d.payload;if(!p.name.trim())throw Error("P10_TEMPLATE_NAME_REQUIRED");
  const days=Math.round((Date.parse(core.date(p.end_date))-Date.parse(core.date(p.start_date)))/86400000)+1;
  if(!p.sessions.length)throw Error("P10_TEMPLATE_SESSIONS_REQUIRED");for(const s of p.sessions)core.sessionValue(s);
  const isUpdate=Boolean(p.template_id);if(isUpdate&&!window.confirm(en()?"Update this template with a new revision?":"هل تريد حفظ إصدار جديد لهذا القالب؟"))return;const id=p.template_id||p.template_operation_id||crypto.randomUUID(),revision=Number(p.template_revision||0);
  p.template_operation_id=id;changed();busy=true;render();
  try{const r=await rpc("p10_contract_template_save",{p_id:id,p_revision:revision,p_name:p.name,p_days:days,p_sessions:JSON.parse(JSON.stringify(p.sessions))});if(draft!==d||r?.id!==id)throw Error("P10_TEMPLATE_READBACK");p.template_id=id;p.template_revision=r.revision;delete p.template_operation_id;changed();notice=t("templateSaved")}
  catch(e){notice=t("templatePending")+" · "+String(e.message)}finally{busy=false;render()}
 }
 async function save(){if(busy||!canDraft(draft)||!allowed())return;const current=captureView(),actor=owner;busy=true;render();const d=draft;try{calc();try{d.payload=core.validate(d.payload)}catch{/* incomplete draft is intentionally allowed */}const r=await rpc("p10_contract_save_draft",{p_id:d.id,p_revision:d.revision,p_payload:JSON.parse(JSON.stringify(d.payload))});if(!current())return;if(draft!==d||r?.id!==d.id||r.state!=="draft")throw Error("P10_SAVE_READBACK");d.revision=Number(r.revision);d.dirty=false;notice=t("saved")}catch(e){if(current())notice=String(e.message)+" — "+(en()?"Read back before retrying.":"تحقق من القائمة قبل إعادة الحفظ.")}finally{if(actor===owner&&actor===uid()){busy=false;render()}}}
 const serviceToday=()=>new Intl.DateTimeFormat("en-CA",{timeZone:"Asia/Riyadh",year:"numeric",month:"2-digit",day:"2-digit"}).format(new Date());
 async function loadCalendar(){
  const v=view,actor=owner,n=++calSeq;if(!calAnchor)calAnchor=serviceToday();const range=calendarRange(calAnchor,calMode);
  calData=null;render();
  try{const r=await rpc("p10_contract_calendar_read",{p_screen:v,p_from:range.from,p_to:range.to});if(n!==calSeq||v!==view||actor!==owner||actor!==uid())return;if(r?.from!==range.from||r?.to!==range.to||!Array.isArray(r.rows)||typeof r.complete!=="boolean")throw Error("P10_CALENDAR_READBACK");calData=r;render()}catch(e){if(n===calSeq&&v===view&&actor===owner){notice=e.message;render()}}
 }
 function calendarPanel(p=null){
  if(!calAnchor)calAnchor=p?.start_date||serviceToday();
  const range=calendarRange(calAnchor,calMode),a=card(t("calendar"),el("p",t("calendarHint")));
  const teams=new Map();for(const x of calData?.rows??[])if(x.team_id)teams.set(x.team_id,[x.team_name,x.car_name].filter(Boolean).join(" / "));
  if(p)for(const x of cat?.teams??[])teams.set(x.id,x.name+" / "+x.car_name);
  const mode=sel(t("calendar"),calMode,["day","week","month"].map(v=>({value:v,label:t("calendar"+v[0].toUpperCase()+v.slice(1))})),v=>{if(v){calMode=v;void loadCalendar()}},false);
  a.append(row(button(t("calendarPrev"),()=>{calAnchor=moveCalendar(calAnchor,calMode,-1);return loadCalendar()}),mode,field(t("date"),calAnchor,v=>{try{core.date(v);calAnchor=v;void loadCalendar()}catch{}},"date"),button(t("calendarNext"),()=>{calAnchor=moveCalendar(calAnchor,calMode,1);return loadCalendar()}),sel(t("team"),calTeam,[...teams].map(([value,label])=>({value,label})),v=>{calTeam=v;render()},false),button(t("reload"),loadCalendar)));
  const actual=calData?.from===range.from&&calData?.to===range.to?calData.rows:[];
  if(!calData)a.append(el("p",t("loading")));else if(!calData.complete)a.append(el("p",t("calendarTruncated"),"p10-warning"));
  const drafts=(p?.sessions??[]).map((s,i)=>({id:"draft-"+i,kind:"draft",day:s.date,slot:s.time,team_id:s.team_id,car_id:s.car_id,team_name:cat?.teams.find(x=>x.id===s.team_id)?.name??"",ordinal:i+1}));
  const buckets=calendarEntries(actual,drafts,calTeam),grid=el("div",undefined,"p10-calendar-grid p10-calendar-"+calMode);
  const dayNames=en()?["Sun","Mon","Tue","Wed","Thu","Fri","Sat"]:["الأحد","الإثنين","الثلاثاء","الأربعاء","الخميس","الجمعة","السبت"];
  for(const day of range.days){const cell=el("section",undefined,"p10-calendar-cell");cell.append(el("strong",dayNames[core.weekday(day)]+" · "+day));for(const x of buckets.get(day)??[]){const conflict=x.kind==="draft"&&observedConflict(x,actual,drafts);const entry=el("div",undefined,"p10-calendar-event "+(conflict?"p10-calendar-conflict":x.kind==="draft"?"p10-calendar-draft":""));entry.append(el("strong",String(x.slot??"—").slice(0,5)+" · "+(x.kind==="draft"?t("calendarDraft")+" "+x.ordinal:x.kind==="contract"?x.contract_number+" · "+t("sessions")+" "+x.ordinal:t("calendarBusy"))),el("small",[x.team_name,x.car_name,x.hold==="paused"?t("calendarPaused"):x.status].filter(Boolean).join(" · ")));if(conflict)entry.append(el("small",t("calendarConflict")));cell.append(entry)}grid.append(cell)}
  a.append(grid);return a;
 }
 function animalEditor(s,onChange,onRender){
  const list=s.animals??(s.animals=[]),a=card(t("animals"));
  for(const [i,p] of list.entries())a.append(row(field(t("petName"),p.pet_name,v=>{p.pet_name=v;onChange()}),field(t("petType"),p.pet_type,v=>{p.pet_type=v;onChange()}),field(t("breed"),p.breed,v=>{p.breed=v;onChange()}),field(t("petSize"),p.pet_size,v=>{p.pet_size=v;onChange()}),field(t("qty"),p.quantity,v=>{p.quantity=Number(v);onChange()},"number"),button(t("remove"),()=>{list.splice(i,1);onChange();onRender()})));
  const add=button(t("addPet"),()=>{list.push({pet_name:"",pet_type:"",breed:"",pet_size:"",quantity:1});onChange();onRender()});add.disabled=list.length>=100;a.append(add);return a;
 }
 function valueAmendPanel(d,open){
  const a=card(t("valueAmend"),el("p",t("valueAmendHold")));
  if(!operational.valueAmend?.eligible||!operational.valueAmend.ready)return a;
  // Keep edits local to this panel; no mutations of the persisted detail.
  const rows=new Map(),editor=el("div"),summary=el("strong"),submit=button(t("valueAmend"),()=>{const selectedRows=[];let total=core.minor(d.contract.value);for(const [id,m] of rows){const s=d.sessions.find(x=>x.id===id);const v=core.sessionValue(m);total+=v.total-core.minor(s.agreed_value);selectedRows.push({session_id:id,services:m.services,animals:core.normalizeAnimals(m.animals),discount:m.discount,expected_total:core.decimal(v.total)})}if(!selectedRows.length)throw Error(t("none"));return change("value_amended",{review_id:open.id,rows:selectedRows,expected_total:core.decimal(total)},"confirmValueAmend")},true);
  function calcValue(){try{let total=core.minor(d.contract.value);for(const [id,m] of rows){core.normalizeAnimals(m.animals);total+=core.sessionValue(m).total-core.minor(d.sessions.find(s=>s.id===id).agreed_value)}summary.textContent=t("total")+": "+core.decimal(total)+" SAR";submit.disabled=!rows.size}catch(e){summary.textContent=e.message;submit.disabled=true}}
  function rebuild(){editor.replaceChildren();for(const [id,m] of rows){const s=d.sessions.find(x=>x.id===id),p=card(t("sessions")+" "+s.ordinal,el("p",t("total")+": "+s.agreed_value+" SAR"));p.append(field(t("discount"),m.discount,v=>{m.discount=v;calcValue()},"number"));
   for(const [j,l] of m.services.entries())p.append(row(sel(t("service"),l.service_type_id,opts(cat.services),v=>{l.service_type_id=v;l.unit_price=Number(cat.services.find(x=>x.id===v)?.default_price??0).toFixed(2);l.gross_price=core.grossText(l.unit_price);rebuild()},false),field(t("qty"),l.quantity,v=>{const g=l.gross_price??core.grossText(l.unit_price);l.quantity=Number(v);l.gross_price=g;l.unit_price=core.grossToNet(g,l.quantity)??"";calcValue()},"number"),field(t("price"),l.gross_price??core.grossText(l.unit_price),v=>{l.gross_price=v;l.unit_price=core.grossToNet(v,Number(l.quantity))??"";calcValue()}),button(t("remove"),()=>{m.services.splice(j,1);rebuild()})));
   p.append(button(t("addLine"),()=>{m.services.push({service_type_id:"",quantity:1,unit_price:"0.00"});rebuild()}),animalEditor(m,calcValue,rebuild));editor.append(p)}calcValue()}
  for(const s of d.sessions.filter(x=>x.unstarted)){const ck=el("input");ck.type="checkbox";ck.addEventListener("change",()=>{if(ck.checked)rows.set(s.id,JSON.parse(JSON.stringify(s.snapshot)));else rows.delete(s.id);rebuild()});const label=el("label");label.append(ck,el("span",t("sessions")+" "+s.ordinal));a.append(label)}
  a.append(editor,summary,submit);calcValue();return a;
 }
 // Use the same customer search renderer and exact-phone selection as appointments.
 async function contractCustomerRows(catalog,force=false){
  const base=catalog.customers;if(!Array.isArray(base))throw Error("P10_CUSTOMER_CATALOG_HOLD");
  const rows=await window.CustomersService.listCustomers({force});
  if(!Array.isArray(rows))throw Error("P10_CUSTOMER_SEARCH_READBACK");
  const byId=new Map(rows.map(r=>[String(r.id),r]));
  return base.map(c=>{const r=byId.get(String(c.id));return {...c,customer_name:c.name,phone:r?.phone??"",customer_number:r?.customerNumber??"",google_maps_url:r?.googleMapsUrl??""}});
 }
 async function reloadContractCustomers(force=false){
  const d=draft,actor=owner,n=serial;
  const current=()=>draft===d&&view==="contractsNew"&&actor===owner&&actor===uid()&&serial===n&&allowed();
  try{
   const next=isAdmin()?await rpc("p10_contract_catalog"):(await rpc("p10_contract_scoped_context_p0932d",{p_screen:"contractsNew"})).catalog;
   const rows=await contractCustomerRows(next,force);
   if(!current())return;
   cat.customers=rows;cat.customerSearchReady=true;render();
  }catch(e){if(current()){notice=(en()?"Unable to refresh customers: ":"تعذر تحديث العملاء: ")+String(e.message);render()}}
 }
 function contractCustomerPicker(p){
  const picker=window.PetatoeAppointmentCustomerPicker,loc=(ar,eng)=>en()?eng:ar;
  const label=el("div",undefined,"p10-field installation-customer-search-field"),title=el("label",loc("اسم العميل *","Customer name *"));title.htmlFor="p10ContractCustomerSearch";
  const combo=el("div",undefined,"installation-customer-combobox"),input=el("input"),results=el("div",undefined,"installation-customer-results hidden");
  input.id="p10ContractCustomerSearch";input.type="search";input.autocomplete="off";input.placeholder=loc("ابحث بالاسم أو رقم الجوال أو رقم العميل","Search by name, mobile or customer number");input.setAttribute("role","combobox");input.setAttribute("aria-autocomplete","list");input.setAttribute("aria-expanded","false");input.setAttribute("aria-controls","p10ContractCustomerResults");input.required=true;
  results.id="p10ContractCustomerResults";results.setAttribute("role","listbox");
  const rows=cat.customers,selectedRow=rows.find(x=>x.id===p.customer_id);
  if(selectedRow)input.value=picker?.label({...selectedRow,customer_name:selectedRow.customer_name??selectedRow.name})??selectedRow.name??"";
  const hide=()=>{results.classList.add("hidden");input.setAttribute("aria-expanded","false")};
  const translate=(key,fallback)=>window.PetatoeLocalization?.t?.(key)&&window.PetatoeLocalization.t(key)!=="["+key+"]"?window.PetatoeLocalization.t(key):({ "appointmentNew.customer.noMatches":loc("لا توجد نتائج مطابقة","No matching results."),"appointmentNew.customer.noPhone":loc("بدون جوال","No phone"),"appointmentNew.customer.noNumber":loc("بدون رقم عميل","No customer number"),"appointmentNew.customer.unnamed":loc("عميل","Customer")}[key]??fallback);
  const show=q=>{if(picker&&cat.customerSearchReady)picker.render(results,input,rows,q,translate)};
  const selectCustomer=id=>{const c=rows.find(x=>x.id===id);if(!c||draft?.payload!==p||view!=="contractsNew"||!allowed()||busy)return;const different=p.customer_id!==id;set("customer_id",id);if(different){set("neighborhood_id",c.neighborhood_id??"");set("map_url",c.google_maps_url??"")}hide();render()};
  input.addEventListener("focus",()=>show(p.customer_id?"":input.value));
  input.addEventListener("input",()=>{if(!allowed()||busy)return;if(draft?.payload!==p||view!=="contractsNew")return;const old=p.customer_id;if(old){set("customer_id","");set("neighborhood_id","");set("map_url","")}input.setCustomValidity("");show(input.value);const exact=picker?.exactPhone(rows,input.value);if(exact)selectCustomer(exact.id)});
  results.addEventListener("click",e=>{const opt=e.target.closest("[data-installation-customer-id]");if(opt)selectCustomer(opt.dataset.installationCustomerId)});
  results.addEventListener("mousedown",e=>{if(e.target.closest("[data-installation-customer-id]"))e.preventDefault()});
  combo.addEventListener("focusout",e=>{if(e.relatedTarget&&!combo.contains(e.relatedTarget))hide();else if(!e.relatedTarget)setTimeout(()=>{if(!combo.contains(document.activeElement))hide()},150)});
  input.addEventListener("keydown",e=>{if(e.key==="Escape"){hide();return}if(e.key==="ArrowDown"&&!results.classList.contains("hidden")){e.preventDefault();results.querySelector("button")?.focus()}if(e.key==="Enter"&&!results.classList.contains("hidden")){const matches=picker?.matches(rows,input.value)??[];if(matches.length===1){e.preventDefault();selectCustomer(matches[0].id)}}});
  combo.append(input,results);label.append(title,combo);
  if(!picker||!cat.customerSearchReady){input.disabled=true;label.append(el("small",loc("تعذر تحميل بحث العملاء، أعد المحاولة.","Customer search unavailable. Retry.")),button(t("reload"),()=>reloadContractCustomers(true)))}
  if(window.CustomerPermissions?.requireAction?.("customers","add",{silent:true})&&window.CustomerPermissions?.requireAction?.("customers","edit",{silent:true})){
   const add=button(loc("إضافة عميل جديد +","Add new customer +"),()=>{if(!allowed()||busy||navigator.onLine===false)return;const dialog=document.getElementById("customerDialog"),trigger=document.getElementById("addCustomerBtn");if(!dialog||!trigger||dialog.open)throw Error("P10_CUSTOMER_DIALOG_HOLD");const d=draft,actor=owner;trigger.click();if(!dialog.open)throw Error("P10_CUSTOMER_DIALOG_HOLD");dialog.addEventListener("close",()=>{if(view==="contractsNew"&&draft===d&&actor===owner&&actor===uid()&&allowed())void reloadContractCustomers(true)},{once:true})});
   label.append(add);
  }
  return label;
 }
 function wizard(h){
  if(!draft)fresh();const p=draft.payload,loc=(ar,enText)=>en()?enText:ar;
  const steps=[loc("بيانات العقد","Contract details"),loc("السداد والتحصيل","Payment & receipts"),t("step3"),loc("آلية الجدولة","Scheduling"),loc("مواعيد الجلسات","Session dates"),loc("المراجعة النهائية","Final review"),loc("نتيجة الإنشاء","Result")];
  const money=n=>core.decimal(n)+" SAR";
  const target=()=>{try{return p.target_total===undefined||p.target_total===""?null:core.minor(p.target_total)}catch{return null}};
  const val=s=>{try{return core.sessionValue(s).total}catch{return null}};
  const sessionError=s=>{try{core.sessionValue(s);return ""}catch(e){const k=e.message;return k==="SERVICES_REQUIRED"?loc("أضف الخدمات","Add services"):k==="GROSS_PRICE_NOT_EXACT"||k==="GROSS_TOTAL_NOT_EXACT"?loc("السعر شامل الضريبة لا يمكن تمثيله بدقة بالسعر الصافي الحالي؛ راجع السعر والكمية","VAT-inclusive price cannot be represented exactly with the current net price; review price and quantity"):k==="INVALID_MONEY"?loc("قيمة مالية غير صالحة","Invalid amount"):k==="INVALID_SERVICE"?loc("راجع الخدمة والكمية وتكرار الخدمات","Review service, quantity and duplicate services"):k}};
  const total=()=>{try{const xs=p.sessions.map(val);return xs.some(x=>x===null)?null:xs.reduce((a,b)=>a+b,0)}catch{return null}};
  const paid=()=>{try{return (p.initial_receipts??[]).filter(r=>r.actual_received===true).reduce((a,r)=>a+core.minor(r.amount),0)}catch{return null}};
  const amount=n=>n===null?"—":money(n);
  const metric=(label,v,cls="")=>{const x=el("div",undefined,"p10-wmetric "+cls);x.append(el("small",label),el("strong",v));return x};
  const layout=(...children)=>{const x=el("div",undefined,"p10-wcolumns");x.append(...children);return x};
  const table=(headers,rows)=>{const wrap=el("div",undefined,"p10-wtable-wrap"),tb=el("table",undefined,"p10-wtable"+(headers[0]==="#"||headers[0]===loc("الجلسة","Session")||headers[0]===loc("الدفعة","Installment")?" p10-wtable-index":"")),head=el("thead"),tr=el("tr");for(const v of headers)tr.append(el("th",v));head.append(tr);tb.append(head);const body=el("tbody");for(const cells of rows){const rr=el("tr");for(const v of cells){const td=el("td");td.append(typeof v==="string"||typeof v==="number"?document.createTextNode(String(v)):v);rr.append(td)}body.append(rr)}tb.append(body);wrap.append(tb);return wrap};
  const rerender=()=>{changed();render()};
  const blank=()=>({date:p.start_date,time:"12:00",team_id:"",car_id:"",duration:60,discount:"0.00",services:[],animals:[]});
  const close=()=>{if(draft.dirty&&!draft.approval&&!window.confirm(loc("الخروج دون حفظ التعديلات؟","Leave without saving changes?")))return;go("contractsList")};
  const shell=el("section",undefined,"p10-wizard"),header=el("header",undefined,"p10-wheader"),head=el("div");
  const heading=el("h2",steps[step]??steps[0]);heading.id="p10-wizard-title";head.append(heading);shell.setAttribute("aria-labelledby",heading.id);header.append(head);shell.append(header);
  const progress=el("nav",undefined,"p10-wprogress");progress.setAttribute("aria-label",loc("خطوات إنشاء العقد","Contract creation steps"));
  for(let i=0;i<7;i++){const item=el("div",undefined,"p10-wstep"+(i===step?" is-current":i<step?" is-done":""));if(i===step)item.setAttribute("aria-current","step");item.append(el("span",i<step?"✓":i+1,"p10-wnum"),el("strong",steps[i]));progress.append(item)}shell.append(progress);
  const body=el("div",undefined,"p10-wbody");shell.append(body);h.append(shell);
  let approve=null;
  if(step===0){
   const c=card(loc("بيانات العميل","Customer details"),contractCustomerPicker(p));
   const cust=cat.customers.find(x=>x.id===p.customer_id);if(cust){const details=el("div",undefined,"p10-wclient");details.append(el("strong",cust.name),el("small",[cust.phone,cust.customer_number].filter(Boolean).join(" — ")));c.append(details)}
   const b=card(loc("بيانات العقد","Contract details"));
   const readonly=field(loc("رقم العقد","Contract number"),loc("يولد عند الاعتماد","Generated on approval"),()=>{});readonly.querySelector("input").readOnly=true;
   const st=field(loc("حالة العقد","Status"),loc("مسودة","Draft"),()=>{});st.querySelector("input").readOnly=true;
   b.append(row(readonly,field(t("name"),p.name,v=>set("name",v))),row(st,field(t("start"),p.start_date,v=>set("start_date",v),"date"),field(t("end"),p.end_date,v=>set("end_date",v),"date")));
   const addr=card(loc("عنوان تنفيذ الخدمات","Service address"),row(sel(t("area"),p.neighborhood_id,opts(cat.neighborhoods),v=>set("neighborhood_id",v)),field(t("map"),p.map_url,v=>set("map_url",v),"url")));
   const note=el("textarea");note.value=p.notes??"";note.rows=2;note.placeholder=loc("أضف ملاحظات خاصة بالعقد (اختياري)","Optional contract notes");note.addEventListener("input",()=>set("notes",note.value));body.append(c,b,addr,card(t("notes"),note));
  }
  if(step===1){
   const rows=p.initial_receipts??(p.initial_receipts=[]),v=target()??total(),pv=paid(),planRows=p.initial_due_plan??(p.initial_due_plan=[]);
   const financialTotals=el("div",undefined,"p10-wmetrics"),financial=card(loc("القيمة المالية للعقد","Contract value"),row(field(loc("قيمة العقد (شاملة الضريبة)","Contract amount (VAT inclusive)"),p.target_total??(v?core.decimal(v):""),x=>{set("target_total",x);refreshMoney()},"number"),financialTotals));
   const modes=el("div",undefined,"p10-wchoices"),mode=p.payment_mode??(pv===0?"deferred":pv!==null&&v!==null&&pv===v?"full":"partial");
   for(const [key,title,desc] of [["full",loc("سداد كامل","Full payment"),loc("دفع كامل قيمة العقد","Receive the entire amount")],["partial",loc("سداد جزئي","Partial payment"),loc("جزء من قيمة العقد الآن","Receive part now")],["installments",loc("سداد على دفعات","Installments"),loc("خطة الدفعات المتبقية","Plan remaining installments")],["deferred",loc("سداد آجل","Deferred"),loc("دون تحصيل فوري","No immediate collection")]]){const bt=button("",()=>{set("payment_mode",key);render()},false);bt.className+=" p10-wchoice";bt.setAttribute("aria-pressed",String(mode===key));bt.append(el("strong",title),el("small",desc));modes.append(bt)}
   const a=card(loc("التحصيل الفعلي","Actual receipts"),el("p",t("receiptDateHint"),"p10-wmuted"));
   for(const r of rows){const route=receiptRouteFields(r,changed),ck=el("input");ck.type="checkbox";ck.checked=r.actual_received===true;ck.addEventListener("change",()=>{r.actual_received=ck.checked;changed();refreshMoney()});const ack=el("label",undefined,"p10-wcheck");ack.append(ck,el("span",t("actual")));
    const item=el("div",undefined,"p10-wreceipt");item.append(row(route.method,field(t("amount"),r.amount,x=>{r.amount=x;changed();refreshMoney()},"number"),receiptDateField(r.received_date,x=>{r.received_date=x;changed()})),row(field(t("reference"),r.reference,x=>{r.reference=x;changed()}),route.treasury),row(ack,button(t("remove"),()=>{p.initial_receipts=rows.filter(x=>x!==r);rerender()})));a.append(item)}
   const add=button(loc("إضافة طريقة سداد +","Add receipt +"),()=>{rows.push({id:crypto.randomUUID(),amount:"",received_date:serviceToday(),method:"",reference:"",treasury_label:"",actual_received:false});rerender()});add.disabled=rows.length>=20||!permit("contractsReceipts","add");if(permit("contractsReceipts","add"))a.append(add);
   const plan=card(loc("خطة الدفعات المتبقية","Remaining installment plan"));
   if(mode==="installments"){
    plan.append(table([loc("الدفعة","Installment"),loc("تاريخ الاستحقاق","Due date"),t("amount"),loc("حذف","Delete")],planRows.map((r,i)=>[i+1,field("",r.date,x=>{r.date=x;changed()},"date"),field("",r.amount,x=>{r.amount=x;changed();refreshMoney()},"number"),button("×",()=>{planRows.splice(i,1);rerender()})])));
    const addDue=button(loc("إضافة دفعة +","Add installment +"),()=>{if(planRows.length>=120)throw Error("P10_INVALID_DUE_PLAN");planRows.push({date:p.end_date,amount:""});rerender()});plan.append(addDue);
   }else plan.append(el("p",loc("خطة الاستحقاقات اختيارية مع السداد على دفعات. لا تعد الدفعة المخططة مبلغًا مستلمًا.","Choose installments to define future dues. Planned dues are not actual receipts."),"p10-wmuted"));
   if(mode!=="installments"&&planRows.length)plan.append(button(loc("مسح خطة الدفعات المخططة","Clear planned installments"),()=>{p.initial_due_plan=[];rerender()}));
   const summary=el("div",undefined,"p10-wmetrics"),refreshMoney=()=>{const x=target()??total(),y=paid();const net=x===null?null:Math.round(x*100/115);financialTotals.replaceChildren(metric(loc("الصافي التقريبي قبل الضريبة","Estimated net"),amount(net)),metric(loc("الضريبة التقديرية (15%)","Estimated VAT (15%)"),x===null?"—":amount(x-net)),metric(loc("القيمة النهائية للعقد","Contract total"),amount(x),"gold"));summary.replaceChildren(metric(loc("قيمة العقد","Contract value"),amount(x),"gold"),metric(loc("المدفوع المؤكد","Confirmed receipts"),amount(y),"green"),metric(loc("المتبقي","Remaining"),x===null||y===null?"—":amount(Math.max(0,x-y))),metric(loc("نسبة السداد","Paid ratio"),x&&y!==null?Math.round(y/x*100)+"%":"—"))};
   refreshMoney();body.append(financial,card(loc("نظام السداد","Payment plan"),modes),a,plan,summary);
  }
  if(step===2){
   let ix=Math.min(draft.activeSession??0,Math.max(0,p.sessions.length-1));const count=field(loc("عدد الجلسات","Session count"),p.sessions.length,x=>{draft.desiredSessions=Number(x)},"number");count.querySelector("input").min=1;count.querySelector("input").max=120;
   const apply=button(loc("تطبيق العدد","Apply count"),()=>{const n=draft.desiredSessions??p.sessions.length;if(!Number.isInteger(n)||n<1||n>120)throw Error("INVALID_SESSION_COUNT");if(n<p.sessions.length&&!window.confirm(loc("حذف الجلسات الزائدة؟","Remove excess sessions?")))return;while(p.sessions.length<n)p.sessions.push(blank());p.sessions.length=n;selected.clear();draft.activeSession=0;rerender()});
   const copyAll=button(loc("نسخ الخدمات لكل الجلسات","Copy services to all sessions"),()=>{if(!p.sessions[ix])return;if(!window.confirm(loc("نسخ خدمات ومدة وخصم الجلسة الحالية إلى جميع الجلسات دون تغيير مواعيدها؟","Copy services, duration and discount without changing dates?")))return;const src=p.sessions[ix];for(const [j,target] of p.sessions.entries())if(j!==ix){target.services=JSON.parse(JSON.stringify(src.services));target.duration=src.duration;target.discount=src.discount;target.animals=JSON.parse(JSON.stringify(src.animals??[]))}rerender()});copyAll.disabled=!p.sessions.length;
   body.append(card(loc("إعداد الجلسات","Session setup"),row(count,apply,copyAll,button(t("add"),()=>{if(p.sessions.length>=120)throw Error("INVALID_SESSION_COUNT");p.sessions.push(blank());draft.activeSession=p.sessions.length-1;draft.desiredSessions=p.sessions.length;rerender()}),metric(t("total"),amount(total()),"gold"))));
   const a=card(loc("تفاصيل الجلسات","Session details")),b=card(loc("مراجعة قيم الجلسات","Session totals")),tabs=el("div",undefined,"p10-wtabs");
   for(let i=0;i<p.sessions.length;i++){const bt=button(loc("الجلسة ","Session ")+(i+1),()=>{draft.activeSession=i;render()},i===ix);bt.setAttribute("aria-pressed",String(i===ix));tabs.append(bt)}a.append(tabs);
   const s=p.sessions[ix],summary=el("div",undefined,"p10-wmetrics"),totals=el("div"),refresh=()=>{summary.replaceChildren(metric(loc("إجمالي الجلسة","Session total"),s?amount(val(s)):"—","gold"));if(s&&sessionError(s))summary.append(el("p",sessionError(s),"p10-warning"));const metrics=el("div",undefined,"p10-wmetrics");metrics.append(metric(t("total"),amount(total()),"gold"),metric(loc("قيمة العقد","Contract value"),amount(target()??total())),metric(loc("الفرق","Difference"),target()===null||total()===null?"—":(total()===target()?"0.00 SAR":(Math.abs(total()-target())/100).toFixed(2)+" SAR"),target()!==null&&total()===target()?"green":""));totals.replaceChildren(table([loc("الجلسة","Session"),loc("قيمة الجلسة","Value"),loc("حالة الحساب","Calculation status")],p.sessions.map((q,j)=>[j+1,amount(val(q)),sessionError(q)||loc("محسوبة","Calculated")])),metrics)};
   if(s){
    a.append(row(field(t("discount"),s.discount,x=>{s.discount=x;changed();refresh()},"number")));
    a.append(table([t("service"),t("qty"),t("price"),loc("الإجمالي","Total"),loc("حذف","Delete")],s.services.map((l,j)=>{
     const svc=sel("",l.service_type_id,opts(cat.services),v=>{l.service_type_id=v;l.unit_price=Number(cat.services.find(x=>x.id===v)?.default_price??0).toFixed(2);l.gross_price=core.grossText(l.unit_price);changed()});
     const lineTotal=el("span",String(l.gross_price??core.grossText(l.unit_price)));
     const update=()=>{try{const g=Number(l.gross_price??core.grossText(l.unit_price));lineTotal.textContent=Number.isFinite(g*Number(l.quantity))?(g*Number(l.quantity)).toFixed(2)+" SAR":"—"}catch{lineTotal.textContent="—"}refresh()};
     update();return [svc,field("",l.quantity,v=>{const g=l.gross_price??core.grossText(l.unit_price);l.quantity=Number(v);setGross(l,g);update()},"number"),field("",l.gross_price??core.grossText(l.unit_price),v=>{setGross(l,v);update()}),lineTotal,button("×",()=>{s.services.splice(j,1);rerender()})]})));
    a.append(row(button(t("addLine"),()=>{if(s.services.length>=100)throw Error("SERVICES_REQUIRED");s.services.push({service_type_id:"",quantity:1,unit_price:"0.00"});rerender()}),button(loc("نسخ الجلسة","Duplicate session"),()=>{if(p.sessions.length>=120)throw Error("INVALID_SESSION_COUNT");p.sessions.splice(ix+1,0,JSON.parse(JSON.stringify(s)));draft.activeSession=ix+1;draft.desiredSessions=p.sessions.length;selected.clear();rerender()}),button(t("remove"),()=>{p.sessions.splice(ix,1);draft.activeSession=Math.max(0,ix-1);draft.desiredSessions=p.sessions.length;selected.clear();rerender()})),animalEditor(s,changed,render),summary);
   }else a.append(el("p",loc("حدد عدد الجلسات أولًا","Set the session count first"),"p10-wmuted"));b.append(totals);if(canTemplate(p))b.append(button(t("templateFromDraft"),saveTemplate));refresh();body.append(a,b);
  }
  if(step===3||step===4){
   const days=en()?["Sun","Mon","Tue","Wed","Thu","Fri","Sat"]:["الأحد","الاثنين","الثلاثاء","الأربعاء","الخميس","الجمعة","السبت"];
   const draftRows=p.sessions.map((s,i)=>({id:"draft-"+i,kind:"draft",day:s.date,slot:s.time,team_id:s.team_id,car_id:s.car_id,ordinal:i+1}));
   const state=(s,i)=>{const d=draftRows[i],range=calData?.complete&&s.date>=calData.from&&s.date<=calData.to;if(observedConflict(d,calData?.rows??[],draftRows))return el("span",loc("تعارض ظاهر","Observed conflict"),"p10-wpill danger");return el("span",range?loc("لا تعارض ظاهر","No visible overlap"):loc("غير مفحوص","Not checked"),"p10-wpill")};
   const schedule=table(["#",step===3?loc("تحديد","Select"):loc("الجلسة","Session"),loc("اليوم","Weekday"),t("date"),t("time"),t("team"),loc("الحالة","Status")],p.sessions.map((s,i)=>{
    const day=(()=>{try{return days[core.weekday(s.date)]}catch{return "—"}})();
    const ck=el("input");ck.type="checkbox";ck.className="p10-wselect";ck.checked=selected.has(i);ck.setAttribute("aria-label",t("sessions")+" "+(i+1));ck.addEventListener("change",()=>ck.checked?selected.add(i):selected.delete(i));
    return [i+1,step===3?ck:loc("الجلسة ","Session ")+(i+1),step===3?sel("",day==="—"?"":String(core.weekday(s.date)),days.map((d,k)=>({value:String(k),label:d})),v=>{if(v!==""){p.sessions=core.applyWeekday(p.sessions,[i],Number(v),p);changed()}}):day,step===3?field("",s.date,v=>{s.date=v;changed()},"date"):s.date,step===3?sel("",s.time,core.slots.map(v=>({value:v,label:v})),v=>{s.time=v;changed()}):s.time,step===3?sel("",s.team_id,teamOpts(),v=>setTeam(s,v)):teamOpts().find(x=>x.value===s.team_id)?.label??"—",state(s,i)]}));
   body.append(card(loc("ملخص الجدولة","Schedule summary"),row(metric(t("sessions"),String(p.sessions.length),"gold"),metric(t("total"),amount(total())))));
   if(step===3){
    const recurrence=draft.recurrence??(draft.recurrence={frequency:"weekly",perPeriod:1,first:p.sessions[0]?.date??p.start_date});
    const preview=el("p","","p10-winfo");preview.setAttribute("role","status");preview.setAttribute("aria-live","polite");
    const proposal=()=>core.recurrencePreview({first:recurrence.first,frequency:recurrence.frequency,perPeriod:recurrence.perPeriod,count:p.sessions.length,start:p.start_date,end:p.end_date});
    function showPreview(){
     try{
      const q=proposal();
      preview.textContent=q.needsExtension?loc("المواعيد الشهرية/الأسبوعية المطلوبة تتجاوز نهاية العقد. آخر جلسة: ","Requested dates exceed the contract end. Last session: ")+q.requiredEnd+loc("؛ نهاية العقد الحالية: ","; current end: ")+p.end_date+loc(". عدّل البداية أو العدد، أو اختر تمديد المدة أدناه.",". Adjust the first date or frequency, or extend the term below."):loc("المواعيد المقترحة: ","Proposed dates: ")+q.dates[0]+" — "+q.requiredEnd+" ("+q.dates.length+loc(" جلسة)"," sessions)");
      preview.className=q.needsExtension?"p10-warning":"p10-winfo";extend.hidden=!q.needsExtension;extend.disabled=!q.needsExtension;return q;
     }catch(e){preview.textContent=loc("راجع تاريخ أول جلسة ومدة العقد وعدد الجلسات في الفترة.","Review the first date, contract term and session frequency.");preview.className="p10-warning";extend.hidden=true;extend.disabled=true;return null}
    }
    const rate=field(recurrence.frequency==="weekly"?loc("عدد الجلسات أسبوعيًا","Sessions per week"):loc("عدد الجلسات شهريًا","Sessions per month"),recurrence.perPeriod,v=>{recurrence.perPeriod=Number(v);showPreview()},"number");
    const rinput=rate.querySelector("input");rinput.min=1;rinput.max=recurrence.frequency==="weekly"?7:28;rinput.step=1;
    const first=field(loc("تاريخ أول جلسة","First session date"),recurrence.first,v=>{recurrence.first=v;showPreview()},"date");first.querySelector("input").min=p.start_date;first.querySelector("input").max=p.end_date;
    function applyDates(q){p.sessions.forEach((s,i)=>{s.date=q.dates[i]});calData=null;calSeq++;notice=loc("تم توليد المواعيد المقترحة؛ راجع الأيام والأوقات والسيارات والتعارضات قبل الاعتماد.","Dates proposed; review days, times, vehicles and conflicts before approval.");rerender()}
    const generate=button(loc("توليد مواعيد الجلسات","Generate session dates"),()=>{const q=showPreview();if(!q||q.needsExtension)return;applyDates(q)},true);
    const extend=button(loc("تمديد مدة العقد وتوليد المواعيد","Extend term and generate dates"),()=>{const q=showPreview();if(!q||!q.needsExtension)return;if(!window.confirm(loc("هل توافق على تمديد نهاية العقد إلى ","Extend contract end to ")+q.requiredEnd+loc(" وتوليد المواعيد؟ لن تتغير الخدمات أو المبالغ."," and generate dates? Services and amounts remain unchanged.")))return;p.end_date=q.requiredEnd;applyDates(q)});
    generate.disabled=!p.sessions.length;
    body.append(card(loc("نوع تكرار الجلسات","Session recurrence"),row(sel(loc("نوع الجلسات","Frequency"),recurrence.frequency,[{value:"weekly",label:loc("أسبوعي","Weekly")},{value:"monthly",label:loc("شهري","Monthly")}],v=>{if(v){recurrence.frequency=v;recurrence.perPeriod=Math.min(recurrence.perPeriod||1,v==="weekly"?7:28)}}),rate,first,generate),preview,extend,el("p",loc("جلسة واحدة في الفترة تكرر نفس يوم الأسبوع أو رقم اليوم من الشهر؛ أكثر من جلسة تُوزع على الفترة بالتساوي تقريبًا. عند نهاية الشهر يُستخدم آخر يوم متاح. يمكنك تعديل أي موعد يدويًا. التوليد يعدّل المسودة فقط ولا يحجز المواعيد.","One session repeats the weekday or day of month; multiple sessions are spaced across the period. Month-end uses the last available day. Any date can be edited manually. Generation updates the draft only; no booking is made."),"p10-wmuted")));
    showPreview();
    const quick=card(loc("إجراءات سريعة على الجلسات","Quick actions"),el("p",t("selected"),"p10-wmuted"),row(button(loc("تحديد الكل","Select all"),()=>{selected=new Set(p.sessions.map((_,i)=>i));render()}),sel(t("applyDay"),"",days.map((d,i)=>({value:String(i),label:d})),v=>{if(v!==""){p.sessions=core.applyWeekday(p.sessions,[...selected],Number(v),p);changed()}}),sel(t("applyTime"),"",core.slots.map(v=>({value:v,label:v})),v=>{if(v){for(const i of selected)p.sessions[i].time=v;changed()}}),sel(t("applyTeam"),"",teamOpts(),v=>{if(v)for(const i of selected)setTeam(p.sessions[i],v)})));
    body.append(quick,card(loc("جدول مواعيد جلسات العقد","Contract session schedule"),schedule,el("p",t("notVerified"),"p10-wmuted")));
   }else body.append(card(loc("تفاصيل جلسات العقد","Session details"),schedule,button(loc("تعديل الجدولة","Edit schedule"),()=>{step=3;render()})),calendarPanel(p),el("p",loc("لن يتم حجز المواعيد فعليًا إلا عند اعتماد العقد. عدم ظهور تعارض ليس ضمانًا للتوفر.","Slots are reserved only on approval. No visible overlap does not guarantee availability."),"p10-winfo"));
  }
  if(step===5){
   let valid=false,received=0,msg=t("notVerified");try{calc();core.validate(p);for(const r of p.initial_receipts??[]){if(!r.actual_received||!r.method||!r.reference.trim()||!r.treasury_label.trim()||core.minor(r.amount)<=0)throw Error("P10_ACTUAL_RECEIPT_REQUIRED");validateReceiptDate(r.received_date);if(!approvedReceiptRoute(r.method,r.treasury_label))throw Error(t("routeRequired"));received+=core.minor(r.amount)}if(received>core.minor(p.expected_total))throw Error("P10_RECEIPT_EXCEEDS_CONTRACT");if(p.target_total!==undefined&&(target()===null||target()!==core.minor(p.expected_total)))throw Error("P10_TARGET_TOTAL_MISMATCH");const plan=p.initial_due_plan??[];if(plan.length&&p.payment_mode!=="installments")throw Error("P10_DUE_PLAN_MODE_HOLD");if(p.payment_mode==="full"&&received!==core.minor(p.expected_total)||p.payment_mode==="partial"&&(received<=0||received>=core.minor(p.expected_total))||p.payment_mode==="deferred"&&received!==0)throw Error("P10_PAYMENT_MODE_MISMATCH");if(p.payment_mode==="installments"){const due=plan.reduce((sum,r)=>{core.date(r.date);const a=core.minor(r.amount);if(r.date<p.start_date||r.date>p.end_date||a<=0)throw Error("P10_INVALID_DUE_ROW");return sum+a},0);if(due!==core.minor(p.expected_total)-received||due<=0)throw Error("P10_DUE_TOTAL_MISMATCH")}valid=true}catch(e){msg=e.message}
   const editStep=n=>button(loc("تعديل","Edit"),()=>{step=n;render()});
   const serviceRows=p.sessions.flatMap((session,i)=>(session.services??[]).map(l=>{
    const name=cat.services.find(x=>x.id===l.service_type_id)?.name??"—";const unit=l.gross_price??core.grossText(l.unit_price);
    let line="—";try{if(core.grossToNet(unit,l.quantity)===l.unit_price)line=(Number(unit)*l.quantity).toFixed(2)+" SAR"}catch{}
    return [i+1,name,String(l.quantity),String(unit||"—"),line];
   }));
   body.append(card(loc("جدول الخدمات","Services table"),table([loc("الجلسة","Session"),t("service"),t("qty"),t("price"),loc("الإجمالي قبل خصم الجلسة","Line total before session discount")],serviceRows),editStep(2)));
   body.append(card(loc("مراجعة الجلسات والمواعيد","Session review"),table(["#",t("date"),t("time"),t("team"),t("total"),loc("حالة الحساب","Calculation status")],p.sessions.map((s,i)=>[i+1,s.date,s.time,teamOpts().find(x=>x.value===s.team_id)?.label??"—",amount(val(s)),sessionError(s)||loc("محسوبة","Calculated")])),editStep(3)));
   body.append(card(loc("التحصيل الفعلي","Actual receipts"),table([t("receiptDate"),t("method"),t("amount"),t("treasury"),loc("حالة الاستلام","Receipt status")],(p.initial_receipts??[]).map(r=>[r.received_date??"—",t(r.method??"none"),String(r.amount??"—")+" SAR",r.treasury_label??"—",r.actual_received?loc("مؤكد","Confirmed"):loc("غير مؤكد","Unconfirmed")])),editStep(1)));
   if((p.initial_due_plan??[]).length)body.append(card(loc("خطة الدفعات المستقبلية","Future installments"),table([t("date"),t("amount")],p.initial_due_plan.map(r=>[r.date,r.amount+" SAR"])),editStep(1)));
   body.append(card(loc("ملخص القيمة المالية","Financial summary"),row(metric(t("total"),amount(total()),"gold"),metric(loc("المدفوع المؤكد","Confirmed receipts"),amount(paid()),"green"),metric(loc("المتبقي","Remaining"),total()===null||paid()===null?"—":amount(Math.max(0,total()-paid())))),editStep(1)),layout(card(loc("بيانات العميل","Customer details"),el("strong",cat.customers.find(x=>x.id===p.customer_id)?.name??"—"),editStep(0)),card(loc("بيانات العقد","Contract details"),el("strong",p.name),el("p",p.start_date+" — "+p.end_date),editStep(0))));
   body.append(card(loc("المعالجة المالية المتوقعة (دفترة)","Expected Daftra workflow"),el("p",loc("حفظ إثباتات القبض الفعلية؛ إرسال سند الحساب من شاشة التحصيل، وفاتورة آجلة لكل جلسة مؤهلة. لا تحصيل مزدوج.","Save actual receipts, dispatch on-account receipts from receipts screen, and issue eligible credit invoices for sessions. No duplicate collection.")),el("p",valid?loc("اجتاز التحقق المحلي؛ التحقق النهائي من الحجز عند الاعتماد.","Local validation passed; final booking check on approval."):msg,valid?"p10-winfo":"p10-warning")));
   const ack=el("input");ack.type="checkbox";const lab=el("label",undefined,"p10-wcheck p10-winfo");lab.append(ack,el("span",loc("أقر بصحة البيانات وأوافق على إنشاء العقد والمواعيد وحفظ إثباتات القبض.","I confirm the data and approve contract bookings and receipt evidence.")));body.append(lab);
   approve=button(t("approve"),async()=>{if(busy||!canApprove()||!data.booking_ready||draft.dirty||!draft.revision||!valid||!ack.checked)return;if(!window.confirm(loc("اعتماد العقد وإنشاء المواعيد وحفظ إثباتات القبض إن وجدت؟","Approve contract and create bookings?")))return;const d=draft,current=captureView(),actor=owner;busy=true;render();try{const r=await rpc("p10_contract_approve",{p_id:d.id,p_revision:d.revision});if(!current())return;if(draft!==d||r?.state!=="approved"||!r.contract_id)throw Error("P10_APPROVAL_READBACK");d.approval=r;step=6;notice=loc("تم اعتماد العقد؛ لم ترسل الدفعات إلى دفترة.","Contract approved; remote receipts not dispatched.")}catch(e){if(current())notice=e.message}finally{if(actor===owner&&actor===uid()){busy=false;render()}}},true);
   approve.disabled=true;ack.addEventListener("change",()=>approve.disabled=!canApprove()||!ack.checked||!data.booking_ready||!valid||!draft.revision||draft.dirty||busy);
  }
  if(step===6)body.append(card(steps[6],el("p",draft.approval?loc("تم اعتماد العقد محليًا — لم ترسل دفعات","Approved locally — no remote receipts"):t("savedFirst")),el("p",draft.approval?.contract_id??draft.id),button(t("contractsList"),()=>go("contractsList"),true)));
  const footer=el("footer",undefined,"p10-wfooter"),nav=el("div",undefined,"p10-wfootnav"),forward=el("div",undefined,"p10-wfootnext");
  const back=button(step>0?loc("السابق: ","Back: ")+steps[step-1]:t("back"),()=>{step--;render()});back.disabled=step===0||busy||Boolean(draft.approval);
  const saveBtn=button(t("save"),save);saveBtn.disabled=busy||!canDraft(draft)||Boolean(draft.approval);nav.append(back,button(t("cancel"),close),saveBtn);
  const next=button(loc("التالي: ","Next: ")+(steps[step+1]??""),()=>{if(step>=5)return;if(step===0&&(!p.customer_id||!cat.customers.some(c=>c.id===p.customer_id)))throw Error(en()?"Select a customer from the search results.":"اختر العميل من نتائج البحث أولًا.");step++;if(step===4){calendar=true;calMode="month";calAnchor=p.sessions[0]?.date??p.start_date;calTeam="";return loadCalendar()}render()},true);next.disabled=step>=5||busy||Boolean(draft.approval);
  forward.append(el("span",loc("الخطوة ","Step ")+(step+1)+loc(" من 7"," of 7"),"p10-wmuted"));if(approve)forward.append(approve);else if(step<5)forward.append(next);
  if(step<6){footer.append(nav,forward);shell.append(footer)}

 }
 function templatePanel(){
  const a=card(t("contractsTemplates")),canAdd=permit("contractsTemplates","add"),canEdit=permit("contractsTemplates","edit"),canDelete=permit("contractsTemplates","delete");
  const edit=x=>{templateEdit=x?{id:x.id,revision:Number(x.revision),name:x.name,days:x.duration_days,sessions:JSON.parse(JSON.stringify(x.sessions))}:{id:crypto.randomUUID(),revision:0,name:"",days:90,sessions:[]};render()};
  if(canAdd)a.append(button(en()?"New template":"قالب جديد",()=>edit(null),true));
  for(const x of admin.templates.filter(x=>!x.archived)){const actions=row();
   if(canNew())actions.append(button(t("apply"),()=>{fresh();const p=draft.payload;p.name=x.name;p.end_date=core.addDays(p.start_date,x.duration_days-1);p.template_id=x.id;p.template_revision=x.revision;p.sessions=x.sessions.map(q=>({...JSON.parse(JSON.stringify(q)),date:p.start_date,time:"12:00",team_id:"",car_id:"",animals:[]}));changed();go("contractsNew")},true));
   if(canEdit)actions.append(button(t("edit"),()=>edit(x)));
   if(canDelete)actions.append(button(t("archive"),async()=>{if(!permit("contractsTemplates","delete")||!window.confirm(t("confirmArchive")))return;const r=await rpc("p10_contract_template_archive",{p_id:x.id,p_revision:x.revision});if(r?.archived!==true)throw Error("P10_ARCHIVE_READBACK");templateEdit=null;await activate(view)}));
   a.append(card(x.name,el("p",t("sessions")+": "+x.sessions.length+" · "+t("version")+": "+x.revision),actions));
  }
  if(!admin.templates.some(x=>!x.archived))a.append(el("p",t("empty")));
  const e=templateEdit;if(!e||!(e.revision?canEdit:canAdd))return a;
  const box=card(en()?"Template editor":"تعديل بيانات القالب",row(field(en()?"Template name":"اسم القالب",e.name,v=>e.name=v),field(en()?"Duration (days)":"مدة العقد (يوم)",e.days,v=>e.days=Number(v),"number")));
  for(const [i,x] of e.sessions.entries()){
   const session=card(t("sessions")+" "+(i+1),row(field(en()?"Duration (minutes)":"مدة الجلسة (دقيقة)",x.duration,v=>x.duration=Number(v),"number"),field(t("discount"),x.discount,v=>x.discount=v,"number"),button(t("remove"),()=>{e.sessions.splice(i,1);render()})));
   for(const [j,l] of x.services.entries()){const gross=()=>l.gross_price??(l.unit_price===""?"":core.grossText(l.unit_price));session.append(row(sel(t("service"),l.service_type_id,opts(cat.services),v=>{l.service_type_id=v;l.unit_price=Number(cat.services.find(q=>q.id===v)?.default_price??0).toFixed(2);delete l.gross_price}),field(t("qty"),l.quantity,v=>{const g=gross();l.quantity=Number(v);l.gross_price=g;l.unit_price=core.grossToNet(g,l.quantity)??""},"number"),field(en()?"VAT-inclusive unit price":"سعر الوحدة شامل الضريبة",gross(),v=>{l.gross_price=v;l.unit_price=core.grossToNet(v,Number(l.quantity))??""}),button(t("remove"),()=>{x.services.splice(j,1);render()})))}
   if(x.services.length<100)session.append(button(t("add"),()=>{x.services.push({service_type_id:"",quantity:1,unit_price:"0.00"});render()}));box.append(session);
  }
  if(e.sessions.length<120)box.append(button(en()?"Add session":"إضافة جلسة",()=>{e.sessions.push({duration:60,discount:"0.00",services:[]});render()}));
  const save=button(t("save"),async()=>{if(busy||!allowed()||templateEdit!==e||!(e.revision?permit("contractsTemplates","edit"):permit("contractsTemplates","add")))return;if(!e.name.trim()||!Number.isInteger(e.days)||e.days<1||e.days>3660||!e.sessions.length)throw Error("P10_INVALID_TEMPLATE");for(const x of e.sessions)core.sessionValue(x);busy=true;try{const r=await rpc("p10_contract_template_save",{p_id:e.id,p_revision:e.revision,p_name:e.name,p_days:e.days,p_sessions:e.sessions.map(x=>({duration:x.duration,discount:x.discount,services:x.services.map(l=>({service_type_id:l.service_type_id,quantity:l.quantity,unit_price:l.unit_price}))}))});if(r?.id!==e.id)throw Error("P10_TEMPLATE_READBACK");templateEdit=null;notice=t("templateSaved");await activate(view)}finally{busy=false;render()}},true);
  box.append(row(save,button(t("cancel"),()=>{templateEdit=null;render()})));a.append(box);return a;
 }
 const canFinancialList=()=>permit("contractsReceipts","view")||permit("contractsSettlements","view");
 const listText=(ar,english)=>en()?english:ar;
 const displayMoney=n=>n===null?"—":new Intl.NumberFormat(en()?"en-US":"ar-SA-u-nu-latn",{minimumFractionDigits:2,maximumFractionDigits:2}).format(n/100)+" SAR";
 function listMetric(label,value){const node=card(label,el("strong",value));node.classList.add("p10-list-metric");return node}
 function contractTable(headers,rows){
  const wrap=el("div",undefined,"p10-list-table-wrap"),tb=el("table",undefined,"p10-list-table"),head=el("thead"),tr=el("tr");for(const v of headers){const th=el("th",v);th.scope="col";tr.append(th)}head.append(tr);tb.append(head);const body=el("tbody");for(const cells of rows){const rr=el("tr");for(const v of cells){const td=el("td");if(typeof v==="string"||typeof v==="number")td.textContent=String(v);else td.append(v);rr.append(td)}body.append(rr)}tb.append(body);wrap.append(tb);return wrap;
 }
 function statusPill(label,state=label){return el("span",label,"p10-list-status p10-tone-"+contractStatusTone(state))}
 function contractInvoicesPanel(detail,remote,model){
  const rows=contractInvoiceDisplayRows(detail,model.state==="local_only"||model.state==="hold"?null:remote?.invoiceRows);
  const panel=card(listText("فواتير جلسات العقد","Contract session invoices"));
  if(!detail){panel.append(el("p",listText("تعذرت قراءة تفاصيل الفواتير.","Invoice details could not be read."),"p10-warning"));return panel}
  if(!rows.length){panel.append(el("p",listText("لا توجد فواتير صادرة مرتبطة بالعقد.","No issued invoices linked to this contract."),"p10-empty"));return panel}
  const complete=rows.every(r=>r.state!=="unknown"),metrics=el("div",undefined,"p10-list-metrics"),sum=k=>rows.reduce((n,r)=>n+r[k],0);
  metrics.append(listMetric(listText("إجمالي الفواتير","Invoice total"),rows.every(r=>r.total!==null)?displayMoney(sum("total")):"—"),listMetric(listText("المسدد من الرصيد","Paid from credit"),complete?displayMoney(sum("credit")):"—"),listMetric(listText("المستحق","Outstanding"),complete?displayMoney(sum("due")):"—"));panel.append(metrics);
  const labels={paid:listText("مسددة","Paid"),partial:listText("مسددة جزئيًا","Partially paid"),unpaid:listText("غير مسددة","Unpaid"),unknown:listText("غير متحقق","Not verified")};
  panel.append(contractTable([listText("الجلسة","Session"),listText("رقم الفاتورة","Invoice no."),t("date"),t("amount"),listText("المسدد","Paid"),listText("من الرصيد","From credit"),listText("المتبقي","Outstanding"),listText("حالة السداد","Payment status")],rows.map(r=>{
   let number=r.number;if(r.id){number=el("a",r.number,"p10-invoice-link");number.href="https://petatoecare.daftra.com/owner/invoices/view/"+r.id;number.target="_blank";number.rel="noopener noreferrer";number.title=listText("عرض الفاتورة في دفترة","Open invoice in Daftra")}
   return [r.ordinal===null?"—":r.ordinal+"/"+detail.sessions.length,number,r.date,displayMoney(r.total),displayMoney(r.paid),displayMoney(r.credit),displayMoney(r.due),statusPill(labels[r.state],r.state==="unknown"?"review":r.state)];
  })));
  if(!complete)panel.append(el("small",listText("بعض حالات السداد لم تتأكد من دفترة؛ المبالغ غير المعروفة تظهر بشرطة.","Some payment states are unverified; unknown amounts are shown as a dash.")));
  return panel;
 }
 async function openContractReconciliation(c){
  if(!canFinancialList()||view!=="contractsList"||!allowed()||busy||pendingChange)return;
  const valid=captureView(),host=root(),actor=owner;
  if(!host||!data.contracts.some(x=>x.id===c.id)||host.querySelector(".p10-recon-dialog"))return;
  const dialog=el("dialog",undefined,"p10-recon-dialog"),header=el("header",undefined,"p10-recon-header"),title=el("h2",listText("المطابقة المالية للعقد","Contract financial reconciliation")),body=el("div",undefined,"p10-recon-body"),footer=el("footer",undefined,"p10-recon-footer");
  title.id="p10-recon-title";dialog.setAttribute("aria-labelledby",title.id);
  const close=button(listText("إغلاق","Close"),()=>dialog.close()),refresh=button(listText("تحديث المطابقة","Refresh reconciliation"),()=>read(),true);
  header.append(title,close);footer.append(refresh);dialog.append(header,body,footer);host.append(dialog);dialog.addEventListener("close",()=>dialog.remove());dialog.showModal();
  let seq=0;
  const read=async()=>{
   const n=++seq,current=()=>valid()&&actor===uid()&&dialog.isConnected&&dialog.open&&n===seq&&canFinancialList();
   if(!current())return;refresh.disabled=true;body.replaceChildren(el("p",t("loading")));
   try{
    const local=await rpc("p10_contract_financial_read",{p_contract:c.id});
    if(!current())return;if(local?.contract_id!==c.id)throw Error("P10_RECON_SCOPE");
    let remote=null,remoteReason="";
    if(canPooledAudit()){
     try{const {data:r,error}=await window.customerSupabase.functions.invoke("daftra-execution",{body:{action:"contract_pooled_credit_audit",contractId:c.id,reportOnly:true}});if(!error&&r?.observed===true)remote=r;else remoteReason=String(r?.reason||"P10_RECON_REMOTE_HOLD")}catch{remoteReason="P10_RECON_REMOTE_HOLD"}
    }else remoteReason=listText("مطابقة دفترة تتطلب صلاحية عرض التسويات.","Daftra reconciliation requires settlement view permission.");
    if(!current())return;
    const [latest,invoiceDetail]=await Promise.all([rpc("p10_contract_financial_read",{p_contract:c.id}),rpc("p10_contract_detail",{p_contract:c.id}).catch(()=>null)]);if(!current())return;if(latest?.contract_id!==c.id)throw Error("P10_RECON_SCOPE");
    if(JSON.stringify(local.local_contract_balance)!==JSON.stringify(latest.local_contract_balance)){remote=null;remoteReason=listText("تغيرت البيانات أثناء القراءة؛ حدّث المطابقة.","Data changed during the read; refresh reconciliation.")}
    const opening=openingCreditDisplayModel(latest);if(opening?.amount&&remote?.ledgerOnly!==true){remote=null;remoteReason=remoteReason||listText("تعذر التحقق من رصيد حساب العميل في دفترة.","Unable to verify Daftra customer ledger balance.")}const model=contractReconciliationRows(latest.local_contract_balance,remote);
    body.replaceChildren();const identity=el("div",undefined,"p10-recon-identity");identity.append(el("strong",c.contract_number),el("span",c.contract_type+" · "+c.session_count+" "+t("sessions")));body.append(identity);
    if(model.state==="hold"){body.append(el("p",listText("بيانات العقد المحلية تحتاج مراجعة؛ لم يتم اعتماد المطابقة.","Local contract evidence requires review; reconciliation is not verified."),"p10-warning"));return}
    const m=model.m,metrics=el("div",undefined,"p10-list-metrics");
    metrics.append(listMetric(listText("إجمالي العقد","Contract value"),displayMoney(m.contract_value)),listMetric(listText("إجمالي الدفعات والأرصدة المعتمدة","Recorded receipts and approved credits"),displayMoney(m.received)),listMetric(listText("قيمة الجلسات المفوترة","Invoiced session value"),displayMoney(m.billed)),listMetric(listText("المتبقي من قيمة الجلسات","Unbilled session value"),displayMoney(m.unbilled)));body.append(metrics);
    const total=Number(c.session_count),done=model.invoiceCount,progress=el("progress");progress.max=Number.isSafeInteger(total)&&total>0?total:1;progress.value=Math.min(done,progress.max);progress.setAttribute("aria-label",listText("الجلسات المفوترة","Invoiced sessions"));const prog=el("div",undefined,"p10-recon-progress");prog.append(el("span",listText("الجلسات المفوترة","Invoiced sessions")+" · "+done+" / "+total),progress);body.append(prog);
    const names={receipts:listText("دفعات وأرصدة العقد","Contract receipts and credits"),invoices:listText("الفواتير الصادرة","Issued invoices"),applied:listText("الرصيد المستخدم (بيتاتو: متوقع)","Applied credit (PETATOE: expected)"),remaining:model.ledgerOnly?listText("رصيد العقد / رصيد العميل الدائن في دفترة","Contract credit / Daftra customer ledger credit"):listText("الرصيد المتبقي المحسوب","Calculated remaining credit"),due:listText("المستحق غير المسدد من الفواتير الصادرة","Unpaid issued invoices"),contract_due:listText("المتبقي للتحصيل من إجمالي العقد","Remaining contract payments"),contract_value:listText("إجمالي قيمة العقد (المرجع: بيتاتو)","Contract value (PETATOE reference)"),unbilled:listText("قيمة الجلسات المتبقية دون فواتير (محسوبة)","Unbilled session value (calculated)")};
    const diff=(x,y)=>y===null?"—":x===y?displayMoney(0):(x-y<0?"−":"+")+displayMoney(Math.abs(x-y));
    body.append(contractTable([listText("البيان","Item"),"PETATOE",listText("دفترة","Daftra"),listText("الفرق","Difference")],[...model.rows.filter(x=>x[0]==="contract_value"),...model.rows.filter(x=>x[0]!=="contract_value"&&x[0]!=="unbilled").slice(0,4),...model.rows.filter(x=>x[0]==="unbilled"),...model.rows.filter(x=>x[0]==="due"||x[0]==="contract_due")].map(([k,x,y])=>[names[k],displayMoney(x),displayMoney(y),k==="contract_value"?"—":diff(x,y)])));
    body.append(contractInvoicesPanel(invoiceDetail?.contract?.id===c.id?invoiceDetail:null,remote,model));
    const status={ledger_match:listText("رصيد العقد مطابق لصافي رصيد حساب العميل في دفترة (قراءة فعلية)","Contract net matches live Daftra customer ledger"),ledger_difference:listText("يوجد فرق بين رصيد العقد وصافي حساب العميل في دفترة","Difference between contract net and Daftra customer ledger"),ledger_review:listText("تمت قراءة حساب العميل؛ تخصيص الرصيد للعقد يحتاج مراجعة","Customer ledger read; contract attribution requires review"),observed:listText("قيم المستندات متوافقة — الرصيد المتاح للعقد غير مثبت مستقلاً","Observed document values agree — segregated available credit is not established"),difference:listText("يوجد فرق بين الحساب المحلي والمستندات المرصودة","Difference between local calculation and observed documents"),review:listText("المطابقة تحتاج مراجعة — توجد مستندات أخرى أو أدلة معلقة","Review required — other documents or incomplete evidence"),local_only:listText("بيانات بيتاتو فقط — لم تتأكد قراءة دفترة","PETATOE data only — Daftra read not verified")};
    body.append(el("p",status[model.state]+(model.state==="local_only"&&remoteReason?" · "+remoteReason:""),["observed","ledger_match"].includes(model.state)?"p10-recon-info":"p10-warning"));
    if(model.ledgerOnly)body.append(el("small",listText("مطابقة الرصيد من كشف الأستاذ مباشرة؛ البنود الأخرى غير المقروءة من دفترة لا تعتبر مطابقة مستندات. لا يلزم ربط المرتجعات.","Balance read directly from the ledger; other unavailable rows are not document reconciliation. Historical returns do not need linking.")));const openingCard=openingCreditCard(latest);if(openingCard)body.append(openingCard);
    if(model.ledger){const ledger=el("div",undefined,"p10-list-metrics");ledger.append(listMetric(listText("الرصيد العام الدائن للعميل في دفترة","Daftra customer ledger credit"),displayMoney(model.ledger.credit)),listMetric(listText("الرصيد العام المدين للعميل في دفترة","Daftra customer ledger debit"),displayMoney(model.ledger.debit)));body.append(ledger);if(model.ledgerDelta!==null)body.append(el("p",listText("فرق صافي رصيد حساب العميل العام عن صافي الرصيد المحسوب للعقد: ","Difference between net customer ledger and calculated contract net: ")+(model.ledgerDelta<0?"−":model.ledgerDelta>0?"+":"")+displayMoney(Math.abs(model.ledgerDelta)),model.ledgerDelta===0?"p10-recon-info":"p10-warning"))}
    if(model.otherCredit!==undefined)body.append(el("small",listText("رصيد مخصص لفواتير أخرى: ","Credit applied to other invoices: ")+displayMoney(model.otherCredit)+" · "+listText("مستحقات أخرى: ","Other outstanding: ")+displayMoney(model.otherOutstanding)));
    body.append(el("p",listText("رصيد العقد المحسوب ليس رصيدًا نقديًا منفصلًا في دفترة. الرصيد العام قد يشمل عقودًا وفواتير أخرى. المطابقة قراءة فقط ولا تنشئ قبضًا أو توزيعًا.","Calculated contract credit is not segregated cash in Daftra. The customer ledger may include other contracts and invoices. This report is read-only."),"p10-recon-info"),el("small",model.asOf?listText("وقت قراءة دفترة: ","Daftra read time: ")+new Date(model.asOf).toLocaleString(en()?"en-GB":"ar-SA-u-ca-gregory-nu-latn",{timeZone:"Asia/Riyadh"}):listText("لم تكتمل قراءة دفترة.","Daftra read not completed.")));
   }catch{if(current())body.replaceChildren(el("p",listText("تعذر تحميل المطابقة. أعد التحديث دون إنشاء حركة مالية.","Unable to load reconciliation. Refresh without creating any financial transaction."),"p10-warning"))}
   finally{if(current())refresh.disabled=false}
  };
  await read();
 }
 function discardListDetail(){
  listDetailRequested=false;
  const dialog=listDetailDialog;listDetailDialog=null;
  if(dialog){if(dialog.open)dialog.close();dialog.remove()}
 }
 async function openListDetail(id){
  if(view!=="contractsList"||!allowed()||busy||pendingChange||listDetailRequested||!data.contracts.some(c=>c.id===id))return;
  listDetailRequested=true;notice="";const current=captureView();
  try{await loadDetail(id)}catch(e){if(current()&&listDetailRequested&&detailId===id){notice=String(e.message??e);render()}}
 }
 function renderListDetailDialog(h){
  if(!listDetailRequested||view!=="contractsList"||!allowed()){discardListDetail();return}
  if(!listDetailDialog){
   const dialog=el("dialog",undefined,"p10-recon-dialog p10-detail-dialog"),header=el("header",undefined,"p10-recon-header"),title=el("h2",t("details")),body=el("div",undefined,"p10-recon-body p10-detail-body");
   title.id="p10-contract-detail-title";dialog.setAttribute("aria-labelledby",title.id);
   const close=button(listText("إغلاق","Close"),()=>{if(!busy)dialog.close()});close.classList.add("p10-detail-close");
   header.append(title,close);dialog.append(header,body);h.append(dialog);listDetailDialog=dialog;
   dialog.addEventListener("cancel",e=>{if(busy)e.preventDefault()});
   dialog.addEventListener("close",()=>{if(listDetailDialog!==dialog)return;listDetailDialog=null;listDetailRequested=false;dialog.remove();detailSerial++;detailId="";detail=finance=operational=dueRows=null;notice="";if(view==="contractsList"&&allowed())render()});
   dialog.showModal();
  }
  const body=listDetailDialog.querySelector(".p10-detail-body");body.replaceChildren();listDetailDialog.querySelector("h2").textContent=t("details");
  if(notice){const msg=el("p",notice,"p10-warning");msg.setAttribute("role","status");body.append(msg)}
  if(!detail||!finance||!operational){body.append(el("p",notice?listText("لم تكتمل قراءة بيانات العقد.","Contract detail read incomplete."):t("loading")));if(notice&&detailId&&!busy)body.append(button(t("reload"),()=>loadDetail(detailId)));return}
  const d=detail,c=d.contract,f=finance;
  const asMoney=v=>{try{return v===null||v===undefined?"—":displayMoney(core.minor(v))}catch{return "—"}};
  const identity=el("div",undefined,"p10-detail-identity"),heading=el("strong",c.number,"p10-list-number");heading.dir="ltr";identity.append(heading,el("h3",c.name),el("span",c.customer_name),statusPill(c.status),button(t("print"),printSummary));body.append(identity);
  const metrics=el("div",undefined,"p10-list-metrics");metrics.append(listMetric(t("total"),asMoney(c.value)),listMetric(t("start"),c.start||"—"),listMetric(t("end"),c.end||"—"),listMetric(t("sessions"),String(d.sessions.length)));body.append(metrics);
  if(c.notes)body.append(card(t("notes"),el("p",c.notes)));
  if(f.local_contract_balance)body.append(localContractBalanceCard(f.local_contract_balance,true));const openingCard=openingCreditCard(f);if(openingCard)body.append(openingCard);
  const sessionPanel=card(t("sessions")),grid=el("div",undefined,"p10-detail-session-grid");
  for(const s of d.sessions){
   const ident=contractSessionIdentity(c,s,d.sessions.length),team=cat.teams.find(x=>x.id===s.team_id),entry=card(listText("جلسة ","Session ")+ident.session),meta=el("div",undefined,"p10-detail-session-meta"),status=statusPill(s.status);
   const pair=(label,value)=>{const item=el("div",undefined,"p10-detail-pair");item.append(el("small",label),el("strong",value));return item};
   entry.append(status);meta.append(pair(listText("رقم العقد","Contract number"),ident.contractNumber),pair(listText("رقم الموعد","Appointment number"),ident.appointmentNumber),pair(t("date"),s.date||"—"),pair(t("time"),String(s.time||"—").slice(0,5)),pair(t("team"),team?[team.name,team.car_name].filter(Boolean).join(" / "):"—"),pair(t("amount"),asMoney(s.agreed_value)));entry.append(meta);
   const pets=s.snapshot?.animals??[];
   if(pets.length){const section=el("details",undefined,"p10-detail-disclosure");section.append(el("summary",listText("بيانات الحيوانات","Pet details")));for(const pet of pets)section.append(el("p",[pet.pet_name,pet.pet_type,pet.breed,pet.pet_size,pet.quantity].filter(Boolean).join(" · ")));entry.append(section)}
   if(s.unstarted&&canChange("reschedule")){
    const draftSlot={date:s.date??c.start,time:String(s.time??"12:00").slice(0,5),team_id:s.team_id??"",car_id:cat.teams.find(x=>x.id===s.team_id)?.car_id??""};
    const submit=button(t("reschedule"),()=>change("reschedule",{session_id:s.id,...draftSlot},"confirmReschedule"),true);submit.disabled=!data.booking_ready||busy||Boolean(pendingChange);
    const editor=el("details",undefined,"p10-detail-disclosure");editor.append(el("summary",t("reschedule")),row(field(t("date"),draftSlot.date,v=>draftSlot.date=v,"date"),sel(t("time"),draftSlot.time,core.slots.map(v=>({value:v,label:v})),v=>draftSlot.time=v,false),sel(t("team"),draftSlot.team_id,teamOpts(),v=>{draftSlot.team_id=v;draftSlot.car_id=cat.teams.find(x=>x.id===v)?.car_id??""},false)),row(submit));entry.append(editor);
   }
   grid.append(entry);
  }
  sessionPanel.append(grid);if(!d.sessions.length)sessionPanel.append(el("p",t("empty")));body.append(sessionPanel);
  const inv=card(t("invoices"));if(d.invoices.length)inv.append(contractTable([listText("رقم الفاتورة","Invoice number"),t("date"),t("amount"),listText("الحالة","Status")],d.invoices.map(i=>[i.number||"—",i.date||"—",asMoney(i.amount),i.status||"—"])));else inv.append(el("p",t("empty"),"p10-empty"));body.append(inv);
  const history=card(t("history"));if(d.changes.length)history.append(contractTable([listText("العملية","Operation"),t("date")],d.changes.map(x=>[t(x.kind),String(x.created_at??"—").replace("T"," ").slice(0,16)])));else history.append(el("p",t("empty"),"p10-empty"));body.append(history);
 }
 function renderContractList(h){
  const contracts=data.contracts,drafts=data.drafts.filter(x=>!x.approved_contract_id),bar=row(button(t("reload"),()=>activate(view)));bar.classList.add("p10-list-toolbar");if(canNew())bar.prepend(button(t("new"),()=>{fresh();go("contractsNew")},true));h.append(bar);
  const metrics=el("div",undefined,"p10-list-metrics");let receipts=null,billed=null;try{if(canFinancialList()&&contracts.every(c=>c.received_total!==null&&c.received_total!==undefined&&Number.isSafeInteger(Number(c.billed_sessions))&&c.billed_sessions!==null)){receipts=contracts.reduce((n,c)=>n+core.minor(c.received_total),0);billed=contracts.reduce((n,c)=>n+Number(c.billed_sessions),0)}}catch{}
  metrics.append(listMetric(t("contracts"),contracts.length),listMetric(t("drafts"),drafts.length),listMetric(listText("إجمالي الدفعات والأرصدة المعتمدة","Recorded receipts and approved credits"),displayMoney(receipts)),listMetric(listText("الجلسات المفوترة","Invoiced sessions"),billed===null?"—":billed));h.append(metrics);
  const ds=card(t("drafts"));for(const d of drafts)ds.append(row(el("span",d.payload.name||"—"),el("span",d.payload.sessions?.length??0),...(permit("contractsNew","edit")?[button(t("edit"),()=>{draft={id:d.id,revision:Number(d.revision),dirty:false,payload:JSON.parse(JSON.stringify(d.payload))};step=0;selected.clear();go("contractsNew")})]:[])));if(!drafts.length)ds.append(el("p",t("empty"),"p10-empty"));h.append(ds);
  const cs=card(t("contracts")),filters=el("div",undefined,"p10-list-filters"),results=el("div"),count=el("small"),search=field(listText("البحث برقم العقد أو الاسم","Search contract number or name"),listSearch,v=>{listSearch=v;draw()},"search"),state=sel(listText("حالة العقد","Contract status"),listStatus,[...new Set(contracts.map(c=>c.status))].map(s=>({value:s,label:s})),v=>{listStatus=v;draw()},false);
  state.querySelector("option").textContent=listText("كل الحالات","All statuses");filters.append(search,state,button(listText("إعادة ضبط","Reset"),()=>{listSearch=listStatus="";render()}));cs.append(filters,results,count);
  function draw(){
   const filtered=filterContractRows(contracts,listSearch,listStatus);results.replaceChildren();count.textContent=listText("العقود الظاهرة: ","Visible contracts: ")+filtered.length+" / "+contracts.length+listText(" — الإجماليات تخص القائمة المتاحة (حتى 200 عقد)."," — Totals cover the available list (up to 200 contracts).");
   if(!filtered.length){results.append(el("p",t("empty"),"p10-empty"));return}
   results.append(contractTable([listText("رقم العقد","Contract no."),t("name"),t("start"),t("end"),t("sessions"),t("total"),listText("الحالة","Status"),listText("الإجراءات","Actions")],filtered.map(c=>{const actions=el("div",undefined,"p10-list-actions");actions.append(button(t("details"),()=>openListDetail(c.id)));if(canFinancialList())actions.append(button(listText("المطابقة المالية","Financial reconciliation"),()=>openContractReconciliation(c),true));const number=el("strong",c.contract_number,"p10-list-number");number.dir="ltr";return [number,c.contract_type||"—",c.start_date||"—",c.end_date||"—",String(c.session_count),displayMoney(core.minor(c.contract_value)),statusPill(c.status),actions]})));
  }
  draw();h.append(cs);
 }
 async function checkDashboardFinancial(){
  if(view!=="contractsDashboard"||!allowed()||!canFinancialList()||!canPooledAudit()||dashChecking)return;
  const current=captureView();dashChecking=true;dashRemote={};dashCheckedAt="";render();
  try{
   for(const c of data.contracts.slice(0,30)){
    if(!current()||!canPooledAudit()||!canFinancialList())return;
    try{
     const local=await rpc("p10_contract_financial_read",{p_contract:c.id});
     const {data:r,error}=await window.customerSupabase.functions.invoke("daftra-execution",{body:{action:"contract_pooled_credit_audit",contractId:c.id,reportOnly:true}});
     if(!current())return;
     const [latest,detail]=await Promise.all([rpc("p10_contract_financial_read",{p_contract:c.id}),rpc("p10_contract_detail",{p_contract:c.id})]);
     if(!current())return;
     if(error||local.contract_id!==c.id||latest.contract_id!==c.id||detail?.contract?.id!==c.id||JSON.stringify(local.local_contract_balance)!==JSON.stringify(latest.local_contract_balance)||JSON.stringify(c.balance)!==JSON.stringify(latest.local_contract_balance))continue;
     const m=contractReconciliationRows(latest.local_contract_balance,r),rows=contractInvoiceDisplayRows(detail,r?.invoiceRows);
     if(!m.m||!m.ledger||m.ledgerDelta===null||["hold","local_only"].includes(m.state))continue;
     const verified=rows.length===latest.local_contract_balance.invoice_count&&rows.every(x=>x.state!=="unknown");
     dashRemote[c.id]={verified:verified&&["observed","difference","ledger_match","ledger_difference"].includes(m.state),difference:m.ledgerDelta!==0||m.state==="difference",unpaid:rows.filter(x=>x.due!==null&&x.due>0)};
    }catch{}
   }
   if(current())dashCheckedAt=new Date().toISOString();
  }finally{if(current()){dashChecking=false;render()}}
 }
 function renderDashboard(h){
  if(!data){h.append(el("p",t("loading")));return}
  const contracts=data.contracts,sessions=data.sessions,remote=data.financial_visible?dashRemote:{},x=dashboardExceptions(contracts,sessions,data.as_of,remote);
  const sum=k=>contracts.reduce((n,c)=>n+Number(c[k]??0),0),total=sum("session_count"),done=sum("completed_count"),metrics=el("div",undefined,"p10-dashboard-metrics");
  let remaining=null;try{if(data.financial_visible&&contracts.every(c=>c.balance?.state==="calculated"))remaining=contracts.reduce((n,c)=>n+core.minor(c.balance.remaining_credit),0)}catch{}
  metrics.append(listMetric(listText("العقود النشطة","Active contracts"),contracts.filter(c=>c.status==="نشط").length),listMetric(t("sessions"),total),listMetric(t("completed"),done),listMetric(listText("الجلسات غير المكتملة","Not completed"),total-done),listMetric(t("contracted"),displayMoney(contracts.reduce((n,c)=>n+core.minor(c.contract_value),0))),listMetric(listText("رصيد العقود المحلي","Local contract credit"),displayMoney(remaining)));
  const top=card(listText("الموقف العام للعقود","Contract overview"),metrics,el("small",data.as_of+" · "+listText("القيمة التعاقدية ليست إيرادًا، والرصيد المحلي ليس قراءة لحظية من دفترة.","Contract value is not revenue; local credit is not a live Daftra balance.")));
  if(!data.complete)top.append(el("p",listText("البيانات محدودة؛ المؤشرات تخص القائمة المحملة فقط.","Limited data; indicators cover loaded records only."),"p10-warning"));
  const actions=row(button(t("reload"),()=>activate(view)),...(permit("contractsNew","view")?[button(t("contractsNew"),()=>go("contractsNew"),true)]:[]),...(permit("contractsList","view")?[button(t("contractsList"),()=>go("contractsList"))]:[]));
  if(data.financial_visible&&canFinancialList()&&canPooledAudit()){const b=button(dashChecking?listText("جار التحقق من دفترة","Checking Daftra"):listText("تحديث الرقابة المالية من دفترة","Refresh financial checks"),checkDashboardFinancial,true);b.disabled=dashChecking;actions.append(b)}
  top.append(actions);h.append(top);
  const defs=[["late","جلسات متأخرة","Overdue sessions","red"],["invoice","منفذة دون فاتورة","Completed without invoice","orange"],["pending","إصدار / ربط معلق","Pending invoice linkage","gold"],["payment","فواتير غير مسددة / جزئية","Unpaid / partial invoices","red"],["difference","فروقات المطابقة","Reconciliation differences","purple"],["expiring","عقود تنتهي خلال 14 يومًا أو منتهية","Expiring / expired contracts","gold"],["unassigned","جلسات تحتاج جدولة أو إسناد","Unscheduled / unassigned","blue"],["unknown","عقود تحتاج تحقق مالي","Financial checks required","purple"]];
  const exc=card(listText("الرقابة والاستثناءات","Oversight and exceptions")),tiles=el("div",undefined,"p10-dashboard-metrics");
  for(const [k,ar,enText,tone] of defs.filter(([k])=>data.financial_visible||["late","expiring","unassigned"].includes(k))){
   const partial=["payment","difference"].includes(k)&&x.unknown.length>0,b=button(listText(ar,enText),()=>{dashFilter=k;render()});b.classList.add("p10-dash-tile","p10-dash-"+tone);b.setAttribute("aria-pressed",String(dashFilter===k));b.append(el("strong",partial?(x[k].length?String(x[k].length)+"+":"—"):String(x[k].length)),el("small",partial?listText("غير مكتمل التحقق","Verification incomplete"):listText("عرض الحالات","View cases")));tiles.append(b)
  }
  exc.append(tiles,el("small",dashCheckedAt?listText("آخر محاولة تحقق: ","Last check attempt: ")+new Date(dashCheckedAt).toLocaleString(en()?"en-GB":"ar-SA-u-nu-latn",{timeZone:"Asia/Riyadh"}):listText("الفروقات والسداد لا تُعتبر صفرًا قبل التحقق. التحديث المالي يقرأ أول 30 عقدًا كحد أقصى.","Remote differences and payments remain unknown until checked. Refresh reads up to 30 contracts.")));
  const results=el("div"),search=field(listText("بحث باسم العميل أو رقم العقد","Search client or contract number"),dashQuery,v=>{dashQuery=v;draw()},"search"),cMap=new Map(contracts.map(c=>[c.id,c]));
  exc.append(row(button(listText("جميع العقود","All contracts"),()=>{dashFilter="";render()}),search),results);h.append(exc);
  function open(c){listSearch=c.contract_number;listStatus="";go("contractsList")}
  function draw(){
   results.replaceChildren();const q=dashQuery.trim().toLowerCase(),matches=c=>c&&[c.customer_name,c.contract_number,c.contract_type].some(v=>String(v??"").toLowerCase().includes(q));
   const items=(dashFilter?x[dashFilter]??[]:contracts).filter(r=>matches(cMap.get(r.contract_id??r.id)));
   if(!items.length){results.append(el("p",t("empty"),"p10-empty"));return}
   if(dashFilter){results.append(contractTable([t("customer"),listText("رقم العقد","Contract no."),listText("الموعد / الفاتورة","Appointment / invoice"),t("date"),listText("الحالة / المستحق","Status / due"),t("edit")],items.map(r=>{const c=cMap.get(r.contract_id??r.id);return [c.customer_name,c.contract_number,r.request_number??r.number??"—",r.date??c.end_date??"—",r.due!==undefined?displayMoney(r.due):statusPill(r.status??c.status),permit("contractsList","view")?button(t("contractsList"),()=>open(c)):"—"]})));return}
   for(const c of items){const progress=el("progress");progress.max=Math.max(1,Number(c.session_count));progress.value=Number(c.completed_count);progress.setAttribute("aria-label",t("completed"));const p=card(c.customer_name||c.contract_type,el("strong",c.contract_number,"p10-list-number"),row(statusPill(c.status),el("span",String(c.completed_count)+" / "+String(c.session_count))),progress,row(listMetric(t("total"),displayMoney(core.minor(c.contract_value))),listMetric(listText("الرصيد المحلي","Local credit"),c.balance?.state==="calculated"?displayMoney(core.minor(c.balance.remaining_credit)):"—")));if(permit("contractsList","view"))p.append(button(t("details"),()=>open(c)));results.append(p)}
  }
  draw();
  if(admin?.alerts?.alerts?.length){const p=card(t("alerts"));for(const a of admin.alerts.alerts)p.append(row(el("strong",a.contract_number),el("span",t(a.kind)),el("span",a.alert_date)));h.append(p)}
  if(isAdmin()||permit("installationSchedule","view")||permit("installationExecution","view")){h.append(button(dashboardCalendar?listText("إخفاء التقويم","Hide calendar"):listText("عرض تقويم الجلسات","Show session calendar"),()=>{dashboardCalendar=!dashboardCalendar;if(dashboardCalendar)return loadCalendar();render()}));if(dashboardCalendar)h.append(calendarPanel())}
 }
 function render(){
  const h=root();if(!h)return;if(view==="contractsList"&&listDetailDialog&&h.contains(listDetailDialog)){for(const child of [...h.children])if(child!==listDetailDialog)child.remove()}else h.replaceChildren();
  if(!allowed()){discardListDetail();h.append(el("p",t("denied")));return}
  if(view==="contractsDashboard"){renderDashboard(h);return}
  if(!isAdmin()&&scopedViews.has(view)){renderScoped(h);return}
  const status=el("p",data?.financial_ready===true?t("financialReady"):data?.booking_ready===true?t("operationalOnly"):t("prepareOnly"),"p10-warning");h.append(status);if(notice){const message=el("p",notice,"p10-warning");message.setAttribute("role","status");h.append(message)}
  if(!data||!cat||!admin){h.append(el("p",t("loading")));return}
  if(view==="contractsList"){renderContractList(h);renderListDetailDialog(h)}
  if(view==="contractsTemplates"){h.append(button(t("reload"),()=>activate(view)),templatePanel())}

 if(view==="contractsReports"){const c=admin.counts;h.append(row(card(t("contracts"),el("strong",c.contracts)),card(t("sessions"),el("strong",c.sessions)),card(t("completed"),el("strong",c.completed)),card(t("contracted"),el("strong",c.contracted_value+" SAR"))),el("p",t(data.financial_ready===true?"financialReady":"receiptHold")))}
 if(["contractsReceipts","contractsRenewals","contractsSettlements"].includes(view)){contractPicker(h);detailPanel(h,view)}
 if(view==="contractsSettings"){h.append(card(t("contractsSettings"),el("p",t("bookingGate")+": "+t(data.booking_ready===true?"gateOn":"gateOff")),el("p",t("financialGate")+": "+t(data.financial_ready===true?"gateOn":"gateOff")),el("p",t("role")+": "+(isAdmin()?t("adminRole"):(en()?"Assigned screen permissions":"حسب صلاحيات الشاشات الممنوحة"))),button(t("reload"),()=>activate(view))))}
 if(view==="contractsNew"){if(canNew()||permit("contractsNew","edit")){const ds=card(t("drafts"));for(const d of data.drafts.filter(x=>!x.approved_contract_id))ds.append(row(el("span",d.payload.name||"—"),...(permit("contractsNew","edit")?[button(t("edit"),()=>{draft={id:d.id,revision:Number(d.revision),dirty:false,payload:JSON.parse(JSON.stringify(d.payload))};step=0;selected.clear();render()})]:[])));if(canNew())ds.append(button(t("new"),()=>{fresh();render()},true));if(!isAdmin())h.append(ds);if(draft||canNew())wizard(h);}else {const ds=card(t("drafts"));for(const d of data.drafts)ds.append(el("p",d.payload.name||"—"));if(!data.drafts.length)ds.append(el("p",t("empty")));h.append(ds,calendarPanel());if(!calData)h.append(button(t("reload"),loadCalendar));}}if(busy)h.querySelectorAll("input,select,textarea,button").forEach(x=>x.disabled=true);else if(pendingChange&&["contractsList","contractsReceipts","contractsRenewals","contractsSettlements"].includes(view)){h.querySelectorAll("button,input,select").forEach(x=>x.disabled=true);if(pendingView===view&&canChange(pendingChange.p_kind))(listDetailDialog?.querySelector(".p10-detail-body")||h).append(button(t("pendingAction"),()=>sendChange(pendingChange),true));else h.append(el("p",en()?"An operation is awaiting verification. Return to its original screen: "+t(pendingView):"عملية بانتظار التحقق. ارجع إلى شاشتها الأصلية: "+t(pendingView),"p10-warning"))}if(listDetailDialog&&!busy)listDetailDialog.querySelector(".p10-detail-close").disabled=false;
 }
 function translate(){document.querySelectorAll("[data-p10-nav]").forEach(e=>e.textContent=t(e.dataset.p10Nav));if(keys.has(view)){const title=document.getElementById("pageTitle");if(title)title.textContent=t(view)}}
 async function activate(k){discardListDetail();const n=++serial;const oldView=view;view=k;if(oldView!==k){templateEdit=null}detail=null;detailId="";dueRows=null;finance=null;operational=null;detailSerial++;if(owner!==uid()){reset();owner=uid()}translate();if(!keys.has(k))return;if(!allowed()){data=cat=admin=detail=finance=operational=null;detailId="";templateEdit=null;draft=null;render();return}data=cat=admin=null;calData=null;calSeq++;calTeam="";dashRemote={};dashCheckedAt="";dashChecking=false;dashboardCalendar=false;dashFilter=dashQuery="";render();try{if(k==="contractsDashboard"){const [x,alerts]=await Promise.all([rpc("p10_contract_oversight_read"),isAdmin()?rpc("p10_contract_alerts",{p_days:14}).catch(()=>null):Promise.resolve(null)]);if(n!==serial||owner!==uid()||!allowed())return;if(!Array.isArray(x?.contracts)||!Array.isArray(x?.sessions)||typeof x.complete!=="boolean"||typeof x.financial_visible!=="boolean"||!/^\d{4}-\d{2}-\d{2}$/.test(x.as_of))throw Error("P10_OVERSIGHT_READBACK");data=x;admin={alerts};calAnchor=serviceToday();render();return}if(!isAdmin()&&scopedViews.has(k)){const x=await rpc("p10_contract_scoped_overview_p0932c",{p_screen:k});if(n!==serial||owner!==uid()||!allowed())return;if(!Array.isArray(x?.contracts)||!x?.counts)throw Error("P10_SCOPED_READBACK");data=x;render();return}const ctx=!isAdmin()?await rpc("p10_contract_scoped_context_p0932d",{p_screen:k}):null;const [a,b,c,alerts]=ctx?[ctx.workspace,ctx.catalog,ctx.admin,null]:await Promise.all([rpc("p10_contract_workspace"),rpc("p10_contract_catalog"),rpc("p10_contract_admin_read"),k==="contractsDashboard"?rpc("p10_contract_alerts",{p_days:14}):Promise.resolve(null)]);if(n!==serial||owner!==uid()||!allowed())return;if(!Array.isArray(a?.drafts)||!Array.isArray(a?.contracts)||!Array.isArray(b?.services)||!Array.isArray(b?.receipt_routes)||new Set(b.receipt_routes.map(r=>r?.method)).size!==b.receipt_routes.length||b.receipt_routes.some(r=>!["cash","bank","card","online","cheque"].includes(r?.method)||typeof r.treasury_label!=="string"||!r.treasury_label.trim()))throw Error("P10_READBACK");if(!Array.isArray(c?.templates)||!Array.isArray(c?.sessions)||!c?.counts)throw Error("P10_ADMIN_READBACK");if(k==="contractsDashboard"&&!Array.isArray(alerts?.alerts))throw Error("P10_ALERTS_READBACK");if(k==="contractsNew"&&(canNew()||permit("contractsNew","edit"))){try{b.customers=await contractCustomerRows(b);b.customerSearchReady=true}catch{b.customerSearchReady=false}if(n!==serial||owner!==uid()||!allowed())return}data=a;cat=b;admin={...c,alerts};render()}catch(e){if(n===serial&&owner===uid()&&allowed()){const h=root();if(h)h.replaceChildren(el("p",e.message),button(t("reload"),()=>activate(k)))}}}
 window.addEventListener("kyum-view-changed",e=>void activate(e.detail?.view??""));window.addEventListener("kyum-permissions-refreshed",()=>{if(owner!==uid()){reset();owner=uid()}if(!isAdmin()){templateEdit=null;if(draft&&!canDraft(draft)&&!canNew())draft=null;detail=null;finance=null;operational=null;detailId="";detailSerial++}calData=null;calSeq++;if(keys.has(view))void activate(view)});
 new MutationObserver(()=>{translate();if(keys.has(view))render()}).observe(document.documentElement,{attributes:true,attributeFilter:["lang","dir"]});translate();const current=window.KYUMNavigation?.current?.();if(keys.has(current))void activate(current);
}
init(ContractCore);
