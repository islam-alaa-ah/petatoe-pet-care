(()=>{
  "use strict";
  let rows=[];
  let current=null;
  let mode="installation";
  let quantityCurrent=null;
  let quantityDetail=null;
  let quantityOptions={serviceTypes:[]};
  let quantityWorkspaceDirty=false;
  let quantityCollectionRecoveryState=null;
  let p09ReviewSerial=0,p09ReviewBusy=false,p09PilotReview=null,p09PilotBusy=false;
  const $=id=>document.getElementById(id);
  const t=(key,fallback,vars={})=>{const value=window.PetatoeLocalization?.t?.(key,vars);return value&&!/^\[.+\]$/.test(value)?value:fallback};
  const serviceLabel=(item={})=>{const name=String(item?.serviceName||item?.name||'').trim();if(!name)return t('appointments.common.service','Service');const id=item?.serviceTypeId||item?.service_type_id||'';if(id){const value=window.PetatoeLocalization?.entityText?.('service',{id,name,serviceCode:item?.serviceCode||item?.service_code||''});if(value&&!/^\[entity\./.test(String(value)))return value}if(lang()==='en'){const value=window.PetatoeLocalization?.serviceDefaultEnglish?.(name,item?.serviceCode||item?.service_code||'');if(value&&value!=='Translation pending'&&!/[\u0600-\u06FF]/.test(value))return value}return name};
  const lang=()=>window.PetatoeLocalization?.effectiveLanguage?.()==="en"?"en":"ar";
  const uiMessage=(value,fallback="")=>{const raw=String(value||"");const translated=window.PetatoeLocalization?.translateMessage?.(raw)||raw;return lang()==="en"&&/[\u0600-\u06FF]/.test(translated)&&fallback?fallback:(translated||fallback)};
  const addressLabel=value=>window.KYUMGeography?.localizedGeographyLabel?.("district","",value)||(lang()==="en"?t("appointments.common.addressNotSpecified","Address not specified"):String(value||""));
  const esc=v=>String(v??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
  const money=v=>new Intl.NumberFormat(lang()==="en"?"en-US-u-nu-latn":"ar-SA-u-nu-latn",{style:"currency",currency:"SAR",minimumFractionDigits:2}).format(Number(v||0));
  function status(el,msg,type=""){if(!el)return;el.textContent=msg||"";el.classList.toggle("hidden",!msg);el.classList.toggle("error",type==="error")}
  function date(v){return v?new Date(v).toLocaleString(lang()==="en"?"en-US-u-nu-latn":"ar-SA-u-nu-latn",{calendar:"gregory",year:"numeric",month:"2-digit",day:"2-digit",hour:"2-digit",minute:"2-digit"}):"—"}
  function today(){const d=new Date(),p=n=>String(n).padStart(2,"0");return `${d.getFullYear()}-${p(d.getMonth()+1)}-${p(d.getDate())}`}
  const moneyCents=v=>window.PetatoeFinancialMath.minor(v===''||v==null?0:v);
  const normalizePaymentMethod=value=>{const raw=String(value||'').trim();if(['بطاقة','شبكة','بطاقة / شبكة','بطاقة/شبكة'].includes(raw))return 'بطاقة / شبكة';if(['تحويل','تحويل بنكي'].includes(raw))return 'تحويل بنكي';if(['دفع إلكتروني','دفع الكتروني','الدفع عن طريق الموقع','دفع عن طريق الموقع'].includes(raw))return 'الدفع عن طريق الموقع';return raw};
  function reps(){const map=new Map();rows.forEach(r=>{if(r.representativeId)map.set(r.representativeId,r.representativeName||t('appointments.common.representativeNotSpecified','Representative not specified'))});return [...map].sort((a,b)=>a[1].localeCompare(b[1],"ar"))}
  function fillReps(){const el=$("installationCompletionRepresentativeFilter");if(!el)return;const val=el.value;el.innerHTML=`<option value="">${esc(t('appointments.completion.allAllowedReps','كل المندوبين المسموحين'))}</option>`+reps().map(([id,n])=>`<option value="${esc(id)}">${esc(n)}</option>`).join("");el.value=[...el.options].some(o=>o.value===val)?val:""}
  function requestDateKey(row){return String(row?.requestCreatedAt||"").slice(0,10)}
  function compareCompletionRows(a,b){
    const dateOrder=requestDateKey(b).localeCompare(requestDateKey(a));
    if(dateOrder)return dateOrder;
    return String(b?.requestNumber||"").localeCompare(String(a?.requestNumber||""),"en",{numeric:true,sensitivity:"base"});
  }
  function filtered(){const q=($("installationCompletionSearch")?.value||"").trim().toLowerCase(),rep=$("installationCompletionRepresentativeFilter")?.value||"",from=$("installationCompletionDateFrom")?.value||"",to=$("installationCompletionDateTo")?.value||"";return rows.filter(r=>(!q||[r.requestNumber,r.customerName,r.customerPhone,r.technicianName].join(" ").toLowerCase().includes(q))&&(!rep||r.representativeId===rep)&&(!from||String(r.completedAt).slice(0,10)>=from)&&(!to||String(r.completedAt).slice(0,10)<=to)).sort(compareCompletionRows)}
  function can(action,screen){if(navigator.onLine===false&&action!=="view")return false;return Boolean(window.CustomerPermissions?.canAction?.(screen,action))}
  function isSuperAdmin(){return window.CustomerPermissions?.currentRole?.()==="super_admin"}
  function render(){
    const list=filtered(),body=$("installationCompletionTableBody");
    $("installationCompletionKpiCompleted").textContent=rows.length;
    $("installationCompletionKpiReports").textContent=rows.filter(r=>r.report).length;
    $("installationCompletionKpiPending").textContent=rows.filter(r=>!r.report).length;
    $("installationCompletionKpiPhotos").textContent=rows.reduce((n,r)=>n+r.files.filter(f=>["before","after","delivery_authorization"].includes(f.file_kind)).length,0);
    body.innerHTML=list.length?list.map(r=>{
      let actions='';
      if(r.confirmedHistory){
        const invoice=can("add","salesInvoices")?`<button class="primary-btn" type="button" data-installation-completion="${esc(r.rowKey||r.id)}">${esc(t("appointments.completion.toInvoice","تحويل إلى فاتورة"))}</button>`:`<span class="field-hint">${esc(t("appointments.completion.noInvoicePermission","لا توجد صلاحية إضافة فاتورة"))}</span>`;
        const cancel=isSuperAdmin()?`<button class="secondary-btn installation-cancel-confirmed-quantity" type="button" data-cancel-confirmed-quantity="${esc(r.rowKey||r.id)}">${esc(t('appointments.completion.cancelConfirmedQty','Cancel executed quantity'))}</button>`:'';
        actions=`${invoice}${cancel}`;
      }else if(can("edit","installationCompletion")){
        actions=r.quantityConfirmed?(can("add","salesInvoices")?`<button class="primary-btn" type="button" data-installation-completion="${esc(r.rowKey||r.id)}">${esc(t("appointments.completion.toInvoice","تحويل إلى فاتورة"))}</button>`:`<span class="field-hint">${esc(t("appointments.completion.noInvoicePermission","لا توجد صلاحية إضافة فاتورة"))}</span>`):`<button class="primary-btn" type="button" data-confirm-installation-quantity="${esc(r.rowKey||r.id)}">${esc(t("appointments.completion.confirmQty","تأكيد الكمية المنفذة"))}</button>`;
      }else actions=`<span class="field-hint">${esc(t('appointments.completion.noConfirmPermission','لا توجد صلاحية تأكيد'))}</span>`;
      return `<tr><td data-label="${esc(t('appointments.col.number','رقم الطلب'))}"><strong>${esc(r.executionNumber||r.requestNumber)}</strong>${r.contractMarker?`<small class="p10-appointment-marker">${esc(window.InstallationsService.contractLabel(r))}</small>`:''}</td><td data-label="${esc(t('appointments.col.customer','العميل'))}">${esc(r.customerName||"—")}</td><td data-label="${esc(t('appointments.col.customerNumber','رقم العميل'))}" dir="ltr">${esc(r.customerPhone||"—")}</td><td data-label="${esc(t('appointments.col.team','الفرقة'))}">${esc(r.teamName||"—")}</td><td data-label="${esc(t('appointments.completion.requestDate','تاريخ الطلب'))}">${esc(date(r.requestCreatedAt))}</td><td data-label="${esc(t('invoices.attachments.title','المرفقات'))}">${completionAttachments(r).length?`<button class="secondary-btn compact-btn" type="button" data-completion-attachments="${esc(r.rowKey||r.id)}">${esc(t('invoices.attachments.view','عرض المرفقات'))} (${completionAttachments(r).length})</button>`:`<span class="field-hint">${esc(t('invoices.attachments.none','لا توجد مرفقات'))}</span>`}</td><td data-label="${esc(t('appointments.completion.transferStatus','حالة التحويل'))}"><span class="installation-doc-status is-pending">${esc(r.confirmedHistory?t('appointments.completion.status.quantityConfirmed','Quantity confirmed'):(r.quantityConfirmed?t('appointments.completion.status.readyToConvert','Ready to convert'):t('appointments.completion.status.awaitingConfirmation','Awaiting execution confirmation')))}</span></td><td data-label="${esc(t('appointments.col.actions','الإجراءات'))}"><div class="installation-completion-actions">${actions}</div></td></tr>`;
    }).join(""):`<tr class="installation-completion-empty-row"><td colspan="8"><div class="empty-state">${esc(t('appointments.completion.empty','لا توجد مواعيد مكتملة بانتظار التحويل إلى فاتورة.'))}</div></td></tr>`;
  }
  let completionLoadSerial=0,completionLoading=false;
  function completionReadMessage(){
    const service=window.InstallationsService,read=service?.getReadStatus?.('completion'),cached=service?.getReadStatusMessage?.('completion')||'';
    if(read?.source==='network'){
      const m=read.metadata;
      if(m?.syncMode==='delta')return lang()==='en'?`Changes synchronized — ${m.changedRows??0} requests.`:`تمت مزامنة التغييرات — ${m.changedRows??0} طلب.`;
      return lang()==='en'?'Data synchronized with the server.':'تمت مزامنة البيانات مع الخادم.';
    }
    if(cached&&read?.stale&&navigator.onLine!==false)return (lang()==='en'?'Server refresh unavailable. ':'تعذرت المزامنة مع الخادم. ')+cached;
    return cached;
  }
  async function load(){
    const serial=++completionLoadSerial,owner=window.PetatoeReadBatch.captureOwner(),btn=$('refreshInstallationCompletionBtn');completionLoading=true;if(btn)btn.disabled=true;
    status($('installationCompletionStatus'),lang()==='en'?'Synchronizing appointments…':'جاري مزامنة المواعيد...');
    try{
      const data=await window.InstallationsServiceSafe.completionList({force:true});
      window.PetatoeReadBatch.assertOwner(owner);
      if(serial!==completionLoadSerial)return;
      rows=data;fillReps();render();status($('installationCompletionStatus'),completionReadMessage());
    }catch(e){
      if(serial!==completionLoadSerial)return;
      try{window.PetatoeReadBatch.assertOwner(owner);}catch{rows=[];fillReps();render();return;}
      status($('installationCompletionStatus'),uiMessage(e.message,t('appointments.completion.error.load','Unable to load completed appointments.')),'error');
    }finally{if(serial===completionLoadSerial){completionLoading=false;if(btn)btn.disabled=false;}}
  }
  function receiveCompletionUpdate(event){
    const detail=event?.detail;
    if(completionLoading||detail?.kind!=='completion'||!Array.isArray(detail.data)||!can('view','installationCompletion')||!window.InstallationsService?.isCurrentReadUpdate?.(detail))return;
    rows=detail.data;fillReps();render();status($('installationCompletionStatus'),completionReadMessage());
  }
  function removeInvoicedRowsFromLocalState(detail={}){
    if(detail?.sourceType!=="installation")return;
    const requestId=String(detail.requestId||""),visitId=String(detail.visitId||"");
    if(!requestId)return;
    rows=rows.filter(r=>{
      if(String(r.id)!==requestId)return true;
      if(!visitId)return false;
      const ids=[r.visitId,...(r.groupVisitIds||[])].filter(Boolean).map(String);
      return !ids.includes(visitId);
    });
    fillReps();
    render();
  }
  function setMode(next){
    mode=next;
    const fullInstallation=mode==="installation",visitInvoice=mode==="installationVisit",installation=fullInstallation||visitInvoice;
    $('installationCompletionDialogTitle').textContent=visitInvoice?t('appointments.completion.quantityToInvoice','Convert executed quantity to invoice'):t('appointments.completion.invoiceDialogTitle','Convert to Invoice');
    $('installationCompletionWorkSection').classList.toggle('hidden',!fullInstallation);$('installationEvidenceSection').classList.toggle('hidden',!fullInstallation);$('installationCompletionExistingFiles').classList.toggle('hidden',!fullInstallation);$('printInstallationCompletion').classList.add('hidden');$('installationCompletionWorkSummary').required=fullInstallation;$('installationCompletionRecipientName').required=fullInstallation;$('installationCompletionDeliveryAuthorization').required=false;$('installationCompletionNoInvoiceWrap')?.classList.toggle('hidden',!visitInvoice);
    if(!visitInvoice){const noInv=$('installationCompletionNoInvoice');if(noInv)noInv.checked=false;syncCompletionNoInvoiceOption()}
    $('saveInstallationCompletion').textContent=visitInvoice?t('appointments.completion.quantityToInvoice','Convert executed quantity to invoice'):(installation?t('appointments.completion.saveInvoice','Save & Convert to Invoice'):t('appointments.completion.createInvoice','Create Invoice'));
  }
  async function showFiles(r){const box=$('installationCompletionExistingFiles');const labels={before:t('appointments.completion.file.before','Before appointment'),after:t('appointments.completion.file.after','After appointment'),delivery_authorization:t('appointments.completion.file.delivery','Customer delivery authorization'),signature:t('appointments.completion.file.legacySignature','Legacy customer signature')};box.innerHTML=r.files?.length?r.files.map(f=>`<div class="installation-existing-file"><strong>${esc(labels[f.file_kind]||t('appointments.completion.file.attachment','Attachment'))}</strong><small>${esc(f.original_name||t('appointments.completion.file.attachment','Attachment'))}</small><button class="secondary-btn" type="button" data-open-installation-file="${esc(f.storage_path)}">${esc(t('invoices.attachments.open','Open'))}</button></div>`).join(''):`<p>${esc(t('invoices.attachments.none','No attachments'))}</p>`}
  function completionAttachments(r){const visitIds=new Set((r.groupVisitIds?.length?r.groupVisitIds:[r.visitId]).filter(Boolean).map(String));return (r.executionFiles||[]).filter(f=>!f.visitId||!visitIds.size||visitIds.has(String(f.visitId)))}
  function openCompletionAttachments(r){const files=completionAttachments(r),box=$("appointmentAttachmentsList");$("appointmentAttachmentsTitle").textContent=t('invoices.attachments.title','المرفقات');$("appointmentAttachmentsSubtitle").textContent=`${r.executionNumber||r.requestNumber} — ${r.customerName||''}`;box.innerHTML=files.length?files.map((f,i)=>`<div class="sales-invoice-attachment-item"><div><strong>${esc(String(f.fileKind||'')==='collection'?t('invoices.attachments.collection','مرفق التحصيل'):t('invoices.attachments.execution','مرفق التنفيذ'))}</strong><small>${esc(f.originalName||t('appointments.completion.attachmentFallback','Attachment {index}',{index:i+1}))}</small></div><button class="secondary-btn compact-btn" type="button" data-open-execution-file="${esc(f.storagePath)}">${esc(t('invoices.attachments.open','فتح'))}</button></div>`).join(''):`<p class="empty-state">${esc(t('invoices.attachments.none','لا توجد مرفقات'))}</p>`;$("appointmentAttachmentsDialog")?.showModal()}
  function syncCompletionNoInvoiceOption(){const checkbox=$("installationCompletionNoInvoice"),input=$("installationCompletionInvoiceNumber");if(!checkbox||!input)return;checkbox.disabled=!p09NoInvoicePermission();if(checkbox.disabled)checkbox.checked=false;const checked=Boolean(checkbox.checked);input.disabled=checked;input.required=!checked;if(checked)input.value=''}

  function quantityLineHtml(x){
    const scheduled=Number(x.scheduledCurrentQuantity||x.remainingQuantity||0);
    return `<article class="installation-quantity-line" data-service-line="${esc(x.requestServiceId)}"><div class="installation-quantity-line-head"><strong>${esc(serviceLabel(x))}</strong><span>${money(x.unitPrice)} ${esc(t('appointments.completion.perUnit','per unit'))}</span></div><div class="installation-quantity-metrics"><span>${esc(t('appointments.completion.requested','Requested'))} <b>${x.requestedQuantity}</b></span><span>${esc(t('appointments.completion.scheduledForVisit','Scheduled for visit'))} <b>${scheduled}</b></span><span>${esc(t('appointments.completion.executedPreviously','Previously executed'))} <b>${x.executedQuantity}</b></span><span>${esc(t('appointments.completion.remainingBeforeConfirm','Remaining before confirmation'))} <b>${x.remainingQuantity}</b></span></div><label>${esc(t('appointments.completion.executedThisVisit','Executed quantity in current visit'))}<input class="installation-confirmed-qty" type="text" inputmode="numeric" lang="en" dir="ltr" value="${Math.min(scheduled,x.remainingQuantity)}" data-request-service-id="${esc(x.requestServiceId)}" data-scheduled="${scheduled}" data-remaining="${x.remainingQuantity}"></label><small class="installation-quantity-result"></small></article>`;
  }
  function quantityDecision(){
    let remaining=0,mismatch=false,shortfall=0;
    document.querySelectorAll(".installation-confirmed-qty").forEach(input=>{
      const max=Number(input.dataset.remaining||0),scheduled=Number(input.dataset.scheduled||0),value=Math.max(0,Number(input.value||0));
      const after=Math.max(max-value,0);
      remaining+=after;
      if(value!==scheduled)mismatch=true;
      shortfall+=Math.max(scheduled-value,0);
      input.closest(".installation-quantity-line")?.querySelector(".installation-quantity-result")?.replaceChildren(document.createTextNode(t('appointments.completion.remainingAfterLine','Remaining after confirmation: {count}',{count:after})));
    });
    return {remaining,mismatch,shortfall};
  }
  function fillRemainingActions(decision){
    const select=$("installationQuantityRemainingAction");if(!select)return;
    const next=quantityCurrent?.nextScheduledVisit||null;
    if(decision.remaining<=0){select.innerHTML=`<option value="completed">${esc(t('appointments.completion.action.completed','Full quantity executed'))}</option>`;select.value="completed";return;}
    if(!decision.mismatch&&next){select.innerHTML=`<option value="preserve_existing">${esc(t('appointments.completion.action.preserveExisting','Keep next scheduled appointment unchanged'))}</option>`;select.value="preserve_existing";return;}
    let html='';
    if(next)html+=`<option value="append_to_next_visit">${esc(t('appointments.completion.action.appendNext','Add remaining quantity to scheduled appointment {date} {time}',{date:next.scheduledDate,time:next.scheduledTime}))}</option>`;
    html+=`<option value="return_to_schedule">${esc(t('appointments.completion.returnToSchedule','Return remaining quantity to scheduling'))}</option>`;
    select.innerHTML=html;select.value=next?"append_to_next_visit":"return_to_schedule";
  }
  function syncQuantityResults(){
    const decision=quantityDecision();
    $("installationQuantityRemainingTotal").textContent=String(decision.remaining);
    fillRemainingActions(decision);
    const next=quantityCurrent?.nextScheduledVisit||null;
    const requiresChoice=decision.remaining>0&&(decision.mismatch||!next);
    $("installationQuantityRemainingActionWrap").classList.toggle("hidden",!requiresChoice);
    const note=$("installationQuantityScheduleLaterNote");
    if(note){note.classList.toggle("hidden",requiresChoice||decision.remaining<=0);note.textContent=decision.remaining>0&&next?t('appointments.completion.note.preserveNext','The next appointment {date} {time} remains unchanged because executed quantity matches the scheduled quantity for this visit.',{date:next.scheduledDate,time:next.scheduledTime}):'';}
    syncQuantityAction();
  }
  function syncQuantityAction(){
    const action=$("installationQuantityRemainingAction")?.value||"completed";
    $("installationQuantityRescheduleFields")?.classList.add("hidden");
    const note=$("installationQuantityScheduleLaterNote");
    if(note&&action==="return_to_schedule"){note.classList.remove("hidden");note.textContent=t('appointments.completion.note.returnSchedule','Only the remaining quantity will return to scheduling while preserving any previously scheduled appointment for the same request.');}
    else if(note&&action==="append_to_next_visit"){const next=quantityCurrent?.nextScheduledVisit;note.classList.remove("hidden");note.textContent=next?t('appointments.completion.note.appendNext','Remaining quantity will be added to the scheduled appointment {date} {time} for the same request.',{date:next.scheduledDate,time:next.scheduledTime}):'';}
  }
  const latinDigits=v=>String(v??'').replace(/[٠-٩]/g,d=>String('٠١٢٣٤٥٦٧٨٩'.indexOf(d))).replace(/[۰-۹]/g,d=>String('۰۱۲۳۴۵۶۷۸۹'.indexOf(d)));
  function normalizeNumericInput(input,{integer=false}={}){
    if(!input)return '';
    let value=latinDigits(input.value).replace(/٫/g,'.').trim();
    if(integer)value=value.replace(/[^0-9]/g,'');
    else if(/^\d{1,3}(?:,\d{3})+\.\d*$/.test(value)||/^\d{1,3}(?:,\d{3}){2,}$/.test(value))value=value.replace(/,/g,'');
    else if(/^\d{1,3}(?:٬\d{3})+(?:\.\d*)?$/.test(value))value=value.replace(/٬/g,'');
    else if(/^\d+,\d{1,2}$/.test(value))value=value.replace(',','.');
    if(input.value!==value)input.value=value;
    return value;
  }
  function serviceTypeOptions(selected=''){return `<option value="">${esc(t('appointmentNew.services.select','Select service'))}</option>`+quantityOptions.serviceTypes.map(x=>`<option value="${esc(x.id)}" ${String(x.id)===String(selected)?'selected':''}>${esc(serviceLabel(x))}</option>`).join('')}
  function serviceEditorRowHtml(service={}){const requestServiceId=service.requestServiceId||service.id||'';return `<tr class="installation-confirmation-service-row" data-request-service-id="${esc(requestServiceId)}">
    <td><select class="installation-confirmation-service-type" required>${serviceTypeOptions(service.serviceTypeId||'')}</select></td>
    <td><input class="installation-confirmation-service-qty" type="text" inputmode="numeric" lang="en" dir="ltr" value="${Math.max(1,Number(service.quantity||1))}"></td>
    <td><input class="installation-confirmation-service-price" type="text" inputmode="decimal" lang="en" dir="ltr" value="${Number(service.unitPrice||0).toFixed(2)}"></td>
    <td><output class="installation-confirmation-service-total">${money(Number(service.quantity||1)*Number(service.unitPrice||0))}</output></td>
    <td><button class="danger-btn installation-confirmation-service-remove" type="button">${esc(t('appointments.common.delete','Delete'))}</button></td>
  </tr>`}
  function collectWorkspaceServices(){return [...document.querySelectorAll('.installation-confirmation-service-row')].map(row=>({requestServiceId:row.dataset.requestServiceId||'',serviceTypeId:row.querySelector('.installation-confirmation-service-type')?.value||'',quantity:Number(row.querySelector('.installation-confirmation-service-qty')?.value||0),unitPrice:Number(row.querySelector('.installation-confirmation-service-price')?.value||0)}))}
  function readCollectionAmount(){
    const raw=$('installationQuantityAmountCollected').value.trim()||'0';
    if(!/^(?:\d+(?:\.\d{0,2})?|\.\d{1,2})$/.test(raw)||!Number.isSafeInteger(moneyCents(raw)))throw new Error(p09ReviewText('أدخل مبلغ التحصيل بمنزلتين عشريتين كحد أقصى.','Enter the collected amount with up to two decimal places.'));
    return moneyCents(raw)/100;
  }
  function confirmationDiscountValid(){
    const value=$('installationQuantityDiscountAmount')?.value.trim()||'0';
    return /^(?:\d+(?:\.\d{0,2})?|\.\d{1,2})$/.test(value)&&Number.isSafeInteger(moneyCents(value));
  }
  const confirmationDiscountError=()=>p09ReviewText('أدخل مبلغ الخصم بمنزلتين عشريتين كحد أقصى.','Enter the discount amount with up to two decimal places.');
  function workspaceFinancials(){return window.PetatoeFinancialMath.totals(collectWorkspaceServices(),$('installationQuantityDiscountAmount')?.value||0,'amount')}
  function syncWorkspaceFinancials({markDirty=true}={}){
    const discountInput=$('installationQuantityDiscountAmount'),discountValid=confirmationDiscountValid();
    if(discountInput)discountInput.setAttribute('aria-invalid',String(!discountValid));
    const pending=Boolean(p0931?.pricePending)||!discountValid;
    document.querySelectorAll('.installation-confirmation-service-row').forEach(row=>{
      const out=row.querySelector('.installation-confirmation-service-total');
      if(!out)return;
      const qty=Number(row.querySelector('.installation-confirmation-service-qty')?.value||0);
      const price=Number(row.querySelector('.installation-confirmation-service-price')?.value||0);
      out.textContent=pending?'—':money(window.PetatoeFinancialMath.lineTotal(price,qty));
    });
    const f=workspaceFinancials();
    for(const [id,value] of [['installationQuantitySubtotal',f.subtotal],['installationQuantityTaxAmount',f.tax],['installationQuantityFinalAmount',f.final]])$(id).textContent=pending?'—':money(value);
    const amount=Math.max(0,Number($('installationQuantityAmountCollected')?.value||0));
    $('installationQuantityCollectionStatus').value=pending?'—':moneyCents(amount)>moneyCents(f.final)?p09ReviewText('المبلغ يتجاوز الإجمالي','Amount exceeds total'):moneyCents(amount)<=0?'غير محصل':(moneyCents(amount)>=moneyCents(f.final)?'محصل بالكامل':'محصل جزئيًا');
    if(markDirty)quantityWorkspaceDirty=true;
    return f;
  }
  // P09 locked presentation only: never authorizes dispatch or changes the existing confirmation decision.
  function p09ConfirmationPresentation({english=false,noInvoice=false,invoiceNumber='',paymentMethod=''}={}){
    const tr=(ar,en)=>english?en:ar;
    const route=noInvoice?tr('تأكيد بدون فاتورة','Confirm without invoice'):String(invoiceNumber).trim()?tr('تأكيد وربط رقم الفاتورة اليدوي','Confirm and link manual invoice number'):tr('اعتماد الكمية فقط','Confirm quantity only');
    const payment=paymentMethod==='نقدي'?tr('الخزينة الأساسية — معاينة','Main cash treasury — preview'):['بطاقة / شبكة','تحويل بنكي'].includes(paymentMethod)?tr('البنك السعودي الفرنسي — معاينة','Saudi Fransi Bank — preview'):paymentMethod?tr('طريقة دفع تحتاج مراجعة الربط','Payment method requires mapping review'):tr('لم تحدد طريقة دفع','No payment method selected');
    return {p09ConfirmationTitle:tr('الفوترة والتكامل','Billing and integration'),p09ConfirmationHint:tr('راجع مسار التأكيد قبل الحفظ.','Review the confirmation route before saving.'),p09ConfirmationMode:tr('يدوي — التكامل مقفل','Manual — integration locked'),p09ManualTitle:tr('الفوترة اليدوية الحالية','Existing manual billing'),p09ManualHint:tr('أدخل رقم فاتورة دفترة الصادرة، أو اختر بدون فاتورة. ترك الرقم فارغًا يعتمد الكمية فقط.','Enter the issued Daftra invoice number or choose without invoice. Leaving it empty confirms quantities only.'),p09AutoTitle:tr('إصدار فاتورة دفترة تلقائيًا','Automatic Daftra invoice'),p09AutoInvoice:tr('غير متاح حاليًا','Currently unavailable'),p09AutoHint:tr('التكامل غير مفعل؛ لا يتم إرسال طلبات إلى دفترة من هذه الشاشة.','Integration is locked; this screen does not send requests to Daftra.'),p09RouteLabel:tr('مسار التأكيد','Confirmation route'),p09RouteValue:route,p09PaymentLabel:tr('وجهة التحصيل في الربط','Integration payment destination'),p09PaymentValue:payment,p09StockLabel:tr('الصرف المخزني','Stock issue'),p09StockValue:tr('لم يتم التحقق من الرصيد أو إذن الصرف','Stock balance and issue not verified'),p09ConfirmationWarning:tr('هذه معاينة فقط؛ لا تؤكد إصدار فاتورة أو تسجيل دفع أو صرف مخزني في دفترة.','Preview only; no Daftra invoice, payment or stock issue is confirmed.')};
  }
  function p09NoInvoicePermission(){return Boolean(can('view','daftraConfirmNoInvoice')&&can('add','daftraConfirmNoInvoice')&&can('add','salesInvoices')&&navigator.onLine!==false&&!window.CustomerAuth?.getState?.()?.offline);}
  function p09NoInvoiceAllowed(){return Boolean(can('view','installationCompletion')&&can('edit','installationCompletion')&&p09NoInvoicePermission());}
  function p09RouteAllowed(route){return route==='no'?p09NoInvoiceAllowed():route==='invoice'&&p09ReviewAllowed();}
  function p09ReviewAllowed(){
    return Boolean(quantityCurrent?.id&&quantityCurrent?.visitId&&can('view','installationCompletion')&&can('edit','installationCompletion')&&can('view','daftraIssueInvoice')&&can('add','daftraIssueInvoice')&&can('add','salesInvoices')&&navigator.onLine!==false&&!window.CustomerAuth?.getState?.()?.offline);
  }
  function p09ReviewText(ar,en){return lang()==='en'?en:ar;}
  let reviewTimer=null;
  function scheduleDaftraReview(delay=450,attempt=0){
    clearTimeout(reviewTimer);
    if(p0931)return;
    const seq=p09ReviewSerial,record=quantityCurrent;
    reviewTimer=setTimeout(()=>{
      if(seq!==p09ReviewSerial||record!==quantityCurrent||quantityWorkspaceDirty||
         !record||!$('installationQuantityConfirmationDialog')?.open||!p09ReviewAllowed()||
         $('installationQuantityAttachments')?.files?.length||$('installationQuantityNoInvoice')?.checked||
         $('installationQuantityInvoiceNumber')?.value.trim()||p09PilotBusy||p09ReviewBusy)return;
      const fields=[...document.querySelectorAll('.installation-confirmed-qty')];
      if(!fields.length||fields.some(x=>!x.value.trim()||!Number.isSafeInteger(Number(x.value))||Number(x.value)<0))return;
      void reviewP09Handoff(attempt);
    },delay);
  }
  function invalidateP09Review(){
    clearTimeout(reviewTimer);
    ++p09ReviewSerial;p09ReviewBusy=false;p09PilotReview=null;const pilot=$('p09PilotSave');if(pilot){pilot.hidden=true;pilot.disabled=true;}
    const result=$('p09HandoffReviewStatus');if(result){result.textContent='';result.hidden=true;}
  }
  function p09ReviewMessage(data){
    if(['pending','hold'].includes(data.evidenceRefresh))return p09ReviewText('لم يكتمل التحقق من دفترة. لم تُصدر فاتورة. أعد المحاولة بعد قليل.','Daftra verification is incomplete. No invoice issued. Retry shortly.');
    if(data.controlledCandidate===true&&data.coverageFresh===false)return p09ReviewText('الموعد مطابق للنطاق المبدئي، لكن يلزم تحديث دليل صلاحيات دفترة قبل الإصدار. يمكنك الاستمرار يدويًا.','Appointment matches the initial scope, but independent Daftra permission evidence must be refreshed. Manual billing remains available.');
    if(data.controlledEnabled===true&&data.scopeReady&&data.controlledCandidate!==true)return p09ReviewText('التكامل المتحكم فيه مفعل؛ هذا الموعد خارج النطاق المالي المؤهل حاليًا. استخدم المسار اليدوي أو التأكيد بدون فاتورة.','Controlled live is enabled; this appointment is outside the currently eligible financial scope. Continue manually or without an invoice.');
    if(data.controlledCandidate===true&&data.coverageFresh===true&&data.generalEligible!==true)return p09ReviewText('يوجد طلب إصدار أو تصريح آخر قيد المعالجة. لم يتم حفظ أو إرسال أي بيانات.','Another issue or authorization is pending. Nothing was saved or sent.');
    if(data.scopeReady)return p09ReviewText('نطاق الموعد صالح للمراجعة. الإصدار التلقائي مغلق حتى اعتماد المسار المالي العام؛ لم يتم تأكيد الموعد أو حفظ طلب إصدار أو إرسال فاتورة.','Appointment scope is ready for review. Automatic issue remains locked pending general financial approval; no confirmation, saved request or external invoice was created.');
    const labels={GROUP_CHANGED:['تغيرت مجموعة الزيارات؛ أعد فتح الموعد','Visit group changed; reopen the appointment'],GROUP_NOT_PENDING:['مجموعة الزيارات ليست بانتظار التأكيد','Visit group is not pending confirmation'],EXISTING_QUEUE:['يوجد طلب إصدار محفوظ لهذا الطلب','An issue request already exists'],EXISTING_INVOICE:['توجد فاتورة محلية مرتبطة','A local invoice already exists'],QUANTITY_OR_SERVICE_CHANGED:['تغيرت الخدمة أو الكمية المتبقية','Service or remaining quantity changed'],SERVICE_SET_CHANGED:['تغيرت مجموعة الخدمات','Service set changed'],SERVICE_NOT_IN_GROUP:['الخدمة ليست ضمن مجموعة التنفيذ','Service is outside this execution group'],NO_EXECUTED_QUANTITY:['لا توجد كمية منفذة','No executed quantity'],OTHER_ACTIVE_VISITS_PILOT_HOLD:['توجد زيارات أخرى مفتوحة؛ خارج نطاق الاختبار الأول','Other visits are active; outside initial pilot scope'],REMAINING_QUANTITY_PILOT_HOLD:['توجد كميات متبقية؛ خارج نطاق الاختبار الأول','Remaining quantities; outside initial pilot scope'],COLLECTION_STAGE_NOT_RECORDED:['مرحلة التحصيل غير مسجلة','Collection stage not recorded'],MANUAL_INVOICE_REFERENCE_PRESENT:['يوجد رقم فاتورة يدوي محفوظ','A manual invoice reference is stored']};
    return p09ReviewText('تحتاج مراجعة: ','Review required: ')+data.blockers.map(k=>labels[k]?p09ReviewText(...labels[k]):k).join(' — ');
  }
  function expandedPreviewMessage(data,lang){
 const p=data?.expandedPreview;const tr=(ar,en)=>lang==="en"?en:ar;
 if(!p||p.dispatchAllowed!==false||p.financialApproved!==false||p.writeAttempts!==0)return "";
 if(p.status==="HOLD"){
 const labels={P0919_SCOPE_HOLD:["نطاق الموعد يحتاج مراجعة","Appointment scope requires review"],P0919_DISCOUNT_OR_TAX_HOLD:["الخصم أو الضريبة خارج نطاق المعاينة الحالية","Discount or tax outside the current preview scope"],P0919_REMOTE_ITEM_HOLD:["بيانات الصنف في دفترة تحتاج مراجعة","Daftra item data requires review"],P0919_SOURCE_HOLD:["مصدر الموعد يحتاج مراجعة","Order source requires review"],P0919_STORE_HOLD:["مخزن السيارة يحتاج مراجعة","Vehicle store requires review"],P0919_ROUNDING:["فرق تقريب على مستوى السطر","Line rounding discrepancy"],P0919_HEADER_ROUNDING:["فرق تقريب على مستوى الفاتورة","Invoice rounding discrepancy"],P0919_AMOUNT:["كمية أو سعر غير مدعوم","Unsupported quantity or price"]};
 return "\n"+tr("معاينة التوسعة: ","Expanded preview: ")+(labels[p.reason]?tr(...labels[p.reason]):tr("تحتاج مراجعة بيانات المطابقة","Mapping data requires review"));
 }
 if(p.status!=="PREVIEW_ONLY"||![p.lineCount,p.serviceLines,p.stockLines,p.missingStock,p.insufficientStock,p.unitReviewPending,p.postingReviewPending].every(v=>Number.isSafeInteger(v)&&v>=0&&v<=100)||p.lineCount!==p.serviceLines+p.stockLines||![p.net,p.vat,p.gross].every(v=>typeof v==="number"&&Number.isFinite(v)&&v>=0)||typeof p.snapshotFresh!=="boolean"||typeof p.routeApproved!=="boolean")return "";
 const fmt=v=>v.toFixed(2);
 const discounted=p.previewBeforeDiscount===true&&Number.isFinite(p.discountGross)&&p.discountGross>0&&Number.isFinite(p.grossAfterDiscount)&&p.grossAfterDiscount>=0&&Math.round((p.gross-p.discountGross)*100)===Math.round(p.grossAfterDiscount*100);
 if(p.previewBeforeDiscount===true&&!discounted)return "";
 return "\n"+tr("معاينة موسعة للقراءة فقط","Expanded read-only preview")+" — "+tr("سطور غير مخزنية","Non-stock lines")+": "+p.serviceLines+" | "+tr("سطور مخزنية","Stock lines")+": "+p.stockLines+
 "\n"+tr("الصافي","Net")+": "+fmt(p.net)+" | "+tr("الضريبة","VAT")+": "+fmt(p.vat)+" | "+tr("الإجمالي","Gross")+": "+fmt(p.gross)+" SAR"+
 (discounted?" ("+tr("قبل الخصم","Before discount")+")\n"+tr("الخصم","Discount")+": "+fmt(p.discountGross)+" | "+tr("الإجمالي بعد الخصم","Gross after discount")+": "+fmt(p.grossAfterDiscount)+" SAR":"")+
 (p.stockLines>0?"\n"+tr("الأرصدة (آخر لقطة محفوظة، للعلم فقط)","Balances (last saved snapshot, informational only)")+": "+(p.snapshotFresh?tr("حديثة وقت القراءة","Fresh at read time"):tr("قديمة؛ الرصيد الحالي غير مؤكد","Stale; current balance unverified"))+
 " — "+tr("رصيد غير مثبت","Missing balance")+": "+p.missingStock+" | "+tr("رصيد غير كافٍ","Insufficient balance")+": "+p.insufficientStock+
 (p.insufficientStock>0||p.missingStock>0||!p.snapshotFresh?"\n"+tr("ملاحظة: راجع شاشة الصرف. حالة الرصيد لا توقف إصدار الفاتورة أو فحوصاتها المالية.","Note: review the dispatch screen. Stock availability does not block invoicing or its financial checks."):""):"")+
 "\n"+tr("تستمر فحوصات الفاتورة المالية ومطابقة الأصناف والوحدات والمصدر والمخزن؛ الصرف المخزني مرحلة مستقلة. هذه المعاينة لا تؤكد الموعد ولا تصرف المخزون.","Invoice financial checks and item, unit, source and warehouse identity checks continue; warehouse dispatch is independent. This preview neither confirms the appointment nor issues stock.");
}
  async function linkP0925ExistingCustomer(){
    const result=$('p09HandoffReviewStatus'),dialog=$('installationQuantityConfirmationDialog'),r=quantityCurrent;
    if(!result||!dialog?.open||!p09ReviewAllowed()||p09ReviewBusy||p09PilotBusy||quantityWorkspaceDirty||$('installationQuantityNoInvoice')?.checked||$('installationQuantityInvoiceNumber')?.value.trim()||!/^INS-\d{4}-\d{6}$/.test(r?.requestNumber||''))return;
    const actor=window.CustomerAuth?.getState?.()?.user?.id||window.CustomerAuth?.getState?.()?.profile?.id;if(!actor)return;
    const same=()=>dialog.open&&quantityCurrent===r&&p09ReviewAllowed()&&actor===(window.CustomerAuth?.getState?.()?.user?.id||window.CustomerAuth?.getState?.()?.profile?.id)&&!quantityWorkspaceDirty&&!$('installationQuantityNoInvoice')?.checked&&!$('installationQuantityInvoiceNumber')?.value.trim();
    p09PilotBusy=true;renderP09Confirmation();
    try{
      const ok=await window.DaftraInvoiceWorkspace?.confirm?.(p09ReviewText('ربط العميل الموجود والمطابق في دفترة بهذا الموعد؟ لن يتم إنشاء عميل أو فاتورة.','Link the matching existing Daftra customer for this appointment? No customer or invoice will be created.'));
      if(!ok||!same())return;
      invalidateP09Review();result.hidden=false;result.textContent=p09ReviewText('جاري التحقق من تطابق العميل…','Verifying customer identity…');
      const response=await window.customerSupabase.functions.invoke('daftra-execution',{body:{action:'customer_match_link',requestNumber:r.requestNumber}});
      if(!same())return;
      const value=response?.data;
      if(!response.error&&value?.status==='LINKED'&&value?.dispatchAllowed===false)scheduleDaftraReview(0);
      result.hidden=false;result.textContent=!response.error&&value?.status==='LINKED'&&value?.remoteWrites===0&&value?.dispatchAllowed===false?p09ReviewText('تم ربط العميل. جارٍ التحقق من جاهزية الفاتورة.','Customer linked. Checking invoice readiness.'):p09ReviewText('لم يتم الربط؛ يلزم تطابق عميل وحيد ودليل حديث. لم تُرسل فاتورة.','Link not saved; a unique match and fresh evidence are required. No invoice sent.');
    }catch{if(same()){result.hidden=false;result.textContent=p09ReviewText('تعذر تأكيد نتيجة الربط. أعد فحص الحالة قبل المحاولة.','Could not confirm link result. Review state before retrying.');}}
    finally{p09PilotBusy=false;renderP09Confirmation();}
  }
  async function createP0925IndividualCustomer(){
    const result=$('p09HandoffReviewStatus'),dialog=$('installationQuantityConfirmationDialog'),r=quantityCurrent;
    if(!result||!dialog?.open||!p09ReviewAllowed()||p09ReviewBusy||p09PilotBusy||quantityWorkspaceDirty||$('installationQuantityNoInvoice')?.checked||$('installationQuantityInvoiceNumber')?.value.trim()||!/^INS-\d{4}-\d{6}$/.test(r?.requestNumber||''))return;
    const actor=window.CustomerAuth?.getState?.()?.user?.id||window.CustomerAuth?.getState?.()?.profile?.id;if(!actor)return;
    const same=()=>dialog.open&&quantityCurrent===r&&p09ReviewAllowed()&&actor===(window.CustomerAuth?.getState?.()?.user?.id||window.CustomerAuth?.getState?.()?.profile?.id)&&!quantityWorkspaceDirty&&!$('installationQuantityNoInvoice')?.checked&&!$('installationQuantityInvoiceNumber')?.value.trim();
    p09PilotBusy=true;renderP09Confirmation();
    try{
      const ok=await window.DaftraInvoiceWorkspace?.confirm?.(p09ReviewText('أؤكد أن هذا العميل فرد وليس منشأة. هل تريد إنشاءه في دفترة وربطه بالموعد؟ لن يتم إصدار فاتورة.','I confirm this customer is an individual, not a business. Create and link the customer in Daftra? No invoice will be issued.'));
      if(!ok||!same())return;
      invalidateP09Review();result.hidden=false;result.textContent=p09ReviewText('جاري التحقق وإنشاء العميل الفردي…','Verifying and creating the individual customer…');
      const response=await window.customerSupabase.functions.invoke('daftra-execution',{body:{action:'customer_create_individual',requestNumber:r.requestNumber}});
      if(!same())return;
      const value=response?.data;
      if(!response.error&&value?.status==='LINKED'&&value?.dispatchAllowed===false)scheduleDaftraReview(0);
      result.hidden=false;result.textContent=!response.error&&value?.status==='LINKED'&&[0,1].includes(value?.remoteWrites)&&value?.dispatchAllowed===false?p09ReviewText('تم ربط العميل. جارٍ التحقق من جاهزية الفاتورة.','Customer linked. Checking invoice readiness.'):p09ReviewText('لم يكتمل ربط العميل. إذا كانت نتيجة الإنشاء غير مؤكدة، لا تنشئه يدوياً؛ يلزم فحص الاسترداد وتجديد الأدلة. لم تُرسل فاتورة.','Customer link incomplete. If creation is uncertain, do not create manually; recovery and fresh evidence are required. No invoice sent.');
    }catch{if(same()){result.hidden=false;result.textContent=p09ReviewText('تعذر تأكيد نتيجة الربط. أعد فحص الحالة قبل المحاولة.','Could not confirm link result. Review state before retrying.');}}
    finally{p09PilotBusy=false;renderP09Confirmation();}
  }
  async function reviewP09Handoff(attempt=0){
    const result=$('p09HandoffReviewStatus'),dialog=$('installationQuantityConfirmationDialog');
    if(!result||!dialog?.open||!p09ReviewAllowed()||p09ReviewBusy||p09PilotBusy||$('installationQuantityNoInvoice')?.checked||$('installationQuantityInvoiceNumber')?.value.trim())return;
    const show=message=>{result.textContent=message;result.hidden=false;};
    if(quantityWorkspaceDirty){show(p09ReviewText('احفظ تعديلات الخدمات والتحصيل أولًا ثم أعد الفحص. الفحص نفسه لا يحفظ أي بيانات.','Save service and collection edits first, then review again. The review itself does not save data.'));return;}
    const r=quantityCurrent,actor=window.CustomerAuth?.getState?.()?.user?.id||window.CustomerAuth?.getState?.()?.profile?.id;
    if(!actor)return;
    const lines=[...document.querySelectorAll('.installation-confirmed-qty')].map(input=>({requestServiceId:input.dataset.requestServiceId,scheduledQuantity:Number(input.dataset.scheduled),executedQuantity:input.value.trim()===''?NaN:Number(input.value)}));
    clearTimeout(reviewTimer);
    p09PilotReview=null;
    const seq=++p09ReviewSerial;
    const current=()=>seq===p09ReviewSerial&&dialog.open&&quantityCurrent===r&&actor===(window.CustomerAuth?.getState?.()?.user?.id||window.CustomerAuth?.getState?.()?.profile?.id)&&p09ReviewAllowed();
    p09ReviewBusy=true;renderP09Confirmation();show(p09ReviewText('جاري فحص بيانات الطلب دون حفظ…','Reviewing request data without saving…'));
    try{
      const data=await window.InstallationsServiceSafe.reviewDaftraIssueHandoff({id:r.id,visitId:r.visitId,groupVisitIds:r.groupVisitIds||[r.visitId],lines});
      if(!current()||quantityWorkspaceDirty||$('installationQuantityNoInvoice')?.checked||$('installationQuantityInvoiceNumber')?.value.trim())return;
      const delays=[5000,10000,15000,20000,30000,30000];
      if(data.evidenceRefresh==='pending'&&data.generalEligible!==true&&attempt<delays.length){
        show(p09ReviewText('جاري تحديث بيانات دفترة. سيظهر زر الإصدار تلقائيًا عند الجاهزية.','Refreshing Daftra data. The issue button will appear when ready.'));
        scheduleDaftraReview(delays[attempt],attempt+1);
        return;
      }
      if(current()){p09PilotReview=(data.pilotEligible===true||data.generalEligible===true)&&data.scopeReady===true?{data,r,actor,lines,seq}:null;show(p09PilotReview&&data.generalEligible===true?p09ReviewText('راجع الكميات والمبلغ النهائي ثم اختر تأكيد وإصدار فاتورة دفترة.','Check the final quantities and total, then confirm and issue the invoice.'):p09PilotReview?p09ReviewText('الموعد مصرح به للاختبار الداخلي. الحفظ يؤكد الموعد ويقفل بياناته دون إرسال فاتورة.','Authorized internal pilot. Saving confirms and locks the appointment; no external invoice is sent.'):p09ReviewMessage(data));const detail=expandedPreviewMessage(data,lang());if(detail){result.textContent+=detail;result.style.whiteSpace='pre-line';}const live=data.expandedLivePreview;if(live){const tr=p09ReviewText;const label=live.status==='PREVIEW_ONLY'?tr('نجحت معاينة بيانات الصنف والرصيد المباشر (دون اعتماد الإرسال).','Direct item and balance preview matched (no dispatch approval).'):live.reason==='EXPANDED_UNIT_HOLD'?tr('وحدة القياس تحتاج اعتمادًا؛ لا يجوز افتراض العبوة أو الكرتونة.','Unit of measure needs approval; do not assume pack or carton.'):['EXPANDED_STOCK_HOLD','EXPANDED_BALANCE_READ_HOLD'].includes(live.reason)?tr('ملاحظة: الرصيد المباشر ناقص أو غير مثبت؛ راجع شاشة الصرف. حالة الرصيد لا توقف فحوصات الفاتورة المالية.','Note: direct stock balance is insufficient or unverified; review the dispatch screen. Stock availability does not block invoice financial checks.'):live.reason==='EXPANDED_MAPPING_HOLD'?tr('بيانات الصنف أو وحدة القياس من دفترة غير مكتملة أو غير مطابقة.','Daftra item or unit data incomplete or mismatched.'):tr('تعذر إكمال المعاينة المباشرة؛ لا يوجد تصريح إرسال جديد.','Direct preview incomplete; no new dispatch approval.');result.textContent+='\n'+label;result.style.whiteSpace='pre-line';}}
    }catch(error){if(current())show(p09ReviewText('تعذر فحص طلب الإصدار. تحقق من الاتصال وتركيب التحديث والصلاحيات.','Unable to review issue request. Check connection, installation and permissions.'));}
    finally{if(seq===p09ReviewSerial){p09ReviewBusy=false;renderP09Confirmation();}}
  }
  async function saveP09Pilot(){
    const state=p09PilotReview,dialog=$('installationQuantityConfirmationDialog'),result=$('p09HandoffReviewStatus');
    if(!state||p09PilotBusy||p09ReviewBusy||$('saveInstallationQuantityConfirmation')?.disabled||!dialog?.open||state.r!==quantityCurrent||state.seq!==p09ReviewSerial||!p09ReviewAllowed()||quantityWorkspaceDirty||$('installationQuantityNoInvoice')?.checked||$('installationQuantityInvoiceNumber')?.value.trim()||$('installationQuantityAttachments')?.files?.length)return;
    const actor=window.CustomerAuth?.getState?.()?.user?.id||window.CustomerAuth?.getState?.()?.profile?.id;
    if(actor!==state.actor)return;
    const currentLines=[...document.querySelectorAll('.installation-confirmed-qty')].map(input=>({requestServiceId:input.dataset.requestServiceId,scheduledQuantity:Number(input.dataset.scheduled),executedQuantity:input.value.trim()===''?NaN:Number(input.value)}));
    if(JSON.stringify(currentLines)!==JSON.stringify(state.lines)){invalidateP09Review();renderP09Confirmation();return;}
    if(window.DaftraInvoiceWorkspace?.buildTag!=='P0922_R2'){result.hidden=false;result.textContent=p09ReviewText('يلزم تحديث البرنامج قبل إصدار الفاتورة.','Update the app before issuing an invoice.');return;}
    p09PilotBusy=true;renderP09Confirmation();
    let accepted=false;
    try{accepted=await window.DaftraInvoiceWorkspace?.confirm?.(state.data.generalEligible===true?p09ReviewText('تأكيد الموعد وإصدار فاتورة حقيقية في دفترة؟ سيتم قفل الطلب بعد الحفظ، وأي نتيجة إرسال غير مؤكدة ستحتاج استردادًا دون إعادة إرسال.','Confirm this appointment and issue a real Daftra invoice? The request will be locked; uncertain delivery requires recovery without resend.'):p09ReviewText('سيتم تأكيد الموعد الفعلي وحفظ طلب إصدار محمي. لن تُرسل فاتورة إلى دفترة، ولا يمكن التعديل اليدوي بعد الحفظ. متابعة؟','Confirm the real appointment and save a protected issue request? No Daftra invoice is sent. Manual edits will be locked.'));}catch{}
    if(!accepted||!dialog.open||state.r!==quantityCurrent||state.seq!==p09ReviewSerial||!p09ReviewAllowed()||quantityWorkspaceDirty||$('installationQuantityNoInvoice')?.checked||$('installationQuantityInvoiceNumber')?.value.trim()||$('installationQuantityAttachments')?.files?.length||state.actor!==(window.CustomerAuth?.getState?.()?.user?.id||window.CustomerAuth?.getState?.()?.profile?.id)||JSON.stringify([...document.querySelectorAll('.installation-confirmed-qty')].map(input=>({requestServiceId:input.dataset.requestServiceId,scheduledQuantity:Number(input.dataset.scheduled),executedQuantity:input.value.trim()===''?NaN:Number(input.value)})))!==JSON.stringify(state.lines)){p09PilotBusy=false;renderP09Confirmation();return;}
    p09PilotBusy=true;const submit=$('saveInstallationQuantityConfirmation');if(submit)submit.disabled=true;renderP09Confirmation();
    try{
      const queued=await window.InstallationsServiceSafe.prepareDaftraIssuePilot({id:state.r.id,visitId:state.r.visitId,groupVisitIds:state.r.groupVisitIds||[state.r.visitId],lines:state.lines,review:state.data,notes:$('installationQuantityConfirmationNotes')?.value||''});
      if(state.actor!==(window.CustomerAuth?.getState?.()?.user?.id||window.CustomerAuth?.getState?.()?.profile?.id))return;
      window.dispatchEvent(new CustomEvent('kyum-installation-quantities-confirmed',{detail:{requestId:state.r.id,action:'completed'}}));
      if(dialog.open&&quantityCurrent===state.r){
       window.DaftraInvoiceWorkspace?.beginHandoff?.({issueId:queued.id,revision:state.data.revision,actor:state.actor,issue:state.data.generalEligible===true});
       dialog.close();window.KYUMNavigation?.open?.('daftraIssueInvoice',{trustedNavigation:true});
      }
    }catch(error){if(dialog.open&&quantityCurrent===state.r&&state.actor===(window.CustomerAuth?.getState?.()?.user?.id||window.CustomerAuth?.getState?.()?.profile?.id)){invalidateP09Review();result.hidden=false;result.textContent=p09ReviewText('تعذر تأكيد النتيجة. راجع قائمة الإصدار قبل أي محاولة أخرى. ','Result could not be confirmed. Check the issue workspace before retrying. ')+String(error.message||'');}}
    finally{p09PilotBusy=false;if(submit)submit.disabled=false;renderP09Confirmation();}
  }
  function renderP09Confirmation(){
    const view=p09ConfirmationPresentation({english:lang()==='en',noInvoice:Boolean($('installationQuantityNoInvoice')?.checked),invoiceNumber:$('installationQuantityInvoiceNumber')?.value||'',paymentMethod:normalizePaymentMethod($('installationQuantityPaymentMethod')?.value||'')});
    if(p09ReviewAllowed()){
      view.p09ConfirmationMode=p09PilotReview?.data?.generalEligible===true?p09ReviewText('جاهز للإصدار','Ready to issue'):p09ReviewText('حسب أهلية الموعد','Subject to eligibility');
      view.p09AutoTitle=p09ReviewText('إصدار فاتورة دفترة','Issue Daftra invoice');
    }
    for(const [id,value] of Object.entries(view)){const el=$(id);if(el)el.textContent=value;}
    const auto=$('p09AutoInvoice');if(auto){
      const allowed=p09ReviewAllowed();
      auto.disabled=!allowed||p09ReviewBusy||p09PilotBusy||Boolean($('installationQuantityNoInvoice')?.checked)||Boolean($('installationQuantityInvoiceNumber')?.value.trim());
      if(allowed){
        auto.textContent=p09ReviewText('إعادة التحقق','Retry check');
        const hint=$('p09AutoHint');
        if(hint)hint.textContent=quantityWorkspaceDirty?p09ReviewText('احفظ التعديلات للتحقق من القيم النهائية.','Save changes to verify the final values.'):p09ReviewText('تتم المراجعة تلقائيًا. لن تصدر فاتورة إلا بعد موافقتك.','Readiness is checked automatically. Issuing requires your confirmation.');
      }
      auto.hidden=!allowed||p09ReviewBusy||Boolean(p09PilotReview)||quantityWorkspaceDirty||Boolean($('installationQuantityNoInvoice')?.checked)||Boolean($('installationQuantityInvoiceNumber')?.value.trim());
    }
    const match=$('p0925CustomerMatch');if(match){match.hidden=!p09ReviewAllowed();match.disabled=!p09ReviewAllowed()||p09ReviewBusy||p09PilotBusy||quantityWorkspaceDirty||Boolean($('installationQuantityNoInvoice')?.checked)||Boolean($('installationQuantityInvoiceNumber')?.value.trim());match.textContent=p09ReviewText('ربط عميل موجود في دفترة','Link existing Daftra customer');}
    const create=$('p0925CustomerCreate');if(create){create.hidden=!p09ReviewAllowed();create.disabled=!p09ReviewAllowed()||p09ReviewBusy||p09PilotBusy||quantityWorkspaceDirty||Boolean($('installationQuantityNoInvoice')?.checked)||Boolean($('installationQuantityInvoiceNumber')?.value.trim());create.textContent=p09ReviewText('إنشاء وربط عميل فردي في دفترة','Create and link individual Daftra customer');}
    const pilot=$('p09PilotSave');if(pilot){pilot.title=$('installationQuantityAttachments')?.files?.length?p09ReviewText('احفظ المرفقات أولًا عبر المسار المعتمد؛ لا يرفع اختبار النقل مرفقات جديدة.','New attachments are not uploaded by the handoff pilot.'):'';pilot.textContent=p09PilotReview?.data?.generalEligible===true?p09ReviewText('تأكيد وإصدار فاتورة دفترة','Confirm and issue Daftra invoice'):p09ReviewText('تأكيد وحفظ طلب الإصدار التجريبي','Confirm and queue pilot invoice');pilot.hidden=!p09PilotReview;pilot.disabled=!p09PilotReview||p09PilotBusy||p09ReviewBusy||!p09ReviewAllowed()||quantityWorkspaceDirty||Boolean($('installationQuantityAttachments')?.files?.length)||Boolean($('installationQuantityNoInvoice')?.checked)||Boolean($('installationQuantityInvoiceNumber')?.value.trim());}
  }
  function syncNoInvoiceOption(){
    const checkbox=$("installationQuantityNoInvoice"),invoice=$("installationQuantityInvoiceNumber"),payment=$("installationQuantityPaymentMethod");
    if(!checkbox||!invoice||!payment)return;
    checkbox.disabled=!p09NoInvoiceAllowed();if(checkbox.disabled)checkbox.checked=false;
    if(checkbox.checked){invoice.value="";invoice.disabled=true}else invoice.disabled=false;
    // طريقة الدفع تخص التحصيل نفسه وليست مرتبطة بوجود رقم فاتورة، لذلك تظل قابلة للمراجعة دائمًا.
    payment.disabled=false;
    renderP09Confirmation();
  }
  function renderQuantityAttachmentField(){
    const input=$("installationQuantityAttachments"),summary=$("installationQuantityAttachmentsSummary"),button=$("viewInstallationQuantityAttachments");
    if(input)input.value="";
    const count=quantityCurrent?completionAttachments(quantityCurrent).length:0;
    if(summary)summary.textContent=count?t('appointments.completion.currentAttachments','Current attachments: {count}',{count}):t('appointments.completion.noAttachments','No current attachments');
    if(button){button.classList.toggle('hidden',count<=0);button.textContent=t('appointments.completion.viewAttachmentsCount','View current attachments ({count})',{count});}
  }
  function renderWorkspace(detail){
    quantityDetail=detail;
    const body=$('installationQuantityServiceEditorBody');
    body.innerHTML=(detail.services||[]).map(serviceEditorRowHtml).join('')||serviceEditorRowHtml();
    $('installationQuantityDiscountAmount').value=Number(detail.discountAmount||0).toFixed(2);
    const storedAmount=Math.max(0,Number(detail.collection?.amountCollected||0));
    $('installationQuantityAmountCollected').value=storedAmount.toFixed(2);
    const payment=normalizePaymentMethod(detail.collection?.paymentMethod||'');
    const paymentSelect=$('installationQuantityPaymentMethod');
    if(paymentSelect){
      if(payment&&![...paymentSelect.options].some(option=>option.value===payment))paymentSelect.insertAdjacentHTML('beforeend',`<option value="${esc(payment)}">${esc(payment)}</option>`);
      paymentSelect.value=payment;
    }
    $('installationQuantityInvoiceNumber').value=detail.collection?.invoiceNumber||'';
    $('installationQuantityInvoiceDate').value=detail.collection?.invoiceDate||detail.scheduledDate||quantityCurrent?.scheduledDate||today();
    $('installationQuantityCollectionNotes').value=detail.collection?.notes||'';
    const noInvoice=$('installationQuantityNoInvoice');if(noInvoice)noInvoice.checked=Boolean(detail.collection?.withoutInvoice);
    syncNoInvoiceOption();
    syncWorkspaceFinancials();
    renderQuantityAttachmentField();
    quantityWorkspaceDirty=false;
  }
  function renderCollectionRecoveryState(state){
    quantityCollectionRecoveryState=state||null;
    const panel=$('installationQuantityCollectionRecovery'),message=$('installationQuantityCollectionRecoveryMessage'),button=$('confirmInstallationQuantityCollectionRecovery');
    if(!panel)return;
    const eligible=Boolean(state?.eligible)&&!state?.confirmed;
    panel.classList.toggle('hidden',!eligible);
    if(message&&eligible)message.textContent=uiMessage(state?.reason,t('appointments.completion.recoveryReason','This visit ended before the collection-stage marker was recorded. Review amount and payment method, then confirm the recorded stage.'));
    if(button)button.disabled=!eligible;
  }
  async function refreshCollectionRecoveryState(){
    if(!quantityCurrent?.id||!quantityCurrent?.visitId){renderCollectionRecoveryState(null);return null;}
    const state=await window.InstallationsServiceSafe.completionCollectionRecoveryState(quantityCurrent.id,quantityCurrent.visitId);
    renderCollectionRecoveryState(state);
    return state;
  }
  async function reloadWorkspaceQuantities(){invalidateP09Review();const quantities=await window.InstallationsServiceSafe.completionQuantitySummary(quantityCurrent.id,quantityCurrent.visitId||null,quantityCurrent.groupVisitIds||[]);quantityCurrent.quantities=quantities;$('installationQuantityLines').innerHTML=quantities.map(quantityLineHtml).join('')||`<p class="empty-state">${esc(t('appointments.completion.validation.noServicesToConfirm','No services are available for confirmation.'))}</p>`;syncQuantityResults()}
  async function saveWorkspace(){const services=collectWorkspaceServices();if(p0931&&!p0931CheckGrossDraft(services))throw Error(p09ReviewText('اختر أسعارًا يمكن حفظها قبل تعديل المبالغ.','Choose supported prices before saving edited amounts.'));if(!services.length)throw new Error(t('appointments.completion.validation.addService','Add at least one service.'));if(services.some(x=>!x.serviceTypeId||!Number.isInteger(x.quantity)||x.quantity<1||!Number.isFinite(x.unitPrice)||x.unitPrice<0))throw new Error(t('appointments.completion.validation.services','Review service type, quantity, and price for all services.'));const existingIds=new Set();for(const x of services){if(!x.requestServiceId)continue;if(existingIds.has(x.requestServiceId))throw new Error(t('appointments.completion.error.serviceLineIdentity','Unable to uniquely identify the service row. Reopen the dialog and try again.'));existingIds.add(x.requestServiceId)}const f=workspaceFinancials();if(!confirmationDiscountValid())throw Error(confirmationDiscountError());if(!f.valid)throw Error(p09ReviewText('راجع قيم الأسعار والخصم والكميات.','Review price, discount and quantity values.'));const amountDisplay=readCollectionAmount();if(moneyCents(amountDisplay)>moneyCents(f.final))throw new Error(t('appointments.completion.validation.collectionExceedsFinal','تعذر الحفظ: المبلغ المحصل أكبر من الإجمالي النهائي بعد تعديل الخدمات أو الأسعار أو الخصم. راجع قيمة التحصيل قبل الحفظ.'));const noInvoice=Boolean($('installationQuantityNoInvoice')?.checked);const payment=normalizePaymentMethod($('installationQuantityPaymentMethod').value);if(amountDisplay>0&&!payment)throw new Error(t('appointments.completion.validation.paymentRequired','Select a payment method before confirming the collection stage.'));const invoiceNumber=noInvoice?'':$('installationQuantityInvoiceNumber').value.trim();await window.InstallationsServiceSafe.saveCompletionWorkspace({id:quantityCurrent.id,visitId:quantityCurrent.visitId||null,services,discountAmount:f.discount,collection:{amountCollected:amountDisplay,paymentMethod:payment,invoiceNumber,notes:$('installationQuantityCollectionNotes').value.trim()}});quantityDetail=await window.InstallationsServiceSafe.requestEditDetail(quantityCurrent.id,{financialReadback:true});renderWorkspace(quantityDetail);await reloadWorkspaceQuantities();quantityWorkspaceDirty=false}

  function requireQuantityDialog(){
    const ids=[
      "installationQuantityConfirmationDialog","installationQuantityConfirmationForm","installationQuantityRequestLabel",
      "installationQuantityLines","installationQuantityRemainingTotal","installationQuantityRemainingActionWrap",
      "installationQuantityRemainingAction","installationQuantityRescheduleDate","installationQuantityRescheduleTime",
      "installationQuantityConfirmationNotes","installationQuantityConfirmationStatus","saveInstallationQuantityConfirmation",
      "installationQuantityServiceEditorBody","installationQuantityDiscountAmount","installationQuantityAmountCollected",
      "installationQuantityPaymentMethod","installationQuantityCollectionStatus","installationQuantityInvoiceNumber",
      "installationQuantityInvoiceDate","installationQuantityNoInvoice","installationQuantityAttachments","installationQuantityAttachmentsSummary","viewInstallationQuantityAttachments","saveInstallationQuantityWorkspace",
      "installationQuantityCollectionRecovery","confirmInstallationQuantityCollectionRecovery"
    ];
    const missing=ids.filter(id=>!$(id));
    if(missing.length)throw new Error(t('appointments.completion.error.missingUi','Unable to open quantity confirmation: interface elements are incomplete ({items}).',{items:missing.join(', ')}));
  }

  // P09.31 development branch: step shell, real customer verification and inline confirmation.
  let p0931=null;
  const p0931Actor=()=>window.CustomerAuth?.getState?.()?.user?.id||window.CustomerAuth?.getState?.()?.profile?.id;
  async function p0931Mode(record){
    const actor=p0931Actor();
    if(!actor||navigator.onLine===false||window.CustomerAuth?.getState?.()?.offline)throw Error('P0931_MODE_UNAVAILABLE');
    const {data:d,error}=await window.customerSupabase.rpc('daftra_p0931_confirmation_mode',{p_request:record.id});
    if(error||actor!==p0931Actor()||d?.code!=='P0931_CONFIRMATION_MODE'||d.dispatchAllowed!==false||!['manual','simulation'].includes(d.requested_mode)||!['manual','simulation','controlled'].includes(d.selected_mode)||typeof d.controlled_enabled!=='boolean'||d.controlled_enabled!==(d.selected_mode==='controlled')||(d.controlled_enabled?d.requested_mode!=='manual':d.requested_mode!==d.selected_mode)||!Number.isSafeInteger(d.revision)||d.revision<0||!Number.isSafeInteger(d.controlled_generation)||d.controlled_generation<0)throw Error('P0931_MODE_UNAVAILABLE');
    const {data:policy,error:policyError}=await window.customerSupabase.rpc('p10_contract_confirmation_policy',{p_request:record.id});
    if(policyError||actor!==p0931Actor()||policy?.request_id!==record.id||!['ordinary','contract_credit'].includes(policy.kind)||policy.kind==='contract_credit'&&(typeof policy.invoice_ready!=='boolean'||!/^\d{1,12}\.\d{2}$/.test(policy.agreed_value||'')))throw Error('P10_CONFIRMATION_POLICY_UNAVAILABLE');
    return {actor,mode:d.selected_mode,revision:d.revision,generation:d.controlled_generation,policy};
  }
  function p0931El(tag,cls,text){const n=document.createElement(tag);if(cls)n.className=cls;if(text!=null)n.textContent=text;return n}
  function p0931Btn(label,fn,cls='secondary-btn'){const n=p0931El('button',cls,label);n.type='button';n.addEventListener('click',fn);return n}
  function p0931Field(label,value){const n=p0931El('div','p0931-field');n.append(p0931El('small','',label),p0931El('strong','',String(value??'—')||'—'));return n}
  function p0931Same(w){return p0931===w&&w.record===quantityCurrent&&w.mode.actor===p0931Actor()&&w.dialog.open}
  async function p0931CheckMode(w){const m=await p0931Mode(w.record);if(!p0931Same(w)||m.mode!=='controlled'||m.actor!==w.mode.actor||m.revision!==w.mode.revision||m.generation!==w.mode.generation||JSON.stringify(m.policy)!==JSON.stringify(w.mode.policy))throw Error('P0931_MODE_CHANGED')}
  function p0931Reset(){const w=p0931;if(!w)return;p0931=null;$('installationQuantityDiscountAmount').readOnly=false;$('installationQuantityAmountCollected').readOnly=false;$('installationQuantityPaymentMethod').disabled=false;w.dialog.classList.remove('p0931-live');w.dialog.removeAttribute('data-p0931-page');for(const field of w.netFields||[])field.classList.remove('p0931-net-hidden');w.priceHead?.classList.remove('p0931-price-head');for(const n of w.nodes)n.remove();for(const [n,old] of w.original){if(old===null)n.removeAttribute('data-p0931-step');else n.setAttribute('data-p0931-step',old)}}
  async function p0931Invoke(w,action){const {data,error}=await window.customerSupabase.functions.invoke('daftra-execution',{body:{action,requestNumber:w.record.requestNumber}});if(error||!data)throw Error('P0931_RESULT_UNCONFIRMED');return data}
  async function p0931Customer(w,create=false){
    if(!p0931Same(w)||w.busy||w.route!=='invoice'||!p09ReviewAllowed()||w.uncertain||create&&!w.canCreate)return;
    const tr=p09ReviewText;
    if(create&&!(await window.DaftraInvoiceWorkspace?.confirm?.(tr('إنشاء العميل الفردي وربطه بدفترة؟ لن تصدر فاتورة الآن.','Create and link the individual customer? No invoice will be issued now.'))))return;
    if(!p0931Same(w)||w.busy||w.route!=='invoice')return;
    w.busy=true;w.ready=false;w.canCreate=false;w.message='';w.states=create?['done','running','waiting']:['running','waiting','waiting'];p0931Paint(w);
    let write=false;
    try{
      await p0931CheckMode(w);
      if(create){write=true;const d=await p0931Invoke(w,'customer_create_individual');if(d.status!=='LINKED'||d.dispatchAllowed!==false||![0,1].includes(d.remoteWrites))throw Error('CREATE_HOLD');write=false;w.states=['done','done','running'];p0931Paint(w)}
      const valid=d=>d?.status==='READ_ONLY'&&d.requestNumber===w.record.requestNumber&&d.dispatchAllowed===false&&d.writeAttempts===0&&d.customer?.searchComplete===true;
      let d=await p0931Invoke(w,'appointment_preflight');if(!p0931Same(w)||!valid(d))throw Error('READ_HOLD');
      if(d.customer.reason==='EXISTING_LINK_REVIEW_READY'&&!create){
        w.states=['done','running','waiting'];p0931Paint(w);await p0931CheckMode(w);write=true;
        const link=await p0931Invoke(w,'customer_match_link');if(link.status!=='LINKED'||link.remoteWrites!==0||link.dispatchAllowed!==false)throw Error('LINK_HOLD');write=false;
        w.states=['done','done','running'];p0931Paint(w);d=await p0931Invoke(w,'appointment_preflight');
      }
      if(!p0931Same(w)||!valid(d))throw Error('READ_HOLD');
      w.customerProfile=d.customer.profile&&typeof d.customer.profile==='object'?d.customer.profile:null;
      if(d.customer.reason==='LINK_IDENTITY_MATCH'){w.ready=true;w.states=['done',w.states[1]==='done'?'done':'skipped','done'];w.message=tr('تم التحقق من ارتباط العميل بدفترة.','Daftra customer link verified.')}
      else if(d.customer.reason==='CUSTOMER_CREATION_REVIEW_READY'&&!create){w.canCreate=true;w.states=['done','waiting','waiting'];w.message=tr('لا يوجد عميل مطابق في البحث المكتمل.','No matching customer in the completed search.')}
      else throw Error('IDENTITY_HOLD');
    }catch{if(p0931Same(w)){w.uncertain=write;const i=w.states.indexOf('running');w.states[i>=0?i:2]='hold';w.message=write?tr('نتيجة الربط أو الإنشاء غير مؤكدة؛ لا تكرر العملية قبل الاسترداد.','Link or creation unconfirmed; do not repeat before recovery.'):tr('تعذر التحقق من العميل أو تغير وضع التشغيل.','Customer verification failed or operating mode changed.')}}
    finally{if(p0931Same(w)){w.busy=false;p0931Paint(w)}}
  }



  // Exact four-decimal gross price is derived from the stored two-decimal net.
  // Do not silently round a requested gross unit into a different line total.
  function p0931GrossUnits(value){
    const v=String(value??'').trim().replace(/^\.(?=\d)/,'0.');
    if(!/^\d{1,8}(?:\.\d{0,4})?$/.test(v))return null;
    const [a,b='']=v.split('.');return BigInt(a)*10000n+BigInt(b.padEnd(4,'0'));
  }
  function p0931GrossText(net){
    const value=String(net??'').trim();
    if(!/^\d{1,8}(?:\.\d{1,2})?$/.test(value))return '';
    const [a,b='']=value.split('.'),n=BigInt(a)*100n+BigInt(b.padEnd(2,'0')),g=n*115n;
    return String(g/10000n)+'.'+String(g%10000n).padStart(4,'0').replace(/(\d{2})0{1,2}$/,'$1');
  }
  function p0931GrossToNet(gross,quantity){
    const g=p0931GrossUnits(gross);
    if(g===null||!Number.isSafeInteger(quantity)||quantity<1||quantity>999999)return null;
    const n=(g+57n)/115n,q=BigInt(quantity),round=v=>(v+50n)/100n;
    if(n>1000000000n||round(g*q)!==round(n*115n*q))return null;
    return String(n/100n)+'.'+String(n%100n).padStart(2,'0');
  }
  function p0933NetChoices(gross,quantity,route){
    const g=p0931GrossUnits(gross);
    if(g===null||!Number.isSafeInteger(quantity)||quantity<1||quantity>999999)return [];
    const q=BigInt(quantity),round=v=>(v+50n)/100n,nearest=(g+57n)/115n;
    const choices=route==='no'?[nearest,g/115n,(g+114n)/115n]:[nearest];
    return [...new Set(choices)].filter(n=>n>=0n&&n<=1000000000n).map(n=>({net:String(n/100n)+'.'+String(n%100n).padStart(2,'0'),cents:n,lineDifference:Number(round(n*115n*q)-round(g*q))})).filter(x=>Math.abs(x.lineDifference)<=(route==='no'?1:0));
  }
  function p0933PricePlan(lines,route){
    if(!lines.length||lines.length>200)return null;
    const groups=lines.map(l=>p0933NetChoices(l.gross,l.quantity,route));
    if(groups.some(g=>!g.length))return null;
    const target=(lines.reduce((a,l)=>a+p0931GrossUnits(l.gross)*BigInt(l.quantity),0n)+50n)/100n;
    const totals=groups.map((g,i)=>g[0].cents*BigInt(lines[i].quantity)),baseline=totals.reduce((a,b)=>a+b,0n);
    const rounded=n=>(n*115n+50n)/100n;
    if(rounded(baseline)===target)return groups.map(g=>g[0]);
    if(route!=='no')return null;
    // Search bounded alternative cent representations; prefer the nearest baseline and fewest altered rows.
    let states=new Map([[0n,[]]]);
    for(let i=0;i<groups.length;i++){
      const q=BigInt(lines[i].quantity),next=new Map();
      for(const [delta,picks] of states)for(const c of groups[i]){
        const d=delta+c.cents*q-totals[i],p=[...picks,c];
        const old=next.get(d);
        if(!old||p.reduce((a,x,j)=>a+(x.net!==groups[j][0].net),0)<old.reduce((a,x,j)=>a+(x.net!==groups[j][0].net),0))next.set(d,p);
        if(next.size>4096)return null;
      }
      states=next;
    }
    for(const [delta,picks] of states)if(rounded(baseline+delta)===target)return picks;
    return null;
  }
  function p0933PriceAlternatives(gross,quantity){
    const g=p0931GrossUnits(gross);
    if(g===null||!Number.isSafeInteger(quantity)||quantity<1||quantity>999999)return [];
    const q=BigInt(quantity);
    return [...new Set([g/115n,(g+114n)/115n])].filter(n=>n<=1000000000n).map(n=>{
      const net=window.PetatoeFinancialMath.decimal(n);
      return {gross:p0931GrossText(net),lineAmount:Number((n*115n*q+50n)/100n)/100};
    });
  }
  function p0933ApplyPricePlan(w){
    if(!w||w.execution)return;
    const rows=[...document.querySelectorAll('.installation-confirmation-service-row')],fields=rows.map(row=>({input:row.querySelector('.p0931-gross-input'),price:row.querySelector('.installation-confirmation-service-price'),qty:row.querySelector('.installation-confirmation-service-qty'),help:row.querySelector('.p0933-price-options')}));
    if(fields.some(x=>!x.input||!x.price||!x.qty||!x.help))return;
    const tr=p09ReviewText,lines=fields.map(x=>({gross:x.input.value,quantity:Number(x.qty.value)}));
    const plan=p0933PricePlan(lines,w.route);
    w.pricePending=!plan;
    const explain=tr('الإجمالي معلق لحين اختيار سعر قابل للحفظ. التحصيل المسجل يظل كما هو.','Choose a supported price to calculate the total. Recorded payments stay as entered.');
    w.priceMessage.hidden=Boolean(plan);
    w.priceMessage.textContent=plan?'':explain;
    fields.forEach((x,i)=>{
      const line=lines[i],candidate=plan?.[i];
      const needsAlternative=!plan&&(lines.length===1||!p0933NetChoices(line.gross,line.quantity,w.route).length);
      const alternatives=needsAlternative?p0933PriceAlternatives(line.gross,line.quantity):[];
      x.input.setAttribute('aria-invalid',String(!candidate));
      x.input.title=candidate?.lineDifference?tr('فرق تقريب في السطر مع تطابق الإجمالي.','The line rounds while the overall total matches.'):'';
      if(candidate)x.price.value=candidate.net;
      const out=rows[i].querySelector('.p0931-gross-output');
      if(out)out.textContent=candidate?money(Number((candidate.cents*115n*BigInt(line.quantity)+50n)/100n)/100):'—';
      const choices=alternatives.filter(option=>option.gross!==line.gross);
      x.help.replaceChildren();
      if(choices.length){
        x.help.append(p0931El('small','field-hint',tr('إجمالي السطر عند اختيار البديل','Line total with the selected alternative')));
        for(const choice of choices){
          const button=p0931Btn(money(choice.lineAmount),()=>{
            if(p0931!==w||w.busy||w.execution||w.page!==2)return;
            x.input.value=choice.gross;
            x.input.dispatchEvent(new Event('input',{bubbles:true}));
            x.input.focus();
          },'secondary-btn p0933-apply-price');
          button.title=tr('سعر الوحدة شامل الضريبة: ','VAT-inclusive unit price: ')+choice.gross;
          x.help.append(button);
        }
      }
    });
  }
  function p0931CheckGrossDraft(services){
    const rows=[...document.querySelectorAll('.installation-confirmation-service-row')];
    if(!Array.isArray(services)||!rows.length||rows.length!==services.length)return false;
    const plan=p0933PricePlan(rows.map((row,i)=>({gross:row.querySelector('.p0931-gross-input')?.value,quantity:services[i].quantity})),p0931?.route);
    return Boolean(plan&&plan.every((x,i)=>x.net===Number(services[i].unitPrice).toFixed(2)));
  }

  function p0931RefreshRows(w){
    if(p0931!==w||w.execution)return;
    const tr=p09ReviewText,table=$('installationQuantityServiceEditorBody').closest('table'),actual=[...document.querySelectorAll('.installation-confirmed-qty')];
    const heads=table.querySelector('thead tr');
    if(!heads.querySelector('.p0931-executed-head')){
      const th=p0931El('th','p0931-executed-head',tr('المنفذ','Executed'));heads.insertBefore(th,heads.children[2]);
      const gross=p0931El('th','p0931-gross-head',tr('الإجمالي شامل الضريبة','Total incl. VAT'));heads.insertBefore(gross,heads.lastElementChild);
      w.nodes.push(th,gross);const priceHead=heads.children[3];if(priceHead){const label=p0931El('span','p0931-gross-label',tr('سعر الوحدة شامل الضريبة','Unit price incl. VAT'));priceHead.append(label);w.nodes.push(label);priceHead.classList.add('p0931-price-head');w.priceHead=priceHead;}
    }
    for(const row of table.tBodies[0].rows){
      const original=actual.find(x=>x.dataset.requestServiceId===row.dataset.requestServiceId),qty=row.querySelector('.installation-confirmation-service-qty'),price=row.querySelector('.installation-confirmation-service-price');
      if(!row.querySelector('.p0931-gross-input')){
        const input=p0931El('input','p0931-gross-input');input.type='text';input.inputMode='decimal';input.dir='ltr';input.value=p0931GrossText(price.value);input.setAttribute('aria-label',tr('سعر الوحدة شامل الضريبة','Unit price including VAT'));price.classList.add('p0931-net-hidden');price.after(input);w.nodes.push(input);w.netFields.push(price);
        const help=p0931El('div','p0933-price-options');input.after(help);w.nodes.push(help);
        input.addEventListener('input',()=>{normalizeNumericInput(input);p0931SyncDraftUi(w,{markDirty:true})});
        row.querySelector('.installation-confirmation-service-type').addEventListener('change',()=>{if(p0931!==w)return;if(!input.value||Number(input.value)===0){const option=quantityOptions.serviceTypes.find(x=>String(x.id)===row.querySelector('.installation-confirmation-service-type').value);if(option&&Number(price.value||0)===0)price.value=Number(option.default_price||0).toFixed(2);input.value=p0931GrossText(price.value)}});
      }
      if(!row.querySelector('.p0931-executed-cell')){
        const td=p0931El('td','p0931-executed-cell'),input=p0931El('input','p0931-executed-input');
        input.type='text';input.inputMode='numeric';input.dir='ltr';input.value=original?.value??qty.value;input.setAttribute('aria-label',tr('الكمية المنفذة','Executed quantity'));
        input.addEventListener('input',()=>{normalizeNumericInput(input,{integer:true});const a=[...document.querySelectorAll('.installation-confirmed-qty')].find(x=>x.dataset.requestServiceId===row.dataset.requestServiceId);
          if(a){a.value=input.value;a.dataset.p0931Edited='true';syncQuantityResults()}else qty.value=input.value;
          syncWorkspaceFinancials();});
        td.append(input);row.insertBefore(td,price.closest('td'));w.nodes.push(td);
        const gd=p0931El('td','p0931-gross-cell'),out=p0931El('output','p0931-gross-output');gd.append(out);row.insertBefore(gd,row.lastElementChild);w.nodes.push(gd);
        qty.addEventListener('input',()=>{if(p0931!==w)return;const a=[...document.querySelectorAll('.installation-confirmed-qty')].find(x=>x.dataset.requestServiceId===row.dataset.requestServiceId);
          const q=quantityCurrent.quantities?.find(x=>x.requestServiceId===row.dataset.requestServiceId);
          const full=q&&Number(q.requestedQuantity)===Number(q.remainingQuantity)&&Number(q.scheduledCurrentQuantity||q.remainingQuantity)===Number(q.remainingQuantity);
          if(!a||full&&a.dataset.p0931Edited!=='true'){input.value=qty.value;if(a){a.value=qty.value;syncQuantityResults()}}
        });
      }
    }
    p0933ApplyPricePlan(w);
    const remaining=$('installationQuantityRemainingTotal');if(remaining)remaining.setAttribute('aria-live','polite');
  }

  function p0931ValidateReceiptRead(d){
    if(d?.code!=='P0931_CONFIRMATION_RECEIPTS'||d.dispatchAllowed!==false||!['verified','method_required','uncollected','review_required','replacement_draft'].includes(d.state)||!Array.isArray(d.rows)||d.rows.length>20)return false;
    if(d.state==='review_required')return d.rows.length===0;
    if(d.state==='replacement_draft')return d.rows.length===0&&/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(d.cycleId||'')&&/^\d{1,12}\.\d{2}$/.test(d.total||'')&&(d.method===null||['نقدي','تحويل بنكي','بطاقة','بطاقة / شبكة'].includes(d.method))&&(d.total==='0.00'||d.method!==null);
    if(d.state==='uncollected')return d.rows.length===0&&d.total==='0.00';
    if(!d.rows.length||!/^\d{1,12}\.\d{2}$/.test(d.total||''))return false;
    const seen=new Set();let sum=0n;
    for(const r of d.rows){
      if(!/^[1-9]\d{0,14}$/.test(r?.eventId||'')||seen.has(r.eventId)||!/^\d{1,12}\.\d{2}$/.test(r.amount||'')||!['نقدي','تحويل','تحويل بنكي','بطاقة','شبكة','بطاقة / شبكة','بطاقة/شبكة','دفع إلكتروني','دفع الكتروني','الدفع عن طريق الموقع','دفع عن طريق الموقع'].includes(r.method)||!Number.isFinite(Date.parse(r.collectedAt))||r.reference!==null&&typeof r.reference!=='string')return false;
      const n=BigInt(r.amount.replace('.',''));if(n<=0n)return false;sum+=n;seen.add(r.eventId);
    }
    return sum===BigInt(d.total.replace('.',''));
  }

  function p09ReplacementDraftAllowed(w,d=w?.receiptEvidence){
    return Boolean(w&&p0931ValidateReceiptRead(d)&&d.state==='replacement_draft'&&['invoice','no'].includes(w.route)&&w.mode.policy.kind!=='contract_credit'&&!w.pendingReceipts.length&&!w.receiptUncertain);
  }
  function p09ReplacementReadback(d,prior,amount,method){
    return p0931ValidateReceiptRead(d)&&d.state==='replacement_draft'&&d.cycleId===prior?.cycleId&&moneyCents(d.total)===moneyCents(amount)&&normalizePaymentMethod(d.method||'')===normalizePaymentMethod(method||'');
  }
  function p09ReplacementDraftCheck(w,amount,method,final){
    if(!p09ReplacementDraftAllowed(w)||!Number.isSafeInteger(moneyCents(amount))||!Number.isSafeInteger(moneyCents(final))||amount<0||moneyCents(amount)>moneyCents(final)||amount>0&&!['نقدي','تحويل بنكي','بطاقة','بطاقة / شبكة'].includes(method))throw Error('P09_REPLACEMENT_DRAFT_HOLD');
  }
  function p0931BatchDraft(w,amount,final){
    const rows=w?.pendingReceipts||[],d=w?.receiptEvidence;
    if(!rows.length)return {receipts:[],total:amount};
    if(!d||!['verified','uncollected'].includes(d.state)||!p0931ValidateReceiptRead(d)||d.rows.length+rows.length>20||moneyCents(amount)!==moneyCents(d.total))throw Error('P0931_RECEIPT_HISTORY_OR_TOTAL_HOLD');
    const known=new Set(d.rows.map(r=>String(r.reference||'').trim()).filter(Boolean));
    const receipts=[];let cents=BigInt(moneyCents(amount));
    for(const r of rows){
      const value=String(r.amount).trim(),ref=String(r.reference||'').trim();
      if(!/^\d{1,10}(?:\.\d{1,2})?$/.test(value)||!['نقدي','تحويل بنكي','بطاقة / شبكة'].includes(r.method)||ref.length>200||ref&&known.has(ref))throw Error('P0931_RECEIPT_INPUT');
      const n=moneyCents(value);if(!Number.isSafeInteger(n)||n<=0)throw Error('P0931_RECEIPT_INPUT');
      if(ref)known.add(ref);cents+=BigInt(n);
      receipts.push({amount:(n/100).toFixed(2),method:r.method,reference:ref||null});
    }
    if(cents>BigInt(moneyCents(final)))throw Error('P0931_RECEIPT_OVERPAYMENT');
    return {receipts,total:Number(cents)/100,expectedEvents:d.rows.map(r=>r.eventId)};
  }
  function p0931ReceiptDraftEnabled(w){
    return !w.busy&&!w.receiptUncertain&&w.mode.policy.kind!=='contract_credit'&&p09RouteAllowed(w.route)&&can('edit','installationExecution')&&['verified','method_required','uncollected'].includes(w.receiptEvidence?.state)&&w.record.visitId&&!w.execution;
  }
  function p0931PaintNewReceipts(w,box){
    const tr=p09ReviewText;
    if(!p0931ReceiptDraftEnabled(w))return;
    const head=p0931El('div','p0931-receipt-heading');
    const add=p0931Btn(tr('إضافة دفعة مستلمة فعليًا','Add funds actually received'),()=>{
      if(!p0931ReceiptDraftEnabled(w)||w.receiptEvidence.rows.length+w.pendingReceipts.length>=20)return;
      w.pendingReceipts.push({amount:'',method:'',reference:''});p0931Paint(w);
    });
    add.disabled=w.receiptEvidence.rows.length+w.pendingReceipts.length>=20;
    head.append(p0931El('h4','',tr('الدفعات الجديدة','New receipts')),add);
    box.append(head,p0931El('small','field-hint',tr('أضف الأموال المستلمة فعليًا فقط. تحفظ كل دفعة بسند مستقل عند التأكيد النهائي؛ الدفعات المسجلة مسبقًا لا تتغير.','Add only funds actually received. Each new receipt is saved independently on final confirmation; prior receipts are unchanged.')));
    const lock=w.route==='invoice'||w.pendingReceipts.length>0||w.receiptEvidence.rows.length>0;
    $('installationQuantityAmountCollected').readOnly=lock;$('installationQuantityPaymentMethod').disabled=lock;
    for(const [i,r] of w.pendingReceipts.entries()){
      const card=p0931El('div','p0931-grid p0931-receipt'),field=(label,node)=>{const l=p0931El('label','p0931-receipt-input');l.append(p0931El('small','',label),node);return l};
      const amount=p0931El('input','');amount.type='text';amount.inputMode='decimal';amount.dir='ltr';amount.value=r.amount;
      const method=p0931El('select','');
      for(const [value,label] of [['',tr('اختر طريقة الدفع','Choose payment method')],['نقدي',tr('نقدي','Cash')],['بطاقة / شبكة',tr('بطاقة / شبكة','Card')],['تحويل بنكي',tr('تحويل بنكي','Bank transfer')]]){const option=p0931El('option','',label);option.value=value;method.append(option)}method.value=r.method;
      const ref=p0931El('input','');ref.type='text';ref.maxLength=200;ref.value=r.reference;
      amount.addEventListener('input',()=>{r.amount=normalizeNumericInput(amount);p0931FinancialPreview(w)});
      method.addEventListener('change',()=>{r.method=method.value;p0931FinancialPreview(w)});
      ref.addEventListener('input',()=>{r.reference=ref.value});
      card.append(p0931El('strong','',tr('دفعة جديدة','New receipt')+' '+(i+1)),p0931Btn(tr('حذف الدفعة','Remove receipt'),()=>{w.pendingReceipts.splice(i,1);p0931Paint(w)}),field(tr('المبلغ','Amount'),amount),field(tr('طريقة الدفع','Payment method'),method),field(tr('مرجع القبض','Receipt reference'),ref));
      box.append(card);
    }
  }
  async function p0931AppendReceipts(w,d){
    if(!d.batch.receipts.length)return;
    await p0931CheckMode(w);
    const batch=w.batchId||(w.batchId=crypto.randomUUID());
    const {data,error}=await window.customerSupabase.rpc('daftra_p0931_append_confirmation_receipts',{
      p_request:w.record.id,p_visit:w.record.visitId,p_revision:w.mode.revision,p_generation:w.mode.generation,
      p_expected_total:d.amount,p_expected_final:d.f.final,p_expected_events:d.batch.expectedEvents,p_batch:batch,p_receipts:d.batch.receipts
    });
    if(error||!p0931Same(w)||data?.batchId!==batch||!p0931ValidateReceiptRead(data)||data.state!=='verified'||moneyCents(data.total)!==moneyCents(d.batch.total)||data.rows.length!==d.batch.expectedEvents.length+d.batch.receipts.length)throw Error('P0931_RECEIPT_BATCH_RESULT_UNCONFIRMED');
    const existing=data.rows.slice(0,d.batch.expectedEvents.length),added=data.rows.slice(existing.length);
    if(existing.some((r,i)=>r.eventId!==d.batch.expectedEvents[i])||added.some((r,i)=>r.amount!==d.batch.receipts[i].amount||normalizePaymentMethod(r.method)!==d.batch.receipts[i].method||String(r.reference||'')!==String(d.batch.receipts[i].reference||'')))throw Error('P0931_RECEIPT_BATCH_READBACK_HOLD');
    const detail=await window.InstallationsServiceSafe.requestEditDetail(w.record.id,{financialReadback:true});
    if(!p0931Same(w)||moneyCents(detail.collection?.amountCollected)!==moneyCents(data.total)||normalizePaymentMethod(detail.collection?.paymentMethod)!==d.batch.receipts.at(-1).method||detail.collection?.collectionStatus!==p0931CollectionStatus(p0931CollectionPreview(Number(data.total),[],d.f.final)))throw Error('P0931_RECEIPT_AGGREGATE_READBACK_HOLD');
    w.receiptEvidence=data;w.pendingReceipts=[];quantityDetail=detail;
    $('installationQuantityAmountCollected').value=Number(data.total).toFixed(2);
    const payment=$('installationQuantityPaymentMethod'),method=d.batch.receipts.at(-1).method;
    if(method&&![...payment.options].some(o=>o.value===method))payment.add(new Option(method,method));
    payment.value=method;
    d.amount=Number(data.total);d.payment=d.batch.receipts.at(-1).method;
    $('installationQuantityCollectionStatus').value=p0931CollectionStatus(p0931CollectionPreview(d.amount,[],d.f.final));
    if(!p0931SavedMatches(d))throw Error('P0931_FINAL_DATA_READBACK_HOLD');
  }

  function p09CorrectionDraft(proof,eventId,value,reason,storedFinal,draftFinal,newMethod=''){
    if(!p0931ValidateReceiptRead(proof)||!['verified','method_required'].includes(proof.state)||!/^\d{1,10}(?:\.\d{1,2})?$/.test(String(value).trim()))throw Error('P09_PREISSUE_INPUT');
    const row=proof.rows.find(r=>r.eventId===eventId),next=moneyCents(value),note=String(reason||'').trim();
    if(!row||!Number.isSafeInteger(next)||next<0||note.length<3||note.length>500||(!newMethod&&(next===moneyCents(row.amount)||proof.state==='method_required'))||(newMethod&&(!['نقدي','تحويل بنكي','بطاقة / شبكة'].includes(newMethod)||newMethod===normalizePaymentMethod(row.method)||next!==moneyCents(row.amount))))throw Error('P09_PREISSUE_INPUT');
    const total=moneyCents(proof.total)-moneyCents(row.amount)+next,stored=moneyCents(storedFinal),draft=moneyCents(draftFinal);
    if(storedFinal==null||draftFinal==null||!Number.isSafeInteger(stored)||!Number.isSafeInteger(draft)||!Number.isSafeInteger(total)||total<0||total>stored||total>draft)throw Error('P09_PREISSUE_AMOUNT_HOLD');
    const expected=proof.rows.map(r=>({...r,method:r.eventId===eventId&&newMethod?newMethod:r.method,amount:r.eventId===eventId?(next/100).toFixed(2):r.amount})).filter(r=>moneyCents(r.amount)>0);
    return {targetEvent:eventId,amount:(next/100).toFixed(2),reason:note,total,expected,events:proof.rows.map(r=>r.eventId),oldTotal:proof.total};
  }
  function p09CorrectionReadback(data,d,batch){
    return data?.batchId===batch&&typeof data.replay==='boolean'&&p0931ValidateReceiptRead(data)&&moneyCents(data.total)===d.total&&data.state===(d.total===0?'uncollected':d.expected.some(x=>normalizePaymentMethod(x.method)==='الدفع عن طريق الموقع')?'method_required':'verified')&&data.rows.length===d.expected.length&&data.rows.every((r,i)=>!d.events.includes(r.eventId)&&r.amount===d.expected[i].amount&&r.method===d.expected[i].method&&r.reference===d.expected[i].reference&&Date.parse(r.collectedAt)===Date.parse(d.expected[i].collectedAt));
  }
  function p09CorrectionAvailable(w){
    return p0931Same(w)&&p0931ReceiptDraftEnabled(w)&&!w.busy&&!w.receiptLoading&&!w.receiptUncertain&&!w.blockedExisting&&['verified','method_required'].includes(w.receiptEvidence?.state)&&!w.pendingReceipts.length;
  }
  async function p09CorrectReceipt(w,eventId,value,reason,newMethod=''){
    if(!p09CorrectionAvailable(w))return;
    const tr=p09ReviewText,notice=$('installationQuantityConfirmationStatus'),proof=w.receiptEvidence;
    let d;try{d=p09CorrectionDraft(proof,eventId,value,reason,quantityDetail?.finalAmount,workspaceFinancials().final,newMethod)}catch(e){status(notice,e.message==='P09_PREISSUE_AMOUNT_HOLD'?tr('المبلغ بعد التصحيح يجب ألا يتجاوز إجمالي الموعد المحفوظ أو النهائي.','The corrected amount must not exceed the saved or final appointment total.'):tr('أدخل مبلغًا صحيحًا مختلفًا وسبب التصحيح (3 أحرف على الأقل).','Enter a different valid amount and a correction reason (at least 3 characters).'),'error');return}
    const old=proof.rows.find(r=>r.eventId===eventId).amount;
    const accepted=await window.DaftraInvoiceWorkspace?.confirm?.(newMethod?tr('تغيير طريقة دفع ','Change payment method for ')+money(old)+tr(' من ',' from ')+normalizePaymentMethod(proof.rows.find(r=>r.eventId===eventId).method)+tr(' إلى ',' to ')+newMethod+tr('؟ سيُحفظ التصحيح في بيتاتو بنفس المبلغ والتاريخ دون إنشاء دفعة جديدة في دفترة.','? The amount and date stay unchanged. No new payment will be created in Daftra.'):tr('تصحيح المبلغ المسجل من ','Correct the recorded amount from ')+money(old)+tr(' إلى ',' to ')+money(d.amount)+tr('؟ هذا تصحيح لسجل قبض محلي قبل إصدار الفاتورة، وليس رد أموال أو قبضًا جديدًا في دفترة. سيظل الأصل محفوظًا.','? This corrects local pre-invoice receipt evidence; it does not refund or collect money in Daftra. Original evidence is retained.'));
    if(!accepted||!p09CorrectionAvailable(w)||w.receiptEvidence!==proof)return;
    w.busy=true;w.receiptCorrectionBusy=true;p0931Paint(w);let sent=false,definite=false,ambiguous=false;
    try{
      await p0931CheckMode(w);
      const batch=crypto.randomUUID(),params={p_request:w.record.id,p_visit:w.record.visitId,p_revision:w.mode.revision,p_generation:w.mode.generation,p_batch:batch,p_expected_events:newMethod?{events:d.events,newMethod}:d.events,p_expected_total:Number(d.oldTotal),p_target_event:d.targetEvent,p_new_amount:Number(d.amount),p_reason:d.reason};
      const invoke=()=>window.customerSupabase.rpc('daftra_p0931_correct_confirmation_receipt',params);
      sent=true;let response;
      try{response=await invoke()}catch{}
      if(!response||response.error&&!response.error.code){ambiguous=true;if(p0931Same(w)&&navigator.onLine!==false){try{response=await invoke()}catch{}}}
      if(!p0931Same(w))return;
      if(response?.error){definite=!ambiguous&&typeof response.error.code==='string'&&/^[0-9A-Z]{5}$/.test(response.error.code);throw Error(response.error.message||'P09_PREISSUE_RESULT_HOLD')}
      const data=response?.data;
      if(!p09CorrectionReadback(data,d,batch))throw Error('P09_PREISSUE_RESULT_HOLD');
      const detail=await window.InstallationsServiceSafe.requestEditDetail(w.record.id,{financialReadback:true});
      if(!p0931Same(w))return;
      const method=normalizePaymentMethod(data.rows.at(-1)?.method||'');
      if(moneyCents(detail.collection?.amountCollected)!==d.total||normalizePaymentMethod(detail.collection?.paymentMethod||'')!==method)throw Error('P09_PREISSUE_AGGREGATE_HOLD');
      quantityDetail=detail;w.receiptEvidence=data;
      $('installationQuantityAmountCollected').value=Number(data.total).toFixed(2);
      const payment=$('installationQuantityPaymentMethod');if(method&&![...payment.options].some(o=>o.value===method))payment.add(new Option(method,method));payment.value=method;
      syncWorkspaceFinancials();status(notice,newMethod?tr('تم حفظ طريقة الدفع والتحقق منها.','Payment method saved and verified.'):tr('تم حفظ تصحيح مبلغ التحصيل والتحقق منه.','Receipt amount correction saved and verified.'),'success');
    }catch(e){if(p0931Same(w)){
      if(sent&&!definite){w.receiptUncertain=true;w.receiptEvidence=null;status(notice,tr('نتيجة التصحيح غير مؤكدة. أغلق الموعد وافتحه للتحقق من المبلغ المحفوظ قبل أي إجراء آخر.','Correction result is unconfirmed. Reopen the appointment and verify the saved amount before proceeding.'),'error')}
      else status(notice,tr('لم يتم حفظ التصحيح: ','Correction not saved: ')+String(e.message||''),'error');
    }}
    finally{if(p0931Same(w)){w.busy=false;w.receiptCorrectionBusy=false;p0931Paint(w)}}
  }
  async function p0933SaveBeforeCorrection(w){
    if(!p09CorrectionAvailable(w))return;
    const tr=p09ReviewText,notice=$('installationQuantityConfirmationStatus'),proof=w.receiptEvidence;
    let draft;try{draft=p0931Draft();if(draft.attachments.length||draft.batch.receipts.length||draft.replacement||moneyCents(draft.amount)!==moneyCents(proof.total)||moneyCents(draft.f.final)<=moneyCents(quantityDetail?.finalAmount))throw Error('P0933_SAVE_SCOPE');}
    catch(e){status(notice,tr('راجع الأسعار والمبلغ المثبت، واحفظ قبل إضافة المرفقات أو الدفعات الجديدة.','Review prices and verified receipts; save before adding attachments or new receipts.'),'error');return}
    if(!await window.DaftraInvoiceWorkspace?.confirm?.(tr('حفظ الخدمات والأسعار المعدلة مع إبقاء الدفعات المثبتة دون تغيير؟','Save edited services and prices while retaining verified receipts unchanged?'))||!p09CorrectionAvailable(w)||w.receiptEvidence!==proof)return;
    w.busy=true;p0931Paint(w);
    try{
      await p0931CheckMode(w);if(!p0931SavedMatches(draft))throw Error('P0933_DRAFT_CHANGED');
      await saveWorkspace();if(!p0931Same(w))return;
      const {data,error}=await window.customerSupabase.rpc('daftra_p0931_confirmation_receipts',{p_request:w.record.id,p_visit:w.record.visitId});
      if(error||!p0931Same(w)||!p0931ValidateReceiptRead(data)||data.state!=='verified'||JSON.stringify(data.rows)!==JSON.stringify(proof.rows)||moneyCents(data.total)!==moneyCents(proof.total)||moneyCents(quantityDetail.finalAmount)!==moneyCents(draft.f.final)||!p0931SavedMatches(draft))throw Error('P0933_SERVICE_SAVE_READBACK_HOLD');
      // Restore explicitly edited execution quantities and the selected date after the service readback.
      p0931ExecutionLines(draft);
      const edited=new Set(draft.qty.filter(x=>x.explicit).map(x=>x.requestServiceId));for(const field of document.querySelectorAll('.installation-confirmed-qty'))if(edited.has(field.dataset.requestServiceId))field.dataset.p0931Edited='true';
      $('installationQuantityInvoiceDate').value=draft.invoiceDate;$('installationQuantityRemainingAction').value=draft.remainingAction;$('installationQuantityNoInvoice').checked=w.route==='no';syncNoInvoiceOption();
      w.receiptEvidence=data;status(notice,tr('تم حفظ الإجمالي الجديد دون تعديل الدفعات؛ يمكنك تصحيح الدفعة إن لزم.','New total saved without changing receipts; correct the receipt if needed.'),'success');
    }catch(e){if(p0931Same(w)){w.receiptUncertain=true;status(notice,tr('أعد فتح الموعد للتحقق من الإجمالي والدفعات قبل التصحيح.','Reopen the appointment to verify totals and receipts before correcting.'),'error')}}
    finally{if(p0931Same(w)){w.busy=false;p0931Paint(w)}}
  }
  function p09ReceiptCorrectionFields(w,r,g){
    if(!p09CorrectionAvailable(w))return;
    const tr=p09ReviewText,amount=p0931El('input',''),reason=p0931El('input',''),label=(text,node)=>{const l=p0931El('label','p0931-receipt-input');l.append(p0931El('small','',text),node);return l};
    if(w.receiptEvidence.rows.length>1){
      const method=p0931El('select','');
      method.add(new Option(tr('تصحيح طريقة الدفع','Correct payment method'),''));
      for(const [v,en] of [['نقدي','Cash'],['بطاقة / شبكة','Card'],['تحويل بنكي','Bank transfer']])if(v!==normalizePaymentMethod(r.method))method.add(new Option(tr(v,en),v));
      method.addEventListener('change',()=>{const v=method.value;method.value='';if(v)void p09CorrectReceipt(w,r.eventId,r.amount,tr('تصحيح طريقة الدفع عند التأكيد','Payment method correction at confirmation'),v)});
      g.append(label(tr('تعديل طريقة الدفعة','Change receipt method'),method));
    }
    if(w.receiptEvidence.state==='method_required')return;
    amount.type='text';amount.inputMode='decimal';amount.dir='ltr';amount.value=r.amount;
    reason.type='text';reason.maxLength=500;reason.placeholder=tr('مثال: خطأ في تسجيل المبلغ','Example: incorrect recorded amount');
    amount.addEventListener('input',()=>normalizeNumericInput(amount));
    const button=p0931Btn(tr('حفظ تصحيح مبلغ الدفعة','Save receipt amount correction'),()=>void p09CorrectReceipt(w,r.eventId,amount.value,reason.value));
    g.append(label(tr('المبلغ الصحيح','Correct amount'),amount),label(tr('سبب التصحيح','Correction reason'),reason),button);
    if(moneyCents(workspaceFinancials().final)>moneyCents(quantityDetail?.finalAmount)){
      g.append(p0931Btn(tr('حفظ الإجمالي المعدل أولًا','Save edited total first'),()=>void p0933SaveBeforeCorrection(w)),p0931El('small','field-hint',tr('احفظ الإجمالي الجديد قبل زيادة دفعة قديمة. إذا استلمت فرقًا جديدًا أضفه كدفعة مستقلة.','Save the new total before increasing an old receipt. Add newly received funds separately.')));
    }
  }

  function p0931PaintReceipts(w){
    const tr=p09ReviewText,box=w.receiptsPanel,d=w.receiptEvidence;box.replaceChildren(p0931El('h4','',tr('إيصالات التحصيل المسجلة','Recorded collection receipts')));
    if(w.mode.policy.kind==='contract_credit'){box.append(p0931El('p','field-hint',tr('جلسة عقد آجلة — لا يُسجل قبض على الموعد. الدفعات تسجل في العقد.','Contract credit session — no appointment receipt. Record payments on the contract.')));return;}
    if(w.receiptCorrectionBusy){box.append(p0931El('p','field-hint',tr('جاري حفظ تصحيح التحصيل والتحقق منه…','Saving and verifying receipt correction…')));return}
    if(w.receiptUncertain){box.append(p0931El('p','field-hint',tr('أغلق الموعد وافتحه للتحقق من نتيجة التصحيح.','Reopen the appointment to verify the correction result.')));return}
    if(w.receiptLoading){if(w.route==='invoice'){$('installationQuantityAmountCollected').readOnly=true;$('installationQuantityPaymentMethod').disabled=true;}box.append(p0931El('p','field-hint',tr('جاري التحقق من سجل القبض…','Verifying receipt history…')));return}
    if(d?.state==='replacement_draft'){
      const editable=p09ReplacementDraftAllowed(w,d)&&!w.busy&&p09RouteAllowed(w.route)&&can('edit','installationExecution');
      $('installationQuantityAmountCollected').readOnly=!editable;$('installationQuantityPaymentMethod').disabled=!editable;
      box.append(p0931El('p','field-hint',tr('تم عكس الفاتورة الأصلية والتحصيل المثبت. سجّل التحصيل الجديد حسب العملية الفعلية، واختر تأكيد الموعد بفاتورة جديدة أو بدون فاتورة. لن يعاد استخدام الإيصالات السابقة.','The original invoice and verified collection were reversed. Enter the new actual collection and confirm with a new invoice or without an invoice. Previous receipts will not be reused.')));return;
    }
    if(!d||d.state==='review_required'){if(w.route==='invoice'){$('installationQuantityAmountCollected').readOnly=true;$('installationQuantityPaymentMethod').disabled=true;}box.append(p0931El('p','field-hint',tr('سجل التحصيل يحتاج مراجعة؛ لا يتم إنشاء إيصال من المبلغ الإجمالي وحده.','Receipt history requires review; no receipt is created from the total alone.')));return}
    if(d.state==='uncollected'){box.append(p0931El('p','field-hint',tr('لا توجد إيصالات قبض مثبتة حتى الآن.','No verified collection receipts yet.')));p0931PaintNewReceipts(w,box);return}
    const list=p0931El('div','p0931-receipts');
    d.rows.forEach((r,i)=>{const g=p0931El('div','p0931-grid p0931-receipt');g.append(p0931Field(tr('الدفعة','Receipt')+' '+(i+1),money(r.amount)),p0931Field(tr('طريقة الدفع','Payment method'),normalizePaymentMethod(r.method)),p0931Field(tr('مرجع القبض','Reference'),r.reference||'—'),p0931Field(tr('تاريخ القبض','Collected at'),date(r.collectedAt)));p09ReceiptCorrectionFields(w,r,g);list.append(g)});
    box.append(list,p0931Field(tr('إجمالي الإيصالات المثبتة','Verified receipt total'),money(d.total)));
    if(d.rows.length>1)box.append(p0931El('p','field-hint',tr('الدفعات الأصلية محفوظة؛ يمكنك تصحيح مبلغ دفعة محددة أو تغيير طريقتها مع حفظ التاريخ وبقية الدفعات.','Original receipts are retained. Correct an amount or a method while keeping its date and other receipts.')));
    if(d.state==='method_required')box.append(p0931El('p','field-hint',tr('اختر طريقة الدفع الفعلية للدفعة الإلكترونية ثم وافق على التصحيح قبل المتابعة.','Choose the actual payment method and confirm the correction before continuing.')));
    else p0931PaintNewReceipts(w,box);
    const select=$('installationQuantityPaymentMethod');
    select.disabled=d.rows.length!==1||!p09CorrectionAvailable(w);
    if(!select.disabled)select.value=normalizePaymentMethod(d.rows[0].method);
  }
  async function p0931ReadReceipts(w){
    if(!p0931Same(w)||w.receiptLoading||!w.record.visitId)return;
    w.receiptLoading=true;p0931Paint(w);
    try{
      const {data,error}=await window.customerSupabase.rpc('daftra_p0931_confirmation_receipts',{p_request:w.record.id,p_visit:w.record.visitId});
      if(!p0931Same(w))return;
      if(error||!p0931ValidateReceiptRead(data))throw Error('P0931_RECEIPT_READ_HOLD');
      w.receiptEvidence=data;
      const multi=!p09ReplacementDraftAllowed(w,data)&&(w.route==='invoice'||data.state==='verified'&&data.rows.length>0||w.pendingReceipts.length>0);
      $('installationQuantityAmountCollected').readOnly=multi||w.mode.policy.kind==='contract_credit';$('installationQuantityPaymentMethod').disabled=multi||w.mode.policy.kind==='contract_credit';
    }catch{if(p0931Same(w))w.receiptEvidence=null}
    finally{if(p0931Same(w)){w.receiptLoading=false;p0931Paint(w)}}
  }

  function p0931CollectionPreview(base,receipts,final){
    const cents=moneyCents(base)+(receipts||[]).reduce((sum,r)=>sum+Math.max(0,moneyCents(Number(r.amount)||0)),0),total=moneyCents(final);
    return {amount:cents/100,outstanding:(total-cents)/100,status:cents>total?'over':cents<=0?'uncollected':cents===total?'full':'partial'};
  }
  function p0931CollectionStatus(p){
    return p.status==='over'?p09ReviewText('المبلغ يتجاوز الإجمالي','Amount exceeds total'):p.status==='full'?'محصل بالكامل':p.status==='partial'?'محصل جزئيًا':'غير محصل';
  }
  function p0931FinancialPreview(w){
    if(p0931!==w||w.execution)return;
    if(w.pricePending||!confirmationDiscountValid()){w.collectionSummary.replaceChildren();w.taxSummary.replaceChildren();return}
    const tr=p09ReviewText,financial=workspaceFinancials(),preview=p0931CollectionPreview(Number($('installationQuantityAmountCollected').value||0),w.pendingReceipts,financial.final),amount=preview.amount;
    $('installationQuantityCollectionStatus').value=p0931CollectionStatus(preview);
    w.collectionSummary.replaceChildren(p0931Field(tr('الإجمالي النهائي شامل الضريبة','Final total including VAT'),money(financial.final)),p0931Field(tr('المبلغ المحصل','Collected'),money(amount)),p0931Field(tr('المبلغ المتبقي','Outstanding'),money(preview.outstanding)),p0931Field(tr('حالة السداد — معاينة','Payment status — preview'),p0931CollectionStatus(preview)));
    const destination=p09ConfirmationPresentation({english:lang()==='en',paymentMethod:normalizePaymentMethod($('installationQuantityPaymentMethod').value||'')}).p09PaymentValue;
    if(w.route==='invoice'){
      const routes=[...(w.receiptEvidence?.state==='verified'?w.receiptEvidence.rows:[]),...(w.pendingReceipts||[])].map(r=>normalizePaymentMethod(r.method)).filter(Boolean);
      const destinations=[...new Set(routes.map(paymentMethod=>p09ConfirmationPresentation({english:lang()==='en',paymentMethod}).p09PaymentValue))];
      w.collectionSummary.append(p0931Field(tr('وجهات التحصيل — معاينة','Payment destinations — preview'),destinations.length?destinations.join(' | '):destination));
    }
    const net=window.PetatoeFinancialMath.netAfterVat(financial.final);
    w.taxSummary.replaceChildren(p0931Field(tr('الإجمالي شامل الضريبة قبل الخصم','Gross before discount'),money(financial.gross)),p0931Field(tr('الصافي بعد الخصم قبل الضريبة','Net after discount'),money(net)),p0931Field(tr('الضريبة بعد الخصم — معاينة','VAT after discount — preview'),money(financial.final-net)),p0931Field(tr('الإجمالي النهائي','Final total'),money(financial.final)));
  }
  function p0931SyncDraftUi(w,{markDirty=false}={}){
    if(p0931!==w||w.execution)return;
    p0931RefreshRows(w);
    if(!w.pricePending&&w.discountMode.value==='percent'){
      const pct=Math.max(0,Math.min(100,Number(w.discountPercent.value)||0));
      const input=$('installationQuantityDiscountAmount'),value=window.PetatoeFinancialMath.totals(collectWorkspaceServices(),pct,'percentage').discount.toFixed(2);if(input.value!==value){input.value=value;syncWorkspaceFinancials()}
    }
    syncWorkspaceFinancials({markDirty});
    p0931FinancialPreview(w);
    p0933PaintPriceDraft(w);
  }

  function syncConfirmationDiscount(event){
    normalizeNumericInput(event.target);
    if(p0931)p0931SyncDraftUi(p0931,{markDirty:true});
    else syncWorkspaceFinancials();
  }

  function p0931Draft(){
    if(!confirmationDiscountValid())throw Error(confirmationDiscountError());
    if(p0931?.pricePending)throw Error(p09ReviewText('اختر سعرًا قابلًا للحفظ قبل تعديل التحصيل.','Choose a supported price before editing the payment.'));
    const services=collectWorkspaceServices(),f=workspaceFinancials(),amount=readCollectionAmount(),payment=normalizePaymentMethod($('installationQuantityPaymentMethod').value);
    if(!f.valid||!services.length||services.some(x=>!x.serviceTypeId||!Number.isSafeInteger(x.quantity)||x.quantity<1||!Number.isFinite(x.unitPrice)||x.unitPrice<0))throw Error(p09ReviewText('راجع الخدمات والكميات والأسعار.','Review services, quantities and prices.'));
    if(p0931?.receiptEvidence?.state==='method_required')throw Error(p09ReviewText('صحّح طريقة الدفع الإلكترونية قبل المتابعة.','Correct the online payment method before continuing.'));
    if(p0931?.receiptUncertain)throw Error('P09_PREISSUE_RESULT_HOLD');
    if(p0931?.route==='invoice'&&(!p0931ValidateReceiptRead(p0931.receiptEvidence)||p0931.receiptEvidence.state==='review_required'))throw Error(p09ReviewText('تعذر التحقق من إيصالات التحصيل. أعد فتح الموعد قبل إصدار الفاتورة.','Receipt verification incomplete. Reopen the appointment before issuing.'));
    const replacement=p0931?.receiptEvidence?.state==='replacement_draft'?p0931.receiptEvidence:null;
    if(replacement)p09ReplacementDraftCheck(p0931,amount,payment,f.final);
    if(p0931?.route==='invoice'&&p0931.receiptEvidence?.state==='uncollected'&&amount!==0)throw Error('P0931_RECEIPT_HISTORY_OR_TOTAL_HOLD');
    if(p0931?.receiptEvidence?.state==='verified'&&p0931.receiptEvidence.rows.length>0&&(moneyCents(amount)!==moneyCents(p0931.receiptEvidence.total)||payment!==normalizePaymentMethod(p0931.receiptEvidence.rows.at(-1).method)))throw Error(p09ReviewText('لا يمكن تغيير إجمالي الدفعات المثبتة أو اختزالها إلى طريقة أخرى.','Verified split receipts cannot be changed or collapsed into a different method.'));
    if(p0931&&!p0931CheckGrossDraft(services))throw Error(p09ReviewText('راجع الأسعار الشاملة للضريبة: لا يمكن اعتماد سعر ينتج فرق تقريب.','Review VAT-inclusive prices: a rounding difference cannot be approved.'));
    if(moneyCents(amount)>moneyCents(f.final)||amount>0&&!payment)throw Error(p09ReviewText('راجع قيمة التحصيل وطريقة الدفع.','Review the collected amount and payment method.'));
    const qty=[...document.querySelectorAll('.installation-confirmed-qty')].map(x=>({requestServiceId:x.dataset.requestServiceId,scheduledQuantity:Number(x.dataset.scheduled),executedQuantity:x.value.trim()===''?NaN:Number(x.value),explicit:x.dataset.p0931Edited==='true'}));
    if(qty.some(x=>!Number.isSafeInteger(x.executedQuantity)||x.executedQuantity<0))throw Error(p09ReviewText('راجع الكميات المنفذة.','Review executed quantities.'));
    if(p0931?.mode.policy.kind==='contract_credit'&&(amount!==0||payment||p0931.pendingReceipts.length||p0931.receiptEvidence?.state!=='uncollected'||moneyCents(f.final)!==moneyCents(p0931.mode.policy.agreed_value)))throw Error('P10_CONTRACT_CREDIT_REVIEW_REQUIRED');
    const batch=p0931BatchDraft(p0931,amount,f.final);
    return {services,f,amount,payment,qty,batch,replacement,notes:$('installationQuantityConfirmationNotes').value.trim(),collectionNotes:$('installationQuantityCollectionNotes').value.trim(),attachments:[...($('installationQuantityAttachments').files||[])],remainingAction:$('installationQuantityRemainingAction').value,invoiceDate:$('installationQuantityInvoiceDate').value};
  }
  function p0931ServiceSignature(lines){return JSON.stringify(lines.map(x=>[String(x.serviceTypeId),Number(x.quantity),moneyCents(x.unitPrice)]).sort((a,b)=>JSON.stringify(a).localeCompare(JSON.stringify(b))))}
  function p0931SavedMatches(d){
    const f=workspaceFinancials();
    return d.services.every(x=>!x.requestServiceId||collectWorkspaceServices().some(y=>y.requestServiceId===x.requestServiceId&&y.serviceTypeId===x.serviceTypeId&&y.quantity===x.quantity&&moneyCents(y.unitPrice)===moneyCents(x.unitPrice)))&&p0931ServiceSignature(collectWorkspaceServices())===p0931ServiceSignature(d.services)&&(!quantityWorkspaceDirty&&quantityDetail?moneyCents(quantityDetail.finalAmount)===moneyCents(d.f.final):true)&&moneyCents(f.final)===moneyCents(d.f.final)&&moneyCents(f.discount)===moneyCents(d.f.discount)&&moneyCents(readCollectionAmount())===moneyCents(d.amount)&&normalizePaymentMethod($('installationQuantityPaymentMethod').value)===d.payment&&$('installationQuantityCollectionNotes').value.trim()===d.collectionNotes;
  }
  function p0931ExecutionLines(d){
    const kept=new Set(d.services.map(x=>x.requestServiceId).filter(Boolean));
    const edits=new Map(d.qty.filter(x=>x.explicit&&kept.has(x.requestServiceId)).map(x=>[x.requestServiceId,x.executedQuantity]));
    const fields=[...document.querySelectorAll('.installation-confirmed-qty')];
    for(const x of fields)if(edits.has(x.dataset.requestServiceId))x.value=String(edits.get(x.dataset.requestServiceId));
    const lines=fields.map(x=>({requestServiceId:x.dataset.requestServiceId,scheduledQuantity:Number(x.dataset.scheduled),executedQuantity:Number(x.value)}));
    if(!lines.length||[...edits.keys()].some(id=>!lines.some(x=>x.requestServiceId===id))||lines.some(x=>!Number.isSafeInteger(x.executedQuantity)||x.executedQuantity<0||x.executedQuantity>Number(quantityCurrent.quantities.find(q=>q.requestServiceId===x.requestServiceId)?.remainingQuantity??-1)))throw Error('P0931_QUANTITY_READBACK_HOLD');
    return lines;
  }
  function p0931PaintExecution(w){
    const tr=p09ReviewText,p=w.execution,box=w.review;box.replaceChildren(p0931El('h4','',tr('متابعة تأكيد الموعد','Confirmation progress')));
    const titles=w.route==='no'?[tr('حفظ البيانات النهائية','Save final data'),tr('اعتماد الكميات والتحصيل المحلي','Confirm local quantities and collection'),tr('تأكيد الموعد بدون فاتورة','Complete without invoice')]:[tr('حفظ الموعد والكميات النهائية','Save final appointment data'),tr('فحص العميل والأصناف والضريبة والتحصيل','Verify customer, items, tax and receipts'),tr('حجز العملية ومنع التكرار','Reserve and prevent duplicates'),tr('إصدار الفاتورة أو استرداد النتيجة','Issue or reconcile invoice'),tr('مطابقة الفاتورة والتحصيل والفاتورة الإلكترونية','Verify invoice, payment and electronic invoice'),tr('التحقق من القيود المحاسبية','Verify journals'),tr('الربط المحلي وإغلاق الطلب','Link and close request')];
    const renewalWaiting=p.state==='hold'&&p.reason==='AUTOMATIC_AUTHORIZATION_PENDING';
    const list=p0931El('ol','p0931-timeline');
    titles.forEach((label,i)=>{const state=p.state==='complete'||i<p.stage?'done':i===p.stage?p.state==='hold'&&!renewalWaiting?'hold':p.state==='running'?'running':'waiting':'waiting';const li=p0931El('li','p0931-'+state),dot=p0931El('span','p0931-dot',state==='done'?'✓':state==='hold'?'!':'');dot.setAttribute('aria-hidden','true');const msg=p0931El('div','');msg.append(p0931El('strong','',label),p0931El('small','',state==='done'?tr('تم التحقق','Verified'):state==='running'?tr('جاري التنفيذ…','In progress…'):state==='hold'?tr('توقف للمراجعة','Review required'):tr('في الانتظار','Pending')));li.append(dot,msg);list.append(li)});box.append(list);
    if(p.authorizationRefreshing===true&&p.state==='running')box.append(p0931El('p','field-hint',tr('جاري تجديد التصريح تلقائيًا لنفس الطلب المحفوظ؛ لا يلزم أي إجراء يدوي.','Refreshing authorization automatically for the same saved request; no manual action required.')));
    if(p.state==='complete')box.append(p0931El('strong','',w.route==='no'?tr('تم تأكيد الموعد بدون فاتورة.','Appointment confirmed without invoice.'):tr('تم إصدار الفاتورة وربطها: ','Invoice issued and linked: ')+String(p.invoiceNumber||'')));
    if(p.state==='hold'){if(p.reason==='CUSTOMER_NATIONAL_ADDRESS_REVIEW')box.append(p0931El('p','field-hint',tr('توقّف الإصدار قبل الإرسال لاختلاف العنوان الوطني. راجع المدينة والحي والرمز البريدي ورقم المبنى في بطاقة العميل بدفترة، ثم أعد فتح الموعد. لم تُنشأ فاتورة في هذه المحاولة.','Issuance stopped before dispatch. Check the city, district, postal code and building number in the Daftra client record, then reopen the appointment. This attempt did not create an invoice.')));else if(renewalWaiting)box.append(p0931El('p','field-hint',tr('طلب الإصدار محفوظ؛ يتجدد الاعتماد تلقائيًا. يمكنك متابعة نفس الطلب دون إعادة إنشائه.','The saved issue is intact; authorization refreshes automatically. Continue the same request without recreating it.')));else{box.append(p0931El('p','field-hint',tr('لم تكتمل العملية. لا تكرر الإصدار؛ راجع الحالة المحفوظة.','The operation is incomplete. Do not reissue; review saved state.')));if(['P0931_RECEIPT_AGGREGATE_READBACK_HOLD','P0931_RECEIPT_BATCH_RESULT_UNCONFIRMED'].includes(p.reason))box.append(p0931El('p','field-hint',tr('قد تكون الدفعة محفوظة بالفعل. أغلق الموعد وافتحه وراجع الإيصالات المثبتة قبل إضافة أي مبلغ جديد.','The receipt may already be saved. Reopen and check verified receipts before adding funds.')));if(p.reason==='P09_AUTHORIZATION_EVIDENCE_HOLD')box.append(p0931El('p','field-hint',tr('تعذر تجديد دليل الفوترة من دفترة. لم تبدأ مرحلة حجز الإصدار؛ راجع حالة الموعد والإيصالات المثبتة قبل المحاولة التالية.','Daftra billing evidence could not be refreshed. Issuance reservation has not begun; review the appointment and verified receipts before trying again.')));if(p.reason)box.append(p0931El('small','field-hint',String(p.reason)));}if(p.issueId)box.append(p0931Btn(renewalWaiting?tr('متابعة إصدار الفاتورة','Continue invoice issuance'):tr('فتح شاشة المتابعة والاسترداد','Open monitoring and recovery'),()=>{w.dialog.close();window.KYUMNavigation?.open?.('daftraIssueInvoice',{trustedNavigation:true})}));}
  }
  async function p0931Confirm(w){
    if(!p0931Same(w)||w.busy||w.receiptUncertain||w.execution||w.blockedExisting||!p09RouteAllowed(w.route)||w.route==='invoice'&&!w.ready)return;
    if(w.mode.policy.kind==='contract_credit'&&(w.route!=='invoice'||!w.mode.policy.invoice_ready))return;
    let d;try{d=p0931Draft()}catch(e){status($('installationQuantityConfirmationStatus'),e.message,'error');return}
    const tr=p09ReviewText,service=window.InstallationsServiceSafe;
    if(w.route==='invoice'&&typeof window.DaftraInvoiceWorkspace?.runInline!=='function'){status($('installationQuantityConfirmationStatus'),tr('يلزم تحديث البرنامج قبل الإصدار.','Update the application before issuance.'),'error');return}
    if(!await window.DaftraInvoiceWorkspace?.confirm?.(w.route==='invoice'?tr('حفظ القيم النهائية وتحديث بيانات العميل عند الحاجة وإثبات الدفعات المستلمة فعليًا وإصدار فاتورة حقيقية مرة واحدة؟','Save final values, update customer contact if needed, record funds actually received, and issue a real invoice once?'):tr('حفظ البيانات وإثبات الدفعات الجديدة المستلمة فعليًا وتأكيد الموعد بدون فاتورة دفترة؟','Save data, record newly received funds, and confirm without a Daftra invoice?')))return;
    if(!p0931Same(w)||w.busy||w.execution||!p09RouteAllowed(w.route))return;
    w.busy=true;w.execution={state:'running',stage:0};p0931Paint(w);
    const paint=(stage,state='running',extra={})=>{if(p0931Same(w)){w.execution={...w.execution,...extra,stage,state};p0931Paint(w)}};
    try{
      await p0931CheckMode(w);
      // Save the exact approved draft, then read back using existing workspace service.
      if(quantityWorkspaceDirty)await saveWorkspace();
      if(!p0931Same(w)||!p0931SavedMatches(d))throw Error('P0931_FINAL_DATA_READBACK_HOLD');
      if(d.replacement){
        const {data,error}=await window.customerSupabase.rpc('daftra_p0931_confirmation_receipts',{p_request:w.record.id,p_visit:w.record.visitId});
        if(error||!p0931Same(w)||!p09ReplacementReadback(data,d.replacement,d.amount,d.payment))throw Error('P09_REPLACEMENT_FINAL_READBACK_HOLD');
        w.receiptEvidence=data;
      }
      if(w.route==='invoice'){
        // Contact update follows explicit final confirmation, never runs on the no-invoice path.
        await p0931CheckMode(w);
        paint(1);
        const {data:updated,error}=await window.customerSupabase.functions.invoke('daftra-execution',{body:{action:'customer_update_linked',requestNumber:w.record.requestNumber,revision:w.mode.revision,generation:w.mode.generation}});
        if(!error&&p0931Same(w)&&updated?.reason==='CUSTOMER_NATIONAL_ADDRESS_REVIEW'&&updated.status==='HOLD'&&updated.remoteWrites===0&&updated.dispatchAllowed===false)throw Error('CUSTOMER_NATIONAL_ADDRESS_REVIEW');
        if(error||!p0931Same(w)||updated?.status!=='VERIFIED'||updated.dispatchAllowed!==false||![0,1].includes(updated.remoteWrites))throw Error('P0931_CUSTOMER_UPDATE_HOLD');
      }
      if(d.batch.receipts.length)await p0931AppendReceipts(w,d);
      $('installationQuantityNoInvoice').checked=w.route==='no';syncNoInvoiceOption();
      const lines=p0931ExecutionLines(d),groupVisitIds=w.record.groupVisitIds?.length?w.record.groupVisitIds:[w.record.visitId];
      const payload={id:w.record.id,visitId:w.record.visitId,groupVisitIds,lines,notes:d.notes,attachments:d.attachments};
      await p0931CheckMode(w);
      paint(1);
      if(w.route==='no'){
        if(!p09NoInvoiceAllowed())throw Error('P0932_NO_INVOICE_DENIED');
        const recovery=await refreshCollectionRecoveryState();if(recovery?.eligible&&!recovery?.confirmed)throw Error('P0931_COLLECTION_RECOVERY_REQUIRED');
        const decision=quantityDecision(),remainingAction=decision.remaining===0?'completed':!decision.mismatch&&quantityCurrent.nextScheduledVisit?'preserve_existing':d.remainingAction;
        if(!['completed','preserve_existing','return_to_schedule','append_to_next_visit'].includes(remainingAction)||!d.invoiceDate)throw Error('P0931_LOCAL_CONFIRMATION_HOLD');
        await service.confirmActualQuantitiesAndInvoice({...payload,remainingAction,schedule:null,invoiceNumber:'',invoiceDate:d.invoiceDate,withoutInvoice:true});
        if(!p0931Same(w))return;
        paint(3,'complete');
        window.dispatchEvent(new CustomEvent('kyum-installation-quantities-confirmed',{detail:{requestId:w.record.id,action:remainingAction,directInvoice:true}}));
        window.dispatchEvent(new CustomEvent('kyum-sales-invoice-created',{detail:{sourceType:'installation',requestId:w.record.id,visitId:w.record.visitId}}));
      }else{
        const review=await service.waitDaftraIssueReadiness(payload,{revision:w.mode.revision,isCurrent:()=>p0931Same(w),checkMode:()=>p0931CheckMode(w)});
        if(p0931Same(w)&&review.scopeReady===true&&review.revision===w.mode.revision&&review.generalEligible!==true&&review.evidenceRefresh==='hold')throw Error('P09_AUTHORIZATION_EVIDENCE_HOLD');
        if(!p0931Same(w)||review.generalEligible!==true||review.scopeReady!==true||review.revision!==w.mode.revision)throw Error('P0931_INVOICE_SCOPE_HOLD');
        await p0931CheckMode(w);paint(2);
        const queued=await service.prepareDaftraIssuePilot({...payload,review,authorizationRetry:{isCurrent:()=>p0931Same(w),checkMode:()=>p0931CheckMode(w)}});
        if(!p0931Same(w))return;w.execution.issueId=queued.id;
        // From this point the protected queue owns the final data. Never create a second request.
        const result=await window.DaftraInvoiceWorkspace.runInline({issueId:queued.id,revision:review.revision,actor:w.mode.actor,onProgress:p=>{if(p0931Same(w)&&p.state!=='complete')paint(Math.max(2,Math.min(6,p.stage)),p.state==='hold'?'hold':'running',p)}});
        if(!p0931Same(w))return;
        if(result.state==='complete'&&result.invoiceNumber){paint(7,'complete',result);window.dispatchEvent(new CustomEvent('kyum-installation-quantities-confirmed',{detail:{requestId:w.record.id,action:'completed'}}));}
        else paint(Math.max(2,Math.min(6,result.stage||2)),'hold',result);
      }
    }catch(e){if(p0931Same(w))paint(Math.min(w.route==='no'?2:6,w.execution?.stage||0),'hold',{reason:String(e?.message||'RESULT_UNCONFIRMED').slice(0,300)})}
    finally{if(p0931Same(w)){w.busy=false;p0931Paint(w)}}
  }

  function p0931Paint(w){
    if(p0931!==w)return;const tr=p09ReviewText;w.dialog.dataset.p0931Page=String(w.page);w.stepper.replaceChildren();
    [tr('نوع التأكيد','Confirmation type'),tr('الخدمات والأصناف','Services and items'),tr('التحصيل','Collection'),tr('المراجعة النهائية','Final review')].forEach((label,i)=>{const n=p0931El('div','p0931-step'+(i+1<=w.page?' is-active':''));if(i+1===w.page)n.setAttribute('aria-current','step');n.append(p0931El('span','p0931-step-number',i+1<w.page?'✓':String(i+1)),p0931El('small','',label));w.stepper.append(n)});
    w.invoice.classList.toggle('is-selected',w.route==='invoice');w.noInvoice.classList.toggle('is-selected',w.route==='no');w.invoice.setAttribute('aria-pressed',String(w.route==='invoice'));w.noInvoice.setAttribute('aria-pressed',String(w.route==='no'));w.noInvoice.disabled=w.busy||w.uncertain||w.blockedExisting||!p09NoInvoiceAllowed()||w.mode.policy.kind==='contract_credit';w.invoice.disabled=w.busy||w.uncertain||w.blockedExisting||!p09ReviewAllowed()||w.mode.policy.kind==='contract_credit'&&!w.mode.policy.invoice_ready;
    const box=w.customer;box.replaceChildren();box.hidden=w.route!=='invoice';
    if(!box.hidden){
      box.append(p0931El('h4','',tr('التحقق من العميل في دفترة','Daftra customer verification')));const flow=p0931El('ol','p0931-timeline');
      [tr('مطابقة بيانات العميل والبحث في دفترة','Verify identity and search Daftra'),tr('إنشاء أو ربط العميل عند الحاجة','Create or link customer if required'),tr('التحقق من الربط المحفوظ','Verify saved link')].forEach((label,i)=>{const state=w.states[i]||'waiting',li=p0931El('li','p0931-'+state),dot=p0931El('span','p0931-dot',state==='done'?'✓':state==='hold'?'!':'');dot.setAttribute('aria-hidden','true');const msg=p0931El('div','');msg.append(p0931El('strong','',label),p0931El('small','',state==='done'?tr('تم التحقق','Verified'):state==='running'?tr('جاري التنفيذ…','In progress…'):state==='hold'?tr('تحتاج مراجعة','Review required'):state==='skipped'?tr('غير مطلوب','Not required'):tr('في الانتظار','Pending')));li.append(dot,msg);flow.append(li)});box.append(flow);
      if(w.message)box.append(p0931El('p','field-hint',w.message));
      if(w.ready||w.canCreate){
        const p=w.customerProfile||{},g=p0931El('div','p0931-grid');
        g.append(p0931Field(tr('اسم العميل','Customer'),p.customer_name||w.record.customerName),p0931Field(tr('الجوال','Phone'),p.phone||w.record.customerPhone));
        if(p.customer_number)g.append(p0931Field(tr('رقم العميل في بيتاتو','PETATOE customer number'),p.customer_number));
        if(w.ready&&p.daftraId)g.append(p0931Field(tr('معرف حساب العميل في دفترة','Daftra customer account ID'),p.daftraId));
        if(p.city)g.append(p0931Field(tr('المدينة','City'),p.city));if(p.district)g.append(p0931Field(tr('الحي','District'),p.district));
        if(p.appointment_address||p.customer_address)g.append(p0931Field(tr('العنوان','Address'),p.appointment_address||p.customer_address));
        if(p.email)g.append(p0931Field(tr('البريد الإلكتروني','Email'),p.email));
        if(p.customer_type)g.append(p0931Field(tr('نوع العميل','Customer type'),p.customer_type));box.append(g)
      }
      if(w.canCreate&&!w.busy)box.append(p0931Btn(tr('إنشاء وربط العميل بدفترة','Create and link Daftra customer'),()=>void p0931Customer(w,true),'primary-btn'));
      if(!w.ready&&!w.busy&&!w.canCreate&&!w.uncertain)box.append(p0931Btn(tr('إعادة التحقق','Retry verification'),()=>void p0931Customer(w)));
    }
    w.back.textContent=w.page===1?tr('إلغاء','Cancel'):tr('السابق','Previous');w.back.disabled=w.busy;
    w.next.textContent=w.page===4?(w.route==='invoice'?tr('تأكيد وإصدار فاتورة دفترة','Confirm and issue Daftra invoice'):tr('تأكيد بدون فاتورة','Confirm without invoice')):tr('التالي','Next');
    w.next.disabled=w.busy||w.receiptUncertain||w.blockedExisting||Boolean(w.route&&!p09RouteAllowed(w.route))||w.page===3&&w.receiptLoading||w.page===1&&(!w.route||w.route==='invoice'&&!w.ready)||w.mode.policy.kind==='contract_credit'&&!w.mode.policy.invoice_ready;
    if(w.mode.policy.kind==='contract_credit'&&!w.execution){$('installationQuantityAmountCollected').readOnly=true;$('installationQuantityPaymentMethod').disabled=true;}
    if(w.page!==4&&!w.execution){p0931SyncDraftUi(w);if(w.page===3)p0931PaintReceipts(w)}
    if(w.page===4&&w.execution){w.back.disabled=true;w.next.disabled=w.busy;w.next.textContent=tr('إغلاق','Close');p0931PaintExecution(w);return}
    if(w.page===4){
      const f=workspaceFinancials(),preview=p0931CollectionPreview(Number($('installationQuantityAmountCollected').value||0),w.pendingReceipts,f.final),amount=preview.amount,g=p0931El('div','p0931-grid');w.review.replaceChildren(p0931El('h4','',tr('المراجعة النهائية','Final review')));
      g.append(p0931Field(tr('العميل','Customer'),w.record.customerName),p0931Field(tr('نوع التأكيد','Confirmation type'),w.route==='invoice'?tr('بفاتورة','With invoice'):tr('بدون فاتورة','Without invoice')),p0931Field(tr('الإجمالي','Total'),money(f.final)),p0931Field(tr('الخصم','Discount'),money(f.discount)),p0931Field(tr('المحصل','Collected'),money(amount)),p0931Field(tr('المتبقي','Outstanding'),money(preview.outstanding)),p0931Field(tr('حالة السداد — معاينة','Payment status — preview'),p0931CollectionStatus(preview)),p0931Field(tr('طريقة الدفع','Payment'),$('installationQuantityPaymentMethod').selectedOptions[0]?.textContent||'—'),p0931Field(tr('المرفقات الحالية والجديدة','Existing and new attachments'),completionAttachments(w.record).length+($('installationQuantityAttachments').files?.length||0)),p0931Field(tr('ملاحظات التحصيل','Collection notes'),$('installationQuantityCollectionNotes').value||'—'),p0931Field(tr('ملاحظات التأكيد','Confirmation notes'),$('installationQuantityConfirmationNotes').value||'—'));w.review.append(g);
      if(w.pendingReceipts?.length){g.append(p0931Field(tr('عدد الدفعات الجديدة','New receipt count'),w.pendingReceipts.length),p0931Field(tr('إجمالي الدفعات الجديدة','New receipt total'),money(w.pendingReceipts.reduce((s,r)=>s+Number(r.amount||0),0))))}
      if(w.receiptEvidence?.state==='verified'){g.append(p0931Field(tr('عدد إيصالات القبض المثبتة','Verified receipt count'),w.receiptEvidence.rows.length),p0931Field(tr('إجمالي الإيصالات','Receipt total'),money(w.receiptEvidence.total)))}
      const lines=p0931El('ul','');for(const line of collectWorkspaceServices()){const item=quantityOptions.serviceTypes.find(x=>String(x.id)===String(line.serviceTypeId));const actual=[...document.querySelectorAll('.installation-confirmed-qty')].find(x=>x.dataset.requestServiceId===line.requestServiceId);lines.append(p0931El('li','',serviceLabel(item)+' — '+tr('الكمية المعتمدة','Approved quantity')+': '+line.quantity+' | '+tr('المنفذ','Executed')+': '+(actual?.value??line.quantity)+' | '+p0931GrossText(Number(line.unitPrice).toFixed(2))+' '+tr('ريال شامل الضريبة','SAR incl. VAT')))}w.review.append(lines,p0931El('p','field-hint',tr('يتم الإصدار بالقيم النهائية المحفوظة بعد التحقق. الصرف المخزني مستقل عن الفوترة.','Issue uses verified final saved values. Stock issue remains independent.')));
    }
  }
  function p0933PriceDraftFields(w){
    const original=quantityDetail?.services||[];
    const services=collectWorkspaceServices();
    const rows=[...document.querySelectorAll('.installation-confirmation-service-row')];
    if(!services.length||services.length!==original.length||rows.length!==services.length)return null;
    const saved=new Map(original.map(item=>[String(item.requestServiceId||item.id||''),item]));
    const prices=[];
    for(const [i,line] of services.entries()){
      const originalLine=saved.get(line.requestServiceId);
      const input=rows[i].querySelector('.p0931-gross-input');
      const units=p0931GrossUnits(input?.value);
      if(!line.requestServiceId||!originalLine||String(originalLine.serviceTypeId)!==String(line.serviceTypeId)||
          Number(originalLine.quantity)!==line.quantity||units===null)return null;
      const grossUnit=String(units/10000n)+'.'+String(units%10000n).padStart(4,'0');
      prices.push({serviceId:line.requestServiceId,grossUnit});
      saved.delete(line.requestServiceId);
    }
    return prices;
  }

  function p0933PaintPriceDraft(w){
    if(!w.priceDraftPanel)return;
    const tr=p09ReviewText,panel=w.priceDraftPanel;
    panel.replaceChildren();
    panel.hidden=w.route!=='invoice'||w.mode.policy.kind!=='ordinary'||w.execution;
    if(panel.hidden)return;
    if(w.priceDraftNotice)panel.append(p0931El('p','field-hint',w.priceDraftNotice));
    const state=w.exactPriceDraft;
    if(!state)return;
    if(w.pricePending){
      const save=p0931Btn(tr('حفظ السعر الشامل كمسودة','Save VAT-inclusive price draft'),()=>void p0933ExactPriceDraft(w,true),'secondary-btn p0933-save-exact-draft');
      save.disabled=w.priceDraftBusy||w.busy||!p0933PriceDraftFields(w);
      panel.append(save);
      if(!p0933PriceDraftFields(w))panel.append(p0931El('small','field-hint',tr('مسودة السعر تخص بنود الموعد وكمياته المحفوظة.','The price draft uses the appointment’s saved items and quantities.')));
    }
    if(state.prices){
      const restore=p0931Btn(tr('استعادة الأسعار المحفوظة','Restore saved price draft'),()=>{
        if(!p0931Same(w)||w.priceDraftBusy||w.busy)return;
        const fields=p0933PriceDraftFields(w);
        if(!fields)return;
        const prices=new Map(state.prices.map(line=>[line.serviceId,line.grossUnit]));
        if(prices.size!==fields.length||fields.some(line=>!prices.has(line.serviceId)))return;
        for(const row of document.querySelectorAll('.installation-confirmation-service-row')){
          const input=row.querySelector('.p0931-gross-input');
          input.value=prices.get(row.dataset.requestServiceId);
        }
        p0931SyncDraftUi(w,{markDirty:true});
      },'secondary-btn p0933-restore-exact-draft');
      restore.disabled=w.priceDraftBusy||w.busy||!p0933PriceDraftFields(w);
      panel.append(restore);
    }
  }

  async function p0933ExactPriceDraft(w,save=false){
    if(!p0931Same(w)||w.priceDraftBusy||w.busy||w.route!=='invoice'||w.mode.policy.kind!=='ordinary'||!p09ReviewAllowed())return;
    const tr=p09ReviewText,prior=w.exactPriceDraft,prices=save?p0933PriceDraftFields(w):null;
    if(save&&(!prices||!prior||!w.pricePending))return;
    w.priceDraftBusy=true;
    p0933PaintPriceDraft(w);
    try{
      const params={p_request:w.record.id,p_visit:w.record.visitId};
      if(save)Object.assign(params,{p_prices:prices,p_expected_revision:prior.revision,p_input_token:prior.inputToken});
      const {data,error}=await window.customerSupabase.rpc('daftra_p0933d_exact_price_draft',params);
      if(!p0931Same(w))return;
      if(error)throw Error(error.message||'P0933D_PRICE_DRAFT_READ');
      const validPrice=p=>p&&typeof p.serviceId==='string'&&/^[0-9a-f-]{36}$/.test(p.serviceId)&&typeof p.grossUnit==='string'&&p0931GrossUnits(p.grossUnit)!==null;
      if(data?.status==='unavailable'&&!save)return;
      if(data?.status!=='ready'||data.dispatchAllowed!==false||!Number.isSafeInteger(data.revision)||data.revision<0||
          !/^[a-f0-9]{64}$/.test(data.inputToken||'')||!(data.prices===null||Array.isArray(data.prices)&&data.prices.every(validPrice)))throw Error('P0933D_PRICE_DRAFT_READ');
      if(save&&(data.revision!==prior.revision+1||data.inputToken!==prior.inputToken||!Array.isArray(data.prices)||data.prices.length!==prices.length||
          prices.some(line=>!data.prices.some(saved=>saved.serviceId===line.serviceId&&saved.grossUnit===line.grossUnit))))throw Error('P0933D_PRICE_DRAFT_READBACK');
      w.exactPriceDraft=data;
      if(save)w.priceDraftNotice=tr('اتحفظ السعر بالشكل اللي كتبته كمسودة للموعد. الفوترة والتحصيل لسه ما اتنفذوش.','The entered price was saved as an appointment draft. Invoicing and collection are pending.');
    }catch{
      if(!p0931Same(w)||!save)return;
      w.exactPriceDraft=null;
      w.priceDraftNotice=tr('تعذر تأكيد حفظ المسودة. أعد فتح الموعد للتحقق من النسخة المحفوظة.','Draft save could not be confirmed. Reopen the appointment to check the stored version.');
    }finally{
      if(p0931Same(w)){w.priceDraftBusy=false;p0933PaintPriceDraft(w)}
    }
  }

  function p0931Mount(record,mode){
    p0931Reset();const dialog=$('installationQuantityConfirmationDialog'),body=dialog.querySelector('.installation-quantity-confirmation-body'),actions=dialog.querySelector('.dialog-actions'),tr=p09ReviewText;
    const w={record,mode,dialog,page:1,route:'',ready:false,busy:false,uncertain:false,canCreate:false,blockedExisting:Boolean($('installationQuantityInvoiceNumber').value.trim()),states:[],message:'',original:[],nodes:[],netFields:[],pendingReceipts:[],batchId:null};p0931=w;
    const mark=(n,step)=>{if(!n)throw Error('P0931_MISSING_SECTION');w.original.push([n,n.getAttribute('data-p0931-step')]);n.dataset.p0931Step=step};
    const add=(n,step,parent=body)=>{w.nodes.push(n);if(step)n.dataset.p0931Step=step;parent.append(n);return n};
    const section=id=>$(id)?.closest('section');
    mark(section('installationQuantityServiceEditorBody'),'2');mark(section('installationQuantityCollectionTitle'),'3');mark(section('p09ConfirmationTitle'),'legacy');mark($('installationQuantityCollectionRecovery'),'3');mark(section('installationQuantityLines'),'legacy');
    for(const id of ['installationQuantityRemainingTotal','installationQuantityRemainingActionWrap','installationQuantityRescheduleFields'])mark(section(id),'2');
    mark($('installationQuantityConfirmationNotes').closest('label'),'2');
    w.stepper=add(p0931El('div','p0931-stepper'));body.prepend(w.stepper);
    const first=add(p0931El('section','installation-confirmation-workspace-section p0931-card'),'1'),g=p0931El('div','p0931-grid');g.append(p0931Field(tr('العميل','Customer'),record.customerName),p0931Field(tr('الجوال','Phone'),record.customerPhone),p0931Field(tr('تاريخ التنفيذ','Completed at'),date(record.completedAt)),p0931Field(tr('الفرقة / السيارة','Team / vehicle'),record.teamName),p0931Field(tr('عنوان الموعد','Appointment address'),addressLabel(record.installationAddress)));first.append(p0931El('h4','',tr('بيانات الموعد','Appointment details')),g,p0931El('h4','',tr('نوع التأكيد','Confirmation type')));
    const choices=p0931El('div','p0931-choices'),choose=route=>{if(w.busy||w.uncertain||w.blockedExisting||w.route===route||!p09RouteAllowed(route)||w.mode.policy.kind==='contract_credit'&&(route!=='invoice'||!w.mode.policy.invoice_ready))return;w.route=route;w.ready=false;w.canCreate=false;w.customerProfile=null;w.states=[];w.message='';$('installationQuantityNoInvoice').checked=route==='no';$('installationQuantityInvoiceNumber').value='';syncNoInvoiceOption();invalidateP09Review();p0931Paint(w);if(route==='invoice'){void p0933ExactPriceDraft(w);void p0931Customer(w)}};
    w.invoice=p0931Btn(mode.policy.kind==='contract_credit'?tr('فاتورة آجلة — جلسة عقد','Credit invoice — contract session'):tr('بفاتورة','With invoice'),()=>choose('invoice'),'p0931-choice');w.noInvoice=p0931Btn(tr('بدون فاتورة','Without invoice'),()=>choose('no'),'p0931-choice');choices.append(w.invoice,w.noInvoice);first.append(choices);if(mode.policy.kind==='contract_credit')first.append(p0931El('p','field-hint',tr('عقد ','Contract ')+mode.policy.contract_number+' · '+tr('جلسة ','Session ')+mode.policy.ordinal+' · '+(mode.policy.invoice_ready?tr('التحصيل من العقد فقط','Collect on contract only'):tr('إصدار الفاتورة مقيد حتى اعتماد التكامل المالي','Invoice issuance gated pending financial integration'))));if(!p09ReviewAllowed())first.append(p0931El('p','field-hint',tr('إصدار دفترة يتطلب صلاحيات التأكيد وإنشاء الفاتورة. التأكيد بدون فاتورة يخضع لصلاحياتك الحالية.','Daftra issuance requires confirmation and invoice creation permissions. No-invoice confirmation follows your current permissions.')));if(!p09NoInvoiceAllowed())first.append(p0931El('p','field-hint',tr('لا توجد صلاحية التأكيد بدون فاتورة.','No permission to confirm without an invoice.')));if(w.blockedExisting)first.append(p0931El('p','field-hint',tr('يوجد مرجع فاتورة محفوظ. راجع الربط الحالي قبل أي تأكيد جديد.','An invoice reference already exists. Review the saved link before any new confirmation.')));w.customer=p0931El('div','p0931-customer');first.append(w.customer);
    const svcSection=section('installationQuantityServiceEditorBody'),collectionSection=section('installationQuantityCollectionTitle');
    const discountWrap=p0931El('div','p0931-discount-wrap'),discountLabel=p0931El('label','',tr('نوع الخصم','Discount type'));
    w.discountMode=p0931El('select','');for(const [value,label] of [['amount',tr('مبلغ ثابت','Fixed amount')],['percent',tr('نسبة مئوية','Percentage')]]){const o=p0931El('option','',label);o.value=value;w.discountMode.append(o)}discountLabel.append(w.discountMode);
    w.discountPercent=p0931El('input','');w.discountPercent.type='number';w.discountPercent.min='0';w.discountPercent.max='100';w.discountPercent.step='.01';w.discountPercent.value='0';w.discountPercent.hidden=true;w.discountPercent.setAttribute('aria-label',tr('نسبة الخصم','Discount percentage'));
    discountWrap.append(discountLabel,w.discountPercent);svcSection.append(discountWrap);w.nodes.push(discountWrap);
    w.discountMode.addEventListener('change',()=>{w.discountPercent.hidden=w.discountMode.value!=='percent';$('installationQuantityDiscountAmount').readOnly=w.discountMode.value==='percent';p0931SyncDraftUi(w);syncWorkspaceFinancials()});
    w.discountPercent.addEventListener('input',()=>{p0931SyncDraftUi(w);syncWorkspaceFinancials()});
    w.priceDraftPanel=p0931El('div','p0931-discount-wrap');w.priceDraftPanel.hidden=true;svcSection.append(w.priceDraftPanel);w.nodes.push(w.priceDraftPanel);
    w.priceMessage=p0931El('p','field-hint');w.priceMessage.setAttribute('role','status');w.priceMessage.hidden=true;svcSection.append(w.priceMessage);w.nodes.push(w.priceMessage);
    w.taxSummary=p0931El('div','p0931-grid');svcSection.append(w.taxSummary);w.nodes.push(w.taxSummary);
    w.collectionSummary=p0931El('div','p0931-grid');collectionSection.prepend(w.collectionSummary);w.nodes.push(w.collectionSummary);
    w.receiptsPanel=p0931El('section','p0931-receipts-panel');collectionSection.append(w.receiptsPanel);w.nodes.push(w.receiptsPanel);
    const note=p0931El('p','field-hint',tr('سعر الوحدة شامل الضريبة؛ يدعم حتى أربع منازل عشرية. بدون فاتورة فقط يمكن توزيع فرق هللة لكل سطر بشرط تطابق الإجمالي بالكامل. فواتير دفترة تتطلب تطابق كل سطر والإجمالي.','Unit price includes VAT, up to four decimals. Without an invoice only, one halala per line may be distributed if the overall total matches exactly. Daftra invoices require exact line and total agreement.'));svcSection.append(note);w.nodes.push(note);
    const ref=p0931El('div','p0931-grid');ref.append(p0931Field(tr('مرجع الدفع المسجل','Recorded payment reference'),quantityDetail?.collection?.reference||'—'));collectionSection.append(ref);w.nodes.push(ref);
    w.review=add(p0931El('section','installation-confirmation-workspace-section p0931-card'),'4');
    w.back=add(p0931Btn('',()=>{if(w.page===1)dialog.close();else{w.page--;p0931Paint(w);if(w.page===3)void p0931ReadReceipts(w)}}),'',actions);
    w.next=add(p0931Btn('',()=>{if(w.next.disabled)return;if(w.execution){w.dialog.close();return}if(w.page===4){void p0931Confirm(w);return}if(w.page===2&&!p0931CheckGrossDraft(collectWorkspaceServices())){status($('installationQuantityConfirmationStatus'),tr('راجع الأسعار: الإجمالي المدخل غير قابل للحفظ دون فرق تقريب.','Review prices: the entered total cannot be stored without a rounding difference.'),'error');return}if(w.page===2&&!confirmationDiscountValid()){status($('installationQuantityConfirmationStatus'),confirmationDiscountError(),'error');return}if(w.page===3){try{p0931Draft()}catch(e){status($('installationQuantityConfirmationStatus'),e.message,'error');return}}status($('installationQuantityConfirmationStatus'),'');w.page++;p0931Paint(w);if(w.page===3)void p0931ReadReceipts(w)},'primary-btn'),'',actions);
    w.back.classList.add('p0931-nav');w.next.classList.add('p0931-nav');dialog.classList.add('p0931-live');p0931Paint(w);
  }

  async function openQuantityConfirmation(r){
    if(!can("edit","installationCompletion"))return;
    requireQuantityDialog();
    p0931Reset();
    invalidateP09Review();
    quantityCurrent=r;
    quantityWorkspaceDirty=false;
    status($('installationQuantityConfirmationStatus'),t('appointments.completion.loadingWorkspace','Loading service and collection data...'));
    const detail=await window.InstallationsServiceSafe.requestEditDetail(r.id,{financialReadback:true});
    quantityOptions=await window.InstallationsServiceSafe.requestEditOptions(detail.customerId||detail.customer?.id||null);
    $("installationQuantityRequestLabel").textContent=[`${r.executionNumber||r.requestNumber} — ${r.customerName}`,window.InstallationsService?.contractLabel?.(r)].filter(Boolean).join(" — ");
    renderWorkspace(detail);
    await reloadWorkspaceQuantities();
    await refreshCollectionRecoveryState();
    $("installationQuantityRemainingAction").value="return_to_schedule";
    $("installationQuantityRescheduleDate").value=today();
    $("installationQuantityRescheduleTime").value="10:00";
    if($("installationQuantityRescheduleTeam"))$("installationQuantityRescheduleTeam").value=r.teamId||"";
    if($("installationQuantityRescheduleTechnician"))$("installationQuantityRescheduleTechnician").value=r.technicianName||"";
    $("installationQuantityConfirmationNotes").value="";
    status($("installationQuantityConfirmationStatus"),"");
    const actual=await p0931Mode(r);
    if(quantityCurrent!==r||actual.actor!==p0931Actor())throw Error('P0931_SESSION_CHANGED');
    if(actual.policy.kind==='contract_credit'&&actual.mode!=='controlled')throw Error('P10_CONTRACT_CREDIT_MODE_HOLD');
    if(actual.mode==='controlled'){try{p0931Mount(r,actual)}catch(e){p0931Reset();throw e}}
    $("installationQuantityConfirmationDialog").showModal();
    if(!p0931)scheduleDaftraReview(0);
  }

  async function routeExistingCompletionInvoice(r){
    const message=(ar,en)=>lang()==='en'?en:ar;
    const actor=window.CustomerAuth?.getState?.()?.profile?.id,owner=window.PetatoeReadBatch.captureOwner();
    if(!actor||navigator.onLine===false||!window.customerSupabase)throw Error(message('يلزم الاتصال للتحقق من طلب الإصدار المحفوظ.','Online verification of the saved issue is required.'));
    const {data,error}=await window.customerSupabase.rpc('daftra_completion_issue_route',{p_request:r.id,p_visit:r.visitId||null});
    window.PetatoeReadBatch.assertOwner(owner);
    if(actor!==window.CustomerAuth?.getState?.()?.profile?.id||$('installationCompletionView')?.classList.contains('hidden'))throw Error(message('تغيرت جلسة المستخدم أو الشاشة.','User session or screen changed.'));
    if(error||!data||!['legacy','review','blocked','complete'].includes(data.route))throw Error(message('تعذر التحقق من طلب الإصدار. لا تكرر إنشاء الفاتورة.','Unable to verify saved issue. Do not create another invoice.'));
    if(data.route==='legacy')return false;
    if(data.route==='blocked')throw Error(message('يوجد طلب إصدار محفوظ يحتاج مراجعة أو صلاحية متابعة دفترة. لا تنشئ فاتورة أخرى.','A saved issue requires review or Daftra permissions. Do not create another invoice.'));
    if(data.route==='complete'){
      $('installationCompletionDialog')?.close();
      await load();
      status($('installationCompletionStatus'),message('الفاتورة مرتبطة بالفعل. تم تحديث القائمة.','Invoice already linked. List refreshed.'));
      return true;
    }
    if(!/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(data.issueId||'')||!Number.isSafeInteger(data.revision)||data.revision<0||typeof window.KYUMNavigation?.open!=='function'||!window.DaftraInvoiceWorkspace?.beginHandoff?.({issueId:data.issueId,revision:data.revision,actor,issue:false,reviewSaved:true}))throw Error(message('تعذر فتح طلب دفترة المحفوظ؛ تحقق من صلاحيات المتابعة وتحديث التطبيق. لا تعد الإصدار.','Unable to open saved Daftra issue; check recovery permissions and app update. Do not reissue.'));
    $('installationCompletionDialog')?.close();
    window.KYUMNavigation.open('daftraIssueInvoice',{trustedNavigation:true});
    return true;
  }
  async function openInstallation(r){if(await routeExistingCompletionInvoice(r))return;if(!can("add","salesInvoices")){alert(t('appointments.completion.error.invoicePermission','You do not have permission to convert the appointment to an invoice.'));return}if(!r.confirmedHistory&&!can("edit","installationCompletion")){alert(t('appointments.completion.error.invoicePermission','You do not have permission to convert the appointment to an invoice.'));return}setMode(r.confirmedHistory&&r.visitId?"installationVisit":"installation");current=r;$("installationCompletionRequestId").value=r.id;$("installationCompletionRequestLabel").textContent=`${r.requestNumber} — ${r.customerName}`;$("installationCompletionCustomer").textContent=r.customerName||"—";$("installationCompletionTechnician").textContent=r.technicianName||"—";$("installationCompletionDate").textContent=date(r.completedAt);$("installationCompletionAddress").textContent=addressLabel(r.installationAddress)||"—";$("installationCompletionWorkSummary").value=r.report?.work_summary||"";$("installationCompletionRecipientName").value=r.report?.recipient_name||"";$("installationCompletionCustomerOrderNumber").value=r.customerOrderNumber||r.requestNumber||"";$("installationCompletionInvoiceNumber").value=r.report?.invoice_number||r.collectionInvoiceNumber||"";const noInv=$("installationCompletionNoInvoice");if(noInv)noInv.checked=false;syncCompletionNoInvoiceOption();$("installationCompletionInvoiceDate").value=r.report?.invoice_date||r.scheduledDate||today();let invoiceValue=Math.round(Number(r.invoiceAmount||0)*1.15);if(r.confirmedHistory&&r.visitId){const financials=await window.InstallationsServiceSafe.completionInvoiceFinancials(r.id,r.visitId);invoiceValue=Math.round(Number(financials.finalAmountIncludingTax||0));}$("installationCompletionInvoiceAmount").value=String(Math.max(0,invoiceValue));$("installationCompletionInstallationExpenses").value=Number(r.installationExpenses||0).toFixed(2);$("installationCompletionBeforePhotos").value="";$("installationCompletionAfterPhotos").value="";$("installationCompletionDeliveryAuthorization").value="";showFiles(r);status($("installationCompletionFormStatus"),"");$("installationCompletionDialog").showModal()}
  function openQuotation(q){if(!can("add","salesInvoices")){alert(t('appointments.completion.error.salesInvoicePermission','You do not have permission to add sales invoices.'));return}setMode("quotation");current=q;$("installationCompletionRequestId").value=q.quotationId;$("installationCompletionRequestLabel").textContent=`${q.quotationCode||q.requestNumber} — ${q.customerName}`;$("installationCompletionCustomer").textContent=q.customerName||"—";$('installationCompletionTechnician').textContent=t('appointments.common.notApplicable','Not applicable');$('installationCompletionDate').textContent=t('appointments.completion.directContract','Direct contract');$("installationCompletionAddress").textContent=q.customerPhone||"—";$("installationCompletionWorkSummary").value="";$("installationCompletionRecipientName").value="";$("installationCompletionCustomerOrderNumber").value=q.requestNumber||q.quotationCode||"";$("installationCompletionInvoiceNumber").value="";$("installationCompletionInvoiceDate").value=today();$("installationCompletionInvoiceAmount").value=Number(q.invoiceAmount||0).toFixed(2);$("installationCompletionInstallationExpenses").value="0.00";status($("installationCompletionFormStatus"),"");$("installationCompletionDialog").showModal()}
  document.addEventListener("DOMContentLoaded",()=>{
    window.addEventListener("kyum-view-changed",e=>{if(e.detail?.view==="installationCompletion")load()});window.addEventListener("petatoe-language-changed",()=>{if(!document.getElementById("installationCompletionView")?.classList.contains("hidden")){fillReps();render()}if($("installationCompletionDialog")?.open)setMode(mode);if($("installationQuantityConfirmationDialog")?.open&&quantityCurrent){if(p0931){p0931Paint(p0931);return}const existing=[...document.querySelectorAll('.installation-confirmed-qty')].map(x=>[x.dataset.requestServiceId,x.value]);
      if(!quantityWorkspaceDirty)renderWorkspace(quantityDetail||{});
      if(quantityCurrent.quantities){
        $("installationQuantityLines").innerHTML=quantityCurrent.quantities.map(quantityLineHtml).join("");
        for(const x of document.querySelectorAll('.installation-confirmed-qty')){
          const saved=existing.find(([id])=>id===x.dataset.requestServiceId);
          if(saved)x.value=saved[1];
        }
      }
      syncQuantityResults()}});
    window.addEventListener("appointments-data-updated",receiveCompletionUpdate);
    window.addEventListener("kyum-sales-invoice-created",e=>removeInvoicedRowsFromLocalState(e.detail||{}));
    window.addEventListener("kyum-open-unified-invoice-conversion",e=>{if(e.detail?.sourceType==="quotation")openQuotation(e.detail)});
    $("refreshInstallationCompletionBtn")?.addEventListener("click",()=>load());
    ["installationCompletionSearch","installationCompletionRepresentativeFilter","installationCompletionDateFrom","installationCompletionDateTo"].forEach(id=>$(id)?.addEventListener(id.includes("Search")?"input":"change",render));
    $("resetInstallationCompletionFilters")?.addEventListener("click",()=>{$("installationCompletionSearch").value="";$("installationCompletionRepresentativeFilter").value="";$("installationCompletionDateFrom").value="";$("installationCompletionDateTo").value="";render()});
    $("installationCompletionTableBody")?.addEventListener("click",e=>{
      const confirmBtn=e.target.closest("[data-confirm-installation-quantity]");
      if(confirmBtn){
        const r=rows.find(x=>(x.rowKey||x.id)===confirmBtn.dataset.confirmInstallationQuantity);
        if(r){
          openQuantityConfirmation(r).catch(err=>{
            status($("installationCompletionStatus"),uiMessage(err?.message,t('appointments.completion.error.openQuantity','Unable to open executed quantity confirmation.')),"error");
          });
        }
        return;
      }
      const cancelBtn=e.target.closest("[data-cancel-confirmed-quantity]");
      if(cancelBtn){
        const r=rows.find(x=>(x.rowKey||x.id)===cancelBtn.dataset.cancelConfirmedQuantity);
        if(!r)return;
        if(!isSuperAdmin()){status($("installationCompletionStatus"),t('appointments.completion.error.cancelSuperAdmin','Cancelling executed quantity is available to Super Admin only.'),"error");return;}
        if(!window.confirm(t('appointments.completion.cancelConfirm','Executed quantity confirmation for visit {number} will be cancelled and returned to pending confirmation. Continue?',{number:r.executionNumber||r.requestNumber})))return;
        const reason=window.prompt(t('appointments.completion.cancelReason','Reason for cancelling executed quantity confirmation (optional):'),'')||"";
        cancelBtn.disabled=true;
        window.InstallationsServiceSafe.cancelConfirmedQuantity({id:r.id,visitId:r.visitId,visitIds:r.confirmedVisitIds?.length?r.confirmedVisitIds:(r.groupVisitIds||[r.visitId]),reason}).then(()=>load()).catch(err=>status($("installationCompletionStatus"),err.message,"error")).finally(()=>{cancelBtn.disabled=false});
        return;
      }
      const att=e.target.closest("[data-completion-attachments]");
      if(att){const r=rows.find(x=>(x.rowKey||x.id)===att.dataset.completionAttachments);if(r)openCompletionAttachments(r);return}
      const b=e.target.closest("[data-installation-completion]");
      if(b){const r=rows.find(x=>(x.rowKey||x.id)===b.dataset.installationCompletion);if(r){b.disabled=true;openInstallation(r).catch(err=>status($("installationCompletionStatus"),uiMessage(err?.message,t('appointments.completion.error.prepareInvoice','Unable to prepare invoice data.')),"error")).finally(()=>{b.disabled=false})}}
    });
    $("installationCompletionExistingFiles")?.addEventListener("click",async e=>{const b=e.target.closest("[data-open-installation-file]");if(!b)return;b.disabled=true;try{const url=await window.InstallationsServiceSafe.signedFileUrl(b.dataset.openInstallationFile);window.open(url,"_blank","noopener,noreferrer")}catch(err){status($('installationCompletionFormStatus'),uiMessage(err.message,t('appointments.completion.error.saveInvoice','Unable to save invoice.')),'error')}finally{b.disabled=false}});
    $("installationQuantityLines")?.addEventListener("input",e=>{if(e.target.matches(".installation-confirmed-qty")){if(p0931)e.target.dataset.p0931Edited="true";normalizeNumericInput(e.target,{integer:true});syncQuantityResults()}});
    $("addInstallationQuantityService")?.addEventListener("click",()=>{$("installationQuantityServiceEditorBody").insertAdjacentHTML("beforeend",serviceEditorRowHtml());quantityWorkspaceDirty=true;syncWorkspaceFinancials();if(p0931)p0931SyncDraftUi(p0931)});
    $("installationQuantityServiceEditorBody")?.addEventListener("click",e=>{const b=e.target.closest(".installation-confirmation-service-remove");if(!b)return;const rows=document.querySelectorAll(".installation-confirmation-service-row");if(rows.length<=1){status($("installationQuantityConfirmationStatus"),t('appointments.completion.validation.oneService','At least one service must remain.'),"error");return}b.closest("tr")?.remove();syncWorkspaceFinancials();if(p0931)p0931SyncDraftUi(p0931)});
    $("installationQuantityServiceEditorBody")?.addEventListener("input",e=>{if(e.target.matches(".installation-confirmation-service-qty"))normalizeNumericInput(e.target,{integer:true});if(e.target.matches(".installation-confirmation-service-price"))normalizeNumericInput(e.target);syncWorkspaceFinancials()});
    $("installationQuantityServiceEditorBody")?.addEventListener("change",e=>{if(e.target.matches(".installation-confirmation-service-type")){const opt=quantityOptions.serviceTypes.find(x=>String(x.id)===String(e.target.value));const row=e.target.closest("tr");if(opt&&row&&Number(row.querySelector(".installation-confirmation-service-price").value||0)===0)row.querySelector(".installation-confirmation-service-price").value=Number(opt.default_price||0).toFixed(2);syncWorkspaceFinancials()}});
    $("installationQuantityDiscountAmount")?.addEventListener("input",syncConfirmationDiscount);
    $("installationQuantityAmountCollected")?.addEventListener("input",e=>{normalizeNumericInput(e.target);syncWorkspaceFinancials()});
    $("installationQuantityAmountCollected")?.addEventListener("change",e=>{syncWorkspaceFinancials()});
    $('installationQuantityPaymentMethod')?.addEventListener('change',event=>{
      const w=p0931,select=event.currentTarget;
      if(!w||!p09CorrectionAvailable(w)||w.receiptEvidence.rows.length!==1)return;
      const row=w.receiptEvidence.rows[0],next=select.value;
      select.value=normalizePaymentMethod(row.method);
      event.stopImmediatePropagation();
      if(!next||next===select.value)return;
      if(!['نقدي','بطاقة / شبكة','تحويل بنكي'].includes(next)){status($('installationQuantityConfirmationStatus'),p09ReviewText('اختر نقدي أو بطاقة أو تحويل بنكي.','Choose cash, card or bank transfer.'),'error');return}
      void p09CorrectReceipt(w,row.eventId,row.amount,p09ReviewText('تصحيح طريقة الدفع عند التأكيد','Payment method correction at confirmation'),next);
    });
    ["installationQuantityPaymentMethod","installationQuantityInvoiceNumber","installationQuantityCollectionNotes"].forEach(id=>$(id)?.addEventListener(id==="installationQuantityPaymentMethod"?"change":"input",()=>{quantityWorkspaceDirty=true;renderP09Confirmation()}));
    $("installationQuantityInvoiceDate")?.addEventListener("change",()=>status($("installationQuantityConfirmationStatus"),""));
    $("viewInstallationQuantityAttachments")?.addEventListener("click",()=>{if(quantityCurrent)openCompletionAttachments(quantityCurrent)});
    $("installationQuantityAttachments")?.addEventListener("change",e=>{if((e.target.files?.length||0)>6){status($("installationQuantityConfirmationStatus"),t('appointments.completion.validation.maxAttachments','Maximum 6 attachments per confirmation.'),"error");e.target.value="";return}status($("installationQuantityConfirmationStatus"),"")});
    $("installationQuantityNoInvoice")?.addEventListener("change",()=>{syncNoInvoiceOption();quantityWorkspaceDirty=true});
    $("saveInstallationQuantityWorkspace")?.addEventListener("click",async()=>{const btn=$("saveInstallationQuantityWorkspace");btn.disabled=true;try{status($("installationQuantityConfirmationStatus"),t('appointments.completion.savingWorkspace','Saving service and collection updates...'));await saveWorkspace();scheduleDaftraReview(0);status($("installationQuantityConfirmationStatus"),t('appointments.completion.workspaceSaved','Services and collection were saved and visit quantities updated.'))}catch(err){status($('installationQuantityConfirmationStatus'),uiMessage(err.message,t('appointments.completion.error.quantityAction','Unable to complete quantity action.')),'error')}finally{btn.disabled=false}});
    $("confirmInstallationQuantityCollectionRecovery")?.addEventListener("click",async()=>{
      const btn=$("confirmInstallationQuantityCollectionRecovery");
      if(!quantityCurrent?.id||!quantityCurrent?.visitId||p0931)return;
      btn.disabled=true;
      try{
        status($("installationQuantityConfirmationStatus"),t('appointments.completion.recoveryChecking','Checking collection data for the pending case...'));
        if(quantityWorkspaceDirty)await saveWorkspace();
        const state=await refreshCollectionRecoveryState();
        if(!state?.eligible||state?.confirmed){
          status($("installationQuantityConfirmationStatus"),state?.confirmed?t('appointments.completion.recoveryAlreadyConfirmed','Collection stage is already confirmed.'):(uiMessage(state?.reason,t('appointments.completion.recoveryNotNeeded','This case does not require collection-stage recovery.'))) );
          return;
        }
        const amount=readCollectionAmount();
        const payment=String($("installationQuantityPaymentMethod")?.value||'').trim();
        const f=workspaceFinancials();
        if(moneyCents(amount)>moneyCents(f.final))throw new Error(t('appointments.completion.validation.collectionExceedsFinalShort','Collected amount cannot exceed final total.'));
        const deferred=moneyCents(f.final)>0&&moneyCents(amount)===0;
        if(deferred&&!window.confirm(lang()==='en'?'Confirm that no payment was received. The invoice remains unpaid.':'تأكيد عدم استلام أي مبلغ؟ تظل الفاتورة غير محصلة.'))return;
        if(amount>0&&!payment)throw new Error(t('appointments.completion.validation.paymentRequired','Select a payment method before confirming the collection stage.'));
        if(!window.confirm(t('appointments.completion.recoveryConfirm','The missing collection stage will be recorded only for this completed visit using the current collection data. Continue?')))return;
        await window.InstallationsServiceSafe.recoverCompletionCollectionStage({id:quantityCurrent.id,visitId:quantityCurrent.visitId,amountCollected:amount,paymentMethod:deferred?'آجل':payment,notes:$("installationQuantityCollectionNotes")?.value.trim()||''});
        quantityDetail=await window.InstallationsServiceSafe.requestEditDetail(quantityCurrent.id,{financialReadback:true});
        renderWorkspace(quantityDetail);
        await refreshCollectionRecoveryState();
        invalidateP09Review();scheduleDaftraReview(0);
        status($("installationQuantityConfirmationStatus"),t('appointments.completion.recoverySuccess','Collection stage confirmed for the pending case. You can now confirm quantity and create the invoice.'));
      }catch(err){status($('installationQuantityConfirmationStatus'),uiMessage(err.message,t('appointments.completion.error.quantityAction','Unable to complete quantity action.')),'error')}
      finally{btn.disabled=Boolean(quantityCollectionRecoveryState?.confirmed)||!quantityCollectionRecoveryState?.eligible}
    });
    $('p09AutoInvoice')?.addEventListener('click',()=>reviewP09Handoff());
    $('p0925CustomerMatch')?.addEventListener('click',linkP0925ExistingCustomer);
    $('p0925CustomerCreate')?.addEventListener('click',createP0925IndividualCustomer);
    $('p09PilotSave')?.addEventListener('click',saveP09Pilot);
    for(const event of ['input','change'])$('installationQuantityConfirmationForm')?.addEventListener(event,e=>{if(p0931){if(!e.target.matches('.p0931-gross-input,#installationQuantityDiscountAmount'))p0931SyncDraftUi(p0931);return}invalidateP09Review();renderP09Confirmation();scheduleDaftraReview();});
    $('installationQuantityConfirmationDialog')?.addEventListener('close',()=>{invalidateP09Review();p0931Reset()});
    $('installationQuantityConfirmationDialog')?.addEventListener('cancel',e=>{if(p09PilotBusy||p0931?.busy)e.preventDefault();});
    for(const event of ['customer-auth-ready','kyum-navigation-permissions-applied','offline','online','pagehide'])window.addEventListener(event,()=>{invalidateP09Review();renderP09Confirmation();});
    window.addEventListener('online',()=>scheduleDaftraReview());
    window.addEventListener('petatoe-language-changed',()=>{invalidateP09Review();renderP09Confirmation();scheduleDaftraReview();});
    $("installationQuantityRemainingAction")?.addEventListener("change",syncQuantityAction);
    $("closeInstallationQuantityConfirmation")?.addEventListener("click",()=>{if(!p09PilotBusy&&!p0931?.busy)$("installationQuantityConfirmationDialog").close();});
    $("cancelInstallationQuantityConfirmation")?.addEventListener("click",()=>{if(!p09PilotBusy&&!p0931?.busy)$("installationQuantityConfirmationDialog").close();});
    $("installationQuantityConfirmationForm")?.addEventListener("submit",async e=>{
      e.preventDefault();
      if(!quantityCurrent||p09PilotBusy||p0931)return;
      const btn=$("saveInstallationQuantityConfirmation");
      btn.disabled=true;
      try{
        if(quantityWorkspaceDirty){status($("installationQuantityConfirmationStatus"),t('appointments.completion.savingBeforeConfirm','Saving service and collection updates before confirmation...'));await saveWorkspace();}
        const lines=[...document.querySelectorAll(".installation-confirmed-qty")].map(input=>({
          requestServiceId:input.dataset.requestServiceId,
          scheduledQuantity:Number(input.dataset.scheduled||0),
          executedQuantity:Number(input.value||0)
        }));
        if(!lines.length)throw new Error(t('appointments.completion.validation.noServicesToConfirm','No services are available for confirmation.'));
        lines.forEach(x=>{const source=quantityCurrent.quantities.find(q=>q.requestServiceId===x.requestServiceId);if(x.executedQuantity<0||x.executedQuantity>Number(source?.remainingQuantity||0))throw new Error(t('appointments.completion.validation.executedExceedsRemaining','Executed quantity cannot exceed the remaining appointment quantity.'));});
        const remaining=lines.reduce((n,x)=>{const source=quantityCurrent.quantities.find(q=>q.requestServiceId===x.requestServiceId);return n+Math.max(Number(source?.remainingQuantity||0)-x.executedQuantity,0)},0);
        const decision=quantityDecision();
        let action=remaining===0?"completed":($("installationQuantityRemainingAction")?.value||"return_to_schedule");
        if(remaining>0&&!decision.mismatch&&quantityCurrent.nextScheduledVisit)action="preserve_existing";
        let schedule=null;
        const directWithoutInvoice=Boolean($("installationQuantityNoInvoice")?.checked);
        if(directWithoutInvoice&&!p09NoInvoiceAllowed())throw Error(p09ReviewText("لا توجد صلاحية التأكيد بدون فاتورة.","No permission to confirm without invoice."));
        const directInvoiceNumber=directWithoutInvoice?'':$("installationQuantityInvoiceNumber")?.value.trim()||'';
        const directInvoiceDate=$("installationQuantityInvoiceDate")?.value||'';
        const attachments=[...($("installationQuantityAttachments")?.files||[])];
        const shouldCreateInvoice=Boolean(directWithoutInvoice||directInvoiceNumber);
        if(shouldCreateInvoice&&!directInvoiceDate)throw new Error(t('appointments.completion.validation.invoiceDateForConversion','Invoice date is required when converting to an invoice.'));
        if(shouldCreateInvoice&&!quantityCurrent.visitId)throw new Error(t('appointments.completion.validation.directInvoiceVisitOnly','Direct invoice conversion is available for execution visits only.'));
        if(shouldCreateInvoice){
          const recoveryState=await refreshCollectionRecoveryState();
          if(recoveryState?.eligible&&!recoveryState?.confirmed)throw new Error(t('appointments.completion.validation.recoveryFirst','This visit is pending without a collection-stage marker. Use Confirm Recorded Collection Stage first, then confirm quantity again.'));
          status($("installationQuantityConfirmationStatus"),t('appointments.completion.confirmingAndInvoice','Confirming quantity and creating invoice...'));
          await window.InstallationsServiceSafe.confirmActualQuantitiesAndInvoice({
            id:quantityCurrent.id,visitId:quantityCurrent.visitId,groupVisitIds:quantityCurrent.groupVisitIds||[],lines,remainingAction:action,schedule,
            notes:$("installationQuantityConfirmationNotes").value.trim(),attachments,
            invoiceNumber:directInvoiceNumber,invoiceDate:directInvoiceDate,withoutInvoice:directWithoutInvoice
          });
          window.dispatchEvent(new CustomEvent("kyum-installation-quantities-confirmed",{detail:{requestId:quantityCurrent.id,action,directInvoice:true}}));
          window.dispatchEvent(new CustomEvent("kyum-sales-invoice-created",{detail:{sourceType:"installation",requestId:quantityCurrent.id,visitId:quantityCurrent.visitId}}));
          $("installationQuantityConfirmationDialog").close();
          window.KYUMNavigation?.open?.("salesInvoices",{trustedNavigation:true});
          return;
        }
        status($("installationQuantityConfirmationStatus"),t('appointments.completion.confirmingExecution','Confirming actual execution...'));
        await window.InstallationsServiceSafe.confirmActualQuantities({
          id:quantityCurrent.id,visitId:quantityCurrent.visitId||null,groupVisitIds:quantityCurrent.groupVisitIds||[],lines,remainingAction:action,schedule,
          notes:$("installationQuantityConfirmationNotes").value.trim(),attachments
        });
        window.dispatchEvent(new CustomEvent("kyum-installation-quantities-confirmed",{detail:{requestId:quantityCurrent.id,action}}));
        $("installationQuantityConfirmationDialog").close();
        await load();
      }catch(err){status($('installationQuantityConfirmationStatus'),uiMessage(err.message,t('appointments.completion.error.quantityAction','Unable to complete quantity action.')),'error')}
      finally{btn.disabled=false}
    });

    $("closeInstallationCompletionDialog")?.addEventListener("click",()=>$("installationCompletionDialog").close());
    $("cancelInstallationCompletion")?.addEventListener("click",()=>$("installationCompletionDialog").close());
    $("installationCompletionNoInvoice")?.addEventListener("change",syncCompletionNoInvoiceOption);
    $("installationCompletionForm")?.addEventListener("submit",async e=>{e.preventDefault();const btn=$("saveInstallationCompletion");btn.disabled=true;try{if(mode!=="quotation"&&await routeExistingCompletionInvoice(current))return;const withoutInvoice=mode==="installationVisit"&&Boolean($("installationCompletionNoInvoice")?.checked),invoiceNumber=withoutInvoice?'':$("installationCompletionInvoiceNumber").value.trim(),invoiceDate=$("installationCompletionInvoiceDate").value;if(withoutInvoice&&!p09NoInvoicePermission())throw Error(p09ReviewText("لا توجد صلاحية التأكيد بدون فاتورة.","No permission to confirm without invoice."));if(!withoutInvoice&&!invoiceNumber)throw new Error(t('appointments.completion.validation.invoiceNumberOrNoInvoice','Invoice number is required or select No Invoice.'));if(!invoiceDate)throw new Error(t('appointments.completion.validation.invoiceDate','Invoice date is required.'));status($("installationCompletionFormStatus"),t('appointments.completion.savingInvoice','Saving invoice...'));if(mode==="quotation"){await window.SalesInvoicesService.createFromQuotation({quotationId:current.quotationId,invoiceNumber,invoiceDate});await window.QuotationsService?.invalidateCache?.();window.dispatchEvent(new CustomEvent("kyum-sales-invoice-created",{detail:{sourceType:"quotation"}}))}else if(mode==="installationVisit"){await window.SalesInvoicesService.createFromInstallationVisit({installationRequestId:current.id,visitId:current.visitId,groupVisitIds:current.groupVisitIds||[],invoiceNumber,invoiceDate,withoutInvoice});window.dispatchEvent(new CustomEvent("kyum-sales-invoice-created",{detail:{sourceType:"installation",requestId:current.id,visitId:current.visitId}}))}else{const deliveryFile=$("installationCompletionDeliveryAuthorization").files[0]||null,before=[...$("installationCompletionBeforePhotos").files],after=[...$("installationCompletionAfterPhotos").files],hasStoredDelivery=current.files.some(f=>f.file_kind==="delivery_authorization");if(before.length+after.length>12)throw new Error(t('appointments.completion.validation.maxPhotos','Maximum 12 photos per operation.'));if(!deliveryFile&&!hasStoredDelivery)throw new Error(t('appointments.completion.validation.deliveryRequired','Customer delivery authorization image is required to complete conversion.'));await window.InstallationsServiceSafe.saveCompletion({id:current.id,workSummary:$("installationCompletionWorkSummary").value.trim(),recipientName:$("installationCompletionRecipientName").value.trim(),invoiceNumber,invoiceDate,beforePhotos:before,afterPhotos:after,deliveryAuthorizationFile:deliveryFile})}$("installationCompletionDialog").close();window.KYUMNavigation?.open?.("salesInvoices",{trustedNavigation:true});if(mode==="installation"||mode==="installationVisit")await load()}catch(err){status($('installationCompletionFormStatus'),uiMessage(err.message,t('appointments.completion.error.saveInvoice','Unable to save invoice.')),'error')}finally{btn.disabled=false}});
  });
})();
