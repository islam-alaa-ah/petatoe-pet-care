(function(){
  const $=id=>document.getElementById(id); let month=new Date();month.setDate(1);let requests=[],technicianNames=[],teams=[],dayLocks=new Map(),completedDaysExpanded=new Set(),bookedTimes=new Map(),multiDayServices=[],multiDayVisits=[],assignmentSaveInFlight=false;
  const t=(key,fallback,vars={})=>{const value=window.PetatoeLocalization?.t?.(key,vars);return value&&!/^\[.+\]$/.test(value)?value:fallback};
  const lang=()=>window.PetatoeLocalization?.effectiveLanguage?.()==='en'?'en':'ar';
  const uiMessage=(value,fallback='')=>{const raw=String(value||'');const translated=window.PetatoeLocalization?.translateMessage?.(raw)||raw;return lang()==='en'&&/[\u0600-\u06FF]/.test(translated)&&fallback?fallback:(translated||fallback)};
  const neighborhoodLabel=(id,fallback='')=>window.KYUMGeography?.localizedDistrictLabel?.(id,fallback)||fallback;
  const serviceLabel=(item={})=>{const name=String(item?.serviceName||item?.name||'').trim();if(!name)return t('appointments.common.service','Service');const id=item?.serviceTypeId||item?.service_type_id||'';if(id){const value=window.PetatoeLocalization?.entityText?.('service',{id,name,serviceCode:item?.serviceCode||item?.service_code||''});if(value&&!/^\[entity\./.test(String(value)))return value}if(lang()==='en'){const value=window.PetatoeLocalization?.serviceDefaultEnglish?.(name,item?.serviceCode||item?.service_code||'');if(value&&value!=='Translation pending'&&!/[\u0600-\u06FF]/.test(value))return value}return name};
  const statusLabel=value=>{const map={'جديد':['appointments.status.new','New'],'مسند':['appointments.status.assigned','Assigned'],'مجدول':['appointments.status.scheduled','Scheduled'],'في الطريق':['appointments.status.onRoute','On route'],'وصل إلى العميل':['appointments.status.arrived','Arrived'],'قيد التنفيذ':['appointments.status.inProgress','In progress'],'مكتمل':['appointments.status.completed','Completed'],'مؤكدة':['appointments.status.completed','Completed'],'ملغي':['appointments.status.cancelled','Cancelled'],'بانتظار المراجعة':['appointments.status.pendingReview','Pending review'],'مؤجل':['appointments.status.deferred','Deferred'],'متعذر':['appointments.status.blocked','Blocked']};const item=map[value];return item?t(item[0],item[1]):String(value||'')};
  const collectionLabel=value=>{const map={'غير محصل':['appointmentNew.collection.uncollected','Not Collected'],'محصل جزئيًا':['appointmentNew.collection.partial','Partially Collected'],'محصل بالكامل':['appointmentNew.collection.full','Fully Collected']};const item=map[value];return item?t(item[0],item[1]):String(value||'')};
  const paymentLabel=value=>{const map={'نقدي':['appointmentNew.collection.cash','Cash'],'بطاقة / شبكة':['appointmentNew.collection.card','Card / POS'],'تحويل بنكي':['appointmentNew.collection.bank','Bank Transfer'],'تحويل':['appointmentNew.collection.bank','Bank Transfer'],'الدفع عن طريق الموقع':['appointmentNew.collection.website','Website Payment']};const item=map[value];return item?t(item[0],item[1]):String(value||'')};
  const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const desktopScheduleIconMode=()=>window.matchMedia?.('(min-width:1024px) and (hover:hover) and (pointer:fine)')?.matches===true&&Number(window.screen?.width||0)>1024;
  function scheduleLockIcon(isLocked,fallback=''){
    if(!desktopScheduleIconMode())return fallback;
    const paths=isLocked
      ? '<rect x="5" y="10" width="14" height="10" rx="2"></rect><path d="M8 10V7a4 4 0 0 1 8 0v3"></path>'
      : '<rect x="5" y="10" width="14" height="10" rx="2"></rect><path d="M8 10V7a4 4 0 0 1 7.5-2"></path>';
    return `<span class="petatoe-desktop-icon installation-lock-svg schedule-lock-icon ${isLocked?'is-locked':'is-unlocked'}" aria-hidden="true"><svg viewBox="0 0 24 24" focusable="false">${paths}</svg></span>`;
  }

  function setSaveState(button,state,originalText){if(!button)return;if(state==='saving'){button.dataset.originalText=originalText||button.textContent;button.disabled=true;button.textContent=t('appointmentNew.action.saving','جاري الحفظ...');button.classList.add('is-saving')}else if(state==='saved'){button.textContent=t('appointmentNew.action.saved','تم الحفظ');button.classList.remove('is-saving');button.classList.add('is-saved')}else if(state==='error'){button.textContent=t('appointmentNew.action.saveError','تعذر الحفظ');button.classList.remove('is-saving');button.classList.add('is-save-error')}else{button.disabled=false;button.textContent=button.dataset.originalText||originalText||button.textContent;button.classList.remove('is-saving','is-saved','is-save-error')}}
  function status(el,msg,type='info'){if(!el)return;el.textContent=msg;el.dataset.type=type;el.classList.remove('hidden')}
  function clear(el){el?.classList.add('hidden')}
  function key(d){return localKey(d)}
  function monthTitle(){return new Intl.DateTimeFormat(lang()==='en'?'en-US-u-ca-gregory-nu-latn':'ar-SA-u-ca-gregory-nu-latn',{calendar:'gregory',month:'long',year:'numeric'}).format(month)}
  function fullDate(value){const d=new Date(`${value}T12:00:00`);return new Intl.DateTimeFormat(lang()==='en'?'en-US-u-ca-gregory-nu-latn':'ar-SA-u-ca-gregory-nu-latn',{calendar:'gregory',weekday:'long',day:'numeric',month:'long',year:'numeric'}).format(d)}
  function formatTime(value){if(!value)return t('appointments.common.notSpecified','غير محدد');const [h,m='00']=String(value).slice(0,5).split(':').map(Number);if(lang()==='en'){const period=h>=12?'PM':'AM',hour=h%12||12;return `${hour}:${String(m).padStart(2,'0')} ${period}`}if(h===12)return `12:${String(m).padStart(2,'0')} ظهرًا`;if(h<12)return `${h}:${String(m).padStart(2,'0')} صباحًا`;return `${h-12}:${String(m).padStart(2,'0')} مساءً`}
  function money(value){return `SAR ${Number(value||0).toFixed(2)}`}
  function vat(value){return Math.round(Number(value||0)*1.15*100)/100}
  function grossTotal(r){const final=Number(r?.finalAmount);if(Number.isFinite(final)&&final>=0)return final;const gross=Number(r?.grossServicesAmount??(Number(r?.totalServicesAmount||0)+Number(r?.taxAmount||0))),discount=Math.max(0,Number(r?.discountAmount||0));return Math.max(0,Math.round((gross-discount)*100)/100)}
  function mapBtn(r,cls='execution-primary-action installation-map-primary-action'){const url=String(r?.customerMapUrl||'').trim();return url?`<a class="${cls}" href="${esc(url)}" target="_blank" rel="noopener noreferrer">${esc(t('appointments.common.openCustomerLocation','Open customer location'))} <span class="execution-arrow">◀</span></a>`:''}
  async function openRequestViewDirect(requestId){
    if(!requestId)throw new Error(t('appointments.schedule.error.requestIdRequired','Appointment ID is required.'));
    const row=await window.InstallationsServiceSafe.requestEditDetail(requestId);
    const label=$('installationRequestViewLabel'),content=$('installationRequestViewContent'),dialog=$('installationRequestViewDialog');
    if(!label||!content||!dialog)throw new Error(t('appointments.schedule.error.viewUnavailable','Appointment details dialog is unavailable on this page.'));
    label.textContent=`${row.requestNumber||'—'} — ${row.customerName||'—'}`;
    const services=(row.services||[]).map(service=>`<div class="installation-view-service-row"><strong>${esc(serviceLabel(service))}</strong><span>${Number(service.quantity||0)} × ${money(vat(service.unitPrice))}</span><span>${money(vat(service.lineTotal??Number(service.quantity||0)*Number(service.unitPrice||0)))}</span></div>`).join('')||`<p>${esc(t('appointments.common.noServices','No services'))}</p>`;
    const animals=(row.animals||[]).map(animal=>`<div class="installation-view-service-row"><strong>${esc(animal.petName||t('appointments.common.pet','Pet'))}</strong><span>${esc([animal.petType,animal.breed,animal.petSize].filter(Boolean).join(' — ')||'—')}</span><span>${esc(t('appointments.common.quantity','Quantity'))}: ${Number(animal.quantity||1)}</span></div>`).join('')||`<p>${esc(t('appointments.common.noPetData','No pet data recorded.'))}</p>`;
    const collection=row.collection||{};
    content.innerHTML=`<div class="installation-request-view-grid">
      <div><span>${esc(t('appointments.requests.appointmentNumber','Appointment number'))}</span><strong>${esc(row.requestNumber||'—')}</strong></div>
      <div><span>${esc(t('appointments.common.customerName','Customer name'))}</span><strong>${row.customerMasked===true?esc(t('appointments.common.customerDataMasked','Customer data hidden')):esc(row.customerName||'—')}</strong></div>
      <div><span>${esc(t('appointments.common.customerNumber','Customer number'))}</span><strong>${row.customerMasked===true?esc(t('appointments.common.masked','Hidden')):esc(row.customerPhone||'—')}</strong></div>
      <div><span>${esc(t('appointments.requests.contract','Contract'))}</span><strong>${esc(window.InstallationsService?.contractLabel?.(row)||row.quotationNumber||t('appointmentNew.customer.noContract','No contract'))}</strong></div>
      <div><span>${esc(t('appointments.common.representative','Representative'))}</span><strong>${esc(row.representativeName||'—')}</strong></div>
      <div><span>${esc(t('appointments.common.neighborhood','Neighborhood'))}</span><strong>${esc(neighborhoodLabel(row.neighborhoodId,row.installationAddress||row.district||'')||'—')}</strong></div>
      <div><span>${esc(t('appointmentNew.customer.locationNotes','Location Notes'))}</span><strong>${esc(row.customerLocationNotes||'—')}</strong></div>
      <div><span>${esc(t('appointments.common.status','Status'))}</span><strong>${esc(statusLabel(row.status||''))}</strong></div>
      <div><span>${esc(t('appointments.schedule.date','Appointment date'))}</span><strong>${esc(row.scheduledDate||t('appointments.common.notSpecified','Not specified'))} ${row.scheduledTime?`— ${esc(formatTime(row.scheduledTime))}`:''}</strong></div>
      <div><span>${esc(t('appointments.common.grossBeforeDiscount','Total incl. VAT before discount'))}</span><strong>${money(Number(row.totalServicesAmount||0)+Number(row.taxAmount||0))}</strong></div>
      <div><span>${esc(t('appointmentNew.summary.discount','Discount After VAT'))}</span><strong>${money(row.discountAmount)}</strong></div>
      <div><span>${esc(t('appointments.common.vat15','VAT 15%'))}</span><strong>${money(row.taxAmount)}</strong></div>
      <div><span>${esc(t('appointmentNew.summary.final','Final Total'))}</span><strong>${money(row.finalAmount||grossTotal(row))}</strong></div>
      <div><span>${esc((row.contractMarker?(String(document.documentElement.lang||'ar').startsWith('en')?'Collected for this appointment':'المبلغ المحصل لهذا الموعد'):t('appointmentNew.collection.collected','Amount Collected')))}</span><strong>${money(collection.amountCollected||0)}</strong></div>
      <div><span>${esc(t('appointmentNew.collection.status','Collection Status'))}</span><strong>${esc(window.InstallationsService?.contractCollectionStatusLabel?.(row,collectionLabel(collection.collectionStatus||'غير محصل'))||collectionLabel(collection.collectionStatus||'غير محصل'))}</strong></div>
      <div><span>${esc(t('appointmentNew.collection.payment','Payment Method'))}</span><strong>${esc(paymentLabel(collection.paymentMethod||'')||'—')}</strong></div>
      <div><span>${esc(t('appointments.common.notes','Notes'))}</span><strong>${esc(row.notes||'—')}</strong></div>
    </div><section class="installation-view-services"><h4>${esc(t('appointmentNew.services.title','Service Details'))}</h4>${services}</section><section class="installation-view-services"><h4>${esc(t('appointmentNew.animals.title','Pet Details'))}</h4>${animals}</section>`;
    if(!dialog.open)dialog.showModal();
    return true;
  }
  function teamGroomerName(teamId){return teams.find(t=>String(t.id)===String(teamId))?.groomerName||''}
  function teamDriverName(teamId){return teams.find(t=>String(t.id)===String(teamId))?.driverName||''}
  function teamCarName(teamId){return teams.find(t=>String(t.id)===String(teamId))?.carName||''}
  let historicalAssignmentLookupToken=0;
  async function historicalGroomerName(teamId,date,fallback=''){
    const id=String(teamId||''),businessDate=String(date||'');
    if(!id)return '';
    if(businessDate&&window.InstallationsServiceSafe?.teamAssignmentForDate){
      try{const assignment=await window.InstallationsServiceSafe.teamAssignmentForDate(id,businessDate);return String(assignment?.groomerName||fallback||teamGroomerName(id)||'').trim()}catch(error){console.warn('[Appointments] Historical schedule assignment lookup skipped:',error?.message||error)}
    }
    return String(fallback||teamGroomerName(id)||'').trim();
  }
  async function syncAssignmentGroomer({teamId=$('installationAssignmentTeam')?.value||'',date=$('installationAssignmentDate')?.value||'',fallback='',overwrite=true}={}){
    const input=$('installationAssignmentTechnicianName'),id=String(teamId||''),businessDate=String(date||''),token=++historicalAssignmentLookupToken;
    if(!input)return '';
    input.readOnly=Boolean(id);input.setAttribute('aria-readonly',String(Boolean(id)));
    if(!id){if(overwrite)input.value='';return ''}
    const name=await historicalGroomerName(id,businessDate,fallback);
    if(token!==historicalAssignmentLookupToken||String($('installationAssignmentTeam')?.value||'')!==id||String($('installationAssignmentDate')?.value||'')!==businessDate)return '';
    if(overwrite)input.value=name;
    return name;
  }
  async function syncMultiDayVisitGroomer(index){
    const visit=multiDayVisits[index];if(!visit||visit.locked)return;
    const name=await historicalGroomerName(visit.teamId,visit.date,visit.technicianName||'');
    if(!multiDayVisits[index]||multiDayVisits[index].teamId!==visit.teamId||multiDayVisits[index].date!==visit.date)return;
    multiDayVisits[index].technicianName=name;
    const input=$('installationMultiDayVisits')?.querySelector(`[data-visit-technician="${index}"]`);if(input)input.value=name;
  }
  function vehicleIdentity(teamId){const label=String(teamCarName(teamId)||'').trim();const normalized=label.toLowerCase().replace(/[_-]+/g,' ').replace(/\s+/g,' ').trim();if(/(^|\s)van\s*a(\s|$)/i.test(normalized))return {label:label||'Van A',className:'vehicle-van-a'};if(/(^|\s)van\s*b(\s|$)/i.test(normalized))return {label:label||'Van B',className:'vehicle-van-b'};return {label,className:'vehicle-other'}}
  function requestGroomerName(r){return teamGroomerName(r?.teamId)||String(r?.technicianName||'').trim()}
  function knownNames(){return [...new Set([...teams.map(t=>t.groomerName),...technicianNames,...requests.map(requestGroomerName)].map(x=>String(x||'').trim()).filter(Boolean))].sort((a,b)=>a.localeCompare(b,'ar'))}
  function filtered(){const t=$('installationScheduleTechnicianFilter')?.value||'',s=$('installationScheduleStatusFilter')?.value||'';return requests.filter(r=>(!t||requestGroomerName(r)===t)&&(!s||r.status===s))}
  function renderFilters(){const sel=$('installationScheduleTechnicianFilter'),v=sel?.value||'';if(sel){sel.innerHTML=`<option value="">${esc(t('appointments.common.allGroomers','كل الجرومر'))}</option>`+knownNames().map(n=>`<option value="${esc(n)}">${esc(n)}</option>`).join('');sel.value=v}fillAssignmentTechnicians()}
  function fillAssignmentTeams(){const sel=$('installationAssignmentTeam');if(!sel)return;const current=sel.value;sel.innerHTML=`<option value="">${esc(t('appointments.schedule.chooseTeam','Choose appointment team'))}</option>`+teams.map(t=>`<option value="${esc(t.id)}">${esc(t.name)}</option>`).join('');sel.value=current}
  function fillAssignmentTechnicians(){const list=$('installationTechnicianNameSuggestions');if(list)list.innerHTML=knownNames().map(n=>`<option value="${esc(n)}"></option>`).join('')}
  function groupByTeam(items){const map=new Map();items.forEach(r=>{const id=r.teamId||'unassigned',name=r.teamName||t('appointments.common.noTeam','No team');if(!map.has(id))map.set(id,{id,name,items:[]});map.get(id).items.push(r)});return [...map.values()].sort((a,b)=>{if(a.id==='unassigned')return 1;if(b.id==='unassigned')return -1;return b.items.length-a.items.length||a.name.localeCompare(b.name,'ar')})}
  function teamSummary(items){return groupByTeam(items).map((g,i)=>{const vehicle=vehicleIdentity(g.id);return `<div class="installation-calendar-team-summary ${g.id==='unassigned'?'is-unassigned':''} ${vehicle.className}"><span class="installation-team-dot" style="--team-index:${i}"></span><span>${esc(g.name)}</span><strong>${esc(t(g.items.length===1?'appointments.common.appointmentCountOne':'appointments.common.appointmentCountMany',g.items.length===1?'{count} appointment':'{count} appointments',{count:g.items.length}))}</strong></div>`}).join('')}
  function lockInfo(date){return dayLocks.get(date)||{isLocked:false}}
  function canToggleDayLock(){return canEditSchedule()}
  function dateRange(){const start=new Date();start.setHours(12,0,0,0);start.setDate(start.getDate()-45);const end=new Date();end.setHours(12,0,0,0);end.setFullYear(end.getFullYear()+1);return {from:localKey(start),to:localKey(end)}}
  async function loadDayLocks(){const range=dateRange(),rows=await window.InstallationsServiceSafe.scheduleDayLocks(range.from,range.to);dayLocks=new Map(rows.map(x=>[x.date,x]))}
  function localKey(d){const y=d.getFullYear(),m=String(d.getMonth()+1).padStart(2,'0'),day=String(d.getDate()).padStart(2,'0');return `${y}-${m}-${day}`}
  function populateAssignmentDates(selected){
    const input=$('installationAssignmentDate');
    if(!input)return;
    const today=new Date();today.setHours(0,0,0,0);
    const start=new Date(today);start.setDate(start.getDate()-30);
    if(selected){
      const sd=new Date(`${selected}T12:00:00`);
      if(sd<start)start.setTime(sd.getTime());
    }
    const end=new Date(today);end.setFullYear(end.getFullYear()+1);
    input.min=localKey(start);
    input.max=localKey(end);
    input.value=selected||'';
  }
  async function refreshBookedTimes(){const date=$('installationAssignmentDate')?.value||'',name=$('installationAssignmentTechnicianName')?.value.trim()||'',teamId=$('installationAssignmentTeam')?.value||'',requestId=$('installationAssignmentRequestId')?.value||null,select=$('installationAssignmentTime');if(!select)return;const current=select.value;bookedTimes=new Map();if(date&&(name||teamId)){const rows=await window.InstallationsServiceSafe.technicianBookedTimes(date,name,requestId,teamId);bookedTimes=new Map(rows.map(x=>[x.time,x]))}Array.from(select.options).forEach(opt=>{if(!opt.value)return;const base=opt.dataset.baseLabel||opt.textContent.replace(/\s+—\s+.+$/,'');opt.dataset.baseLabel=base;const hit=bookedTimes.get(opt.value);opt.disabled=!!hit;opt.textContent=hit?`${base} — ${t('appointments.schedule.booked','Booked')}${hit.requestNumber?` — ${hit.requestNumber}`:''}`:base});if(current&&!select.querySelector(`option[value="${CSS.escape(current)}"]:not(:disabled)`))select.value='';else select.value=current}
  function isCompletedAppointment(r){return ['مؤكدة','مكتمل'].includes(String(r?.status||'').trim())}
  function servicesHtml(r){
    const services=Array.isArray(r?.services)?r.services:[];
    return services.map(service=>{
      const name=service?.serviceName||service?.name||t('appointments.common.service','Service');
      const quantity=Number(service?.quantity||0);
      const rawLine=service?.lineTotal??(quantity*Number(service?.unitPrice||0));
      return `<li><span>${esc(name)} × ${quantity}</span><strong>${money(vat(rawLine))}</strong></li>`;
    }).join('')||`<li><span>${esc(t('appointments.common.noServices','No services'))}</span><strong>—</strong></li>`;
  }
  function servicesSummary(r){
    const services=Array.isArray(r?.services)?r.services:[];
    if(!services.length)return `<span>${esc(t('appointments.common.noServices','No services'))}</span>`;
    return services.map(service=>{
      const name=service?.serviceName||service?.name||t('appointments.common.service','Service');
      const quantity=Math.max(0,Number(service?.quantity||0));
      return `<span>${esc(name)}${quantity?` × ${quantity}`:''}</span>`;
    }).join('<br>');
  }
  function locationSummary(r){
    return esc(String(neighborhoodLabel(r?.neighborhoodId,r?.neighborhoodName||r?.installationAddress||'')||t('appointments.common.locationNotSpecified','Location not specified')).trim()||t('appointments.common.locationNotSpecified','Location not specified'));
  }
  function appointmentCard(r){
    const completed=isCompletedAppointment(r),canOperate=r.canOperate===true,canReschedule=!completed&&canOperate&&canEditSchedule(),canCancelSchedule=!completed&&canOperate&&canEditSchedule();
    const readOnlyNote=canOperate?'':`<p class="installation-readonly-note">${esc(t('appointments.schedule.readOnly','This appointment is read-only; you do not have permission to modify scheduling.'))}</p>`;
    const editButton=!completed&&canEditSchedule()?`<button class="primary-btn installation-edit-request-btn" type="button" data-day-edit-request="${esc(r.id)}" title="${esc(t('appointments.schedule.editRequestTitle','Edit appointment details while keeping the current schedule'))}">${esc(t('appointments.schedule.editRequest','Edit appointment'))}</button>`:'';
    const cancelButton=canCancelSchedule?`<button class="danger-btn installation-cancel-schedule-btn" type="button" data-day-cancel-schedule="${esc(r.id)}" title="${esc(t('appointments.schedule.cancelScheduleTitle','Cancel all appointment visits and return it to appointments requiring scheduling'))}">${esc(t('appointments.schedule.cancelSchedule','Cancel schedule'))}</button>`:'';
    const vehicle=vehicleIdentity(r.teamId),vehicleHtml=vehicle.label?`<span class="installation-vehicle-identity ${vehicle.className}"><i class="installation-vehicle-dot" aria-hidden="true"></i><strong>${esc(vehicle.label)}</strong></span>`:'';
    const rescheduleTitle=completed?t('appointments.schedule.completedNoReschedule','Completed appointment cannot be rescheduled'):(canOperate?t('appointments.schedule.reschedule','Reschedule appointment'):t('appointments.schedule.outsideScope','Appointment is outside your operational scope'));
    const note=String(r.requestNotes||r.assignmentNotes||'').trim(),requestNumber=esc(r.executionNumber||r.requestNumber),mapAction=mapBtn(r);
    const viewButton=`<button class="secondary-btn installation-day-view-btn" type="button" data-view-request="${esc(r.id)}">${esc(t('appointments.common.view','View'))}</button>`;
    const visibleStatus=completed?t('appointments.status.completed','Completed'):statusLabel(r.status);
    return `<article class="installation-day-appointment installation-day-appointment-classic ${canOperate?'':'is-readonly'} ${vehicle.className}">
      <div class="installation-day-appointment-head"><time>${esc(formatTime(r.scheduledTime))}</time><div class="installation-day-request-id-block"><strong>${requestNumber}</strong>${r.contractMarker?`<small class="p10-appointment-marker">${esc(window.InstallationsService.contractLabel(r))}</small>`:''}${note?`<div class="installation-day-request-notes"><strong>${esc(t('appointments.common.notes','Notes'))}:</strong><span>${esc(note)}</span></div>`:''}</div><span class="status-badge installation-day-mobile-status">${esc(visibleStatus)}</span></div>
      <div class="installation-day-customer"><div class="installation-day-customer-copy">${r.customerMasked===true?`<strong>${esc(t('appointments.common.customerDataMasked','Customer data hidden'))}</strong><small>${esc(t('appointments.common.noCustomerPermission','You do not have permission to view the customer name or number'))}</small>`:`<strong>${esc(r.customerName||t('appointments.common.customerNotSpecified','Customer not specified'))}</strong><small>${esc(t('appointments.common.customerNumber','Customer number'))}: <bdi>${esc(r.customerPhone||t('appointments.common.notRecorded','Not recorded'))}</bdi></small>`}<span>${esc(neighborhoodLabel(r.neighborhoodId,r.neighborhoodName||r.installationAddress||'')||t('appointments.common.addressNotSpecified','Address not specified'))}</span></div>${mapAction?`<div class="installation-day-map-row">${mapAction}</div>`:''}${r.customerLocationNotes?`<div class="installation-day-request-notes"><strong>${esc(t('appointmentNew.customer.locationNotes','Location Notes'))}:</strong><span>${esc(r.customerLocationNotes)}</span></div>`:''}</div>
      <div class="installation-day-meta"><span>${esc(t('appointmentSettings.field.driver','Driver'))}: <strong>${esc(teamDriverName(r.teamId)||t('appointments.common.unassigned','Unassigned'))}</strong></span><span>${esc(t('appointments.common.groomer','Groomer'))}: <strong>${esc(requestGroomerName(r)||t('appointments.common.unassigned','Unassigned'))}</strong></span>${vehicleHtml}<span class="status-badge">${esc(visibleStatus)}</span></div>
      <div class="installation-day-services"><h5>${esc(t('appointmentNew.services.title','Service Details'))}</h5><ul>${servicesHtml(r)}</ul><div class="installation-day-totals"><span>${esc(t('appointments.common.serviceCount','{count} services',{count:Number(r.totalServicesCount||0)}))}</span><strong>${money(grossTotal(r))}</strong></div></div>
      ${readOnlyNote}<div class="installation-day-actions installation-day-actions-classic">${viewButton}${editButton}<button class="secondary-btn" type="button" data-day-reschedule="${esc(r.id)}" ${canReschedule?'':'disabled aria-disabled="true"'} title="${esc(rescheduleTitle)}">${esc(t('appointments.schedule.reschedule','Reschedule appointment'))}</button>${cancelButton}</div>
    </article>`;
  }
  function renderCalendar(){
    const data=filtered(),start=new Date(month),first=new Date(start);first.setDate(1-start.getDay());
    $('installationScheduleMonthLabel').textContent=monthTitle();$('installationScheduleKpiMonth').textContent=requests.filter(r=>r.scheduledDate?.slice(0,7)===key(start).slice(0,7)).length;$('installationScheduleKpiUnassigned').textContent=requests.filter(r=>!r.teamId||!r.technicianName||!r.scheduledDate||!r.scheduledTime).length;$('installationScheduleKpiAvailable').textContent=knownNames().length;
    const counts={};requests.forEach(r=>{if(r.scheduledDate)counts[r.scheduledDate]=(counts[r.scheduledDate]||0)+1});$('installationScheduleKpiPeak').textContent=Math.max(0,...Object.values(counts));let html='';
    for(let i=0;i<42;i++){
      const d=new Date(first);d.setDate(first.getDate()+i);const dk=key(d),items=data.filter(r=>r.scheduledDate===dk),info=lockInfo(dk),allCompleted=items.length>0&&items.every(isCompletedAppointment),completedCollapsed=allCompleted&&!completedDaysExpanded.has(dk),visuallyLocked=info.isLocked||completedCollapsed;
      const lockButton=allCompleted
        ? `<button type="button" class="installation-day-lock-toggle is-completed-day-toggle" data-toggle-completed-day="${dk}" aria-label="${esc(completedCollapsed?t('appointments.schedule.openCompletedDay','Open completed appointments day'):t('appointments.schedule.closeCompletedDay','Close completed appointments day'))}" title="${esc(completedCollapsed?t('appointments.schedule.openCompletedDay','Open completed day'):t('appointments.schedule.closeCompletedDay','Close completed day'))}">${scheduleLockIcon(completedCollapsed,completedCollapsed?'🔒':'🔓')}</button>`
        : (canToggleDayLock()?`<button type="button" class="installation-day-lock-toggle" data-toggle-day-lock="${dk}" aria-label="${esc(t(info.isLocked?'appointments.schedule.openDayAria':'appointments.schedule.closeDayAria',info.isLocked?'Open {date}':'Close {date}',{date:fullDate(dk)}))}" title="${esc(info.isLocked?t('appointments.schedule.openDay','Open day'):t('appointments.schedule.closeDay','Close day'))}">${scheduleLockIcon(info.isLocked,info.isLocked?'🔒':'🔓')}</button>`:(info.isLocked?`<span class="installation-day-lock-indicator" title="${esc(t('appointments.schedule.dayClosed','Day is closed'))}">${scheduleLockIcon(true,'🔒')}</span>`:''));
      const countText=t(items.length===1?'appointments.common.appointmentCountOne':'appointments.common.appointmentCountMany',items.length===1?'{count} appointment':'{count} appointments',{count:items.length});
      const summary=completedCollapsed?`<span class="installation-calendar-completed-label">${esc(t(items.length===1?'appointments.schedule.completedCountOne':'appointments.schedule.completedCountMany',items.length===1?'{count} completed appointment':'{count} completed appointments',{count:items.length}))}</span>`:(items.length?teamSummary(items):`<span class="installation-calendar-empty">${esc(t('appointments.schedule.noAppointments','No appointments'))}</span>`);
      const aria=t('appointments.schedule.dayAria','{date}, {count} appointments{completed}',{date:fullDate(dk),count:items.length,completed:allCompleted?t('appointments.schedule.allCompletedSuffix',', all appointments completed'):''});
      html+=`<div role="button" tabindex="0" class="installation-calendar-day ${d.getMonth()!==start.getMonth()?'is-outside':''} ${dk===key(new Date())?'is-today':''} ${items.length?'has-appointments':''} ${visuallyLocked?'is-locked':''} ${allCompleted?'is-completed-day':''} ${completedCollapsed?'is-completed-collapsed':''}" data-calendar-day="${dk}" aria-label="${esc(aria)}"><div class="installation-calendar-day-header"><strong>${d.getDate()}</strong><span class="installation-day-header-actions">${items.length?`<small>${esc(countText)}</small>`:''}${lockButton}</span></div><div class="installation-calendar-day-summary">${summary}</div>${items.length&&!completedCollapsed?`<span class="installation-calendar-details-link">${esc(t('appointments.schedule.viewDetails','View details'))}</span>`:''}${visuallyLocked?`<span class="installation-day-lock-glass ${completedCollapsed?'is-completed-glass':''}" aria-hidden="true"><span>${completedCollapsed?`<b>${esc(t(items.length===1?'appointments.schedule.completedCountOne':'appointments.schedule.completedCountMany',items.length===1?'{count} completed appointment':'{count} completed appointments',{count:items.length}))}</b>`:scheduleLockIcon(true,'🔒')}</span></span>`:''}</div>`;
    }
    $('installationCalendarGrid').innerHTML=html;renderUnscheduled();
  }

  function openDayDetails(date){
    const items=filtered().filter(r=>r.scheduledDate===date).sort((a,b)=>String(a.scheduledTime).localeCompare(String(b.scheduledTime)));if(!items.length)return;
    const groups=groupByTeam(items),grid=$('installationDayTeamsGrid'),day=new Date(`${date}T12:00:00`),scheduled=items.filter(r=>['مجدول','مسند'].includes(r.status)).length,inProgress=items.filter(r=>['في الطريق','وصل إلى العميل','قيد التنفيذ'].includes(r.status)).length,completed=items.filter(isCompletedAppointment).length;
    $('installationDayDetailsTitle').textContent=fullDate(date);$('installationDayDetailsCount').textContent=t('appointments.schedule.dayTotal','Total appointments: {count}',{count:items.length});grid.style.setProperty('--team-count',Math.min(groups.length,4));grid.dataset.teamCount=String(groups.length);
    const weekday=new Intl.DateTimeFormat(lang()==='en'?'en-US-u-ca-gregory-nu-latn':'ar-SA-u-ca-gregory-nu-latn',{calendar:'gregory',weekday:'long'}).format(day);
    const overview=`<section class="installation-day-mobile-overview"><div class="installation-day-date-hero"><div><span>${esc(weekday)}</span><strong>${esc(date.replaceAll('-','/'))}</strong></div><b>${day.getDate()}</b></div><div class="installation-day-mobile-kpis"><article><strong>${items.length}</strong><span>${esc(t('appointments.schedule.kpiTotal','Total appointments'))}</span></article><article><strong>${scheduled}</strong><span>${esc(t('appointments.status.scheduled','Scheduled'))}</span></article><article><strong>${inProgress}</strong><span>${esc(t('appointments.status.inProgress','In progress'))}</span></article><article><strong>${completed}</strong><span>${esc(t('appointments.status.completed','Completed'))}</span></article></div></section>`;
    grid.innerHTML=overview+groups.map((g,i)=>{const vehicle=vehicleIdentity(g.id),count=t(g.items.length===1?'appointments.common.appointmentCountOne':'appointments.common.appointmentCountMany',g.items.length===1?'{count} appointment':'{count} appointments',{count:g.items.length});return `<section class="installation-day-team-column ${g.id==='unassigned'?'is-unassigned':''} ${vehicle.className}"><header><span class="installation-team-dot" style="--team-index:${i}"></span><h4>${esc(g.name)}</h4><strong>${esc(count)}</strong></header><div class="installation-day-team-list">${g.items.map(appointmentCard).join('')}</div></section>`}).join('');$('installationDayDetailsDialog').showModal();
  }
  function renderUnscheduled(){
    const data=requests.filter(r=>!r.scheduledDate||!r.scheduledTime||!r.technicianName||['جديد','بانتظار المراجعة'].includes(r.status));
    $('installationUnscheduledBody').innerHTML=data.length?data.map(r=>{const allowed=r.canOperate===true&&canEditSchedule(),title=r.canOperate===true?t('appointments.schedule.noSchedulePermission','You do not have permission to schedule and assign this appointment'):t('appointments.schedule.outsideScopeReadOnly','Appointment is outside your operational scope and is shown for reference only');return `<tr class="${r.canOperate===true?'':'is-readonly'}"><td><strong>${esc(r.requestNumber)}</strong></td><td>${esc(r.customerName)}</td><td class="installation-unscheduled-services">${servicesSummary(r)}</td><td><strong>${money(grossTotal(r))}</strong></td><td><div class="installation-location-stack"><span>${locationSummary(r)}</span>${mapBtn(r)}</div></td><td>${esc(statusLabel(r.status))}</td><td><div class="installation-unscheduled-actions"><button class="secondary-btn" type="button" data-view-request="${r.id}">${esc(t('appointments.common.view','View'))}</button><button class="secondary-btn" type="button" data-edit-request-services="${r.id}" ${allowed?'':'disabled aria-disabled="true"'}>${esc(t('appointments.common.editServices','Edit services'))}</button><button class="primary-btn" type="button" data-schedule-request="${r.id}" ${allowed?'':'disabled aria-disabled="true"'} title="${esc(allowed?t('appointments.schedule.scheduleAssign','Schedule & assign'):title)}">${esc(r.canOperate===true?t('appointments.schedule.scheduleAssign','Schedule & assign'):t('appointments.schedule.viewOnly','View only'))}</button></div></td></tr>`}).join(''):`<tr><td colspan="7" class="empty-cell">${esc(t('appointments.schedule.unscheduledEmpty','No pending appointments.'))}</td></tr>`;
  }
  function renderCacheStatus(){const cachedMessage=window.InstallationsService?.getReadStatusMessage?.('schedule')||window.InstallationsService?.getReadStatusMessage?.('scheduleDayLocks')||'';if(cachedMessage)status($('installationScheduleStatus'),cachedMessage);else clear($('installationScheduleStatus'))}
  async function load(){status($('installationScheduleStatus'),t('appointments.schedule.loading','جاري تحميل جدول المواعيد...'));try{[requests,technicianNames,teams]=await Promise.all([window.InstallationsServiceSafe.scheduleList(),window.InstallationsServiceSafe.technicianNameSuggestions(),window.InstallationsServiceSafe.scheduleTeams()]);await loadDayLocks();renderFilters();fillAssignmentTeams();renderCalendar();renderCacheStatus()}catch(e){status($('installationScheduleStatus'),uiMessage(e.message,t('appointments.schedule.error.load','Unable to load appointment schedule.')),'error')}}
  function canEditSchedule(){return navigator.onLine!==false&&window.PermissionEngine?.can?.('installationSchedule','edit')===true}
  function syncAssignmentPermission(){
    const button=$('saveInstallationAssignment');
    if(!button)return true;
    const allowed=canEditSchedule();
    button.hidden=false;
    button.classList.remove('hidden');
    button.disabled=!allowed;
    button.setAttribute('aria-disabled',String(!allowed));
    button.title=allowed?'':t('appointments.schedule.noSchedulePermission','You do not have permission to schedule and assign appointments.');
    if(!allowed)status($('installationAssignmentFormStatus'),t('appointments.schedule.noSchedulePermission','You do not have permission to schedule and assign appointments.'),'error');
    return allowed;
  }
  function renderAssignmentContext(r){
    const neighborhood=$('installationAssignmentNeighborhood'),order=$('installationAssignmentCustomerOrder'),quotation=$('installationAssignmentQuotation'),mapLink=$('installationAssignmentMapLink'),mapEmpty=$('installationAssignmentMapEmpty');
    if(neighborhood)neighborhood.textContent=neighborhoodLabel(r.neighborhoodId,r.neighborhoodName||r.installationAddress||'')||'—';
    if(order)order.textContent=r.customerOrderNumber||'—';
    if(quotation)quotation.textContent=window.InstallationsService?.contractLabel?.(r)||r.quotationNumber||t('appointmentNew.customer.noContract','No contract');
    const mapUrl=String(r.customerMapUrl||'').trim();
    if(mapLink){mapLink.href=mapUrl||'#';mapLink.classList.toggle('hidden',!mapUrl)}
    if(mapEmpty){mapEmpty.textContent=mapUrl?'':t('appointments.common.notRecorded','Not recorded');mapEmpty.classList.toggle('hidden',!!mapUrl)}
  }
  function renderAssignmentServices(r){const el=$('installationAssignmentServicesSummary');if(!el)return;const services=r.services||[],quantity=services.reduce((a,x)=>a+Number(x.quantity||0),0),amount=grossTotal(r)||Number(services.reduce((a,x)=>a+Number(x.lineTotal??Number(x.quantity||0)*Number(x.unitPrice||0)),0));el.innerHTML=(services.length?services.map(s=>`<div class="installation-assignment-service-row"><strong>${esc(serviceLabel(s))}</strong><span>${Number(s.quantity||0)} × ${money(vat(s.unitPrice))}</span><span>${money(vat(s.lineTotal??Number(s.quantity||0)*Number(s.unitPrice||0)))}</span></div>`).join(''):`<p>${esc(t('appointments.common.noServices','No services'))}</p>`)+`<div class="installation-assignment-total"><span>${esc(t('appointments.schedule.totalOrder','Order total'))}</span><strong>${money(amount)}</strong></div>`;if($('installationAssignmentSummaryServices'))$('installationAssignmentSummaryServices').textContent=String(services.length);if($('installationAssignmentSummaryQuantity'))$('installationAssignmentSummaryQuantity').textContent=String(quantity);if($('installationAssignmentSummaryAmount'))$('installationAssignmentSummaryAmount').textContent=money(amount)}
  function timeOptions(selected){return ['12:00','14:00','16:00','18:00','20:00','22:00'].map(t=>`<option value="${t}" ${t===selected?'selected':''}>${esc(formatTime(t))}</option>`).join('')}
  function visitDateBounds(selected){const today=new Date();today.setHours(12,0,0,0);const start=new Date(today);start.setFullYear(start.getFullYear()-1);if(selected){const picked=new Date(`${selected}T12:00:00`);if(!Number.isNaN(picked.getTime())&&picked<start)start.setTime(picked.getTime())}const end=new Date(today);end.setFullYear(end.getFullYear()+1);return {min:localKey(start),max:localKey(end)}}
  function teamOptions(selected){return `<option value="">${esc(t('appointments.schedule.chooseTeam','Choose team'))}</option>`+teams.map(t=>`<option value="${esc(t.id)}" ${t.id===selected?'selected':''}>${esc(t.name)}</option>`).join('')}
  function nextOpenDate(from,offset=1){const d=new Date(`${from||localKey(new Date())}T12:00:00`);for(let i=0;i<370;i++){d.setDate(d.getDate()+(i===0?offset:1));const value=localKey(d);if(!lockInfo(value).isLocked)return value}return ''}
  function seedMultiDay(r,plan){
    multiDayServices=(plan?.services?.length?plan.services:(r.services||[])).map(x=>({...x,id:x.id||x.serviceTypeId||''}));
    const historical=(plan?.confirmedVisits||[]).map(v=>({date:v.scheduled_date||'',time:v.scheduled_time||'12:00',teamId:v.installation_team_id||'',technicianName:v.technician_name||'',quantities:Object.fromEntries((v.lines||[]).map(x=>[x.requestServiceId,Number(x.quantity||0)])),locked:true,visitNo:Number(v.visit_no||0)}));
    const saved=plan?.visits||[];
    let editable=saved.map(v=>({date:v.scheduled_date||'',time:v.scheduled_time||'12:00',teamId:v.installation_team_id||'',technicianName:v.technician_name||'',quantities:Object.fromEntries((v.lines||[]).map(x=>[x.requestServiceId,Number(x.quantity||0)])),locked:false,visitNo:Number(v.visit_no||0)}));
    if(!editable.length){const base=historical[historical.length-1];const d=nextOpenDate(base?.date||r.scheduledDate||localKey(new Date()),1);editable=[{date:d,time:r.scheduledTime||base?.time||'12:00',teamId:r.teamId||base?.teamId||'',technicianName:r.technicianName||base?.technicianName||'',quantities:Object.fromEntries(multiDayServices.map(x=>[x.id,Number(x.quantity||0)])),locked:false}]}
    if(!historical.length&&editable.length<2){const first=editable[0],d2=nextOpenDate(first.date||localKey(new Date()),1);const second={date:d2,time:first.time||'12:00',teamId:first.teamId||'',technicianName:first.technicianName||'',quantities:{},locked:false};multiDayServices.forEach(x=>{const total=Number(x.quantity||0),q1=Math.ceil(total/2);first.quantities[x.id]=q1;second.quantities[x.id]=total-q1});editable.push(second)}
    multiDayVisits=[...historical,...editable];
  }
  function allocationStatus(){return multiDayServices.map(s=>{const total=Number(s.quantity||0),allocated=multiDayVisits.filter(v=>!v.locked).reduce((a,v)=>a+Number(v.quantities[s.id]||0),0),remaining=total-allocated;const suffix=remaining===0?' ✓':remaining>0?` — ${t('appointments.schedule.remainingQty','remaining {count}',{count:remaining})}`:` — ${t('appointments.schedule.extraQty','extra {count}',{count:Math.abs(remaining)})}`;return `<span class="${remaining===0?'is-ok':'is-error'}">${esc(serviceLabel(s))}: ${allocated}/${total}${esc(suffix)}</span>`}).join('')}
  function renderMultiDay(){const wrap=$('installationMultiDayVisits');if(!wrap)return;wrap.innerHTML=multiDayVisits.map((v,i)=>{const locked=v.locked===true;return `<article class="installation-multi-day-visit ${locked?'is-confirmed-history':''}" data-visit-index="${i}"><div class="installation-multi-day-visit-head"><h5>${locked?`${esc(t('appointments.schedule.confirmedVisit','Completed & confirmed visit'))}${v.visitNo?` — ${v.visitNo}`:''}`:esc(t('appointments.schedule.newVisit','New appointment'))}</h5>${locked?`<span class="status-badge">${esc(t('appointments.schedule.notEditable','Not editable'))}</span>`:`<button type="button" class="secondary-btn compact-btn" data-remove-visit="${i}" ${multiDayVisits.filter(x=>!x.locked).length<=1?'disabled':''}>${esc(t('appointments.schedule.deleteVisit','Delete appointment'))}</button>`}</div><div class="installation-multi-day-visit-fields"><label>${esc(t('appointments.schedule.date','Appointment date'))}${locked?`<input value="${esc(v.date)}" readonly>`:(()=>{const bounds=visitDateBounds(v.date);return `<input data-visit-date="${i}" type="date" value="${esc(v.date)}" min="${bounds.min}" max="${bounds.max}" required>`})()}</label><label>${esc(t('appointments.schedule.time','Appointment time'))}${locked?`<input value="${esc(formatTime(v.time))}" readonly>`:`<select data-visit-time="${i}" required><option value="">${esc(t('appointments.schedule.chooseTime','Choose time'))}</option>${timeOptions(v.time)}</select>`}</label><label>${esc(t('appointments.common.team','Team'))}${locked?`<input value="${esc(teams.find(t=>t.id===v.teamId)?.name||'—')}" readonly>`:`<select data-visit-team="${i}" required>${teamOptions(v.teamId)}</select>`}</label><label>${esc(t('appointments.common.groomer','Groomer'))}<input readonly aria-readonly="true" ${locked?'':`data-visit-technician="${i}" type="search"`} value="${esc(v.technicianName)}" placeholder="${esc(t('appointmentNew.schedule.groomerPlaceholder','Groomer name'))}" ${locked?'':'required'}></label></div><div class="installation-multi-day-quantities">${multiDayServices.map(s=>`<label class="installation-multi-day-quantity-row"><strong>${esc(serviceLabel(s))}<small>${esc(locked?t('appointments.schedule.confirmedQuantity','Confirmed quantity'):t('appointments.schedule.remainingToSchedule','Remaining to schedule'))}: ${Number(locked?v.quantities[s.id]||0:s.quantity||0)}</small></strong><span>${esc(locked?t('appointments.schedule.visitDone','Visit done'):t('appointments.schedule.visitQuantity','Appointment quantity'))}</span><input ${locked?'readonly':''} ${locked?'':`data-visit-quantity="${i}" data-service-id="${esc(s.id)}"`} type="number" min="0" max="${Number(locked?v.quantities[s.id]||0:s.quantity||0)}" step="1" value="${Number(v.quantities[s.id]||0)}"></label>`).join('')}</div></article>`}).join('')+`<div class="installation-allocation-summary">${allocationStatus()}</div>`}
  function syncMultiDayMode(enabled){
    const panel=$('installationMultiDayPanel');panel?.classList.toggle('hidden',!enabled);['installationAssignmentDate','installationAssignmentTime','installationAssignmentTeam','installationAssignmentTechnicianName'].forEach(id=>{const el=$(id);if(el){el.disabled=enabled;el.required=!enabled}});if(enabled)renderMultiDay();panel?.querySelectorAll('input,select,textarea,button').forEach(el=>{if(el.id==='addInstallationVisitRow')return;el.disabled=!enabled});const addButton=$('addInstallationVisitRow');if(addButton)addButton.disabled=!enabled;
  }
  function collectMultiDay(){return multiDayVisits.filter(v=>!v.locked).map(v=>({scheduledDate:v.date,scheduledTime:v.time,teamId:v.teamId,technicianName:v.technicianName,services:multiDayServices.map(s=>({requestServiceId:s.id,quantity:Number(v.quantities[s.id]||0)})).filter(x=>x.quantity>0)}))}
  function validateMultiDay(){const editable=multiDayVisits.filter(v=>!v.locked),allowedSlots=new Set(['12:00','14:00','16:00','18:00','20:00','22:00']);if(editable.length<1)throw new Error(t('appointments.schedule.validation.addVisit','Add at least one new appointment.'));for(const [i,v] of editable.entries()){if(!v.date||!v.time||!v.teamId||!String(v.technicianName||'').trim())throw new Error(t('appointments.schedule.validation.completeDay','Complete the details for day {day}.',{day:i+1}));if(!allowedSlots.has(String(v.time).slice(0,5)))throw new Error(t('appointments.schedule.validation.fixedSlot','Day {day} must use one of the fixed appointment slots.',{day:i+1}));if(lockInfo(v.date).isLocked)throw new Error(t('appointments.schedule.validation.dayLocked','Day {day} is closed for scheduling.',{day:i+1}));if(!Object.values(v.quantities).some(x=>Number(x)>0))throw new Error(t('appointments.schedule.validation.quantityRequired','Set at least one quantity for appointment {day}.',{day:i+1}));const duplicate=editable.findIndex((other,j)=>j!==i&&other.date===v.date&&String(other.time).slice(0,5)===String(v.time).slice(0,5)&&String(other.teamId)===String(v.teamId));if(duplicate>=0)throw new Error(t('appointments.schedule.validation.duplicateTeamSlot','The same team cannot be booked twice on the same day and time (appointments {first} and {second}).',{first:i+1,second:duplicate+1}))}for(const svc of multiDayServices){const allocated=multiDayVisits.filter(v=>!v.locked).reduce((a,v)=>a+Number(v.quantities[svc.id]||0),0);if(allocated!==Number(svc.quantity||0))throw new Error(t('appointments.schedule.validation.serviceAllocation','Service {service} allocation is incomplete: {allocated} of {total} allocated.',{service:svc.name,allocated,total:Number(svc.quantity||0)}))}}


  async function openAssignment(r,date){
    $('installationAssignmentForm').reset();clear($('installationAssignmentFormStatus'));$('installationAssignmentRequestId').value=r.id;$('installationAssignmentRequestLabel').textContent=`${r.requestNumber} — ${r.customerName}`;renderAssignmentContext(r);const selectedDate=date||r.scheduledDate||key(new Date());populateAssignmentDates(selectedDate);$('installationAssignmentTime').value=(r.scheduledTime||'').slice(0,5);$('installationAssignmentTeam').value=r.teamId||'';$('installationAssignmentTechnicianName').value=r.technicianName||teamGroomerName(r.teamId)||'';await syncAssignmentGroomer({teamId:r.teamId||'',date:selectedDate,fallback:r.technicianName||'',overwrite:true});$('installationAssignmentNotes').value=r.assignmentNotes||'';renderAssignmentServices(r);$('editServicesFromAssignment').dataset.requestId=r.id;syncAssignmentPermission();let plan={services:r.services||[],visits:[]};try{plan=await window.InstallationsServiceSafe.schedulePlan(r.id)}catch(_){/* keep single-day compatibility */}seedMultiDay(r,plan);const multi=(plan.confirmedVisits||[]).length>0||(plan.visits||[]).length>1;$('installationMultiDayToggle').checked=multi;syncMultiDayMode(multi);$('installationAssignmentDialog').showModal();refreshBookedTimes().catch(err=>status($('installationAssignmentFormStatus'),err.message,'error'))}

  document.addEventListener('DOMContentLoaded',()=>{
    window.addEventListener('kyum-view-changed',e=>{if(e.detail?.view==='installationSchedule')load()});window.addEventListener('petatoe-language-changed',()=>{if(!document.getElementById('installationScheduleView')?.classList.contains('hidden')){renderCalendar();renderCacheStatus()}});
    $('refreshInstallationScheduleBtn')?.addEventListener('click',load);$('installationSchedulePrevBtn')?.addEventListener('click',async()=>{month.setMonth(month.getMonth()-1);await loadDayLocks();renderCalendar()});$('installationScheduleNextBtn')?.addEventListener('click',async()=>{month.setMonth(month.getMonth()+1);await loadDayLocks();renderCalendar()});$('installationScheduleTodayBtn')?.addEventListener('click',async()=>{month=new Date();month.setDate(1);await loadDayLocks();renderCalendar()});['installationScheduleTechnicianFilter','installationScheduleStatusFilter'].forEach(id=>$(id)?.addEventListener('change',renderCalendar));
    document.addEventListener('click',async e=>{const completedLock=e.target.closest('[data-toggle-completed-day]');if(completedLock){e.preventDefault();e.stopPropagation();const date=completedLock.dataset.toggleCompletedDay;if(completedDaysExpanded.has(date))completedDaysExpanded.delete(date);else completedDaysExpanded.add(date);renderCalendar();return}const lock=e.target.closest('[data-toggle-day-lock]');if(lock){e.preventDefault();e.stopPropagation();if(!canToggleDayLock())return;const date=lock.dataset.toggleDayLock,info=lockInfo(date);try{await window.InstallationsServiceSafe.setScheduleDayLock(date,!info.isLocked);await loadDayLocks();renderCalendar()}catch(err){status($('installationScheduleStatus'),err.message,'error')}return}const day=e.target.closest('[data-calendar-day]');if(day){openDayDetails(day.dataset.calendarDay);return}const view=e.target.closest('[data-view-request]'),edit=e.target.closest('[data-edit-request-services]'),b=e.target.closest('[data-schedule-request]');if(view){
      e.preventDefault();
      e.stopPropagation();
      try{
        clear($('installationScheduleStatus'));
        await openRequestViewDirect(view.dataset.viewRequest);
      }catch(err){status($('installationScheduleStatus'),uiMessage(err?.message,t('appointments.schedule.error.view','Unable to display appointment details.')),'error')}
      return
    }if(edit&&!edit.disabled){window.dispatchEvent(new CustomEvent('kyum-installation-services-edit',{detail:{id:edit.dataset.editRequestServices,row:requests.find(x=>x.id===edit.dataset.editRequestServices)}}));return}if(b){const r=requests.find(x=>x.id===b.dataset.scheduleRequest);if(r)await openAssignment(r,e.target.closest('[data-date]')?.dataset.date)}});
    $('installationAssignmentDate')?.addEventListener('change',()=>{
      const selectedDate=$('installationAssignmentDate')?.value||'';
      const formStatus=$('installationAssignmentFormStatus');
      if(selectedDate&&lockInfo(selectedDate).isLocked){
        status(formStatus,t('appointments.schedule.error.dayLocked','This day is closed. Open the day before scheduling.'),'error');
        $('installationAssignmentDate').value='';
        return;
      }
      clear(formStatus);
      syncAssignmentGroomer({overwrite:true}).then(()=>refreshBookedTimes()).catch(err=>status(formStatus,err.message,'error'));
    });$('installationAssignmentTeam')?.addEventListener('change',()=>{syncAssignmentGroomer({overwrite:true}).then(()=>refreshBookedTimes()).catch(err=>status($('installationAssignmentFormStatus'),err.message,'error'))});$('installationAssignmentTechnicianName')?.addEventListener('change',()=>refreshBookedTimes().catch(err=>status($('installationAssignmentFormStatus'),err.message,'error')));$('installationAssignmentTechnicianName')?.addEventListener('blur',()=>refreshBookedTimes().catch(err=>status($('installationAssignmentFormStatus'),err.message,'error')));$('editServicesFromAssignment')?.addEventListener('click',e=>{const id=e.currentTarget.dataset.requestId;if(id)window.dispatchEvent(new CustomEvent('kyum-installation-services-edit',{detail:{id,row:requests.find(x=>x.id===id)}}))});
    $('installationMultiDayToggle')?.addEventListener('change',e=>syncMultiDayMode(e.currentTarget.checked));
    $('addInstallationVisitRow')?.addEventListener('click',()=>{const last=[...multiDayVisits].reverse().find(v=>!v.locked)||multiDayVisits[multiDayVisits.length-1]||{};multiDayVisits.push({date:nextOpenDate(last.date||localKey(new Date()),1),time:last.time||'12:00',teamId:last.teamId||'',technicianName:last.technicianName||'',quantities:Object.fromEntries(multiDayServices.map(s=>[s.id,0]))});renderMultiDay()});
    $('installationMultiDayVisits')?.addEventListener('input',e=>{const i=Number(e.target.dataset.visitDate??e.target.dataset.visitTime??e.target.dataset.visitTeam??e.target.dataset.visitTechnician??e.target.dataset.visitQuantity);if(!Number.isInteger(i)||!multiDayVisits[i])return;let assignmentChanged=false;if(e.target.dataset.visitDate!==undefined){multiDayVisits[i].date=e.target.value;assignmentChanged=true}if(e.target.dataset.visitTime!==undefined)multiDayVisits[i].time=e.target.value;if(e.target.dataset.visitTeam!==undefined){multiDayVisits[i].teamId=e.target.value;assignmentChanged=true}if(e.target.dataset.visitQuantity!==undefined)multiDayVisits[i].quantities[e.target.dataset.serviceId]=Number(e.target.value||0);if(assignmentChanged)syncMultiDayVisitGroomer(i).catch(err=>status($('installationAssignmentFormStatus'),err.message,'error'));const summary=$('installationMultiDayVisits')?.querySelector('.installation-allocation-summary');if(summary)summary.innerHTML=allocationStatus()});
    $('installationMultiDayVisits')?.addEventListener('change',e=>e.target.dispatchEvent(new Event('input',{bubbles:true})));
    $('installationMultiDayVisits')?.addEventListener('click',e=>{const b=e.target.closest('[data-remove-visit]');if(!b||multiDayVisits.filter(v=>!v.locked).length<=1)return;if(multiDayVisits[Number(b.dataset.removeVisit)]?.locked)return;multiDayVisits.splice(Number(b.dataset.removeVisit),1);renderMultiDay()});
    window.addEventListener('kyum-installation-services-updated',async()=>{await load();const id=$('installationAssignmentRequestId')?.value,r=requests.find(x=>x.id===id);if(r&&$('installationAssignmentDialog')?.open){renderAssignmentContext(r);renderAssignmentServices(r)}});
    $('installationDayTeamsGrid')?.addEventListener('click',async e=>{const edit=e.target.closest('[data-day-edit-request]'),re=e.target.closest('[data-day-reschedule]'),cancel=e.target.closest('[data-day-cancel-schedule]');if(edit&&!edit.disabled){const r=requests.find(x=>x.id===edit.dataset.dayEditRequest);if(!r?.canOperate||isCompletedAppointment(r)||!canEditSchedule())return;$('installationDayDetailsDialog').close();try{await window.KYUMInstallationsModule?.openRequestEdit?.(r.id,{returnView:'installationSchedule'})}catch(err){status($('installationScheduleStatus'),err.message,'error')}return}if(re&&!re.disabled){const r=requests.find(x=>x.id===re.dataset.dayReschedule);if(!r?.canOperate||isCompletedAppointment(r))return;$('installationDayDetailsDialog').close();openAssignment(r).catch(err=>status($('installationScheduleStatus'),err.message,'error'));return}if(cancel&&!cancel.disabled){const r=requests.find(x=>x.id===cancel.dataset.dayCancelSchedule);if(!r?.canOperate||isCompletedAppointment(r)||!canEditSchedule())return;const message=t('appointments.schedule.cancelConfirm','Cancel scheduling for appointment {number}?\n\nAll visits for this appointment will be cancelled and returned to the appointments requiring scheduling or assignment.',{number:r.requestNumber});if(!window.confirm(message))return;const original=cancel.textContent;setSaveState(cancel,'saving',original);try{await window.InstallationsServiceSafe.cancelSchedule(r.id);setSaveState(cancel,'saved');await new Promise(resolve=>setTimeout(resolve,450));$('installationDayDetailsDialog').close();await load();status($('installationScheduleStatus'),t('appointments.schedule.cancelledSuccess','Scheduling was cancelled and the appointment returned to the scheduling queue.'),'success')}catch(err){setSaveState(cancel,'error');status($('installationScheduleStatus'),err.message,'error');await new Promise(resolve=>setTimeout(resolve,900));setSaveState(cancel,'idle',original)}}});
    $('closeInstallationDayDetailsDialog')?.addEventListener('click',()=>$('installationDayDetailsDialog').close());$('closeInstallationDayDetailsFooter')?.addEventListener('click',()=>$('installationDayDetailsDialog').close());
    $('closeInstallationAssignmentDialog')?.addEventListener('click',()=> $('installationAssignmentDialog').close());$('cancelInstallationAssignment')?.addEventListener('click',()=> $('installationAssignmentDialog').close());
    async function handleAssignmentSave(event){
      event?.preventDefault?.();
      if(assignmentSaveInFlight)return;
      const form=$('installationAssignmentForm'),btn=$('saveInstallationAssignment'),formStatus=$('installationAssignmentFormStatus');
      clear(formStatus);
      if(!canEditSchedule()){
        status(formStatus,t('appointments.schedule.noSchedulePermission','You do not have permission to schedule and assign appointments.'),'error');
        syncAssignmentPermission();
        return;
      }
      assignmentSaveInFlight=true;
      setSaveState(btn,'saving',t('appointments.schedule.saveAssignment','Save Schedule'));
      try{
        const requestId=$('installationAssignmentRequestId')?.value||'';
        if(!requestId)throw new Error(t('appointments.schedule.error.requestMissing','Unable to identify the appointment. Close the dialog and open it again.'));
        if($('installationMultiDayToggle')?.checked){
          validateMultiDay();
          await window.InstallationsServiceSafe.assignMultiDay({id:requestId,visits:collectMultiDay(),assignmentNotes:$('installationAssignmentNotes').value.trim()});
        }else{
          const selectedDate=$('installationAssignmentDate')?.value||'';
          const selectedTime=$('installationAssignmentTime')?.value||'';
          const technicianName=$('installationAssignmentTechnicianName')?.value.trim()||'';
          const teamId=$('installationAssignmentTeam')?.value||'';
          if(!selectedDate)throw new Error(t('appointments.schedule.error.dateRequired','Appointment date is required.'));
          if(lockInfo(selectedDate).isLocked)throw new Error(t('appointments.schedule.error.dayLocked','This day is closed. Open the day before scheduling.'));
          if(!selectedTime)throw new Error(t('appointments.schedule.error.timeRequired','Appointment time is required.'));
          if(bookedTimes.has(selectedTime))throw new Error(t('appointments.schedule.error.slotBooked','This time slot is booked for the selected groomer. Choose another time.'));
          if(!teamId)throw new Error(t('appointments.schedule.error.teamRequired','Select an appointment team.'));
          if(!technicianName)throw new Error(t('appointments.schedule.error.groomerRequired','Select the groomer name.'));
          await window.InstallationsServiceSafe.assign({id:requestId,scheduledDate:selectedDate,scheduledTime:selectedTime,teamId,technicianName,assignmentNotes:$('installationAssignmentNotes').value.trim()});
        }
        setSaveState(btn,'saved');
        status(formStatus,t('appointments.schedule.saved','Schedule saved successfully.'),'success');
        await new Promise(resolve=>setTimeout(resolve,450));
        $('installationAssignmentDialog').close();
        await load();
      }catch(err){
        setSaveState(btn,'error');
        status(formStatus,uiMessage(err?.message,t('appointments.schedule.error.assignmentSaveGeneric','Unable to save schedule.')),'error');
        formStatus?.scrollIntoView?.({block:'nearest',behavior:'smooth'});
        await new Promise(resolve=>setTimeout(resolve,900));
      }finally{
        assignmentSaveInFlight=false;
        setSaveState(btn,'idle',t('appointments.schedule.saveAssignment','Save Schedule'));
      }
    }
    $('saveInstallationAssignment')?.addEventListener('click',handleAssignmentSave);
    $('installationAssignmentForm')?.addEventListener('submit',handleAssignmentSave);
  });
})();
