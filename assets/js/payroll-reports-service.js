/* PAYROLL-01: complete read-only annual payroll snapshots. Uses the existing monthly view RPC. */
(function () {
  'use strict';
  const PREFIX='payroll-reports:v2:',TTL=10*60*1000,STALE_MAX=180*86400000;
  const flights=new Map(),waiters=[];
  let active=null,sequence=0,memory=null,memoryContext=null,status=null,leased=0;
  const t=(key,fallback,vars={})=>{const value=window.PetatoeLocalization?.t?.(key,vars);return value&&!/^\[.+\]$/.test(value)?value:fallback;};
  function cancelled(){const error=new Error(t('payroll.annual.cancelled','تغير سياق التقرير. أعد فتح التقرير المطلوب.'));error.code='READ_SESSION_CHANGED';return error;}
  function normalizeYear(value){
    const raw=String(value??'').trim().replace(/[٠-٩]/g,d=>String('٠١٢٣٤٥٦٧٨٩'.indexOf(d))).replace(/[۰-۹]/g,d=>String('۰۱۲۳۴۵۶۷۸۹'.indexOf(d)));
    if(!/^\d{4}$/.test(raw)||Number(raw)<1900||Number(raw)>9999)throw new Error(t('payroll.annual.invalidYear','أدخل سنة صحيحة من أربعة أرقام.'));
    return Number(raw);
  }
  function permission(){return (window.PermissionEngine?.can?.('payrollManagement','view')??window.CustomerPermissions?.canScreen?.('payrollManagement','view'))===true;}
  function fingerprint(){
    const auth=window.CustomerAuth?.getState?.()||{},snapshot=window.PermissionEngine?.snapshot?.();
    return JSON.stringify({role:auth.profile?.role||'',view:permission(),rows:(snapshot?.rows||[]).filter(row=>(row.screenKey||row.screen_key)==='payrollManagement').map(row=>({view:row.canView??row.can_view,export:row.canExport??row.can_export}))});
  }
  function visible(){
    const view=document.getElementById('payrollManagementView');
    return document.visibilityState!=='hidden'&&window.KYUMNavigation?.current?.()==='payrollManagement'&&view&&!view.classList.contains('hidden')&&view.dataset?.payrollTab==='reports';
  }
  function allowed(context){
    const auth=window.CustomerAuth?.getState?.()||{},yearInput=document.getElementById('payrollReportYear');
    return Boolean((!yearInput||String(yearInput.value)===String(context?.year))&&context&&active===context&&permission()&&visible()&&auth.user?.id===auth.profile?.id&&auth.profile?.is_active!==false&&fingerprint()===context.permission);
  }
  function guard(context){
    window.PetatoeReadBatch.assertOwner(context.owner,context.namespace);
    if(!allowed(context))throw cancelled();
  }
  function deactivate(){active?.controller?.abort();active=null;memory=null;memoryContext=null;status=null;}
  function contextFor(year){
    if(!permission())throw new Error(t('payroll.db.noPayrollViewPermission','لا توجد صلاحية عرض إدارة الرواتب'));
    const owner=window.PetatoeReadBatch.captureOwner(),namespace=`user:${owner.user}`,key=fingerprint();
    window.PetatoeReadBatch.assertOwner(owner,namespace);
    if(active?.year===year&&active.namespace===namespace&&active.owner.revision===owner.revision&&active.permission===key)return active;
    deactivate();
    active={year,owner,namespace,permission:key,sequence:++sequence,key:`${PREFIX}${encodeURIComponent(key)}:${year}`,controller:typeof AbortController==='function'?new AbortController():null};
    return active;
  }
  async function acquire(){if(leased<2){leased++;return;}await new Promise(resolve=>waiters.push(resolve));}
  function release(){const next=waiters.shift();if(next)next();else leased--;}
  function emit(context,type='payroll-reports-updated'){window.dispatchEvent(new CustomEvent(type,{detail:{year:context.year,context:context.sequence}}));}
  function setStatus(context,source,metadata,extra={}){
    guard(context);status={year:context.year,source,stale:source==='cache',metadata:metadata||{},...extra};
  }
  function validSnapshot(data,year){
    return data?.complete===true&&data.year===year&&Array.isArray(data.rows)&&Array.isArray(data.months)&&data.months.length===12&&data.months.every((month,i)=>month===`${year}-${String(i+1).padStart(2,'0')}`);
  }
  function failed(context,error){
    if(error?.code==='READ_SESSION_CHANGED'||!allowed(context))return;
    status={...(status||{}),year:context.year,stale:true,error:String(error?.message||error),refreshing:false};
    window.KYUMSyncEngine?.reportFailure?.('payroll_reports',error);emit(context);
  }
  async function fetchYear(context){
    const flightKey=`${context.namespace}:${context.sequence}`;
    if(flights.has(flightKey))return flights.get(flightKey);
    const operation=(async()=>{
      guard(context);
      if(navigator.onLine===false)throw new Error(t('payroll.error.onlineRequired','هذه العملية تحتاج اتصالًا بالإنترنت.'));
      let next=0,completed=0,broken=false;
      const snapshots=Array(12);
      async function worker(){
        while(!broken&&next<12){
          const index=next++,month=`${context.year}-${String(index+1).padStart(2,'0')}`;
          await acquire();
          try{
            guard(context);if(broken)return;
            if(navigator.onLine===false)throw new Error(t('payroll.error.onlineRequired','هذه العملية تحتاج اتصالًا بالإنترنت.'));
            let request=window.customerSupabase.rpc('get_payroll_management_workspace',{p_month:`${month}-01`});
            if(context.controller&&typeof request?.abortSignal==='function')request=request.abortSignal(context.controller.signal);
            const response=await request,{data,error}=response;guard(context);if(broken)return;
            if(error){const failure=new Error(`${t('payroll.annual.loadFailed','تعذر تحميل التقرير السنوي كاملًا.')} ${month}: ${error.message||''}`);failure.code=error.code;failure.status=response.status;throw failure;}
            if(!data||String(data.month||'').slice(0,7)!==month||!Array.isArray(data.rows))throw new Error(t('payroll.annual.incomplete','استجابة الرواتب غير مكتملة. لم يتم اعتماد تقرير جزئي.'));
            snapshots[index]=data.rows.map(row=>({...row,payrollMonth:month}));completed++;
            status={...(status||{}),year:context.year,refreshing:true,loadedMonths:completed,error:''};emit(context,'payroll-reports-progress');
          }catch(error){broken=true;throw error;}finally{release();}
        }
      }
      status={...(status||{}),year:context.year,refreshing:true,loadedMonths:0,error:''};emit(context,'payroll-reports-progress');
      await Promise.all([worker(),worker()]);guard(context);
      if(completed!==12)throw new Error(t('payroll.annual.incomplete','استجابة الرواتب غير مكتملة. لم يتم اعتماد تقرير جزئي.'));
      const rows=snapshots.flat(),seen=new Set(),employeeMonths=new Set();
      for(const row of rows){
        if(!row.id||!row.employeeId||seen.has(String(row.id))||employeeMonths.has(`${row.payrollMonth}:${row.employeeId}`)||['baseSalary','allowances','commissions','overtime','deductions','netSalary'].some(field=>row[field]===null||row[field]===''||!Number.isFinite(Number(row[field]))))throw new Error(t('payroll.annual.incomplete','استجابة الرواتب غير مكتملة. لم يتم اعتماد تقرير جزئي.'));
        seen.add(String(row.id));employeeMonths.add(`${row.payrollMonth}:${row.employeeId}`);
      }
      let history=null;
      if(window.PayrollHistoryService){await acquire();try{guard(context);history=await window.PayrollHistoryService.readYear(context.year,{isCurrent:()=>allowed(context),allowMissing:true});guard(context);}finally{release();}}
      const merged=history?window.PayrollHistoryService.mergeRows(rows,history):{rows,historicalCount:0,excludedHistoryCount:0};
      const data={history,historicalCount:merged.historicalCount,excludedHistoryCount:merged.excludedHistoryCount,historyUnavailable:Boolean(history?.unavailable),year:context.year,complete:true,months:Array.from({length:12},(_,i)=>`${context.year}-${String(i+1).padStart(2,'0')}`),rows:merged.rows};
      buildMatrix(data); // Reject unsafe totals before publishing or caching a year.
      const metadata=await window.KYUMSmartCache?.set?.(context.key,data,{namespace:context.namespace,ttlMs:TTL,staleMaxMs:STALE_MAX,source:'supabase',schemaVersion:2});
      guard(context);memory=data;memoryContext=context;
      setStatus(context,'network',metadata||{updatedAt:Date.now(),recordCount:rows.length},{stale:false,refreshing:false,loadedMonths:12,error:''});
      window.KYUMSyncEngine?.reportSuccess?.('payroll_reports');emit(context);return data;
    })();
    flights.set(flightKey,operation);
    try{return await operation;}finally{flights.delete(flightKey);}
  }
  async function load(year,options={}){
    const context=contextFor(normalizeYear(year));guard(context);
    const cached=await window.KYUMSmartCache?.get?.(context.key,{namespace:context.namespace,allowStale:true,staleMaxMs:STALE_MAX});guard(context);
    const available=cached?.hit&&validSnapshot(cached.data,context.year)?cached:null;
    if(available){memory=available.data;memoryContext=context;setStatus(context,'cache',available.metadata,{stale:Boolean(available.stale),refreshing:navigator.onLine!==false,error:''});}
    if(available&&(!options.force||navigator.onLine===false)){
      if(navigator.onLine!==false)fetchYear(context).catch(error=>failed(context,error));
      return available.data;
    }
    try{return await fetchYear(context);}catch(error){
      guard(context);failed(context,error);
      if(available){setStatus(context,'cache',available.metadata,{stale:true,refreshing:false,error:String(error?.message||error)});return available.data;}
      throw error;
    }
  }
  async function invalidateHistory(year,owner){
    const namespace=`user:${owner.user}`;window.PetatoeReadBatch.assertOwner(owner,namespace);
    if(active?.year===year&&active.namespace===namespace)deactivate();
    await window.KYUMSmartCache?.removePrefix?.(PREFIX,{namespace});
    window.PetatoeReadBatch.assertOwner(owner,namespace);
  }
  function cents(value){const result=Math.round(Number(value||0)*100);if(!Number.isSafeInteger(result))throw new Error(t('payroll.annual.invalidAmount','توجد قيمة راتب غير صالحة في التقرير.'));return result;}
  function sumCents(a,b){const value=a+b;if(!Number.isSafeInteger(value))throw new Error(t('payroll.annual.invalidAmount','توجد قيمة راتب غير صالحة في التقرير.'));return value;}
  function buildMatrix(snapshot,filters={}){
    const year=normalizeYear(snapshot?.year);if(!validSnapshot(snapshot,year))throw new Error(t('payroll.annual.incomplete','استجابة الرواتب غير مكتملة. لم يتم اعتماد تقرير جزئي.'));
    const search=String(filters.search||'').trim().toLocaleLowerCase(),rows=snapshot.rows.filter(row=>(!search||String(row.employeeName||'').toLocaleLowerCase().includes(search))&&(!filters.payment||row.paymentMethod===filters.payment)&&(!filters.status||row.status===filters.status));
    const employees=new Map(),totals={baseSalary:0,allowances:0,commissions:0,overtime:0,deductions:0,netSalary:0};
    for(const row of rows){
      const index=snapshot.months.indexOf(row.payrollMonth);if(index<0)throw new Error(t('payroll.annual.incomplete','استجابة الرواتب غير مكتملة. لم يتم اعتماد تقرير جزئي.'));
      const key=String(row.employeeId);let employee=employees.get(key);
      if(!employee){employee={id:key,name:row.employeeName||'—',latestMonth:'',amounts:Array(12).fill(0),counts:Array(12).fill(0),total:0};employees.set(key,employee);}
      if(row.payrollMonth>=employee.latestMonth){employee.name=row.employeeName||employee.name;employee.latestMonth=row.payrollMonth;}
      const amount=cents(row.netSalary);employee.amounts[index]=sumCents(employee.amounts[index],amount);employee.counts[index]++;employee.total=sumCents(employee.total,amount);
      for(const field of Object.keys(totals))totals[field]=sumCents(totals[field],cents(row[field]));
    }
    const columns=[...employees.values()].sort((a,b)=>String(a.name).localeCompare(String(b.name),filters.language==='en'?'en':'ar')||a.id.localeCompare(b.id));
    const months=snapshot.months.map((month,index)=>({month,index,total:columns.reduce((sum,employee)=>sumCents(sum,employee.amounts[index]),0)}));
    return {year,employees:columns,months,totals,recordCount:rows.length,sourceRecordCount:snapshot.rows.length,grandTotal:months.reduce((sum,month)=>sumCents(sum,month.total),0)};
  }
  window.addEventListener('kyum-view-changed',event=>{if(event.detail?.view!=='payrollManagement')deactivate();});
  window.addEventListener('customer-auth-ready',()=>{if(active){try{guard(active);}catch(_){deactivate();}}});
  window.addEventListener('kyum-auth-state-changed',()=>{if(active){try{guard(active);}catch(_){deactivate();}}});
  window.addEventListener('payroll-source-invalidated',event=>{const context=active;if(!allowed(context)||event.detail?.namespace!==context.namespace)return;const year=context.year;deactivate();load(year,{force:true}).catch(error=>{if(active)failed(active,error);});});
  window.addEventListener('kyum-permissions-refreshed',()=>{const context=active,auth=window.CustomerAuth?.getState?.()||{};if(context&&(!permission()||fingerprint()!==context.permission||auth.user?.id!==context.owner.user||auth.profile?.id!==auth.user?.id||auth.profile?.is_active===false)){deactivate();window.dispatchEvent(new CustomEvent('payroll-reports-invalidated'));}});
  window.KYUMSyncEngine?.register?.('payroll_reports',async event=>{const context=active;if(!allowed(context))return;if(memoryContext===context&&status?.source==='network'&&!status.stale&&['foreground','view'].includes(event?.reason)&&Date.now()-Number(status.metadata?.updatedAt||0)<60000)return memory;try{return await fetchYear(context);}catch(error){failed(context,error);throw error;}},{isActive:()=>allowed(active)});
  window.PayrollReportsService=Object.freeze({version:'18.56.156-PAYROLL02',normalizeYear,load,deactivate,buildMatrix,invalidateHistory,
    getData:()=>allowed(memoryContext)?memory:null,getReadStatus:()=>allowed(active)&&status?{...status}:null,
    getDiagnostics:()=>({active:allowed(active),year:allowed(active)?active.year:null,inFlight:flights.size>0,requestSlots:leased,version:'18.56.156-PAYROLL02'})});
})();
