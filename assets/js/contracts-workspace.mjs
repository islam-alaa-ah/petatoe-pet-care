import {ContractCore} from './contracts-core.mjs';
function init(core){
 const labels={group:["العقود والاشتراكات","Contracts & subscriptions"],contractsDashboard:["لوحة تحكم العقود","Contracts dashboard"],contractsNew:["إنشاء عقد جديد","New contract"],contractsList:["إدارة العقود","Manage contracts"],hold:["نسخة تطوير: المسودات فقط، الحجز والتحصيل غير مفعلين.","Development: drafts only; booking and receipts disabled."],loading:["جار التحميل…","Loading…"],reload:["تحديث","Refresh"],denied:["غير مصرح","Not authorized"],new:["مسودة جديدة","New draft"],name:["اسم العقد","Contract name"],customer:["العميل","Customer"],area:["الحي","Neighborhood"],start:["البداية","Start"],end:["النهاية","End"],map:["رابط الموقع","Map URL"],notes:["ملاحظات","Notes"],service:["الخدمة","Service"],qty:["الكمية","Quantity"],price:["سعر الوحدة شامل الضريبة","VAT-inclusive unit price"],discount:["الخصم","Discount"],duration:["المدة بالدقائق","Duration in minutes"],date:["التاريخ","Date"],time:["الوقت","Time"],team:["السيارة / الفرقة","Vehicle / team"],add:["إضافة جلسة","Add session"],addLine:["إضافة خدمة","Add service"],remove:["حذف","Remove"],copy:["نسخ","Copy"],save:["حفظ المسودة","Save draft"],saved:["تم حفظ المسودة، دون حجز أو تحصيل.","Draft saved; no booking or receipt."],total:["الإجمالي شامل الضريبة","VAT-inclusive total"],drafts:["المسودات","Drafts"],contracts:["العقود المعتمدة","Approved contracts"],sessions:["الجلسات","Sessions"],edit:["فتح","Open"],none:["اختر","Select"],review:["مراجعة الجدولة","Review schedule"],selected:["حدد الجلسات لتطبيق التغيير","Select sessions to apply changes"],applyDay:["تطبيق يوم الأسبوع","Apply weekday"],applyTime:["تطبيق الوقت","Apply time"],applyTeam:["تطبيق السيارة والفرقة","Apply vehicle/team"],step1:["العميل والعقد","Customer & contract"],step2:["السداد","Payment"],step3:["الجلسات والخدمات","Sessions & services"],step4:["الجدولة","Schedule"],step5:["المراجعة","Review"],step6:["النتيجة","Result"],next:["التالي","Next"],back:["السابق","Back"],noReceipt:["لن تُسجل دفعة في هذه النسخة المرشحة. لا يشترط السداد لإنشاء العقد.","No receipt in this candidate. Payment is not required to create a contract."],notVerified:["المواعيد مقترحة فقط؛ لم يتم التحقق من توفرها.","Proposed slots only; availability is unverified."],approve:["إنشاء واعتماد العقد","Create and approve contract"],savedFirst:["احفظ المسودة أولاً","Save draft first"]};
 const en=()=>document.documentElement.lang.toLowerCase().startsWith("en"),t=k=>labels[k]?.[en()?1:0]??k;
 Object.assign(labels,{contractsTemplates:["قوالب العقود والباقات","Contract templates"],contractsSessions:["متابعة الجلسات","Sessions"],contractsReports:["تقارير العقود","Contract reports"],contractsSettings:["إعدادات العقود","Contract settings"],apply:["استخدام القالب","Use template"],archive:["أرشفة","Archive"],templateFromDraft:["حفظ الجلسات كقالب","Save sessions as template"],templateSaved:["تم حفظ القالب فقط","Template saved only"],completed:["الجلسات المكتملة","Completed sessions"],contracted:["القيمة التعاقدية وليست إيرادًا","Contracted value, not revenue"],receiptHold:["التكامل المالي غير مفعل","Financial integration disabled"],calendar:["التقويم","Calendar"],listMode:["القائمة","List"],confirmArchive:["أرشفة القالب؟","Archive template?"],request:["معرف الموعد","Appointment ID"],version:["الإصدار","Version"],templatePending:["تحقق من قائمة القوالب قبل إعادة الحفظ","Check template list before retrying"],limit:["عرض أحدث 1000 جلسة؛ الإجماليات من الخادم لجميع العقود.","Latest 1000 sessions; aggregate totals include all contracts."]});
 Object.assign(labels,{contractsReceipts:["التحصيل والاستحقاقات","Receipts & dues"],contractsRenewals:["تجديد العقود","Renewals"],contractsSettlements:["الإلغاءات والتسويات","Cancellations & settlements"],details:["تفاصيل العقد","Contract details"],invoices:["الفواتير","Invoices"],history:["سجل التغييرات","Change log"],unknown:["غير متحقق","Not verified"],due:["الاستحقاقات المخططة فقط","Planned dues only"],amount:["المبلغ","Amount"],addDue:["إضافة استحقاق","Add due"],saveDue:["حفظ خطة الاستحقاقات","Save due plan"],dueSaved:["تم حفظ خطة الاستحقاقات دون أي قبض","Due plan saved; no receipt"],renew:["إنشاء مسودة تجديد","Create renewal draft"],renewed:["تم إنشاء مسودة تجديد دون حجز أو تحصيل","Renewal draft created, no bookings or receipts"],extend:["تمديد تاريخ النهاية","Extend end date"],reschedule:["إعادة الجدولة","Reschedule"],changed:["تم التحقق من التغيير","Change verified"],print:["طباعة ملخص العقد","Print contract summary"],localOnly:["إجراءات التشغيل مقيدة ببوابة التفعيل؛ لا دفعات أو رد أموال في هذه النسخة.","Operational actions gated; no payments or refunds in this candidate."],settlement:["معاينة الإلغاء فقط — لا تعتبر تسوية مالية أو رصيدًا مستردًا.","Cancellation preview only — not a financial settlement or refund."],protected:["جلسات محمية / بدأت أو لها مستندات","Protected / started or documented sessions"],future:["جلسات لم يبدأ تنفيذها","Unstarted sessions"],uncertain:["لم يتم التحقق من نتيجة العملية؛ أعد فتح التفاصيل قبل المحاولة.","Outcome not verified; reopen detail before retrying."],pickContract:["اختر العقد","Select contract"],pendingAction:["إعادة تحقق من العملية","Recheck operation"],clearDue:["حذف خطة الاستحقاقات","Clear due plan"],confirmDue:["حفظ خطة الاستحقاقات؟ لا يسجل ذلك دفعة.","Save planned dues? This records no payment."],confirmExtend:["تمديد العقد دون تعديل مواعيده؟","Extend contract without changing appointments?"],confirmReschedule:["تعديل الموعد المرتبط؟","Reschedule linked appointment?"],confirmRenew:["إنشاء مسودة جديدة دون حجز؟","Create new draft without booking?"]});
 const keys=new Set(["contractsDashboard","contractsNew","contractsList","contractsTemplates","contractsSessions","contractsReports","contractsSettings","contractsReceipts","contractsRenewals","contractsSettlements"]);
 let view="",owner=null,serial=0,data=null,cat=null,admin=null,draft=null,step=0,selected=new Set(),notice="",busy=false,calendar=false,detail=null,detailId="",dueRows=null,pendingChange=null;
 const uid=()=>window.CustomerAuth?.getState?.().user?.id??null;
 const allowed=()=>Boolean(uid()&&uid()===owner&&window.CustomerPermissions?.currentRole?.()==="super_admin"&&window.PermissionEngine?.canView?.(view));
 const root=()=>document.querySelector('[data-p10-root="'+view+'"]');
 function el(tag,text,cls){const a=document.createElement(tag);if(text!==undefined)a.textContent=String(text);if(cls)a.className=cls;return a}
 function button(label,fn,primary=false){const b=el("button",label,primary?"primary-btn":"secondary-btn");b.type="button";b.addEventListener("click",()=>Promise.resolve().then(fn).catch(e=>{notice=String(e.message??e);render()}));return b}
 function row(...items){const a=el("div",undefined,"p10-row");a.append(...items);return a}
 function card(title,...items){const a=el("section",undefined,"p10-card");a.append(el("h3",title),...items);return a}
 function field(label,value,fn,type="text"){const l=el("label",undefined,"p10-field"),i=el("input");i.type=type;i.value=value??"";i.addEventListener("input",()=>{fn(i.value)});l.append(el("span",label),i);return l}
 function sel(label,value,opts,fn,refresh=true){const l=el("label",undefined,"p10-field"),s=el("select"),empty=el("option",t("none"));empty.value="";s.append(empty);for(const o of opts){const a=el("option",o.label);a.value=o.value;s.append(a)}s.value=value??"";s.addEventListener("change",()=>{try{fn(s.value)}catch(e){notice=e.message}if(refresh)render()});l.append(el("span",label),s);return l}
 function reset(){data=cat=admin=draft=detail=null;detailId="";dueRows=null;pendingChange=null;step=0;calendar=false;selected.clear();notice="";busy=false;document.querySelectorAll("[data-p10-root]").forEach(h=>h.replaceChildren())}
 function fresh(){const d=new Intl.DateTimeFormat("en-CA",{timeZone:"Asia/Riyadh",year:"numeric",month:"2-digit",day:"2-digit"}).format(new Date());draft={id:crypto.randomUUID(),revision:0,dirty:true,payload:{name:"",customer_id:"",neighborhood_id:"",start_date:d,end_date:core.addDays(d,90),map_url:"",notes:"",sessions:[],expected_total:"0.00"}};step=0;selected.clear();notice=""}
 function changed(){draft.dirty=true}
 function set(k,v){draft.payload[k]=v;changed()}
 function opts(xs){return xs.map(x=>({value:x.id,label:x.name}))}
 function teamOpts(){return cat.teams.map(x=>({value:x.id,label:x.name+" / "+x.car_name}))}
 function setTeam(s,v){s.team_id=v;s.car_id=cat.teams.find(x=>x.id===v)?.car_id??"";changed()}
 function setGross(l,v){l.gross_price=v;l.unit_price=core.grossToNet(v,Number(l.quantity))??"";changed()}
 function calc(){try{let sum=0;for(const s of draft.payload.sessions)sum+=core.sessionValue(s).total;draft.payload.expected_total=core.decimal(sum);return draft.payload.expected_total}catch{return "—"}}
 async function rpc(name,args={}){if(!allowed()||navigator.onLine===false)throw Error("P10_ACCESS_OR_NETWORK");const id=owner;const {data:d,error}=await window.customerSupabase.rpc(name,args);if(id!==uid()||!allowed())throw Error("P10_SESSION_CHANGED");if(error)throw Error(error.message);return d}
 const go=k=>window.KYUMNavigation?.open?.(k);
 async function loadDetail(id){const requestView=view,actor=owner,seq=serial;const result=await rpc("p10_contract_detail",{p_contract:id});if(requestView!==view||actor!==owner||seq!==serial)return;if(result?.contract?.id!==id||!Array.isArray(result.sessions)||!Array.isArray(result.due_plan))throw Error("P10_DETAIL_READBACK");detailId=id;detail=result;dueRows=result.due_plan.map(x=>({date:x.date,amount:String(x.amount)}));render()}
 async function change(kind,input,confirmLabel){
  if(busy||!detail) return;
  if(pendingChange)throw Error(t("uncertain"));
  if(confirmLabel&&!window.confirm(t(confirmLabel)))return;
  const op={p_op:crypto.randomUUID(),p_contract:detail.contract.id,p_kind:kind,p_input:JSON.parse(JSON.stringify(input))};pendingChange=op;await sendChange(op)
 }
 async function sendChange(op){
  if(busy)return;const activeOwner=owner;busy=true;render();
  try{const r=await rpc("p10_contract_change",op);const expected={reschedule:"rescheduled",extend:"extended",renewal_draft:"renewal_draft",due_plan:"due_plan_saved"}[op.p_kind];if(r?.state!==expected)throw Error("P10_CHANGE_READBACK");if(activeOwner!==owner)return;pendingChange=null;notice=t(op.p_kind==="due_plan"?"dueSaved":op.p_kind==="renewal_draft"?"renewed":"changed");if(op.p_kind==="renewal_draft"){await activate("contractsRenewals");}else await loadDetail(op.p_contract)}
  catch(e){if(activeOwner===owner)notice=t("uncertain")+" · "+String(e.message)}finally{if(activeOwner===owner){busy=false;render()}}
 }
 function contractPicker(h){h.append(sel(t("pickContract"),detailId,data.contracts.map(c=>({value:c.id,label:c.contract_number+" · "+c.contract_type})),v=>{if(v)void loadDetail(v).catch(e=>{notice=e.message;render()});else{detail=null;detailId="";dueRows=null;render()}}))}
 function printSummary(){if(!detail||!allowed())return;const frame=window.open("","_blank","noopener=false");if(!frame)throw Error("P10_PRINT_BLOCKED");try{frame.opener=null;const d=frame.document;d.title=t("details");d.documentElement.dir=en()?"ltr":"rtl";d.body.style.fontFamily="Arial,sans-serif";const append=(tag,value)=>{const a=d.createElement(tag);a.textContent=String(value);d.body.append(a)};append("h1","PETATOE · "+detail.contract.number);append("h2",detail.contract.name);append("p",detail.contract.customer_name+" · "+detail.contract.start+" — "+detail.contract.end);append("p",t("total")+": "+detail.contract.value+" SAR");for(const s of detail.sessions)append("p",t("sessions")+" "+s.ordinal+" · "+(s.date??"—")+" "+(s.time??"—")+" · "+s.agreed_value+" SAR");append("p",t("localOnly"));frame.print()}catch(e){frame.close();throw e}}
 function detailPanel(h,mode){
  if(!detail)return;const d=detail,c=d.contract;
  const panel=card(c.number,el("h4",c.name),el("p",c.customer_name+" · "+c.start+" — "+c.end),el("strong",t("total")+": "+c.value+" SAR"),el("p",c.status),el("p",t("unknown")+": "+t("receiptHold")));
  if(mode==="contractsList"){
   panel.append(button(t("print"),printSummary));
   for(const s of d.sessions){const a=card(t("sessions")+" "+s.ordinal,el("p",s.status+" · "+s.agreed_value+" SAR"),el("p",String(s.date??"—")+" "+String(s.time??"—")),el("small",t("request")+": "+s.request_id));if(s.unstarted){const draftSlot={date:s.date??c.start,time:String(s.time??"12:00").slice(0,5),team_id:s.team_id??"",car_id:cat.teams.find(x=>x.id===s.team_id)?.car_id??""};const submit=button(t("reschedule"),()=>change("reschedule",{session_id:s.id,...draftSlot},"confirmReschedule"),true);submit.disabled=!data.booking_ready||busy||Boolean(pendingChange);a.append(row(field(t("date"),draftSlot.date,v=>draftSlot.date=v,"date"),sel(t("time"),draftSlot.time,core.slots.map(v=>({value:v,label:v})),v=>draftSlot.time=v,false),sel(t("team"),draftSlot.team_id,teamOpts(),v=>{draftSlot.team_id=v;draftSlot.car_id=cat.teams.find(x=>x.id===v)?.car_id??""},false)),submit)}panel.append(a)}
   const inv=card(t("invoices"));for(const i of d.invoices)inv.append(el("p",i.number+" · "+i.date+" · "+i.amount+" SAR · "+i.status));panel.append(inv);
   const history=card(t("history"));for(const x of d.changes)history.append(el("p",x.kind+" · "+x.created_at));panel.append(history);
  }
  if(mode==="contractsReceipts"){
   panel.append(el("p",t("localOnly")));const list=card(t("due"));for(const [i,r] of (dueRows??[]).entries())list.append(row(field(t("date"),r.date,v=>r.date=v,"date"),field(t("amount"),r.amount,v=>r.amount=v,"number"),button(t("remove"),()=>{dueRows.splice(i,1);render()})));list.append(row(button(t("addDue"),()=>{dueRows.push({date:c.end,amount:""});render()}),button(t("saveDue"),()=>change("due_plan",{rows:dueRows},"confirmDue"),true)));panel.append(list)
  }
  if(mode==="contractsRenewals"){
   let end=core.addDays(c.end,30),start=core.addDays(c.end,1);
   panel.append(card(t("extend"),field(t("end"),end,v=>end=v,"date"),button(t("extend"),()=>change("extend",{end_date:end},"confirmExtend"),true)),card(t("renew"),field(t("start"),start,v=>start=v,"date"),button(t("renew"),()=>change("renewal_draft",{start_date:start},"confirmRenew"),true)));
  }
  if(mode==="contractsSettlements"){
   const future=d.sessions.filter(s=>s.unstarted),protectedSessions=d.sessions.filter(s=>!s.unstarted);
   panel.append(el("p",t("settlement")),card(t("future"),el("strong",future.length),...future.map(s=>el("p",t("sessions")+" "+s.ordinal+" · "+s.date+" · "+s.agreed_value+" SAR"))),card(t("protected"),el("strong",protectedSessions.length),...protectedSessions.map(s=>el("p",t("sessions")+" "+s.ordinal+" · "+s.status))),el("p",t("unknown")+" · "+t("receiptHold")));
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
 function wizard(h){
  if(!draft)fresh();const p=draft.payload;
  const progress=el("div",undefined,"p10-row");for(let i=0;i<6;i++)progress.append(el("span",(i+1)+". "+t("step"+(i+1)),i===step?"p10-current":""));h.append(progress);
  if(step===0){
   const c=card(t("step1"));c.append(field(t("name"),p.name,v=>set("name",v)));
   c.append(sel(t("customer"),p.customer_id,opts(cat.customers),v=>{set("customer_id",v);const a=cat.customers.find(x=>x.id===v);if(a?.neighborhood_id)set("neighborhood_id",a.neighborhood_id)}));
   c.append(sel(t("area"),p.neighborhood_id,opts(cat.neighborhoods),v=>set("neighborhood_id",v)));
   c.append(row(field(t("start"),p.start_date,v=>set("start_date",v),"date"),field(t("end"),p.end_date,v=>set("end_date",v),"date")));
   c.append(field(t("map"),p.map_url,v=>set("map_url",v),"url"),field(t("notes"),p.notes,v=>set("notes",v)));h.append(c);
  }
  if(step===1)h.append(card(t("step2"),el("p",t("noReceipt")),el("strong",t("total")+": "+calc())));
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
    try{a.append(el("strong",t("total")+": "+core.decimal(core.sessionValue(s).total)))}catch{a.append(el("p",en()?"Enter a price that can be stored exactly for the quantity (up to four decimals).":"أدخل سعرًا يمكن تخزينه بدقة مع الكمية (حتى أربع منازل عشرية).","p10-warning"))}c.append(a);
   }
   c.append(el("strong",t("total")+": "+calc()),button(t("templateFromDraft"),saveTemplate));h.append(c);
  }
  if(step===3){
   const c=card(t("step4"),el("p",t("notVerified")),el("p",t("selected")),button(calendar?t("listMode"):t("calendar"),()=>{calendar=!calendar;render()}));
   const days=en()?["Sun","Mon","Tue","Wed","Thu","Fri","Sat"]:["الأحد","الاثنين","الثلاثاء","الأربعاء","الخميس","الجمعة","السبت"];
   c.append(row(sel(t("applyDay"),"",days.map((d,i)=>({value:String(i),label:d})),v=>{if(v!==""){p.sessions=core.applyWeekday(p.sessions,[...selected],Number(v),p);changed()}}),sel(t("applyTime"),"",core.slots.map(v=>({value:v,label:v})),v=>{if(v){for(const i of selected)p.sessions[i].time=v;changed()}}),sel(t("applyTeam"),"",teamOpts(),v=>{if(v)for(const i of selected)setTeam(p.sessions[i],v)})));
   if(calendar){const groups=new Map();for(const [i,s] of p.sessions.entries()){if(!groups.has(s.date))groups.set(s.date,[]);groups.get(s.date).push(t("sessions")+" "+(i+1)+" · "+s.time+" · "+(cat.teams.find(x=>x.id===s.team_id)?.name??"—"))}for(const [day,items] of [...groups.entries()].sort())c.append(card(day,...items.map(x=>el("p",x))))}
   else for(const [i,s] of p.sessions.entries()){
    const cb=el("input");cb.type="checkbox";cb.checked=selected.has(i);cb.setAttribute("aria-label",t("sessions")+" "+(i+1));cb.addEventListener("change",()=>cb.checked?selected.add(i):selected.delete(i));
    const day=(()=>{try{return days[core.weekday(s.date)]}catch{return "—"}})();
    c.append(card(t("sessions")+" "+(i+1)+" · "+day,row(cb,sel(en()?"Weekday":"اليوم",(day==="—"?"":String(core.weekday(s.date))),days.map((d,i)=>({value:String(i),label:d})),v=>{if(v!==""){p.sessions=core.applyWeekday(p.sessions,[i],Number(v),p);changed()}}),field(t("date"),s.date,v=>{s.date=v;changed()},"date"),sel(t("time"),s.time,core.slots.map(v=>({value:v,label:v})),v=>{s.time=v;changed()}),sel(t("team"),s.team_id,teamOpts(),v=>setTeam(s,v)))));
   }
   h.append(c);
  }
  if(step===4){let msg=t("notVerified");try{calc();core.validate(p)}catch(e){msg=e.message}const a=card(t("review"),el("p",p.name),el("p",p.start_date+" — "+p.end_date),el("p",t("sessions")+": "+p.sessions.length),el("strong",t("total")+": "+calc()),el("p",msg));const b=button(t("approve"),()=>{throw Error("P10_BOOKING_RELEASE_HOLD")},true);b.disabled=true;a.append(b);h.append(a)}
  if(step===5)h.append(card(t("step6"),el("p",draft.revision&&!draft.dirty?t("saved"):t("savedFirst")),el("p",draft.id),button(t("contractsList"),()=>go("contractsList"))));
  const back=button(t("back"),()=>{step--;render()}),next=button(t("next"),()=>{if(step===4){if(!draft.revision||draft.dirty)throw Error(t("savedFirst"));core.validate(p)}step++;render()},true),saveBtn=button(t("save"),save,true);back.disabled=step===0||busy;next.disabled=step===5||busy;saveBtn.disabled=busy;h.append(row(back,saveBtn,next));
 }
 function render(){
  const h=root();if(!h)return;h.replaceChildren();
  if(!allowed()){h.append(el("p",t("denied")));return}
  h.append(el("p",t("hold"),"p10-warning"));if(notice)h.append(el("p",notice,"p10-warning"));
  if(!data||!cat||!admin){h.append(el("p",t("loading")));return}
  if(view==="contractsDashboard"){h.append(row(card(t("drafts"),el("strong",data.drafts.filter(d=>!d.approved_contract_id).length)),card(t("contracts"),el("strong",data.contracts.length)),card(t("sessions"),el("strong",data.contracts.reduce((n,c)=>n+Number(c.session_count),0)))));h.append(row(button(t("contractsNew"),()=>{fresh();go("contractsNew")},true),button(t("contractsList"),()=>go("contractsList")),button(t("reload"),()=>activate(view))))}
  if(view==="contractsList"){h.append(row(button(t("new"),()=>{fresh();go("contractsNew")},true),button(t("reload"),()=>activate(view))));const ds=card(t("drafts"));for(const d of data.drafts.filter(x=>!x.approved_contract_id)){ds.append(row(el("span",d.payload.name||"—"),el("span",d.payload.sessions?.length??0),button(t("edit"),()=>{draft={id:d.id,revision:Number(d.revision),dirty:false,payload:JSON.parse(JSON.stringify(d.payload))};step=0;selected.clear();go("contractsNew")})))}const cs=card(t("contracts"));for(const c of data.contracts)cs.append(row(el("span",c.contract_number),el("span",c.contract_type),el("span",c.status),el("span",c.contract_value),button(t("details"),()=>loadDetail(c.id))));h.append(ds,cs);detailPanel(h,view)}
  if(view==="contractsTemplates"){
  h.append(row(button(t("contractsNew"),()=>{fresh();go("contractsNew")},true),button(t("reload"),()=>activate(view))));
  const c=card(t("contractsTemplates"));for(const a of admin.templates.filter(x=>!x.archived)){
   const use=button(t("apply"),()=>{fresh();const p=draft.payload;p.name=a.name;p.end_date=core.addDays(p.start_date,a.duration_days-1);p.template_id=a.id;p.template_revision=a.revision;p.sessions=a.sessions.map(x=>({...JSON.parse(JSON.stringify(x)),date:p.start_date,time:"12:00",team_id:"",car_id:"",animals:[]}));changed();go("contractsNew")},true);
   const archive=button(t("archive"),async()=>{if(!window.confirm(t("confirmArchive")))return;const r=await rpc("p10_contract_template_archive",{p_id:a.id,p_revision:a.revision});if(r?.archived!==true)throw Error("P10_ARCHIVE_READBACK");await activate(view)});
   c.append(card(a.name,el("p",t("sessions")+": "+a.sessions.length+" · "+t("version")+": "+a.revision),row(use,archive)));
  }h.append(c)
 }
 if(view==="contractsSessions"){const c=card(t("contractsSessions"),el("p",t("limit")),button(t("reload"),()=>activate(view)));for(const a of admin.sessions)c.append(card(a.contract_number+" · "+t("sessions")+" "+a.ordinal,el("p",String(a.scheduled_date??"—")+" "+String(a.scheduled_time??"—")+" · "+(cat.teams.find(x=>x.id===a.team_id)?.name??"—")),el("p",a.request_status+" · "+String(a.agreed_value)+" SAR"),el("small",t("request")+": "+a.request_id)));h.append(c)}
 if(view==="contractsReports"){const c=admin.counts;h.append(row(card(t("contracts"),el("strong",c.contracts)),card(t("sessions"),el("strong",c.sessions)),card(t("completed"),el("strong",c.completed)),card(t("contracted"),el("strong",c.contracted_value+" SAR"))),el("p",t("receiptHold")))}
 if(["contractsReceipts","contractsRenewals","contractsSettlements"].includes(view)){contractPicker(h);detailPanel(h,view)}
 if(view==="contractsSettings"){h.append(card(t("contractsSettings"),el("p",t("hold")),el("p","Booking gate: "+String(data.booking_ready)),el("p","Financial gate: "+String(data.financial_ready)),el("p","Role: super_admin"),button(t("reload"),()=>activate(view))))}
 if(view==="contractsNew")wizard(h);if(busy)h.querySelectorAll("input,select,button").forEach(x=>x.disabled=true);else if(pendingChange&&["contractsList","contractsReceipts","contractsRenewals","contractsSettlements"].includes(view)){h.querySelectorAll("button,input,select").forEach(x=>x.disabled=true);h.append(button(t("pendingAction"),()=>sendChange(pendingChange),true))}
 }
 function translate(){document.querySelectorAll("[data-p10-nav]").forEach(e=>e.textContent=t(e.dataset.p10Nav));if(keys.has(view)){const title=document.getElementById("pageTitle");if(title)title.textContent=t(view)}}
 async function activate(k){const n=++serial;const oldView=view;view=k;if(oldView!==k&&!pendingChange){detail=null;detailId="";dueRows=null}if(owner!==uid()){reset();owner=uid()}translate();if(!keys.has(k))return;if(!allowed()){render();return}data=cat=admin=null;render();try{const [a,b,c]=await Promise.all([rpc("p10_contract_workspace"),rpc("p10_contract_catalog"),rpc("p10_contract_admin_read")]);if(n!==serial||owner!==uid())return;if(!Array.isArray(a?.drafts)||!Array.isArray(a?.contracts)||!Array.isArray(b?.services))throw Error("P10_READBACK");if(!Array.isArray(c?.templates)||!Array.isArray(c?.sessions)||!c?.counts)throw Error("P10_ADMIN_READBACK");data=a;cat=b;admin=c;render()}catch(e){if(n===serial){const h=root();h.replaceChildren(el("p",e.message),button(t("reload"),()=>activate(k)))}}}
 window.addEventListener("kyum-view-changed",e=>void activate(e.detail?.view??""));window.addEventListener("kyum-permissions-refreshed",()=>{if(owner!==uid()){reset();owner=uid()}if(keys.has(view))render()});
 new MutationObserver(()=>{translate();if(keys.has(view))render()}).observe(document.documentElement,{attributes:true,attributeFilter:["lang","dir"]});translate();const current=window.KYUMNavigation?.current?.();if(keys.has(current))void activate(current);
}
init(ContractCore);
