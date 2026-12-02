/* PAYROLL-02: explicit, online historical net-salary records. No payroll transitions or queue replay. */
(function(){
  'use strict';
  const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  const pending=new Map();let saving=false;
  const t=(key,fallback,vars={})=>{const value=window.PetatoeLocalization?.t?.(key,vars);return value&&!/^\[.+\]$/.test(value)?value:fallback;};
  const can=action=>(window.PermissionEngine?.can?.('payrollManagement',action)??window.CustomerPermissions?.canScreen?.('payrollManagement',action))===true;
  const digits=value=>String(value??'').trim().replace(/[٠-٩]/g,c=>'٠١٢٣٤٥٦٧٨٩'.indexOf(c)).replace(/[۰-۹]/g,c=>'۰۱۲۳۴۵۶۷۸۹'.indexOf(c));
  function error(key,fallback,code='22023'){const e=new Error(t(key,fallback));e.code=code;return e;}
  function owner(){
    const token=window.PetatoeReadBatch.captureOwner();
    window.PetatoeReadBatch.assertOwner(token,`user:${token.user}`);
    if(!can('view'))throw error('payroll.history.permission','لا توجد صلاحية لتنفيذ العملية.','42501');
    return token;
  }
  function guard(token,isCurrent=()=>true){
    window.PetatoeReadBatch.assertOwner(token,`user:${token.user}`);
    if(!can('view'))throw error('payroll.history.permission','لا توجد صلاحية لتنفيذ العملية.','42501');
    const view=document.getElementById('payrollManagementView');
    if(!isCurrent()||window.KYUMNavigation?.current?.()!=='payrollManagement'||!view||view.classList.contains('hidden')){
      throw error('payroll.annual.cancelled','تغير سياق التقرير. أعد فتح التقرير المطلوب.','READ_SESSION_CHANGED');
    }
  }
  function backendError(failure,operation='save'){
    const message=String(failure?.message||''),code=failure?.code;
    let key=operation==='read'?'payroll.history.readFailed':'payroll.history.failed',fallback=operation==='read'?'تعذر تحميل الرواتب السابقة. راجع الاتصال ثم أعد المحاولة.':'تعذر حفظ الرواتب السابقة. راجع الاتصال ثم أعد المحاولة بنفس البيانات.';
    if(code==='42501'){key='payroll.history.permission';fallback='لا توجد صلاحية لتنفيذ العملية.';}
    else if(code==='PGRST202'||code==='42883'){key='payroll.history.installRequired';fallback='إضافة الرواتب السابقة تحتاج تفعيل تحديث قاعدة البيانات المرفق أولًا.';}
    else if(code==='23505'||message.includes('OPERATIONAL_EXISTS')){key='payroll.history.duplicate';fallback='يوجد راتب مسجل لهذا الموظف والشهر. أعد تحميل الشهر قبل الحفظ.';}
    else if(message.includes('REVISION_CONFLICT')){key='payroll.history.conflict';fallback='تغير السجل بواسطة مستخدم آخر. أعد تحميل الشهر قبل تعديل البيانات.';}
    else if(code==='22023'||code==='22P02'||code==='22003'){key='payroll.history.invalid';fallback='راجع الشهر والمبالغ وبيانات الموظفين.';}
    const result=error(key,fallback,code||'HISTORY_FAILED');result.originalCode=code;return result;
  }
  function yearOf(value){
    const raw=digits(value);if(!/^\d{4}$/.test(raw)||+raw<1900||+raw>9999)throw error('payroll.annual.invalidYear','أدخل سنة صحيحة من أربعة أرقام.');return +raw;
  }
  function monthOf(value,{past=false}={}){
    const month=digits(value);if(!/^\d{4}-(0[1-9]|1[0-2])$/.test(month))throw error('payroll.history.invalid','راجع الشهر والمبالغ وبيانات الموظفين.');yearOf(month.slice(0,4));
    const today=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Riyadh',year:'numeric',month:'2-digit'}).formatToParts(new Date());
    const current=`${today.find(p=>p.type==='year').value}-${today.find(p=>p.type==='month').value}`;
    if(past&&month>=current)throw error('payroll.history.pastOnly','اختر شهرًا سابقًا للشهر الحالي.');return month;
  }
  function amountOf(value){
    const raw=digits(value).replace(/٫/g,'.');
    if(!/^-?\d{1,12}(\.\d{1,2})?$/.test(raw)||!Number.isSafeInteger(Math.round(Number(raw)*100)))throw error('payroll.history.invalidAmount','اكتب مبلغًا صحيحًا بحد أقصى منزلتين عشريتين، أو اترك الخانة فارغة.');
    return Number(raw).toFixed(2);
  }
  function validateWorkspace(data,year){
    if(data?.version!==1||data.year!==year||!Array.isArray(data.rows)||!Array.isArray(data.employees)||!Array.isArray(data.occupied))throw error('payroll.annual.incomplete','استجابة الرواتب غير مكتملة. لم يتم اعتماد تقرير جزئي.');
    const names=new Set(),ids=new Set(),keys=new Set();
    for(const employee of data.employees){if(!UUID.test(employee.id)||!String(employee.name||'').trim()||names.has(employee.id))throw error('payroll.annual.incomplete','استجابة الرواتب غير مكتملة. لم يتم اعتماد تقرير جزئي.');names.add(employee.id);}
    for(const row of data.rows){
      const key=`${row.payrollMonth}:${row.employeeId}`;
      if(!UUID.test(row.id)||!UUID.test(row.employeeId)||!String(row.employeeName||'').trim()||ids.has(row.id)||keys.has(key)||!['historical','paid'].includes(row.status)||!Number.isSafeInteger(row.revision)||row.revision<1||!String(row.payrollMonth||'').startsWith(`${year}-`)||monthOf(row.payrollMonth)!==row.payrollMonth||row.netSalary==null||row.netSalary===''||!Number.isFinite(Number(row.netSalary)))throw error('payroll.annual.incomplete','استجابة الرواتب غير مكتملة. لم يتم اعتماد تقرير جزئي.');
      amountOf(row.netSalary);ids.add(row.id);keys.add(key);
    }
    for(const row of data.occupied)if(!UUID.test(row.employeeId)||!String(row.payrollMonth||'').startsWith(`${year}-`)||monthOf(row.payrollMonth)!==row.payrollMonth)throw error('payroll.annual.incomplete','استجابة الرواتب غير مكتملة. لم يتم اعتماد تقرير جزئي.');
    return data;
  }
  async function readYear(value,{isCurrent=()=>true,allowMissing=false}={}){
    const year=yearOf(value),token=owner();guard(token,isCurrent);
    if(navigator.onLine===false)throw error('payroll.error.onlineRequired','هذه العملية تحتاج اتصالًا بالإنترنت.');
    let result;
    try{result=await window.customerSupabase.rpc('get_payroll_history_workspace',{p_year:year});}
    catch(failure){guard(token,isCurrent);throw backendError(failure,'read');}
    guard(token,isCurrent);
    if(result.error){
      if(allowMissing&&['PGRST202','42883'].includes(result.error.code))return {version:1,year,rows:[],employees:[],occupied:[],unavailable:true};
      throw backendError(result.error,'read');
    }
    return validateWorkspace(result.data,year);
  }
  function mergeRows(current,history){
    const occupied=new Set(current.map(r=>`${r.payrollMonth}:${r.employeeId}`));let excluded=0;
    const archive=(history?.rows||[]).filter(row=>{if(occupied.has(`${row.payrollMonth}:${row.employeeId}`)){excluded++;return false;}return true;}).map(row=>({...row,historical:true,baseSalary:0,allowances:0,commissions:0,overtime:0,deductions:0}));
    return {rows:[...current,...archive],historicalCount:archive.length,excludedHistoryCount:excluded};
  }
  async function saveBatch(month,items,{requestId=null}={}){
    const token=owner();guard(token);const keyMonth=monthOf(month,{past:true});
    if(navigator.onLine===false)throw error('payroll.error.onlineRequired','هذه العملية تحتاج اتصالًا بالإنترنت.');
    if(!Array.isArray(items)||!items.length||items.length>200)throw error('payroll.history.noAmounts','أدخل قيمة لموظف واحد على الأقل.');
    const seen=new Set(),rows=items.map(item=>{
      if(!UUID.test(item.employeeId)||seen.has(item.employeeId))throw error('payroll.history.invalid','راجع الشهر والمبالغ وبيانات الموظفين.');seen.add(item.employeeId);
      const id=item.id||null,revision=id?Number(item.revision):null,method=String(item.paymentMethod||'').trim(),notes=String(item.notes||'').trim(),status=item.status;
      if(id&&(!UUID.test(id)||!Number.isSafeInteger(revision)||revision<1)||!['historical','paid'].includes(status)||!method||method.length>100||notes.length>2000)throw error('payroll.history.invalid','راجع الشهر والمبالغ وبيانات الموظفين.');
      if(!can(id?'edit':'add'))throw error('payroll.history.permission','لا توجد صلاحية لتنفيذ العملية.','42501');
      return {employeeId:item.employeeId,id,revision,amount:amountOf(item.amount),paymentMethod:method,status,notes};
    });
    if(saving)throw error('payroll.history.saving','جاري حفظ الرواتب السابقة...','HISTORY_SAVING');
    const key=`${token.user}:${keyMonth}:${JSON.stringify(rows)}`;
    const id=requestId||pending.get(key)||window.crypto?.randomUUID?.();
    if(!UUID.test(id||''))throw error('payroll.history.failed','تعذر حفظ الرواتب السابقة. راجع الاتصال ثم أعد المحاولة بنفس البيانات.');
    pending.set(key,id);saving=true;
    try{
      const response=await window.customerSupabase.rpc('save_payroll_history_batch',{p_request_id:id,p_month:`${keyMonth}-01`,p_rows:rows});
      // The backend owns commit/idempotency. Never replay this command through SyncEngine.
      guard(token);
      if(response.error)throw backendError(response.error);
      const data=response.data;
      if(data?.requestId!==id||data.month!==keyMonth||data.savedCount!==rows.length)throw error('payroll.history.failed','تعذر حفظ الرواتب السابقة. راجع الاتصال ثم أعد المحاولة بنفس البيانات.');
      pending.delete(key);
      let cacheInvalidated=true;
      try{await window.PayrollReportsService?.invalidateHistory?.(+keyMonth.slice(0,4),token);}catch(_){cacheInvalidated=false;}
      return {...data,cacheInvalidated};
    }catch(failure){if(failure?.code==='READ_SESSION_CHANGED'||failure?.originalCode)throw failure;throw backendError(failure);}
    finally{saving=false;}
  }
  window.PayrollHistoryService=Object.freeze({version:'18.56.156-PAYROLL02',readYear,saveBatch,mergeRows,amountOf,monthOf,yearOf,validateWorkspace});
})();
