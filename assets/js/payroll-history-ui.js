/* PAYROLL-02: month-by-month historical net-salary editor. */
(function(){
  'use strict';
  const $=id=>document.getElementById(id),svc=()=>window.PayrollHistoryService;
  const t=(key,fallback,vars={})=>{const value=window.PetatoeLocalization?.t?.(key,vars);return value&&!/^\[.+\]$/.test(value)?value:fallback;};
  const esc=value=>String(value??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const can=action=>(window.PermissionEngine?.can?.('payrollManagement',action)??window.CustomerPermissions?.canScreen?.('payrollManagement',action))===true;
  let request=0,loadedMonth='',data=null,busy=false,dirty=false,loading=false;
  function status(text='',failure=false){const node=$('payrollHistoryStatus');if(!node)return;node.textContent=text;node.classList.toggle('hidden',!text);node.classList.toggle('error',failure);}
  function permitted(){return can('view')&&(can('add')||can('edit'));}
  function syncButton(){const button=$('payrollHistoryAdd');if(button)button.classList.toggle('hidden',!permitted());}
  function lastMonth(){const parts=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Riyadh',year:'numeric',month:'2-digit'}).formatToParts(new Date()),year=+parts.find(p=>p.type==='year').value,month=+parts.find(p=>p.type==='month').value;return month===1?`${year-1}-12`:`${year}-${String(month-1).padStart(2,'0')}`;}
  function freeze(value){busy=value;for(const id of ['payrollHistorySave','payrollHistoryMonth','payrollHistoryReload','payrollHistoryClose','payrollHistoryCancel'])if($(id))$(id).disabled=value;for(const el of $('payrollHistoryBody')?.querySelectorAll('input,select')||[])el.disabled=value||el.dataset.locked==='1';}
  function clear(){request++;data=null;loadedMonth='';dirty=false;loading=false;if($('payrollHistoryBody'))$('payrollHistoryBody').innerHTML='';status();}
  function close(){if(busy)return;$('payrollHistoryDialog')?.close();clear();}
  function rowHtml(employee,existing,occupied){
    const id=employee.id,name=existing?.employeeName||employee.name;
    if(occupied)return `<tr data-history-employee="${esc(id)}" data-history-blocked="1"><th scope="row">${esc(name)}</th><td colspan="4" class="payroll-history-occupied" data-petatoe-i18n="payroll.history.operational">له كشف راتب في البرنامج؛ لا يضاف مرة ثانية.</td></tr>`;
    const locked=existing?!can('edit'):!can('add'),disabled=locked?' disabled data-locked="1"':'',label=key=>esc(t(key,key));
    return `<tr data-history-employee="${esc(id)}" data-history-id="${esc(existing?.id||'')}" data-history-revision="${esc(existing?.revision||'')}"${locked?' data-history-blocked="1"':''}>
      <th scope="row">${esc(name)}${existing?`<small class="payroll-history-saved" data-petatoe-i18n="payroll.history.existing">سجل سابق محفوظ</small>`:''}</th>
      <td data-label="${label('payroll.col.net')}"><input data-history-field="amount" type="text" inputmode="decimal" maxlength="17" dir="ltr" value="${existing?esc(Number(existing.netSalary).toFixed(2)):''}" aria-label="${label('payroll.col.net')} — ${esc(name)}"${disabled}></td>
      <td data-label="${label('payroll.employee.paymentMethod')}"><input data-history-field="paymentMethod" maxlength="100" value="${esc(existing?.paymentMethod||employee.paymentMethod||'')}" aria-label="${label('payroll.employee.paymentMethod')} — ${esc(name)}"${disabled}></td>
      <td data-label="${label('payroll.common.status')}"><select data-history-field="status" aria-label="${label('payroll.common.status')} — ${esc(name)}"${disabled}><option value="historical" data-petatoe-i18n="payroll.history.recorded"${existing?.status!=='paid'?' selected':''}>مسجل تاريخيًا</option><option value="paid" data-petatoe-i18n="payroll.history.paid"${existing?.status==='paid'?' selected':''}>مصروف سابقًا</option></select></td>
      <td data-label="${label('payroll.common.notes')}"><input data-history-field="notes" maxlength="2000" value="${esc(existing?.notes||'')}" aria-label="${label('payroll.common.notes')} — ${esc(name)}"${disabled}></td>
    </tr>`;
  }
  async function loadMonth(){
    if(busy)return;const ticket=++request,month=$('payrollHistoryMonth').value;
    data=null;loadedMonth='';dirty=false;loading=true;$('payrollHistorySave').disabled=true;$('payrollHistoryBody').innerHTML='';status(t('payroll.loading','جاري تحميل الرواتب...'));
    try{
      svc().monthOf(month,{past:true});
      const result=await svc().readYear(month.slice(0,4),{isCurrent:()=>ticket===request&&$('payrollHistoryDialog').open&&$('payrollHistoryMonth').value===month});
      if(ticket!==request||!$('payrollHistoryDialog').open)return;
      data=result;loadedMonth=month;const records=new Map(result.rows.filter(r=>r.payrollMonth===month).map(r=>[r.employeeId,r])),occupied=new Set(result.occupied.filter(r=>r.payrollMonth===month).map(r=>r.employeeId));
      $('payrollHistoryBody').innerHTML=result.employees.length?result.employees.map(e=>rowHtml(e,records.get(e.id),occupied.has(e.id))).join(''):`<tr><td colspan="5" data-petatoe-i18n="payroll.history.noEmployees">لا يوجد موظفون في البيانات المرجعية للرواتب.</td></tr>`;
      window.PetatoeLocalization?.applyStatic?.($('payrollHistoryDialog'));status();
    }catch(error){if(ticket===request&&$('payrollHistoryDialog').open)status(error.message,true);}
    finally{if(ticket===request){loading=false;$('payrollHistorySave').disabled=!data;}}
  }
  async function open(){
    if(busy||!permitted())return;clear();const year=String($('payrollReportYear')?.value||''),latest=lastMonth();
    $('payrollHistoryMonth').max=latest;$('payrollHistoryMonth').value=/^\d{4}$/.test(year)&&+year<+latest.slice(0,4)?`${year}-12`:latest;
    $('payrollHistoryDialog').showModal();window.PetatoeLocalization?.applyStatic?.($('payrollHistoryDialog'));await loadMonth();
  }
  function collectRows(){
    const rows=[];
    for(const el of $('payrollHistoryBody').querySelectorAll('[data-history-employee]')){
      if(el.dataset.historyBlocked==='1')continue;
      const field=key=>el.querySelector(`[data-history-field="${key}"]`)?.value??'',amount=field('amount').trim();
      if(!amount)continue;
      const prior=data.rows.find(r=>r.id===el.dataset.historyId),item={employeeId:el.dataset.historyEmployee,id:el.dataset.historyId||null,revision:el.dataset.historyId?Number(el.dataset.historyRevision):null,amount:svc().amountOf(amount),paymentMethod:field('paymentMethod').trim(),status:field('status'),notes:field('notes').trim()};
      if(prior&&item.amount===Number(prior.netSalary).toFixed(2)&&item.paymentMethod===prior.paymentMethod&&item.status===prior.status&&item.notes===String(prior.notes||''))continue;
      rows.push(item);
    }
    return rows;
  }
  async function save(event){
    event.preventDefault();if(busy||loading||!data||loadedMonth!==$('payrollHistoryMonth').value)return;
    try{
      const rows=collectRows();if(!rows.length)throw new Error(t('payroll.history.noChanges','لا توجد مبالغ جديدة أو تعديلات للحفظ. الخانة الفارغة لا تضيف راتبًا.'));
      const total=rows.reduce((sum,r)=>sum+Math.round(Number(r.amount)*100),0)/100,amount=new Intl.NumberFormat(window.PetatoeLocalization?.effectiveLanguage?.()==='en'?'en-US':'ar-SA-u-nu-latn',{minimumFractionDigits:2,maximumFractionDigits:2}).format(total);
      if(!confirm(t('payroll.history.confirm','سيتم حفظ {count} سجل تاريخي لشهر {month} بإجمالي صافي {amount} ر.س. لا ينفذ ذلك صرفًا جديدًا. هل تريد الحفظ؟',{count:rows.length,month:loadedMonth,amount})))return;
      freeze(true);status(t('payroll.history.saving','جاري حفظ الرواتب السابقة...'));
      const month=loadedMonth,result=await svc().saveBatch(month,rows);
      freeze(false);close();window.dispatchEvent(new CustomEvent('payroll-history-committed',{detail:{year:+month.slice(0,4),count:result.savedCount,cacheInvalidated:result.cacheInvalidated}}));
    }catch(error){freeze(false);if($('payrollHistoryDialog').open)status(error.message,true);}
  }
  $('payrollHistoryAdd')?.addEventListener('click',open);
  $('payrollHistoryClose')?.addEventListener('click',close);$('payrollHistoryCancel')?.addEventListener('click',close);
  $('payrollHistoryDialog')?.addEventListener('cancel',event=>{if(busy)event.preventDefault();else clear();});
  $('payrollHistoryReload')?.addEventListener('click',()=>{if(!dirty||confirm(t('payroll.history.discard','سيتم ترك التعديلات غير المحفوظة وإعادة تحميل الشهر. هل تريد المتابعة؟')))loadMonth();});
  $('payrollHistoryMonth')?.addEventListener('change',()=>{if(dirty&&!confirm(t('payroll.history.discard','سيتم ترك التعديلات غير المحفوظة وإعادة تحميل الشهر. هل تريد المتابعة؟'))){$('payrollHistoryMonth').value=loadedMonth;return;}loadMonth();});
  $('payrollHistoryBody')?.addEventListener('input',()=>{dirty=true;});$('payrollHistoryBody')?.addEventListener('change',()=>{dirty=true;});
  $('payrollHistoryForm')?.addEventListener('submit',save);
  window.addEventListener('kyum-permissions-refreshed',()=>{syncButton();if($('payrollHistoryDialog')?.open){$('payrollHistoryDialog').close();clear();}});
  window.addEventListener('customer-auth-ready',()=>{syncButton();if($('payrollHistoryDialog')?.open){$('payrollHistoryDialog').close();clear();}});
  window.addEventListener('kyum-view-changed',event=>{syncButton();if(event.detail?.view!=='payrollManagement'&&$('payrollHistoryDialog')?.open){$('payrollHistoryDialog').close();clear();}});
  syncButton();
})();
