import {calendarRange,moveCalendar,calendarEntries,observedConflict} from './contracts-calendar.mjs';
import {ContractCore} from './contracts-core.mjs';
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
 const keys=new Set(["contractsDashboard","contractsNew","contractsList","contractsTemplates","contractsSessions","contractsReports","contractsSettings","contractsReceipts","contractsRenewals","contractsSettlements"]);
 let view="",owner=null,serial=0,data=null,cat=null,admin=null,draft=null,step=0,selected=new Set(),notice="",busy=false,calendar=false,detail=null,detailId="",dueRows=null,pendingChange=null,finance=null,operational=null,detailSerial=0,calData=null,calMode="week",calAnchor="",calTeam="",calSeq=0;
 const uid=()=>window.CustomerAuth?.getState?.().user?.id??null;
 const allowed=()=>Boolean(uid()&&uid()===owner&&window.PermissionEngine?.canView?.(view)&&(view==="contractsSessions"||window.CustomerPermissions?.currentRole?.()==="super_admin"));
 const root=()=>document.querySelector('[data-p10-root="'+view+'"]');
 function el(tag,text,cls){const a=document.createElement(tag);if(text!==undefined)a.textContent=String(text);if(cls)a.className=cls;return a}
 function button(label,fn,primary=false){const b=el("button",label,primary?"primary-btn":"secondary-btn");b.type="button";b.addEventListener("click",()=>Promise.resolve().then(fn).catch(e=>{notice=String(e.message??e);render()}));return b}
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
 function reset(){data=cat=admin=draft=detail=null;detailId="";dueRows=null;pendingChange=null;finance=null;operational=null;detailSerial++;calData=null;calAnchor="";calTeam="";calSeq++;step=0;calendar=false;selected.clear();notice="";busy=false;document.querySelectorAll("[data-p10-root]").forEach(h=>h.replaceChildren())}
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
  if(busy||pendingChange||requestView!=="contractsSettlements"||!allowed()||navigator.onLine===false||!detail||!id)return;
  const current=()=>requestView===view&&actor===owner&&actor===uid()&&seq===serial&&ds===detailSerial&&id===detailId&&allowed();
  busy=true;render();
  try{
   const {data:r,error}=await window.customerSupabase.functions.invoke("daftra-execution",{body:{action:"contract_account_refund_audit",contractId:id}});
   if(!current())return;
   if(error||r?.state!=="review"||r.availableCredit!==null||r.refundDue!==null||r.dispatchAllowed!==false||r.retryAllowed!==false||r.refundAllowed!==false||r.financialPostingVerified!==false||r.writeAttempts!==0)throw Error("P10_REFUND_REVIEW_READBACK");
   if(r.status==="document_observed"&&r.observed===true)notice=en()?"Refund document and journal matched twice. No financial settlement or refund authority established.":"تمت مطابقة سند الصرف والقيد مرتين. لم تعتمد التسوية المالية أو صلاحية الرد.";
   else if(r.status==="not_registered"&&r.observed===false)notice=en()?"No refund review operation is registered for this contract.":"لا توجد عملية مراجعة رد رصيد مسجلة لهذا العقد.";
   else notice=en()?"Refund review remains on hold; no money was sent.":"مراجعة رد الرصيد معلقة؛ لم يتم إرسال أي مبلغ.";
  }catch{if(current())notice=en()?"Refund review could not be verified.":"تعذر التحقق من مراجعة رد الرصيد."}
  finally{if(current()){busy=false;render()}}
 }
 async function pooledCreditAudit(){
  const requestView=view,actor=owner,seq=serial,ds=detailSerial,id=detailId;
  if(busy||pendingChange||requestView!=="contractsSettlements"||!allowed()||navigator.onLine===false||!detail||!id)return;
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
   }else notice=(en()?"Credit review incomplete: ":"مراجعة الرصيد غير مكتملة: ")+r.reason;
  }catch(e){if(current())notice=en()?"Credit review could not be verified.":"تعذر التحقق من مراجعة الرصيد.";}
  finally{if(current()){busy=false;render()}}
 }
 async function receiptAction(receiptId,action){
  const audit=action==="contract_receipt_audit",requestView=view;
  if(busy||pendingChange||!(requestView==="contractsReceipts"||(audit&&requestView==="contractsSettlements"))||!allowed()||navigator.onLine===false||!detail||!finance||!data)return;
  const actor=owner,contractId=detail.contract.id,seq=serial,ds=detailSerial;
  const current=()=>actor===owner&&actor===uid()&&seq===serial&&ds===detailSerial&&view===requestView&&allowed()&&detail?.contract?.id===contractId;
  const local=finance.dispatch.receipts.find(x=>x.id===receiptId);
  if(!local||!finance.receipts.some(x=>x.id===receiptId)||!["contract_receipt_status","contract_receipt_preflight","contract_receipt_audit","contract_receipt_send","contract_receipt_recover","contract_receipt_customer_prepare","contract_receipt_customer_create"].includes(action))return;
  if(action==="contract_receipt_send"&&(local.state!=="not_dispatched"||!canSendContractReceipt(finance.dispatch,receiptId)))return;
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
 async function loadDetail(id){const requestView=view,actor=owner,seq=serial,ds=++detailSerial;detailId=id;detail=null;finance=null;operational=null;dueRows=null;render();const [result,f,o,dispatch,valueAmend,settlementEvidence,refundDraft,firstAcceptance]=await Promise.all([rpc("p10_contract_detail",{p_contract:id}),rpc("p10_contract_financial_read",{p_contract:id}),rpc("p10_contract_operational_read",{p_contract:id}),rpc("p10_receipt_dispatch_read",{p_contract:id}),rpc("p10_contract_value_amend_read",{p_contract:id}),requestView==="contractsSettlements"?rpc("p10_contract_settlement_evidence",{p_contract:id}):Promise.resolve(null),requestView==="contractsSettlements"?rpc("p10_account_refund_draft",{p_contract:id,p_action:"status"}).catch(()=>null):Promise.resolve(null),requestView==="contractsReceipts"?rpc("p10_first_contract_acceptance",{p_contract:id,p_action:"status"}).catch(()=>null):Promise.resolve(null)]);if(requestView!==view||actor!==owner||actor!==uid()||!allowed()||seq!==serial||ds!==detailSerial)return;if(result?.contract?.id!==id||!Array.isArray(result.sessions)||!Array.isArray(result.due_plan)||f?.contract_id!==id||!Array.isArray(f.receipts)||!Array.isArray(f.reviews))throw Error("P10_DETAIL_READBACK");if(o?.contract_id!==id)throw Error("P10_OPERATIONAL_READBACK");if(dispatch?.contract_id!==id||!Array.isArray(dispatch.receipts)||dispatch.receipts.length!==f.receipts.length||new Set(dispatch.receipts.map(x=>x.id)).size!==dispatch.receipts.length||new Set(f.receipts.map(x=>x.id)).size!==f.receipts.length||f.receipts.some(r=>!dispatch.receipts.some(x=>x.id===r.id&&["not_dispatched","sent_unknown","verified"].includes(x.state))))throw Error("P10_DISPATCH_READBACK");detailId=id;detail=result;if(requestView==="contractsSettlements"&&(settlementEvidence?.contract_id!==id||settlementEvidence.financial_state!=="review_required"||settlementEvidence.refund_allowed!==false))throw Error("P10_SETTLEMENT_EVIDENCE_READBACK");finance={...f,dispatch,settlementEvidence,refundDraft,firstAcceptance};if(valueAmend?.contract_id!==id)throw Error('P10_VALUE_AMEND_READBACK');operational={...o,valueAmend};dueRows=result.due_plan.map(x=>({date:x.date,amount:String(x.amount)}));render()}
 function refundDraftValid(r,id){return r?.contractId===id&&["not_registered","review_hold","stale_review","review_withdrawn"].includes(r.state)&&r.dispatchAllowed===false&&r.refundAllowed===false&&r.availableCredit===null&&(r.state==="not_registered"||typeof r.reviewId==="string"&&typeof r.operationId==="string"&&r.reviewId===r.operationId)&&(!["review_hold","stale_review"].includes(r.state)||typeof r.amount==="string"&&/^\d{1,12}\.\d{2}$/.test(r.amount)&&r.currency==="SAR"&&/^\d{4}-\d{2}-\d{2}$/.test(r.date))}
 function firstAcceptanceValid(r,id){
  const isId=x=>typeof x==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
  return r?.contractId===id&&["unarmed","receipt","session","stopped","other_contract"].includes(r.state)&&typeof r.receiptReady==="boolean"&&typeof r.sessionReady==="boolean"&&r.refundReady===false&&r.financialWrites===0&&!(r.receiptReady&&r.sessionReady)&&(!r.receiptReady||(r.state==="receipt"&&isId(r.receiptId)))&&(!r.sessionReady||(r.state==="session"&&isId(r.requestId)&&isId(r.receiptId)))&&(!["unarmed","other_contract"].includes(r.state)||(!r.receiptReady&&!r.sessionReady&&r.receiptId===null&&r.requestId===null));
 }
 function canSendContractReceipt(dispatch,receiptId){return dispatch?.ready===true||dispatch?.pilot_receipt_id===receiptId&&typeof receiptId==="string"&&receiptId.length>0}
 async function firstAcceptanceAction(action,receiptId=null,requestId=null){
  if(busy||pendingChange||view!=="contractsReceipts"||!allowed()||!detail||!finance||navigator.onLine===false)return;
  const id=detailId,actor=owner,ds=detailSerial,seq=serial;
  const current=()=>view==="contractsReceipts"&&owner===actor&&uid()===actor&&ds===detailSerial&&seq===serial&&id===detailId&&allowed();
  const labels=en()?{arm_receipt:"Authorize only the selected actual receipt for the first contract acceptance? Confirm the amount was actually received, customer/treasury match, and required tax handling has been reviewed. This does not send the receipt.",arm_session:"Authorize only this session invoice after confirming the actual receipt, journal and credit handling in Daftra? This does not issue an invoice.",stop:"Stop new acceptance actions? Existing documents are not reversed."}:{arm_receipt:"تصريح اختبار أول سند قبض فعلي محدد فقط؟ أكد استلام المبلغ حقيقة ومطابقة العميل والخزينة ومراجعة المعالجة الضريبية المطلوبة. لن يُرسل سند بهذا الإجراء.",arm_session:"تصريح فاتورة هذه الجلسة فقط بعد مراجعة سند القبض الحقيقي وقيده ومعالجة الرصيد في دفترة؟ لن تُصدر فاتورة بهذا الإجراء.",stop:"إيقاف إجراءات القبول الجديدة؟ لن تُعكس المستندات الموجودة."};
  if(!labels[action]||!window.confirm(labels[action]))return;
  busy=true;render();
  try{
   const r=await rpc("p10_first_contract_acceptance",{p_contract:id,p_action:action,p_receipt:receiptId,p_request:requestId,p_ack:true});
   if(!current())return;
   if(!firstAcceptanceValid(r,id)||r.state!==(action==="arm_receipt"?"receipt":action==="arm_session"?"session":"stopped")||(action==="arm_receipt"&&r.receiptId!==receiptId)||(action==="arm_session"&&r.requestId!==requestId))throw Error("P10_ACCEPTANCE_READBACK");
   notice=en()?"Acceptance control saved; no financial document sent.":"تم حفظ تصريح القبول؛ لم يُرسل مستند مالي.";
   await loadDetail(id);
  }catch(e){if(current()){notice=(en()?"Acceptance status uncertain — refresh: ":"حالة التصريح غير مؤكدة — حدّث الشاشة: ")+String(e.message);await loadDetail(id).catch(()=>{});}}
  finally{if(owner===actor&&uid()===actor){busy=false;render()}}
 }
 function firstAcceptancePanel(f,d){
  const r=f.firstAcceptance;
  const a=card(en()?"First real contract acceptance":"قبول أول عقد فعلي",el("p",en()?"Scoped to one actual receipt and one session. No payout or general activation.":"تصريح محدود لسند قبض حقيقي واحد وجلسة واحدة؛ لا صرف ولا تفعيل عام."));
  if(!firstAcceptanceValid(r,detailId)){a.append(el("p",en()?"Acceptance control unavailable; refresh.":"تصريح القبول غير متاح؛ حدّث الشاشة."));return a}
  if(r.state==="other_contract"){a.append(el("p",en()?"Acceptance reserved for another contract.":"تم تخصيص القبول لعقد آخر."));return a}
  const desc=r.receiptReady?(en()?"Selected receipt authorized for 24 hours.":"السند المحدد مصرح باختباره لمدة 24 ساعة."):r.sessionReady?(en()?"Selected session authorized for 24 hours.":"الجلسة المحددة مصرح باختبارها لمدة 24 ساعة."):(en()?"No active authorization.":"لا يوجد تصريح نشط.");
  a.append(el("p",desc));
  if(r.expiresAt)a.append(el("p",(en()?"Expiry: ":"انتهاء التصريح: ")+String(r.expiresAt)));
  const selected=f.dispatch.receipts.find(x=>x.id===r.receiptId);
  if(!r.requestId&&(!r.receiptId||selected?.state==="not_dispatched")){
   const opts=f.receipts.filter(x=>(!r.receiptId||r.receiptId===x.id)&&f.dispatch.receipts.some(e=>e.id===x.id&&e.state==="not_dispatched")).map(x=>({value:x.id,label:x.reference+" · "+x.amount+" SAR"}));
   let pick=r.receiptId??"";
   if(opts.length){a.append(sel(en()?"Actual receipt":"سند القبض الفعلي",pick,opts,v=>pick=v,false));const b=button(en()?"Authorize receipt test":"تصريح اختبار القبض",()=>{if(!pick)throw Error(t("none"));return firstAcceptanceAction("arm_receipt",pick)},true);b.disabled=busy||Boolean(pendingChange)||r.receiptReady;a.append(b)}
  }
  if(selected?.state==="verified"){
   const opts=d.sessions.filter(x=>(!r.requestId||x.request_id===r.requestId)&&!d.invoices.some(i=>i.request_id===x.request_id)).map(x=>({value:x.request_id,label:(en()?"Session ":"جلسة ")+x.ordinal+" · "+x.agreed_value+" SAR"}));
   let pick=r.requestId??"";
   if(opts.length){a.append(sel(en()?"Session after receipt review":"الجلسة بعد مراجعة السند",pick,opts,v=>pick=v,false));const b=button(en()?"Authorize session invoice test":"تصريح اختبار فاتورة الجلسة",()=>{if(!pick)throw Error(t("none"));return firstAcceptanceAction("arm_session",null,pick)},true);b.disabled=busy||Boolean(pendingChange)||r.sessionReady;a.append(b)}
  }
  if(r.receiptId&&r.state!=="stopped"){const b=button(en()?"Stop acceptance":"إيقاف تصريح القبول",()=>firstAcceptanceAction("stop"));b.disabled=busy||Boolean(pendingChange);a.append(b)}
  return a;
 }
 async function refundDraftAction(action,reviewId,form){
  if(busy||pendingChange||view!=="contractsSettlements"||!allowed()||!detail||!finance||navigator.onLine===false)return;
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
   const b=button(en()?"Withdraw local draft":"سحب الطلب المحلي",()=>refundDraftAction("withdraw",r.reviewId));b.disabled=busy||Boolean(pendingChange);a.append(b);return a;
  }
  if(r.state==="review_withdrawn"&&open?.id===r.reviewId){a.append(el("p",en()?"This local draft was withdrawn. Close the original settlement review before opening a new one.":"تم سحب هذا الطلب المحلي. أغلق مراجعة التسوية الأصلية قبل فتح مراجعة جديدة."));return a}
  if(!open||!["cancel","amend"].includes(open.kind)){a.append(el("p",en()?"Open a cancellation or amendment review first.":"افتح مراجعة إلغاء أو تعديل أولًا."));return a}
  const form={amount:"",method:"",treasury_label:""};
  const routeFields=receiptRouteFields(form);a.append(field(en()?"Proposed amount (SAR)":"المبلغ المقترح (ريال)",form.amount,v=>form.amount=v,"number"),routeFields.method,routeFields.treasury);
  const b=button(en()?"Register local review":"تسجيل طلب مراجعة محلي",()=>refundDraftAction("register",open.id,form),true);b.disabled=busy||Boolean(pendingChange);a.append(b);return a;
 }
 async function change(kind,input,confirmLabel){
  if(busy||!detail) return;
  if(pendingChange)throw Error(t("uncertain"));
  if(confirmLabel&&!window.confirm(t(confirmLabel)))return;
  const op={p_op:crypto.randomUUID(),p_contract:detail.contract.id,p_kind:kind,p_input:JSON.parse(JSON.stringify(input))};pendingChange=op;await sendChange(op)
 }
 async function sendChange(op){
  if(busy)return;const activeOwner=owner;busy=true;render();
  try{const financial=["receipt_evidence","settlement_review","withdraw_review"].includes(op.p_kind);const operating=["execute_review","resume","hold_for_settlement"].includes(op.p_kind);const amendment=op.p_kind==="schedule_amended"||op.p_kind==="value_amended";const r=await rpc(op.p_kind==="value_amended"?"p10_contract_value_amend":amendment?"p10_contract_schedule_amend":operating?"p10_contract_operational_submit":financial?"p10_contract_financial_submit":"p10_contract_change",amendment?{p_op:op.p_op,p_contract:op.p_contract,p_input:op.p_input}:op);const expected={reschedule:"rescheduled",extend:"extended",renewal_draft:"renewal_draft",due_plan:"due_plan_saved",receipt_evidence:"receipt_evidence_saved",settlement_review:"review_saved",withdraw_review:"review_withdrawn",schedule_amended:"schedule_amended",value_amended:"value_amended"}[op.p_kind];if(operating?(op.p_kind==="resume"?r?.state!=="resumed":!["paused","cancelled"].includes(r?.state)):r?.state!==expected)throw Error("P10_CHANGE_READBACK");if(activeOwner!==owner)return;pendingChange=null;notice=t(op.p_kind==="due_plan"?"dueSaved":op.p_kind==="renewal_draft"?"renewed":"changed");if(op.p_kind==="renewal_draft"){await activate("contractsRenewals");}else await loadDetail(op.p_contract)}
  catch(e){if(activeOwner===owner)notice=t("uncertain")+" · "+String(e.message)}finally{if(activeOwner===owner){busy=false;render()}}
 }
 function contractPicker(h){h.append(sel(t("pickContract"),detailId,data.contracts.map(c=>({value:c.id,label:c.contract_number+" · "+c.contract_type})),v=>{if(v)void loadDetail(v).catch(e=>{notice=e.message;render()});else{detail=null;detailId="";dueRows=null;finance=null;operational=null;detailSerial++;render()}}))}
 function printSummary(){if(!detail||!allowed())return;const frame=window.open("","_blank","noopener=false");if(!frame)throw Error("P10_PRINT_BLOCKED");try{frame.opener=null;const d=frame.document;d.title=t("details");d.documentElement.dir=en()?"ltr":"rtl";d.body.style.fontFamily="Arial,sans-serif";const append=(tag,value)=>{const a=d.createElement(tag);a.textContent=String(value);d.body.append(a)};append("h1","PETATOE · "+detail.contract.number);append("h2",detail.contract.name);append("p",detail.contract.customer_name+" · "+detail.contract.start+" — "+detail.contract.end);append("p",t("total")+": "+detail.contract.value+" SAR");for(const s of detail.sessions)append("p",t("sessions")+" "+s.ordinal+" · "+(s.date??"—")+" "+(s.time??"—")+" · "+s.agreed_value+" SAR");append("p",t("localOnly"));frame.print()}catch(e){frame.close();throw e}}
 function detailPanel(h,mode){
  if(!detail||!finance||!operational)return;const d=detail,c=d.contract,f=finance,o=operational;
  const panel=card(c.number,el("h4",c.name),el("p",c.customer_name+" · "+c.start+" — "+c.end),el("strong",t("total")+": "+c.value+" SAR"),el("p",c.status),el("p",t("unknown")+": "+t("receiptHold")));
  if(mode==="contractsList"){
   panel.append(button(t("print"),printSummary));
   for(const s of d.sessions){const a=card(t("sessions")+" "+s.ordinal,el("p",s.status+" · "+s.agreed_value+" SAR"),el("p",String(s.date??"—")+" "+String(s.time??"—")),el("small",t("request")+": "+s.request_id));for(const pet of s.snapshot?.animals??[])a.append(el("p",[pet.pet_name,pet.pet_type,pet.breed,pet.pet_size,pet.quantity].filter(Boolean).join(" · ")));if(s.unstarted){const draftSlot={date:s.date??c.start,time:String(s.time??"12:00").slice(0,5),team_id:s.team_id??"",car_id:cat.teams.find(x=>x.id===s.team_id)?.car_id??""};const submit=button(t("reschedule"),()=>change("reschedule",{session_id:s.id,...draftSlot},"confirmReschedule"),true);submit.disabled=!data.booking_ready||busy||Boolean(pendingChange);a.append(row(field(t("date"),draftSlot.date,v=>draftSlot.date=v,"date"),sel(t("time"),draftSlot.time,core.slots.map(v=>({value:v,label:v})),v=>draftSlot.time=v,false),sel(t("team"),draftSlot.team_id,teamOpts(),v=>{draftSlot.team_id=v;draftSlot.car_id=cat.teams.find(x=>x.id===v)?.car_id??""},false)),submit)}panel.append(a)}
   const inv=card(t("invoices"));for(const i of d.invoices)inv.append(el("p",i.number+" · "+i.date+" · "+i.amount+" SAR · "+i.status));panel.append(inv);
   const history=card(t("history"));for(const x of d.changes)history.append(el("p",x.kind+" · "+x.created_at));panel.append(history);
  }
  if(mode==="contractsReceipts"){
   panel.append(firstAcceptancePanel(f,d));
   panel.append(card(t("receiptEvidence"),el("p",t("declared")+": "+f.declared_received+" SAR"),el("p",t("remainingDeclared")+": "+f.remaining_against_declarations+" SAR"),el("p",t("unverified")),el("p",t("noFinancialProof"))));
    const receipts=card(t("receiptEvidence"));
    for(const r of f.receipts){
     const entry=f.dispatch.receipts.find(x=>x.id===r.id);
     const state=entry?.state;
     const label=state==="verified"?(en()?"Previously matched: ":"سبق مطابقتها: ")+entry.remote_id:state==="sent_unknown"?(en()?"Reconciliation required — do not resend":"تحتاج مطابقة دون إعادة إرسال"):state==="not_dispatched"?(en()?"Not dispatched":"لم ترسل"):t("unknown");
     const item=card(r.reference,el("p",r.received_date+" · "+r.amount+" SAR · "+t(r.method)),el("p",label));
     if(entry&&["not_dispatched","sent_unknown","verified"].includes(state)){
      const status=button(en()?"Check status":"فحص حالة القبض",()=>receiptAction(r.id,"contract_receipt_status"));
      item.append(status);
      if(["verified","sent_unknown"].includes(state))item.append(button(en()?"Check receipt and journal (read-only)":"فحص سند دفترة والقيد المحاسبي (قراءة فقط)",()=>receiptAction(r.id,"contract_receipt_audit")));
      if(state==="not_dispatched"){
       item.append(button(en()?"Verify / link Daftra customer":"فحص وربط العميل بدفترة",()=>receiptAction(r.id,"contract_receipt_customer_prepare")),button(en()?"Create / recover individual customer":"إنشاء / استرداد عميل فردي",()=>receiptAction(r.id,"contract_receipt_customer_create")));
       item.append(button(en()?"Check Daftra readiness (read-only)":"فحص جاهزية دفترة (قراءة فقط)",()=>receiptAction(r.id,"contract_receipt_preflight")));
       const send=button(en()?"Send receipt to Daftra":"إرسال سند القبض إلى دفترة",()=>receiptAction(r.id,"contract_receipt_send"),true);
       send.disabled=!canSendContractReceipt(f.dispatch,r.id);
       item.append(send);
      }else if(state==="sent_unknown"){
       item.append(button(en()?"Reconcile without resending":"استكمال المطابقة دون إعادة إرسال",()=>receiptAction(r.id,"contract_receipt_recover"),true));
      }
     }
     receipts.append(item);
    }
    receipts.append(el("small",en()?"A matched receipt is not proof of journal posting, tax compliance or available contract credit.":"مطابقة سند القبض لا تثبت القيد المحاسبي أو الالتزام الضريبي أو الرصيد المتاح للعقد."));
    panel.append(receipts);
   const form={amount:"",received_date:new Intl.DateTimeFormat("en-CA",{timeZone:"Asia/Riyadh",year:"numeric",month:"2-digit",day:"2-digit"}).format(new Date()),method:"",reference:"",treasury_label:"",note:"",actual_received:false};
   const acknowledged=el("input");acknowledged.type="checkbox";acknowledged.addEventListener("change",()=>form.actual_received=acknowledged.checked);const ack=el("label");ack.append(acknowledged,el("span",t("actual")));
   const routeFields=receiptRouteFields(form);const submit=button(t("receiptSave"),()=>{if(!form.actual_received)throw Error(t("actual"));if(!approvedReceiptRoute(form.method,form.treasury_label))throw Error(t("routeRequired"));core.minor(form.amount);validateReceiptDate(form.received_date);return change("receipt_evidence",form,"confirmEvidence")},true);submit.disabled=!f.capture_ready||f.reviews.some(x=>!x.withdrawn_at&&!x.resolved_at)||!["نشط","منتهي"].includes(c.status);
   panel.append(card(t("receiptEvidence"),row(field(t("amount"),form.amount,v=>form.amount=v,"number"),receiptDateField(form.received_date,v=>form.received_date=v),routeFields.method),row(field(t("reference"),form.reference,v=>form.reference=v),routeFields.treasury),field(t("notes"),form.note,v=>form.note=v),ack,el("p",t("receiptDateHint")),el("p",t(f.capture_ready?"captureReady":"captureHold")),submit));
   panel.append(el("p",t("localOnly")));const list=card(t("due"));for(const [i,r] of (dueRows??[]).entries())list.append(row(field(t("date"),r.date,v=>r.date=v,"date"),field(t("amount"),r.amount,v=>r.amount=v,"number"),button(t("remove"),()=>{dueRows.splice(i,1);render()})));list.append(row(button(t("addDue"),()=>{dueRows.push({date:c.end,amount:""});render()}),button(t("saveDue"),()=>change("due_plan",{rows:dueRows},"confirmDue"),true)));panel.append(list)
  }
  if(mode==="contractsRenewals"){
   let end=core.addDays(c.end,30),start=core.addDays(c.end,1);
   panel.append(card(t("extend"),field(t("end"),end,v=>end=v,"date"),button(t("extend"),()=>change("extend",{end_date:end},"confirmExtend"),true)),card(t("renew"),field(t("start"),start,v=>start=v,"date"),button(t("renew"),()=>change("renewal_draft",{start_date:start},"confirmRenew"),true)));
  }
  if(mode==="contractsSettlements"){
   const ev=f.settlementEvidence;if(!ev)throw Error("P10_SETTLEMENT_EVIDENCE_REQUIRED");
   const future=d.sessions.filter(s=>ev.sessions.some(x=>x.id===s.id&&x.category==="eligible_future")),protectedSessions=d.sessions.filter(s=>!future.some(x=>x.id===s.id));
   const summary=card(t("settlementEvidence"),el("p",t("settlementBlocked")));for(const [key,value] of [["futureAgreed",ev.future_agreed_value],["protectedAgreed",ev.protected_agreed_value],["declared",ev.declared_received],["previouslyMatched",ev.previously_matched_received],["unknownDispatch",ev.unknown_dispatch_amount],["unsentReceipt",ev.unsent_amount]])summary.append(el("p",t(key)+": "+value+" SAR"));summary.append(el("p",t("invoiceHistory")+": "+ev.invoice_history_count),el("p",t("issueHistory")+": "+ev.issue_history_count));if(!ev.session_total_matches)summary.append(el("p",t("sessionMismatch"),"p10-warning"));summary.append(button(en()?"Review pooled customer credit (read-only)":"مراجعة الرصيد العام للعميل (قراءة فقط)",pooledCreditAudit));summary.append(button(en()?"Review account refund (read-only)":"مراجعة رد رصيد الحساب (قراءة فقط)",accountRefundAudit));panel.append(summary);
   const receiptsReview=card(en()?"Daftra receipt review":"مراجعة سندات القبض في دفترة",el("p",en()?"Recheck previous receipts without posting, allocating or refunding. Credit belongs to the customer account, not an individual contract; these observations do not prove the available balance.":"أعد فحص السندات السابقة دون ترحيل أو تخصيص أو رد. الرصيد عام للعميل وليس محجوزًا للعقد؛ ولا تثبت هذه المؤشرات الرصيد المتاح."));
   for(const r of f.receipts){
    const entry=f.dispatch.receipts.find(x=>x.id===r.id);
    const item=card(r.reference,el("p",r.received_date+" · "+r.amount+" SAR · "+t(r.method)),el("p",entry?.state==="verified"?(en()?"Previously matched":"سبق مطابقته"):entry?.state==="sent_unknown"?(en()?"Dispatch uncertain":"نتيجة الإرسال غير مؤكدة"):(en()?"Not dispatched":"لم يرسل")));
    if(["verified","sent_unknown"].includes(entry?.state))item.append(button(en()?"Check receipt and journal (read-only)":"فحص سند دفترة والقيد المحاسبي (قراءة فقط)",()=>receiptAction(r.id,"contract_receipt_audit")));
    receiptsReview.append(item);
   }
   panel.append(receiptsReview);
   panel.append(el("p",t("settlement")),card(t("future"),el("strong",future.length),...future.map(s=>el("p",t("sessions")+" "+s.ordinal+" · "+s.date+" · "+s.agreed_value+" SAR"))),card(t("protected"),el("strong",protectedSessions.length),...protectedSessions.map(s=>el("p",t("sessions")+" "+s.ordinal+" · "+s.status))),el("p",t("unknown")+" · "+t("receiptHold")));
   panel.append(card(t("reviewRequest"),el("p",t("noFinancialProof")),el("p",t("declared")+": "+f.declared_received+" SAR")));const open=f.reviews.find(x=>!x.withdrawn_at&&!x.resolved_at);
   if(o.hold!=="none"){panel.append(card(t("operationalHold"),el("p",t(o.hold)),el("p",t("heldSessions")+": "+o.held_session_count),...(o.settlement_pending?[el("p",t("settlementPending"))]:[])));if(o.hold==="paused"){const resume=button(t("resume"),()=>change("resume",{},"confirmResume"),true);resume.disabled=!o.ready||o.settlement_pending;panel.append(resume)}}
   panel.append(refundDraftPanel(f,open));
   if(open?.kind==="amend"&&o.hold==="none")panel.append(valueAmendPanel(d,open));
   if(open?.kind==="amend"&&o.hold==="none"){const choices=new Map();const editor=card(t("scheduleAmend"),el("p",en()?"Select future unstarted sessions; only schedule changes are supported.":"حدد الجلسات غير المبدوءة؛ الملحق يغير المواعيد فقط دون الأسعار أو الدفعات."));for(const s of d.sessions.filter(x=>x.unstarted)){const slot={session_id:s.id,date:s.date,time:String(s.time??"12:00").slice(0,5),team_id:s.team_id??"",car_id:cat.teams.find(x=>x.id===s.team_id)?.car_id??""};const ck=el("input");ck.type="checkbox";ck.addEventListener("change",()=>{if(ck.checked)choices.set(s.id,slot);else choices.delete(s.id)});const label=el("label");label.append(ck,el("span",t("sessions")+" "+s.ordinal));editor.append(row(label,field(t("date"),slot.date,v=>slot.date=v,"date"),sel(t("time"),slot.time,core.slots.map(v=>({value:v,label:v})),v=>slot.time=v,false),sel(t("team"),slot.team_id,teamOpts(),v=>{slot.team_id=v;slot.car_id=cat.teams.find(x=>x.id===v)?.car_id??""},false)))}const submit=button(t("scheduleAmend"),()=>{if(!choices.size)throw Error(t("none"));return change("schedule_amended",{review_id:open.id,rows:[...choices.values()]},"confirmAmend")},true);submit.disabled=!o.ready||busy||Boolean(pendingChange);editor.append(submit);panel.append(editor)}
   if(open){const approve=button(t("executeReview"),()=>change("execute_review",{review_id:open.id},"confirmOperate"),true);approve.disabled=!o.ready||o.hold!=="none"||!["pause","cancel"].includes(open.kind)||(open.kind==="pause"&&o.eligible_future_count===0)||(open.kind==="cancel"&&(!o.all_unstarted||o.has_declared_receipts));panel.append(card(t("reviewOpen"),el("p",t(open.kind)+" · "+open.reason),el("p",t("operationalGated")),approve,button(t("reviewWithdraw"),()=>change("withdraw_review",{review_id:open.id},"confirmWithdraw"))));if(open.kind==="cancel"&&o.hold==="none"){const hold=button(t("holdSettlement"),()=>change("hold_for_settlement",{review_id:open.id},"confirmHoldSettlement"),true);hold.disabled=!o.ready||o.eligible_future_count===0;panel.append(card(t("holdSettlement"),el("p",t("futureOnly")),el("p",String(o.eligible_future_count)),hold))}}
   else if(c.status==="نشط"&&o.hold==="none"){let kind="cancel",reason="";panel.append(card(t("reviewRequest"),sel(t("reviewKind"),kind,["pause","cancel","amend"].map(v=>({value:v,label:t(v)})),v=>kind=v,false),field(t("reviewReason"),reason,v=>reason=v),button(t("reviewSave"),()=>change("settlement_review",{kind,reason},"confirmReview"),true)))}
   for(const r of f.reviews.filter(x=>x.resolved_at))panel.append(card(t("reviewResolved"),el("p",t(r.resolution)+" · "+r.reason)));for(const r of f.reviews.filter(x=>x.withdrawn_at))panel.append(card(t("reviewClosed"),el("p",t(r.kind)+" · "+r.reason+" · "+r.withdrawn_at)));
  }
  h.append(panel)
 }
 async function saveTemplate(){
  if(busy)return;const d=draft,p=d.payload;if(!p.name.trim())throw Error("P10_TEMPLATE_NAME_REQUIRED");
  const days=Math.round((Date.parse(core.date(p.end_date))-Date.parse(core.date(p.start_date)))/86400000)+1;
  if(!p.sessions.length)throw Error("P10_TEMPLATE_SESSIONS_REQUIRED");for(const s of p.sessions)core.sessionValue(s);
  const isUpdate=Boolean(p.template_id);if(isUpdate&&!window.confirm(en()?"Update this template with a new revision?":"هل تريد حفظ إصدار جديد لهذا القالب؟"))return;const id=p.template_id||p.template_operation_id||crypto.randomUUID(),revision=Number(p.template_revision||0);
  p.template_operation_id=id;changed();busy=true;render();
  try{const r=await rpc("p10_contract_template_save",{p_id:id,p_revision:revision,p_name:p.name,p_days:days,p_sessions:JSON.parse(JSON.stringify(p.sessions))});if(draft!==d||r?.id!==id)throw Error("P10_TEMPLATE_READBACK");p.template_id=id;p.template_revision=r.revision;delete p.template_operation_id;changed();notice=t("templateSaved")}
  catch(e){notice=t("templatePending")+" · "+String(e.message)}finally{busy=false;render()}
 }
 async function save(){if(busy)return;busy=true;render();const d=draft;try{calc();try{d.payload=core.validate(d.payload)}catch{/* incomplete draft is intentionally allowed */}const r=await rpc("p10_contract_save_draft",{p_id:d.id,p_revision:d.revision,p_payload:JSON.parse(JSON.stringify(d.payload))});if(draft!==d||r?.id!==d.id||r.state!=="draft")throw Error("P10_SAVE_READBACK");d.revision=Number(r.revision);d.dirty=false;notice=t("saved")}catch(e){notice=String(e.message)+" — "+(en()?"Read back before retrying.":"تحقق من القائمة قبل إعادة الحفظ.")}finally{busy=false;render()}}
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
 function wizard(h){
  if(!draft)fresh();const p=draft.payload;
  const progress=el("div",undefined,"p10-progress");for(let i=0;i<6;i++){const item=el("span",(i+1)+". "+t("step"+(i+1)),"p10-progress-step"+(i===step?" p10-current":""));if(i===step)item.setAttribute("aria-current","step");progress.append(item)}h.append(progress);
  if(step===0){
   const c=card(t("step1"));c.append(field(t("name"),p.name,v=>set("name",v)));
   c.append(sel(t("customer"),p.customer_id,opts(cat.customers),v=>{set("customer_id",v);const a=cat.customers.find(x=>x.id===v);if(a?.neighborhood_id)set("neighborhood_id",a.neighborhood_id)}));
   c.append(sel(t("area"),p.neighborhood_id,opts(cat.neighborhoods),v=>set("neighborhood_id",v)));
   c.append(row(field(t("start"),p.start_date,v=>set("start_date",v),"date"),field(t("end"),p.end_date,v=>set("end_date",v),"date")));
   c.append(field(t("map"),p.map_url,v=>set("map_url",v),"url"),field(t("notes"),p.notes,v=>set("notes",v)));h.append(c);
  }
  if(step===1){
   const rows=p.initial_receipts??(p.initial_receipts=[]);
   const a=card(t("step2"),el("p",en()?"Leave empty for unpaid contracts. Only actual receipts are recorded locally; no Daftra dispatch in this candidate.":"اترك القائمة فارغة للعقد غير المسدد. أضف المبالغ المستلمة فعليًا فقط؛ تُحفظ كإثبات قبض محلي دون إرسال لدفترة في هذه النسخة."),el("strong",t("total")+": "+calc()),el("p",t("receiptDateHint")));
   for(const r of rows){
    const routeFields=receiptRouteFields(r,changed);
    const ck=el("input");ck.type="checkbox";ck.checked=r.actual_received===true;ck.addEventListener("change",()=>{r.actual_received=ck.checked;changed()});const ack=el("label");ack.append(ck,el("span",t("actual")));
    a.append(card(t("receiptEvidence"),row(field(t("amount"),r.amount,v=>{r.amount=v;changed()},"number"),receiptDateField(r.received_date,v=>{r.received_date=v;changed()}),routeFields.method),row(field(t("reference"),r.reference,v=>{r.reference=v;changed()}),routeFields.treasury),ack,button(t("remove"),()=>{p.initial_receipts=rows.filter(x=>x!==r);changed();render()})));
   }
   const add=button(en()?"Add actual receipt":"إضافة دفعة مستلمة",()=>{rows.push({id:crypto.randomUUID(),amount:"",received_date:new Intl.DateTimeFormat("en-CA",{timeZone:"Asia/Riyadh",year:"numeric",month:"2-digit",day:"2-digit"}).format(new Date()),method:"",reference:"",treasury_label:"",actual_received:false});changed();render()},true);add.disabled=rows.length>=20;a.append(add);h.append(a);
  }
  if(step===2){
   const c=card(t("step3"),button(t("add"),()=>{p.sessions.push({date:p.start_date,time:"12:00",team_id:"",car_id:"",duration:60,discount:"0.00",services:[],animals:[]});changed();render()},true));
   for(const [i,s] of p.sessions.entries()){
    const a=card(t("sessions")+" "+(i+1));
    a.append(row(button(t("copy"),()=>{p.sessions.splice(i+1,0,JSON.parse(JSON.stringify(s)));selected.clear();changed();render()}),button(t("remove"),()=>{p.sessions.splice(i,1);selected.clear();changed();render()})));
    a.append(row(field(t("duration"),s.duration,v=>{s.duration=Number(v);changed()},"number"),field(t("discount"),s.discount,v=>{s.discount=v;changed()},"number")));
    a.append(button(t("addLine"),()=>{s.services.push({service_type_id:"",quantity:1,unit_price:"0.00"});changed();render()}));
    for(const [j,l] of s.services.entries()){
     const service=sel(t("service"),l.service_type_id,opts(cat.services),v=>{l.service_type_id=v;l.unit_price=Number(cat.services.find(x=>x.id===v)?.default_price??0).toFixed(2);l.gross_price=core.grossText(l.unit_price);changed()});
     a.append(row(service,field(t("qty"),l.quantity,v=>{const g=l.gross_price??core.grossText(l.unit_price);l.quantity=Number(v);setGross(l,g)},"number"),field(t("price"),l.gross_price??core.grossText(l.unit_price),v=>setGross(l,v),"text"),button(t("remove"),()=>{s.services.splice(j,1);changed();render()})));
    }
    a.append(animalEditor(s,changed,render));
    try{a.append(el("strong",t("total")+": "+core.decimal(core.sessionValue(s).total)))}catch{a.append(el("p",en()?"Enter a price that can be stored exactly for the quantity (up to four decimals).":"أدخل سعرًا يمكن تخزينه بدقة مع الكمية (حتى أربع منازل عشرية).","p10-warning"))}c.append(a);
   }
   c.append(el("strong",t("total")+": "+calc()),button(t("templateFromDraft"),saveTemplate));h.append(c);
  }
  if(step===3){
   const c=card(t("step4"),el("p",t("notVerified")),el("p",t("selected")),button(calendar?t("listMode"):t("calendar"),()=>{calendar=!calendar;if(calendar){calAnchor=p.start_date;calTeam="";return loadCalendar()}render()}));
   const days=en()?["Sun","Mon","Tue","Wed","Thu","Fri","Sat"]:["الأحد","الاثنين","الثلاثاء","الأربعاء","الخميس","الجمعة","السبت"];
   c.append(row(sel(t("applyDay"),"",days.map((d,i)=>({value:String(i),label:d})),v=>{if(v!==""){p.sessions=core.applyWeekday(p.sessions,[...selected],Number(v),p);changed()}}),sel(t("applyTime"),"",core.slots.map(v=>({value:v,label:v})),v=>{if(v){for(const i of selected)p.sessions[i].time=v;changed()}}),sel(t("applyTeam"),"",teamOpts(),v=>{if(v)for(const i of selected)setTeam(p.sessions[i],v)})));
   if(calendar)c.append(calendarPanel(p));
   else for(const [i,s] of p.sessions.entries()){
    const cb=el("input");cb.type="checkbox";cb.checked=selected.has(i);cb.setAttribute("aria-label",t("sessions")+" "+(i+1));cb.addEventListener("change",()=>cb.checked?selected.add(i):selected.delete(i));
    const day=(()=>{try{return days[core.weekday(s.date)]}catch{return "—"}})();
    c.append(card(t("sessions")+" "+(i+1)+" · "+day,row(cb,sel(en()?"Weekday":"اليوم",(day==="—"?"":String(core.weekday(s.date))),days.map((d,i)=>({value:String(i),label:d})),v=>{if(v!==""){p.sessions=core.applyWeekday(p.sessions,[i],Number(v),p);changed()}}),field(t("date"),s.date,v=>{s.date=v;changed()},"date"),sel(t("time"),s.time,core.slots.map(v=>({value:v,label:v})),v=>{s.time=v;changed()}),sel(t("team"),s.team_id,teamOpts(),v=>setTeam(s,v)))));
   }
   h.append(c);
  }
  if(step===4){let msg=t("notVerified"),valid=false,received=0;try{calc();core.validate(p);for(const r of p.initial_receipts??[]){if(!r.actual_received||!r.method||!r.reference.trim()||!r.treasury_label.trim()||core.minor(r.amount)<=0)throw Error("P10_ACTUAL_RECEIPT_REQUIRED");validateReceiptDate(r.received_date);if(!approvedReceiptRoute(r.method,r.treasury_label))throw Error(t("routeRequired"));received+=core.minor(r.amount)}if(received>core.minor(p.expected_total))throw Error("P10_RECEIPT_EXCEEDS_CONTRACT");valid=true}catch(e){msg=e.message}
   const a=card(t("review"),el("p",p.name),el("p",p.start_date+" — "+p.end_date),el("p",t("sessions")+": "+p.sessions.length),el("strong",t("total")+": "+calc()),el("p",t("declared")+": "+core.decimal(received)),el("p",msg),el("p",en()?"No remote payments are created by this approval.":"هذا الاعتماد لا ينشئ دفعات في دفترة."));
   for(const r of p.initial_receipts??[])a.append(el("p",t("receiptDate")+": "+String(r.received_date??"—")+" · "+String(r.amount??"—")+" SAR · "+t(r.method??"none")));
   const b=button(t("approve"),async()=>{if(busy||!data.booking_ready||draft.dirty||!draft.revision||!valid)return;if(!window.confirm(en()?"Approve contract and create bookings?":"اعتماد العقد وإنشاء المواعيد وحفظ إثباتات القبض إن وجدت؟"))return;const d=draft;busy=true;render();try{const r=await rpc("p10_contract_approve",{p_id:d.id,p_revision:d.revision});if(draft!==d||r?.state!=="approved"||!r.contract_id)throw Error("P10_APPROVAL_READBACK");d.approval=r;step=5;notice=en()?"Contract approved; remote receipts not dispatched.":"تم اعتماد العقد؛ لم ترسل الدفعات إلى دفترة."}catch(e){notice=e.message}finally{busy=false;render()}},true);
   b.disabled=!data.booking_ready||!valid||!draft.revision||draft.dirty||busy;a.append(b);h.append(a)
  }
  if(step===5)h.append(card(t("step6"),el("p",draft.approval?(en()?"Approved locally — no remote receipts":"تم اعتماد العقد محليًا — لم ترسل دفعات"):draft.revision&&!draft.dirty?t("saved"):t("savedFirst")),el("p",draft.approval?.contract_id??draft.id),button(t("contractsList"),()=>go("contractsList"))));
  const back=button(t("back"),()=>{step--;render()}),next=button(t("next"),()=>{if(step===4){if(!draft.revision||draft.dirty)throw Error(t("savedFirst"));core.validate(p)}step++;render()},true),saveBtn=button(t("save"),save,true);back.disabled=step===0||busy||Boolean(draft.approval);next.disabled=step>=4||busy||Boolean(draft.approval);saveBtn.disabled=busy||Boolean(draft.approval);const actions=row(back,saveBtn,next);actions.className+=" p10-actions";h.append(actions);
 }
 function render(){
  const h=root();if(!h)return;h.replaceChildren();
  if(!allowed()){h.append(el("p",t("denied")));return}
  const status=el("p",view==="contractsSessions"?t("calendarOnly"):data?.financial_ready===true?t("financialReady"):data?.booking_ready===true?t("operationalOnly"):t("prepareOnly"),"p10-warning");h.append(status);if(notice){const message=el("p",notice,"p10-warning");message.setAttribute("role","status");h.append(message)}
  if(view==="contractsSessions"){h.append(calendarPanel());return}
  if(!data||!cat||!admin){h.append(el("p",t("loading")));return}
  if(view==="contractsDashboard"){if(admin.alerts){const alerts=card(t("alerts"),el("p",String(admin.alerts.total)+" · "+admin.alerts.as_of),el("small",en()?"Current observations only; no push notifications or verified debt.":"ملاحظات تشغيلية حالية؛ ليست إشعارات دفع أو رصيدًا ماليًا مؤكدًا."));for(const a of admin.alerts.alerts)alerts.append(row(el("strong",a.contract_number),el("span",t(a.kind)),el("span",a.alert_date)));h.append(alerts)}h.append(row(card(t("drafts"),el("strong",data.drafts.filter(d=>!d.approved_contract_id).length)),card(t("contracts"),el("strong",data.contracts.length)),card(t("sessions"),el("strong",data.contracts.reduce((n,c)=>n+Number(c.session_count),0)))));h.append(row(button(t("contractsNew"),()=>{fresh();go("contractsNew")},true),button(t("contractsList"),()=>go("contractsList")),button(t("reload"),()=>activate(view))))}
  if(view==="contractsList"){h.append(row(button(t("new"),()=>{fresh();go("contractsNew")},true),button(t("reload"),()=>activate(view))));const ds=card(t("drafts"));for(const d of data.drafts.filter(x=>!x.approved_contract_id)){ds.append(row(el("span",d.payload.name||"—"),el("span",d.payload.sessions?.length??0),button(t("edit"),()=>{draft={id:d.id,revision:Number(d.revision),dirty:false,payload:JSON.parse(JSON.stringify(d.payload))};step=0;selected.clear();go("contractsNew")})))}if(!data.drafts.some(x=>!x.approved_contract_id))ds.append(el("p",t("empty"),"p10-empty"));const cs=card(t("contracts"));if(!data.contracts.length)cs.append(el("p",t("empty"),"p10-empty"));for(const c of data.contracts)cs.append(row(el("span",c.contract_number),el("span",c.contract_type),el("span",c.status),el("span",c.contract_value),button(t("details"),()=>loadDetail(c.id))));h.append(ds,cs);detailPanel(h,view)}
  if(view==="contractsTemplates"){
  h.append(row(button(t("contractsNew"),()=>{fresh();go("contractsNew")},true),button(t("reload"),()=>activate(view))));
  const c=card(t("contractsTemplates"));if(!admin.templates.some(x=>!x.archived))c.append(el("p",t("empty"),"p10-empty"));for(const a of admin.templates.filter(x=>!x.archived)){
   const use=button(t("apply"),()=>{fresh();const p=draft.payload;p.name=a.name;p.end_date=core.addDays(p.start_date,a.duration_days-1);p.template_id=a.id;p.template_revision=a.revision;p.sessions=a.sessions.map(x=>({...JSON.parse(JSON.stringify(x)),date:p.start_date,time:"12:00",team_id:"",car_id:"",animals:[]}));changed();go("contractsNew")},true);
   const archive=button(t("archive"),async()=>{if(!window.confirm(t("confirmArchive")))return;const r=await rpc("p10_contract_template_archive",{p_id:a.id,p_revision:a.revision});if(r?.archived!==true)throw Error("P10_ARCHIVE_READBACK");await activate(view)});
   c.append(card(a.name,el("p",t("sessions")+": "+a.sessions.length+" · "+t("version")+": "+a.revision),row(use,archive)));
  }h.append(c)
 }

 if(view==="contractsReports"){const c=admin.counts;h.append(row(card(t("contracts"),el("strong",c.contracts)),card(t("sessions"),el("strong",c.sessions)),card(t("completed"),el("strong",c.completed)),card(t("contracted"),el("strong",c.contracted_value+" SAR"))),el("p",t("receiptHold")))}
 if(["contractsReceipts","contractsRenewals","contractsSettlements"].includes(view)){contractPicker(h);detailPanel(h,view)}
 if(view==="contractsSettings"){h.append(card(t("contractsSettings"),el("p",t("bookingGate")+": "+t(data.booking_ready===true?"gateOn":"gateOff")),el("p",t("financialGate")+": "+t(data.financial_ready===true?"gateOn":"gateOff")),el("p",t("role")+": "+t("adminRole")),button(t("reload"),()=>activate(view))))}
 if(view==="contractsNew")wizard(h);if(busy)h.querySelectorAll("input,select,button").forEach(x=>x.disabled=true);else if(pendingChange&&["contractsList","contractsReceipts","contractsRenewals","contractsSettlements"].includes(view)){h.querySelectorAll("button,input,select").forEach(x=>x.disabled=true);h.append(button(t("pendingAction"),()=>sendChange(pendingChange),true))}
 }
 function translate(){document.querySelectorAll("[data-p10-nav]").forEach(e=>e.textContent=t(e.dataset.p10Nav));if(keys.has(view)){const title=document.getElementById("pageTitle");if(title)title.textContent=t(view)}}
 async function activate(k){const n=++serial;const oldView=view;view=k;if(oldView!==k&&!pendingChange){detail=null;detailId="";dueRows=null;finance=null;detailSerial++}if(owner!==uid()){reset();owner=uid()}translate();if(!keys.has(k))return;if(!allowed()){render();return}data=cat=admin=null;calData=null;calSeq++;calTeam="";if(k==="contractsSessions"){calAnchor=serviceToday();await loadCalendar();return}render();try{const [a,b,c,alerts]=await Promise.all([rpc("p10_contract_workspace"),rpc("p10_contract_catalog"),rpc("p10_contract_admin_read"),k==="contractsDashboard"?rpc("p10_contract_alerts",{p_days:14}):Promise.resolve(null)]);if(n!==serial||owner!==uid()||!allowed())return;if(!Array.isArray(a?.drafts)||!Array.isArray(a?.contracts)||!Array.isArray(b?.services)||!Array.isArray(b?.receipt_routes)||new Set(b.receipt_routes.map(r=>r?.method)).size!==b.receipt_routes.length||b.receipt_routes.some(r=>!["cash","bank","card","online","cheque"].includes(r?.method)||typeof r.treasury_label!=="string"||!r.treasury_label.trim()))throw Error("P10_READBACK");if(!Array.isArray(c?.templates)||!Array.isArray(c?.sessions)||!c?.counts)throw Error("P10_ADMIN_READBACK");if(k==="contractsDashboard"&&!Array.isArray(alerts?.alerts))throw Error("P10_ALERTS_READBACK");data=a;cat=b;admin={...c,alerts};render()}catch(e){if(n===serial){const h=root();h.replaceChildren(el("p",e.message),button(t("reload"),()=>activate(k)))}}}
 window.addEventListener("kyum-view-changed",e=>void activate(e.detail?.view??""));window.addEventListener("kyum-permissions-refreshed",()=>{if(owner!==uid()){reset();owner=uid()}calData=null;calSeq++;if(keys.has(view))void activate(view)});
 new MutationObserver(()=>{translate();if(keys.has(view))render()}).observe(document.documentElement,{attributes:true,attributeFilter:["lang","dir"]});translate();const current=window.KYUMNavigation?.current?.();if(keys.has(current))void activate(current);
}
init(ContractCore);
