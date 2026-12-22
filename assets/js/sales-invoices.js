(()=>{
  "use strict";
  let rows=[],listOwner=null,listReadSeq=0,listDirty=false;
  const readOwner=()=>window.CustomerAuth?.getState?.()?.user?.id||window.CustomerAuth?.getState?.()?.profile?.id||((navigator.onLine===false||window.CustomerAuth?.getState?.()?.offline===true)?window.KYUMOfflineSessionStore?.currentUserId?.():null)||null;
  const canRead=()=>Boolean(readOwner()&&(window.PermissionEngine?.can?.("salesInvoices","view")??window.CustomerPermissions?.canAction?.("salesInvoices","view")));
  const listVisible=()=>window.KYUMNavigation?.current?.()==="salesInvoices";
  let returnWorkspace=null,returnOwner=null,returnSeq=0,returnRun=null;
  let editingInvoice=null;
  let editingWorkspace=null;
  let editRemovedAttachmentIds=new Set();
  let manualCatalog={customers:[],services:[],teams:[]};
  const $=id=>document.getElementById(id);
  const esc=v=>String(v??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
  const t=(key,fallback,vars={})=>{const value=window.PetatoeLocalization?.t?.(key,vars);return value&&!/^\[.+\]$/.test(value)?value:fallback};
  const lang=()=>window.PetatoeLocalization?.getLanguage?.()==="en"?"en":"ar";
  const money=v=>new Intl.NumberFormat(lang()==="en"?"en-SA":"ar-SA-u-nu-latn",{style:"currency",currency:"SAR",minimumFractionDigits:2}).format(Number(v||0));
  const wholeMoney=v=>new Intl.NumberFormat(lang()==="en"?"en-SA":"ar-SA-u-nu-latn",{style:"currency",currency:"SAR",minimumFractionDigits:0,maximumFractionDigits:0}).format(Math.round(Number(v||0)));
  const date=v=>v?new Intl.DateTimeFormat(lang()==="en"?"en-GB":"ar-SA-u-ca-gregory-nu-latn",{year:"numeric",month:"2-digit",day:"2-digit"}).format(new Date(v+"T00:00:00")):"—";
  const serviceLabel=item=>window.PetatoeLocalization?.entityText?.("service",item)||item?.name||"";
  const uiMessage=value=>window.PetatoeLocalization?.translateMessage?.(String(value||""))||String(value||"");
  const attachmentName=(file,index)=>{const raw=String(file?.originalName||"").trim();return !raw||raw==="\u0645\u0631\u0641\u0642"?`${t("invoices.attachments.item","Attachment")} ${index+1}`:raw};
  const sourceLabel=value=>value==="historical"?t("invoices.source.historical","تاريخية"):value==="installation"?t("invoices.source.appointment","موعد"):value==="manual"?t("invoices.source.manual","فاتورة يدوية"):t("invoices.source.contract","عقد");
  const paymentLabel=value=>{const v=String(value||"").trim();if(["بطاقة","بطاقة / شبكة","شبكة"].includes(v))return t("appointmentNew.collection.card","بطاقة / شبكة");if(["دفع إلكتروني","الدفع عن طريق الموقع"].includes(v))return t("appointmentNew.collection.website","الدفع عن طريق الموقع");if(["تحويل","تحويل بنكي"].includes(v))return t("appointmentNew.collection.bank","تحويل بنكي");if(v==="نقدي")return t("appointmentNew.collection.cash","نقدي");return v||"—"};
  function status(msg,type=""){const el=$("salesInvoicesStatus");if(!el)return;el.textContent=msg||"";el.classList.toggle("hidden",!msg);el.classList.toggle("error",type==="error")}
  function manualStatus(msg,type=""){const el=$("manualSalesInvoiceStatus");if(!el)return;el.textContent=msg||"";el.classList.toggle("hidden",!msg);el.classList.toggle("error",type==="error")}
  function cacheStatusMessage(kind){const state=window.SalesInvoicesService?.getReadStatus?.(kind);if(state?.source!=="cache")return "";const updatedAt=Number(state?.metadata?.updatedAt||state?.updatedAt||0);if(!updatedAt)return t("shared.cache.local","يتم عرض آخر بيانات محفوظة محليًا.");const minutes=Math.max(0,Math.floor((Date.now()-updatedAt)/60000));if(minutes<1)return t("shared.cache.lessMinute","يتم عرض بيانات محفوظة محليًا — آخر مزامنة منذ أقل من دقيقة.");if(minutes<60)return t("shared.cache.minutes",`يتم عرض بيانات محفوظة محليًا — آخر مزامنة منذ ${minutes} دقيقة.`,{count:minutes});const hours=Math.floor(minutes/60);if(hours<24)return t("shared.cache.hours",`يتم عرض بيانات محفوظة محليًا — آخر مزامنة منذ ${hours} ساعة.`,{count:hours});const days=Math.floor(hours/24);return t("shared.cache.days",`يتم عرض بيانات محفوظة محليًا — آخر مزامنة منذ ${days} يوم.`,{count:days})}
  function onlineRequiredMessage(){return t("payroll.error.onlineRequired","هذه العملية تحتاج اتصالًا بالإنترنت.")}
  function setEditReadOnly(readOnly){const dialog=$("salesInvoiceEditDialog");if(!dialog)return;dialog.querySelectorAll("input,select,textarea").forEach(el=>{el.disabled=Boolean(readOnly)});dialog.querySelectorAll(".sales-invoice-edit-service-remove,[data-edit-attachment-remove]").forEach(el=>{el.disabled=Boolean(readOnly)});if($("addSalesInvoiceEditService"))$("addSalesInvoiceEditService").disabled=Boolean(readOnly);if($("saveSalesInvoiceEdit"))$("saveSalesInvoiceEdit").disabled=Boolean(readOnly)}
  function setManualReadOnly(readOnly){if($("saveManualSalesInvoice"))$("saveManualSalesInvoice").disabled=Boolean(readOnly)}
  function filtered(){const q=($("salesInvoicesSearch")?.value||"").trim().toLowerCase(),source=$("salesInvoicesSourceFilter")?.value||"",st=$("salesInvoicesStatusFilter")?.value||"",from=$("salesInvoicesDateFrom")?.value||"",to=$("salesInvoicesDateTo")?.value||"";return rows.filter(r=>(!q||[r.requestNumber,r.customerName,r.invoiceNumber,r.paymentMethod,r.representativeName,r.referenceInvoice?.requestNumber,r.referenceInvoice?.invoiceNumber].join(" ").toLowerCase().includes(q))&&(!source||r.sourceType===source)&&(!st||r.status===st)&&(!from||r.invoiceDate>=from)&&(!to||r.invoiceDate<=to))}
  function referenceText(r){if(!r?.referenceInvoice)return "—";const x=r.referenceInvoice;return [x.requestNumber||"—",x.invoiceNumber||"—",date(x.invoiceDate)].join(" · ")}
  const currentActor=()=>window.CustomerAuth?.getState?.()?.profile?.id||null;
  const canReviewReturn=()=>Boolean(currentActor()&&window.PermissionEngine?.can?.("daftraCorrection","view")&&window.PermissionEngine?.can?.("daftraCorrection","add")&&window.PermissionEngine?.can?.("daftraCorrection","edit")&&window.PermissionEngine?.can?.("daftraIssueInvoice","add")&&window.PermissionEngine?.can?.("installationCompletion","edit")&&window.PermissionEngine?.can?.("salesInvoices","add")&&window.CustomerPermissions?.canAction?.("salesInvoices","edit")&&window.PermissionEngine?.can?.("daftraIssueInvoice","view")&&window.PermissionEngine?.can?.("installationCompletion","view")&&navigator.onLine!==false);
  const canEditRow=r=>Boolean(r&&r.isWithoutInvoice===true&&!r.readOnly&&!r.isHistorical&&r.sourceType!=="historical"&&r.status!=="ملغاة"&&window.CustomerPermissions?.canAction?.("salesInvoices","edit"));
  const returnUuid=v=>typeof v==="string"&&/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(v);
  const returnCandidate=r=>Boolean(r&&returnUuid(r.id)&&r.isWithoutInvoice===false&&!r.isHistorical&&!r.readOnly&&r.sourceType==="installation"&&r.status==="صادرة"&&r.storedInvoiceNumber);
  function matchReturn(r,workspace){
    if(!returnCandidate(r)||workspace?.code!=="P0914_RETURN_ROWS"||workspace.dispatchAllowed!==false||!Number.isSafeInteger(workspace.revision)||!Array.isArray(workspace.completed))return null;
    const matches=workspace.completed.filter(x=>x.status==="complete"&&x.executionState==="complete"&&x.localInvoiceId===r.id&&x.verifiedNumber===r.storedInvoiceNumber&&returnUuid(x.issueId)&&typeof x.requestNumber==="string"&&["nonstock","review_required"].includes(x.stockReturnState));
    return matches.length===1?matches[0]:null;
  }
  async function readReturnWorkspace(ids,stillCurrent=()=>true){
    const owner=currentActor();if(!canReviewReturn()||!ids.length)return null;
    const completed=[];let revision=null;
    try{
      for(let i=0;i<ids.length;i+=100){
        if(owner!==currentActor()||!canReviewReturn()||!stillCurrent())return null;
        const batch=ids.slice(i,i+100),{data,error}=await window.customerSupabase.rpc("daftra_p0914_return_rows",{p_invoice_ids:batch});
        if(error||owner!==currentActor()||!canReviewReturn()||!stillCurrent()||data?.code!=="P0914_RETURN_ROWS"||data.dispatchAllowed!==false||!Number.isSafeInteger(data.revision)||revision!==null&&revision!==data.revision||!Array.isArray(data.completed)||data.completed.length>batch.length||data.completed.some(r=>!batch.includes(r.localInvoiceId)||!returnUuid(r.issueId)))return null;
        revision=data.revision;completed.push(...data.completed);
      }
      return {code:"P0914_RETURN_ROWS",revision,completed,dispatchAllowed:false};
    }catch(_){return null}
  }
  async function refreshReturnActions(){
    const owner=currentActor(),ids=[...new Set([...filtered(),...rows].filter(returnCandidate).map(r=>r.id))],key=ids.slice().sort().join(",");
    if(canReviewReturn()&&returnRun?.owner===owner&&returnRun.key===key)return returnRun.promise;
    const seq=++returnSeq;returnWorkspace=null;returnOwner=null;render();
    if(!canReviewReturn()||!ids.length)return;
    const current=()=>seq===returnSeq&&owner===currentActor()&&canReviewReturn();
    const run={owner,key,promise:null};returnRun=run;
    run.promise=(async()=>{
      const completed=[];let revision=null;
      // First visible candidates first, then bounded groups; publish each verified group.
      for(let i=0;i<ids.length;){
        const size=i===0?1:3,batches=[];
        for(let j=0;j<size&&i<ids.length;j++,i+=100)batches.push(ids.slice(i,i+100));
        const results=await Promise.all(batches.map(batch=>readReturnWorkspace(batch,current)));
        if(!current())return;
        if(results.some(x=>!x||!Number.isSafeInteger(x.revision)||revision!==null&&x.revision!==revision)||new Set(results.map(x=>x.revision)).size!==1){returnWorkspace=null;returnOwner=null;render();return;}
        revision=results[0].revision;completed.push(...results.flatMap(x=>x.completed));
        returnWorkspace={code:"P0914_RETURN_ROWS",revision,completed:completed.slice(),dispatchAllowed:false};returnOwner=owner;render();
      }
    })();
    try{await run.promise}finally{if(returnRun===run)returnRun=null}
  }
  async function openReturn(r){
    const owner=currentActor(),workspace=await readReturnWorkspace([r.id]),match=matchReturn(r,workspace);
    const unavailable=()=>status(lang()==="en"?"Verified linked return is unavailable. Refresh or use the Daftra invoice workspace.":"تعذّر التحقق من المرتجع المرتبط. حدّث البيانات أو راجع شاشة فواتير دفترة.","error");
    if(!canReviewReturn()||owner!==currentActor()||!match||typeof window.KYUMNavigation?.open!=="function")return unavailable();
    if(window.DaftraInvoiceWorkspace?.beginHandoff?.({issueId:match.issueId,localInvoiceId:r.id,revision:workspace.revision,actor:owner,reviewReturn:true,requestNumber:match.requestNumber,verifiedNumber:match.verifiedNumber})!==true)return unavailable();
    window.KYUMNavigation.open("daftraIssueInvoice",{trustedNavigation:true});
  }
  function render(){
    const list=filtered();
    const active=list.filter(r=>r.status!=="ملغاة");
    const hasHistorical=active.some(r=>r.isHistorical||r.sourceType==="historical");
    $("salesInvoicesCount").textContent=String(active.length);
    $("salesInvoicesAmount").textContent=money(active.reduce((s,r)=>s+Number(r.invoiceAmountInclTax||0),0));
    const costEl=$("salesInvoicesInstallationCost");
    if(costEl){
      costEl.textContent=hasHistorical?"—":money(active.reduce((s,r)=>s+Number(r.installationExpenses||0),0));
      costEl.title=hasHistorical?t("invoices.summary.costUnavailableHistorical","مصاريف المواعيد غير متاحة للفواتير التاريخية."):"";
    }
    const canAdd=Boolean(window.CustomerPermissions?.canAction?.("salesInvoices","add"));
    if($("addManualSalesInvoiceBtn"))$("addManualSalesInvoiceBtn").classList.toggle("hidden",!canAdd);
    const body=$("salesInvoicesTableBody");
    body.innerHTML=list.length?list.map(r=>{
      const historical=Boolean(r.isHistorical||r.sourceType==="historical");
      const requestText=historical?t("invoices.historical.request","بيانات تاريخية"):(r.requestNumber||"—");
      const readOnlyText=t("invoices.historical.readOnly","الفاتورة من البيانات التاريخية المستوردة وهي للعرض فقط.");
      const attachments=historical?`<span class="field-hint" title="${esc(readOnlyText)}">—</span>`:r.attachments?.length?`<button class="secondary-btn compact-btn" type="button" data-sales-invoice-attachments="${esc(r.id)}">${esc(t("invoices.attachments.view","عرض المرفقات"))} (${r.attachments.length})</button>`:`<span class="field-hint">${esc(t("invoices.attachments.none","لا توجد مرفقات"))}</span>`;
      const linkedReturn=canReviewReturn()&&returnOwner===currentActor()&&matchReturn(r,returnWorkspace);
      const edit=linkedReturn?`<button class="secondary-btn compact-btn" type="button" data-sales-invoice-return="${esc(r.id)}">${esc(lang()==="en"?"Return":"مرتجع")}</button>`:canEditRow(r)?`<button class="secondary-btn compact-btn" type="button" data-sales-invoice-edit="${esc(r.id)}">${esc(t("invoices.edit.action","تعديل"))}</button>`:`<span class="field-hint" ${historical?`title="${esc(readOnlyText)}"`:""}>—</span>`;
      return `<tr data-invoice-source="${esc(r.sourceType||"")}"><td data-label="${esc(t("invoices.col.request","رقم الطلب"))}"><strong>${esc(requestText)}</strong></td><td data-label="${esc(t("invoices.col.customer","اسم العميل"))}">${esc(r.customerName)}</td><td data-label="${esc(t("invoices.col.invoice","رقم الفاتورة"))}">${esc(r.invoiceNumber)}${r.status==="ملغاة"?` <span class="field-hint">(${esc(t("invoices.status.cancelled","ملغاة"))})</span>`:""}</td><td data-label="${esc(t("invoices.col.amountInclTax","القيمة شاملة الضريبة"))}">${esc(money(r.invoiceAmountInclTax))}</td><td data-label="${esc(t("appointmentNew.collection.payment","طريقة الدفع"))}">${esc(paymentLabel(r.paymentMethod))}</td><td data-label="${esc(t("invoices.col.date","تاريخ الفاتورة"))}">${esc(date(r.invoiceDate))}</td><td data-label="${esc(t("invoices.col.source","المصدر"))}">${esc(sourceLabel(r.sourceType))}</td><td data-label="${esc(t("invoices.manual.reference","مرجع الفاتورة"))}">${esc(referenceText(r))}</td><td data-label="${esc(t("invoices.attachments.title","المرفقات"))}">${attachments}</td><td data-label="${esc(lang()==="en"?"Actions":"الإجراءات")}">${edit}</td></tr>`;
    }).join(""):`<tr><td colspan="10" class="empty-state">${esc(t("invoices.empty","لا توجد فواتير مطابقة."))}</td></tr>`;
  }
  function syncEditNoInvoice(){const checked=Boolean($("salesInvoiceEditNoInvoice")?.checked),input=$("salesInvoiceEditNumber");if(!input)return;input.disabled=checked;input.required=!checked;if(checked)input.value=""}
  function editPaymentValue(value){const v=String(value||"").trim();if(["بطاقة","بطاقة / شبكة","شبكة"].includes(v))return "بطاقة";if(["تحويل","تحويل بنكي"].includes(v))return "تحويل بنكي";if(["دفع إلكتروني","الدفع عن طريق الموقع","دفع عن طريق الموقع"].includes(v))return "دفع إلكتروني";return v}
  function editServiceOptions(selected=""){const list=editingWorkspace?.serviceCatalog||[];return `<option value="">${esc(t("appointmentNew.services.select","اختر نوع الخدمة"))}</option>`+list.map(x=>`<option value="${esc(x.id)}" ${String(x.id)===String(selected)?"selected":""}>${esc(serviceLabel({id:x.id,name:x.name}))}</option>`).join("")}
  function addEditServiceRow(initial={}){const body=$("salesInvoiceEditServicesBody");if(!body)return;const tr=document.createElement("tr");tr.dataset.requestServiceId=initial.requestServiceId||"";tr.innerHTML=`<td><select class="sales-invoice-edit-service-type">${editServiceOptions(initial.serviceTypeId||"")}</select></td><td><input class="sales-invoice-edit-service-quantity" type="number" min="1" step="1" value="${esc(initial.quantity||1)}"></td><td><input class="sales-invoice-edit-service-price" type="text" inputmode="decimal" value="${esc(Number(initial.unitPrice||0).toFixed(2))}"></td><td><strong class="sales-invoice-edit-service-total">${esc(money(0))}</strong></td><td><button type="button" class="danger-btn sales-invoice-edit-service-remove">${esc(t("appointmentNew.services.remove","حذف"))}</button></td>`;body.appendChild(tr);const select=tr.querySelector(".sales-invoice-edit-service-type");if(initial.serviceTypeId)select.value=initial.serviceTypeId;calculateEditServices()}
  function editServices(){return [...document.querySelectorAll("#salesInvoiceEditServicesBody tr")].map(tr=>({requestServiceId:tr.dataset.requestServiceId||null,serviceTypeId:tr.querySelector(".sales-invoice-edit-service-type")?.value||"",quantity:Number(tr.querySelector(".sales-invoice-edit-service-quantity")?.value||0),unitPrice:Number(tr.querySelector(".sales-invoice-edit-service-price")?.value||0)}))}
  function calculateEditServices(){let subtotal=0;document.querySelectorAll("#salesInvoiceEditServicesBody tr").forEach(tr=>{const q=Math.max(0,Number(tr.querySelector(".sales-invoice-edit-service-quantity")?.value||0)),p=Math.max(0,Number(tr.querySelector(".sales-invoice-edit-service-price")?.value||0)),line=q*p;subtotal+=line;const out=tr.querySelector(".sales-invoice-edit-service-total");if(out)out.textContent=money(line)});const tax=Math.round(subtotal*.15*100)/100,gross=Math.round((subtotal+tax)*100)/100,type=$("salesInvoiceEditDiscountType")?.value==="percentage"?"percentage":"amount",requested=Math.max(0,Number($("salesInvoiceEditDiscount")?.value||0)),discountValue=type==="percentage"?Math.min(requested,100):requested,discount=Math.min(type==="percentage"?Math.round(gross*discountValue/100*100)/100:discountValue,gross),final=Math.round(Math.max(gross-discount,0)*100)/100;if($("salesInvoiceEditSubtotal"))$("salesInvoiceEditSubtotal").textContent=money(subtotal);if($("salesInvoiceEditTaxAmount"))$("salesInvoiceEditTaxAmount").textContent=money(tax);if($("salesInvoiceEditDiscountTotal"))$("salesInvoiceEditDiscountTotal").textContent=money(discount);if($("salesInvoiceEditGrandTotal"))$("salesInvoiceEditGrandTotal").textContent=money(final);const input=$("salesInvoiceEditDiscount");if(input){input.max=type==="percentage"?"100":String(gross.toFixed(2));if(type==="percentage"&&requested>100)input.value="100";if(type==="amount"&&requested>gross)input.value=gross.toFixed(2)}const label=$("salesInvoiceEditDiscountLabel");if(label)label.textContent=type==="percentage"?t("appointmentNew.discount.percentageLabel","نسبة الخصم (%)"):t("appointmentNew.discount.amountLabel","قيمة الخصم (SAR)");return {subtotal,tax,gross,discountType:type,discountValue,discount,final}}
  function renderEditAttachments(){const box=$("salesInvoiceEditExistingAttachments"),files=editingWorkspace?.attachments||[];if(!box)return;box.innerHTML=files.length?files.map(f=>`<label class="sales-invoice-edit-attachment-row"><span><strong>${esc(attachmentName(f,0))}</strong><small>${esc(t("invoices.attachments.collection","مرفق التحصيل"))}</small></span><span class="sales-invoice-edit-attachment-remove"><input type="checkbox" data-edit-attachment-remove="${esc(f.id)}"><span>${esc(t("invoices.edit.removeAttachment","حذف المرفق"))}</span></span></label>`).join(""):`<p class="field-hint">${esc(t("invoices.attachments.none","لا توجد مرفقات"))}</p>`}
  async function openEdit(r){
    if(!canEditRow(r))return;
    editingInvoice=r;editingWorkspace=null;editRemovedAttachmentIds=new Set();
    $("salesInvoiceEditRequestLabel").textContent=`${r.requestNumber} — ${r.customerName}`;
    $("salesInvoiceEditNumber").value=r.isWithoutInvoice?"":r.storedInvoiceNumber;$("salesInvoiceEditDate").value=r.invoiceDate||"";$("salesInvoiceEditNoInvoice").checked=Boolean(r.isWithoutInvoice);$("salesInvoiceEditCollectionNotes").value="";$("salesInvoiceEditCollectedAmount").value="";$("salesInvoiceEditDiscountType").value="amount";$("salesInvoiceEditDiscount").value="0";$("salesInvoiceEditServicesBody").innerHTML="";$("salesInvoiceEditExistingAttachments").innerHTML="";$("salesInvoiceEditNewAttachments").value="";
    syncEditNoInvoice();setEditReadOnly(true);
    const dialog=$("salesInvoiceEditDialog"),statusEl=$("salesInvoiceEditStatus");statusEl.textContent=t("invoices.edit.loading","جاري تحميل كافة بيانات الفاتورة...");statusEl.classList.remove("hidden","error");dialog?.showModal();
    try{
      editingWorkspace=await window.SalesInvoicesService.editWorkspace(r.id,{force:navigator.onLine!==false});
      window.PetatoeLocalization?.registerEntityCatalog?.({services:(editingWorkspace.serviceCatalog||[]).map(x=>({id:x.id,name:x.name}))});
      const full=editingWorkspace.sourceType==="installation"||editingWorkspace.sourceType==="manual";
      $("salesInvoiceEditPaymentMethod").disabled=!full;$("salesInvoiceEditPaymentMethod").required=full;$("salesInvoiceEditPaymentMethod").value=editPaymentValue(editingWorkspace.collection?.paymentMethod||r.paymentMethod||"");$("salesInvoiceEditCollectedAmount").value=money(editingWorkspace.collection?.amountCollected||r.invoiceAmountInclTax||0);$("salesInvoiceEditCollectionNotes").value=editingWorkspace.collection?.notes||"";$("salesInvoiceEditDiscountType").value=editingWorkspace.discount?.type==="percentage"?"percentage":"amount";$("salesInvoiceEditDiscount").value=Number(editingWorkspace.discount?.value||0).toFixed(2);
      document.querySelector(".sales-invoice-edit-services-wrap")?.closest(".sales-invoice-edit-section")?.classList.toggle("hidden",!full);$("salesInvoiceEditAttachmentsSection")?.classList.toggle("hidden",editingWorkspace.sourceType!=="installation");
      if(full){(editingWorkspace.services||[]).forEach(addEditServiceRow);if(!$("salesInvoiceEditServicesBody").children.length)addEditServiceRow();renderEditAttachments();calculateEditServices()}
      const cached=window.SalesInvoicesService?.getReadStatus?.("editWorkspace")?.source==="cache";
      setEditReadOnly(cached);
      if(!cached){syncEditNoInvoice();$("salesInvoiceEditPaymentMethod").disabled=!full;statusEl.textContent="";statusEl.classList.add("hidden")}
      else{statusEl.textContent=`${cacheStatusMessage("editWorkspace")} ${onlineRequiredMessage()}`.trim();statusEl.classList.remove("hidden","error")}
    }catch(err){statusEl.textContent=uiMessage(err?.message);statusEl.classList.remove("hidden");statusEl.classList.add("error")}
  }
  function isImageAttachment(file){const mime=String(file?.mimeType||"").toLowerCase(),name=String(file?.originalName||file?.storagePath||"").toLowerCase();return mime.startsWith("image/")||/\.(?:jpe?g|png|webp|gif|bmp|avif)(?:$|\?)/i.test(name)}
  function attachmentCard(file,index){const kind=file.fileKind==="collection"?t("invoices.attachments.collection","مرفق التحصيل"):t("invoices.attachments.execution","مرفق التنفيذ"),name=attachmentName(file,index);return `<article class="sales-invoice-attachment-item" data-sales-invoice-preview-card="${index}"><div class="sales-invoice-attachment-preview ${isImageAttachment(file)?"is-image":"is-file"}" data-sales-invoice-preview="${index}"><div class="sales-invoice-attachment-preview-loading">${esc(t("invoices.attachments.loadingPreview","جاري تحميل المعاينة..."))}</div></div><div class="sales-invoice-attachment-meta"><div><strong>${esc(kind)}</strong><small>${esc(name)}</small></div><button class="secondary-btn compact-btn" type="button" data-open-execution-file="${esc(file.storagePath)}">${esc(t("invoices.attachments.open","فتح"))}</button></div></article>`}
  async function hydrateAttachmentPreviews(files){if(navigator.onLine===false){files.forEach((file,index)=>{const preview=document.querySelector(`[data-sales-invoice-preview="${index}"]`);if(!preview)return;const fallback=document.createElement("div");fallback.className="sales-invoice-attachment-file-preview";fallback.textContent=t("invoices.attachments.previewUnavailable","المعاينة المباشرة غير متاحة دون اتصال.");preview.replaceChildren(fallback)});return}await Promise.allSettled(files.map(async(file,index)=>{const preview=document.querySelector(`[data-sales-invoice-preview="${index}"]`);if(!preview)return;try{const url=await window.InstallationsServiceSafe.signedFileUrl(file.storagePath);if(isImageAttachment(file)){const img=document.createElement("img");img.src=url;img.alt=file.originalName||`${t("invoices.attachments.item","مرفق")} ${index+1}`;img.loading="lazy";img.decoding="async";preview.replaceChildren(img)}else{const fallback=document.createElement("div");fallback.className="sales-invoice-attachment-file-preview";fallback.textContent=t("invoices.attachments.previewUnavailable","المعاينة المباشرة غير متاحة لهذا النوع من الملفات.");preview.replaceChildren(fallback)}}catch(err){const failed=document.createElement("div");failed.className="sales-invoice-attachment-preview-error";failed.textContent=t("invoices.attachments.previewError","تعذر تحميل معاينة المرفق.");preview.replaceChildren(failed)}}))}
  function clearSalesInvoiceAttachmentDialogScope(){$("appointmentAttachmentsDialog")?.classList.remove("sales-invoice-attachments-preview-dialog")}
  function openAttachments(r){const box=$("appointmentAttachmentsList"),dialog=$("appointmentAttachmentsDialog"),files=Array.isArray(r.attachments)?r.attachments:[];$("appointmentAttachmentsTitle").textContent=t("invoices.attachments.title","المرفقات");$("appointmentAttachmentsSubtitle").textContent=`${r.requestNumber} — ${r.customerName}`;dialog?.classList.add("sales-invoice-attachments-preview-dialog");box.innerHTML=files.length?files.map(attachmentCard).join(""):`<p class="empty-state">${esc(t("invoices.attachments.none","لا توجد مرفقات"))}</p>`;dialog?.showModal();if(files.length)hydrateAttachmentPreviews(files)}
  function resetList(){++listReadSeq;++returnSeq;rows=[];listOwner=null;returnWorkspace=null;returnOwner=null;returnRun=null;render();}
  async function load(force=false){
    const who=readOwner();
    if(!canRead()){resetList();return;}
    if(listOwner!==who)resetList();
    const seq=++listReadSeq,requiredFresh=Boolean(force||listDirty||navigator.onLine!==false);
    const current=()=>seq===listReadSeq&&who===readOwner()&&canRead();
    status(t("invoices.loading","جاري تحميل الفواتير..."));
    try{
      const next=await window.SalesInvoicesService.list({force:requiredFresh});
      if(!current())return;
      rows=next;listOwner=who;listDirty=window.SalesInvoicesService.getReadStatus("list")?.source==="cache";
      void refreshReturnActions();status(cacheStatusMessage("list")||"");
    }catch(e){if(current())status(uiMessage(e?.message),"error");}
  }
  async function financialChanged(event){
    const who=readOwner();
    if(!who||event.detail?.actorId!==who)return;
    listDirty=true;resetList();
    await window.SalesInvoicesService.invalidateCache();
    if(who===readOwner()&&canRead()&&listVisible())void load(true);
  }

  function manualCustomerMatches(){const q=($("manualSalesInvoiceCustomerSearch")?.value||"").trim().toLocaleLowerCase();if(!q)return manualCatalog.customers.slice(0,30);return manualCatalog.customers.filter(c=>[c.customer_name,c.customer_number,c.phone].join(" ").toLocaleLowerCase().includes(q)).slice(0,30)}
  function renderManualCustomerResults(){const box=$("manualSalesInvoiceCustomerResults");if(!box)return;const list=manualCustomerMatches();box.innerHTML=list.length?list.map(c=>`<button type="button" role="option" data-manual-customer-id="${esc(c.id)}"><strong>${esc(c.customer_name||"—")}</strong><small>${esc([c.customer_number,c.phone].filter(Boolean).join(" · "))}</small></button>`).join(""):`<div class="empty-state">${esc(t("invoices.manual.customerNone","لا توجد نتائج مطابقة."))}</div>`;box.classList.remove("hidden")}
  function selectManualCustomer(id){const c=manualCatalog.customers.find(x=>String(x.id)===String(id));if(!c)return;$("manualSalesInvoiceCustomerId").value=c.id;$("manualSalesInvoiceCustomerSearch").value=[c.customer_name,c.customer_number].filter(Boolean).join(" — ");$("manualSalesInvoiceCustomerResults").classList.add("hidden");syncManualReferenceOptions()}
  function sameMonth(a,b){return Boolean(a&&b&&String(a).slice(0,7)===String(b).slice(0,7))}
  function syncManualReferenceOptions(){const select=$("manualSalesInvoiceReference");if(!select)return;const customerId=$("manualSalesInvoiceCustomerId")?.value||"",invoiceDate=$("manualSalesInvoiceDate")?.value||"",current=select.value;const refs=rows.filter(r=>r.sourceType==="installation"&&r.status==="صادرة"&&String(r.customerId)===String(customerId)&&sameMonth(r.invoiceDate,invoiceDate));select.innerHTML=`<option value="">${esc(t("invoices.manual.referenceNone","بدون مرجع"))}</option>`+refs.map(r=>`<option value="${esc(r.id)}">${esc([r.requestNumber,r.invoiceNumber,date(r.invoiceDate)].join(" · "))}</option>`).join("");select.value=refs.some(r=>String(r.id)===String(current))?current:"";const hint=$("manualSalesInvoiceReferenceHint");if(hint&&customerId&&invoiceDate&&!refs.length)hint.textContent=t("invoices.manual.referenceEmpty","لا توجد مواعيد لهذا العميل محولة إلى فاتورة في الشهر المحدد.");else if(hint)hint.textContent=t("invoices.manual.referenceHint","يعرض فقط مواعيد نفس العميل المحولة إلى فاتورة داخل نفس شهر تاريخ الفاتورة اليدوية.");syncManualTeam()}
  function syncManualTeam(){
    const field=$("manualSalesInvoiceTeamField"),select=$("manualSalesInvoiceTeam");if(!field||!select)return;
    const needsTeam=!$("manualSalesInvoiceReference")?.value;
    field.classList.toggle("hidden",!needsTeam);select.disabled=!needsTeam;select.required=needsTeam;
    if(!needsTeam){select.value="";return}
    const selected=select.value;
    select.innerHTML=`<option value="">${esc(t("invoices.manual.teamChoose","اختر الفرقة"))}</option>`+(manualCatalog.teams||[]).map(x=>`<option value="${esc(x.id)}">${esc(x.name||"")}</option>`).join("");
    select.value=(manualCatalog.teams||[]).some(x=>String(x.id)===selected)?selected:"";
    const unavailable=!Array.isArray(manualCatalog.teams)||manualCatalog.teams.length===0;
    select.disabled=unavailable;
    select.title=unavailable?t("invoices.manual.teamEmpty","لا توجد فرق نشطة متاحة. راجع صلاحية إضافة الفاتورة أو بيانات الفرق."):"";
    if(unavailable)manualStatus(t("invoices.manual.teamEmpty","لا توجد فرق نشطة متاحة. راجع صلاحية إضافة الفاتورة أو بيانات الفرق."),"error");
  }
  function manualServiceOptions(selected=""){return `<option value="">${esc(t("appointmentNew.services.select","اختر نوع الخدمة"))}</option>`+manualCatalog.services.map(s=>`<option value="${esc(s.id)}" ${String(s.id)===String(selected)?"selected":""}>${esc(serviceLabel(s))}</option>`).join("")}
  function addManualServiceRow(initial={}){const body=$("manualSalesInvoiceServicesBody");if(!body)return;const tr=document.createElement("tr");tr.innerHTML=`<td><select class="manual-invoice-service-type">${manualServiceOptions(initial.serviceTypeId||"")}</select></td><td><input class="manual-invoice-service-quantity" type="number" min="1" step="1" value="${esc(initial.quantity||1)}"></td><td><input class="manual-invoice-service-price" type="text" inputmode="decimal" value="${esc(Number(initial.unitPrice||0).toFixed(2))}"></td><td><strong class="manual-invoice-service-total">${esc(money(0))}</strong></td><td><button type="button" class="danger-btn manual-invoice-service-remove">${esc(t("appointmentNew.services.remove","حذف"))}</button></td>`;body.appendChild(tr);const select=tr.querySelector(".manual-invoice-service-type");if(initial.serviceTypeId)select.value=initial.serviceTypeId;syncManualServicePrice(tr,Boolean(initial.keepPrice));calculateManualTotals()}
  function syncManualServicePrice(tr,keepCurrent=false){const select=tr.querySelector(".manual-invoice-service-type"),price=tr.querySelector(".manual-invoice-service-price"),item=manualCatalog.services.find(x=>String(x.id)===String(select?.value||""));if(item&&!keepCurrent)price.value=Number(item.default_price||0).toFixed(2)}
  function manualServices(){return [...document.querySelectorAll("#manualSalesInvoiceServicesBody tr")].map(tr=>({serviceTypeId:tr.querySelector(".manual-invoice-service-type")?.value||"",quantity:Number(tr.querySelector(".manual-invoice-service-quantity")?.value||0),unitPrice:Number(tr.querySelector(".manual-invoice-service-price")?.value||0)}))}
  function calculateManualTotals(){const services=manualServices(),quantity=services.reduce((s,x)=>s+(Number.isFinite(x.quantity)?x.quantity:0),0),subtotal=services.reduce((s,x)=>s+Math.max(0,x.quantity||0)*Math.max(0,x.unitPrice||0),0),tax=Math.round(subtotal*.15*100)/100,gross=Math.round((subtotal+tax)*100)/100,type=$("manualSalesInvoiceDiscountType")?.value==="percentage"?"percentage":"amount",requested=Math.max(0,Number($("manualSalesInvoiceDiscount")?.value||0)),discountValue=type==="percentage"?Math.min(requested,100):requested,discount=Math.min(type==="percentage"?Math.round(gross*discountValue/100*100)/100:discountValue,gross),final=Math.round(Math.max(gross-discount,0)*100)/100;document.querySelectorAll("#manualSalesInvoiceServicesBody tr").forEach(tr=>{const q=Math.max(0,Number(tr.querySelector(".manual-invoice-service-quantity")?.value||0)),p=Math.max(0,Number(tr.querySelector(".manual-invoice-service-price")?.value||0));tr.querySelector(".manual-invoice-service-total").textContent=money(q*p)});$("manualSalesInvoiceTotalQuantity").textContent=String(quantity);$("manualSalesInvoiceSubtotal").textContent=money(subtotal);$("manualSalesInvoiceTaxAmount").textContent=money(tax);$("manualSalesInvoiceDiscountTotal").textContent=money(discount);$("manualSalesInvoiceGrandTotal").textContent=money(final);const input=$("manualSalesInvoiceDiscount");if(input){input.max=type==="percentage"?"100":String(gross.toFixed(2));if(type==="percentage"&&requested>100)input.value="100";if(type==="amount"&&requested>gross)input.value=gross.toFixed(2)}const label=$("manualSalesInvoiceDiscountLabel");if(label)label.textContent=type==="percentage"?t("appointmentNew.discount.percentageLabel","نسبة الخصم (%)"):t("appointmentNew.discount.amountLabel","قيمة الخصم (SAR)");return {discountType:type,discountValue,discount,final}}
  function syncManualNoInvoice(){const withoutInvoice=Boolean($("manualSalesInvoiceNoInvoice")?.checked),number=$("manualSalesInvoiceNumber"),requiredMark=$("manualSalesInvoiceNumberRequiredMark"),wrap=number?.closest(".manual-sales-invoice-number-field");if(number){number.disabled=withoutInvoice;if(withoutInvoice)number.value="";}if(requiredMark)requiredMark.classList.toggle("hidden",withoutInvoice);wrap?.classList.toggle("is-without-invoice",withoutInvoice)}
  async function openManualInvoice(){manualStatus("");manualStatus(t("invoices.manual.catalogLoading","جاري تحميل العملاء والخدمات..."));manualCatalog=await window.SalesInvoicesService.manualCatalog({force:navigator.onLine!==false});window.PetatoeLocalization?.registerEntityCatalog?.({services:manualCatalog.services});const cached=window.SalesInvoicesService?.getReadStatus?.("manualCatalog")?.source==="cache";manualStatus(cached?`${cacheStatusMessage("manualCatalog")} ${onlineRequiredMessage()}`.trim():"");const now=new Date(),today=`${now.getFullYear()}-${String(now.getMonth()+1).padStart(2,"0")}-${String(now.getDate()).padStart(2,"0")}`;$("manualSalesInvoiceForm")?.reset();$("manualSalesInvoiceCustomerId").value="";$("manualSalesInvoiceDate").value=today;$("manualSalesInvoiceServicesBody").innerHTML="";syncManualNoInvoice();addManualServiceRow();syncManualReferenceOptions();calculateManualTotals();setManualReadOnly(cached);window.PetatoeLocalization?.applyStatic?.($("manualSalesInvoiceDialog"));$("manualSalesInvoiceDialog")?.showModal()}
  function closeManualInvoice(){$("manualSalesInvoiceDialog")?.close();$("manualSalesInvoiceCustomerResults")?.classList.add("hidden")}

  document.addEventListener("DOMContentLoaded",()=>{
    window.addEventListener("kyum-view-changed",e=>{if(e.detail?.view==="salesInvoices")load()});
    window.addEventListener("sales-invoices-data-updated",e=>{
      const d=e.detail,who=readOwner();
      if(!listVisible()||!canRead()||d?.kind!=="list"||d.namespace!=="user:"+who||!Array.isArray(d.data)||!window.SalesInvoicesService.acceptsUpdate(d))return;
      rows=d.data;listOwner=who;listDirty=false;void refreshReturnActions();if(navigator.onLine!==false)status("");
    });
    for(const event of ["petatoe-sales-financial-changed","petatoe-refund-released"])window.addEventListener(event,e=>{void financialChanged(e);});
    for(const event of ["customer-auth-ready","kyum-navigation-permissions-applied"])window.addEventListener(event,()=>{
      if(event==="kyum-navigation-permissions-applied"||listOwner!==readOwner()||!canRead()){resetList();$("salesInvoiceEditDialog")?.close();$("manualSalesInvoiceDialog")?.close();}
      if(canRead()&&listVisible())void load(true);
    });
    window.addEventListener("petatoe-language-changed",()=>{window.PetatoeLocalization?.applyStatic?.(document);render();if($("manualSalesInvoiceDialog")?.open){renderManualCustomerResults();syncManualReferenceOptions();calculateManualTotals()}if($("salesInvoiceEditDialog")?.open&&editingWorkspace){renderEditAttachments();calculateEditServices()}});
    $("refreshSalesInvoicesBtn")?.addEventListener("click",()=>load(true));
    ["salesInvoicesSearch","salesInvoicesSourceFilter","salesInvoicesStatusFilter","salesInvoicesDateFrom","salesInvoicesDateTo"].forEach(id=>$(id)?.addEventListener(id.includes("Search")?"input":"change",render));
    $("resetSalesInvoicesFilters")?.addEventListener("click",()=>{$("salesInvoicesSearch").value="";$("salesInvoicesSourceFilter").value="";$("salesInvoicesStatusFilter").value="صادرة";$("salesInvoicesDateFrom").value="";$("salesInvoicesDateTo").value="";render()});
    $("salesInvoicesTableBody")?.addEventListener("click",e=>{const ret=e.target.closest("[data-sales-invoice-return]");if(ret){if(!e.isTrusted)return;const r=rows.find(x=>x.id===ret.dataset.salesInvoiceReturn);if(r)void openReturn(r);return}const edit=e.target.closest("[data-sales-invoice-edit]");if(edit){const r=rows.find(x=>x.id===edit.dataset.salesInvoiceEdit);if(r?.readOnly||r?.isHistorical||r?.sourceType==="historical"){status(t("invoices.historical.readOnly","الفاتورة من البيانات التاريخية المستوردة وهي للعرض فقط."));return}if(canEditRow(r))openEdit(r).catch(err=>status(uiMessage(err?.message),"error"));return}const att=e.target.closest("[data-sales-invoice-attachments]");if(att){const r=rows.find(x=>x.id===att.dataset.salesInvoiceAttachments);if(r?.isHistorical||r?.sourceType==="historical"){status(t("invoices.historical.readOnly","الفاتورة من البيانات التاريخية المستوردة وهي للعرض فقط."));return}if(r)openAttachments(r)}});
    $("salesInvoiceEditNoInvoice")?.addEventListener("change",syncEditNoInvoice);
    $("addSalesInvoiceEditService")?.addEventListener("click",()=>addEditServiceRow());
    $("salesInvoiceEditServicesBody")?.addEventListener("input",calculateEditServices);
    $("salesInvoiceEditDiscountType")?.addEventListener("change",calculateEditServices);
    $("salesInvoiceEditDiscount")?.addEventListener("input",calculateEditServices);
    $("salesInvoiceEditServicesBody")?.addEventListener("change",e=>{const tr=e.target.closest("tr");if(!tr)return;if(e.target.matches(".sales-invoice-edit-service-type")&&!tr.dataset.requestServiceId){const item=(editingWorkspace?.serviceCatalog||[]).find(x=>String(x.id)===String(e.target.value));if(item)tr.querySelector(".sales-invoice-edit-service-price").value=Number(item.defaultPrice||0).toFixed(2)}calculateEditServices()});
    $("salesInvoiceEditServicesBody")?.addEventListener("click",e=>{const b=e.target.closest(".sales-invoice-edit-service-remove");if(!b)return;b.closest("tr")?.remove();if(!$("salesInvoiceEditServicesBody").children.length)addEditServiceRow();calculateEditServices()});
    $("salesInvoiceEditExistingAttachments")?.addEventListener("change",e=>{const input=e.target.closest("[data-edit-attachment-remove]");if(!input)return;if(input.checked)editRemovedAttachmentIds.add(input.dataset.editAttachmentRemove);else editRemovedAttachmentIds.delete(input.dataset.editAttachmentRemove)});
    $("closeSalesInvoiceEditDialog")?.addEventListener("click",()=>$("salesInvoiceEditDialog")?.close());
    $("cancelSalesInvoiceEdit")?.addEventListener("click",()=>$("salesInvoiceEditDialog")?.close());
    $("salesInvoiceEditForm")?.addEventListener("submit",async e=>{e.preventDefault();if(!canEditRow(editingInvoice))return;const btn=$("saveSalesInvoiceEdit");btn.disabled=true;try{let attachmentCleanupPending=false;const withoutInvoice=Boolean($("salesInvoiceEditNoInvoice").checked),invoiceNumber=$("salesInvoiceEditNumber").value.trim(),invoiceDate=$("salesInvoiceEditDate").value,paymentMethod=$("salesInvoiceEditPaymentMethod")?.value||"",full=editingWorkspace&&(editingWorkspace.sourceType==="installation"||editingWorkspace.sourceType==="manual");if(!withoutInvoice&&!invoiceNumber)throw new Error(t("invoices.edit.numberValidation","رقم الفاتورة مطلوب أو اختر بدون فاتورة."));if(full&&!paymentMethod)throw new Error(t("invoices.manual.paymentValidation","اختر طريقة الدفع."));if(full){const services=editServices(),totals=calculateEditServices();if(!services.length||services.some(x=>!x.serviceTypeId||!Number.isInteger(x.quantity)||x.quantity<1||!Number.isFinite(x.unitPrice)||x.unitPrice<0))throw new Error(t("invoices.manual.servicesValidation","راجع نوع الخدمة والعدد والسعر في جميع الخدمات."));const files=[...($("salesInvoiceEditNewAttachments")?.files||[])];if(files.length>6)throw new Error(t("invoices.edit.maxAttachments","الحد الأقصى 6 مرفقات جديدة في كل عملية تعديل."));const statusEl=$("salesInvoiceEditStatus");statusEl.textContent=t("invoices.edit.savingFull","جاري حفظ الفاتورة ومزامنة بيانات الطلب...");statusEl.classList.remove("hidden","error");const result=await window.SalesInvoicesService.updateFullInvoice({id:editingInvoice.id,invoiceNumber,invoiceDate,withoutInvoice,paymentMethod,sourceType:editingWorkspace.sourceType,requestId:editingWorkspace.requestId,visitId:editingWorkspace.visitId,services,discountType:totals.discountType,discountValue:totals.discountValue,collectionNotes:$("salesInvoiceEditCollectionNotes").value,newAttachments:files,removedAttachmentIds:[...editRemovedAttachmentIds]});attachmentCleanupPending=result?.attachmentCleanupPending===true;}else await window.SalesInvoicesService.updateInvoice({id:editingInvoice.id,invoiceNumber,invoiceDate,withoutInvoice,paymentMethod,sourceType:editingInvoice.sourceType});$("salesInvoiceEditDialog").close();await load();if(attachmentCleanupPending)status(t("invoices.attachmentCleanupPending","تم حفظ الفاتورة. بعض الصور التي أزلت ربطها ما زالت في التخزين؛ تظهر في إدارة المرفقات للأرشفة والمسح."));}catch(err){const el=$("salesInvoiceEditStatus");el.textContent=uiMessage(err?.message);el.classList.remove("hidden");el.classList.add("error")}finally{btn.disabled=false}});
    $("closeAppointmentAttachmentsDialog")?.addEventListener("click",()=>$("appointmentAttachmentsDialog")?.close());
    $("appointmentAttachmentsDialog")?.addEventListener("close",clearSalesInvoiceAttachmentDialogScope);
    $("appointmentAttachmentsList")?.addEventListener("click",async e=>{const b=e.target.closest("[data-open-execution-file]");if(!b)return;if(navigator.onLine===false){status(onlineRequiredMessage(),"error");return}b.disabled=true;try{const url=await window.InstallationsServiceSafe.signedFileUrl(b.dataset.openExecutionFile);window.open(url,"_blank","noopener,noreferrer")}catch(err){status(uiMessage(err?.message),"error")}finally{b.disabled=false}});

    $("addManualSalesInvoiceBtn")?.addEventListener("click",async()=>{try{await openManualInvoice()}catch(err){status(uiMessage(err?.message),"error")}});
    $("closeManualSalesInvoiceDialog")?.addEventListener("click",closeManualInvoice);
    $("cancelManualSalesInvoice")?.addEventListener("click",closeManualInvoice);
    $("manualSalesInvoiceCustomerSearch")?.addEventListener("input",()=>{$("manualSalesInvoiceCustomerId").value="";renderManualCustomerResults();syncManualReferenceOptions()});
    $("manualSalesInvoiceCustomerSearch")?.addEventListener("focus",renderManualCustomerResults);
    $("manualSalesInvoiceCustomerResults")?.addEventListener("click",e=>{const b=e.target.closest("[data-manual-customer-id]");if(b)selectManualCustomer(b.dataset.manualCustomerId)});
    $("manualSalesInvoiceDate")?.addEventListener("change",syncManualReferenceOptions);
    $("manualSalesInvoiceReference")?.addEventListener("change",syncManualTeam);
    $("manualSalesInvoiceNoInvoice")?.addEventListener("change",syncManualNoInvoice);
    $("addManualSalesInvoiceService")?.addEventListener("click",()=>addManualServiceRow());
    $("manualSalesInvoiceServicesBody")?.addEventListener("change",e=>{const tr=e.target.closest("tr");if(!tr)return;if(e.target.matches(".manual-invoice-service-type"))syncManualServicePrice(tr,false);calculateManualTotals()});
    $("manualSalesInvoiceServicesBody")?.addEventListener("input",calculateManualTotals);
    $("manualSalesInvoiceServicesBody")?.addEventListener("click",e=>{const b=e.target.closest(".manual-invoice-service-remove");if(!b)return;b.closest("tr")?.remove();if(!$("manualSalesInvoiceServicesBody").children.length)addManualServiceRow();calculateManualTotals()});
    $("manualSalesInvoiceDiscountType")?.addEventListener("change",calculateManualTotals);
    $("manualSalesInvoiceDiscount")?.addEventListener("input",calculateManualTotals);
    $("manualSalesInvoiceForm")?.addEventListener("submit",async e=>{e.preventDefault();const btn=$("saveManualSalesInvoice");btn.disabled=true;try{const customerId=$("manualSalesInvoiceCustomerId").value,withoutInvoice=Boolean($("manualSalesInvoiceNoInvoice")?.checked),invoiceNumber=$("manualSalesInvoiceNumber").value.trim(),invoiceDate=$("manualSalesInvoiceDate").value,paymentMethod=$("manualSalesInvoicePaymentMethod").value,referenceInvoiceId=$("manualSalesInvoiceReference").value,teamId=referenceInvoiceId?null:$("manualSalesInvoiceTeam")?.value,services=manualServices(),totals=calculateManualTotals();if(!customerId)throw new Error(t("invoices.manual.customerValidation","اختر العميل من نتائج البحث."));if(!withoutInvoice&&!invoiceNumber)throw new Error(t("invoices.manual.numberValidation","رقم الفاتورة مطلوب أو اختر بدون فاتورة."));if(!invoiceDate)throw new Error(t("invoices.manual.dateValidation","تاريخ الفاتورة مطلوب."));if(!paymentMethod)throw new Error(t("invoices.manual.paymentValidation","اختر طريقة الدفع."));if(!referenceInvoiceId&&!teamId)throw new Error(t("invoices.manual.teamValidation","اختر الفرقة للفاتورة بدون مرجع."));if(!services.length||services.some(x=>!x.serviceTypeId||!Number.isInteger(x.quantity)||x.quantity<1||!Number.isFinite(x.unitPrice)||x.unitPrice<0))throw new Error(t("invoices.manual.servicesValidation","راجع نوع الخدمة والعدد والسعر في جميع الخدمات."));manualStatus(t("invoices.manual.saving","جاري حفظ الفاتورة..."));await window.SalesInvoicesService.createManual({customerId,invoiceNumber,withoutInvoice,invoiceDate,paymentMethod,referenceInvoiceId,teamId,services,discountType:totals.discountType,discountValue:totals.discountValue,notes:$("manualSalesInvoiceNotes").value});closeManualInvoice();await load();status(t("invoices.manual.saved","تم إنشاء الفاتورة اليدوية بنجاح."))}catch(err){manualStatus(uiMessage(err?.message),"error")}finally{btn.disabled=false}});
    document.addEventListener("click",e=>{if(!e.target.closest("#manualSalesInvoiceCustomerSearch")&&!e.target.closest("#manualSalesInvoiceCustomerResults"))$("manualSalesInvoiceCustomerResults")?.classList.add("hidden")});
  });
})();
