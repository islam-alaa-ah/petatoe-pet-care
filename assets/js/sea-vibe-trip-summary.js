/* SEA VIBE trip summary: targeted, authorized reads and a local PDF download only. */
(function(){
  'use strict';
  const VERSION='18.56.159-SVTRIP02';
  const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  const TRIP_FIELDS='id,trip_serial,trip_date,start_time,duration_hours,people_count,trip_type_id,customer_id,customer_number,customer_name,total_value,trip_expenses,net_profit,notes,status,updated_at';
  const EXPENSE_FIELDS='id,trip_id,expense_scope,expense_catalog_id,amount,notes,expense_date,commission_name_ar_snapshot,commission_name_en_snapshot,commission_beneficiary_name_snapshot';
  let busy=false,contextRevision=0;
  const language=()=>window.PetatoeLocalization?.effectiveLanguage?.()==='en'?'en':'ar';
  const t=(key,vars={})=>window.PetatoeLocalization?.t?.('seaVibe.tripSummary.'+key,vars)||key;
  const money=cents=>new Intl.NumberFormat('en-US',{minimumFractionDigits:2,maximumFractionDigits:2}).format(cents/100);
  const can=action=>(window.CustomerPermissions?.canAction?.('seaVibeTrips',action)??window.PermissionEngine?.can?.('seaVibeTrips',action))===true;
  function error(key,code='TRIP_SUMMARY_INVALID'){const failure=new Error(t(key));failure.code=code;failure.summaryKey=key;return failure;}
  function guard(context){
    window.PetatoeReadBatch.assertOwner(context.owner);
    if(context.revision!==contextRevision||document.getElementById('seaVibeTripsView')?.classList.contains('hidden')!==false)throw error('cancelled','READ_SESSION_CHANGED');
    if(!can('view')||!can('export'))throw error('permission','42501');
    if(navigator.onLine===false)throw error('onlineRequired','TRIP_SUMMARY_OFFLINE');
  }
  function cents(value){
    if(value==null||!String(value).trim()||!Number.isFinite(Number(value))||!Number.isSafeInteger(Math.round(Number(value)*100)))throw error('incomplete');
    return Math.round(Number(value)*100);
  }
  function tripNumber(serial){
    const raw=String(serial||'').trim(),standard=raw.match(/^SV-\d{4}-(\d+)$/i);
    return standard?standard[1].replace(/^0+(?=\d)/,''):raw||'—';
  }
  function buttonLabel(serial){return t('title',{number:tripNumber(serial)});}
  function refName(row,lang){return String(lang==='en'?(row?.name_en||row?.name_ar||''):(row?.name_ar||row?.name_en||''));}
  async function read(request,context){
    guard(context);const response=await request();guard(context);
    if(response?.error){const failure=error(response.error.code==='42501'?'permission':'readFailed',response.error.code||'TRIP_SUMMARY_READ_FAILED');throw failure;}
    return response?.data;
  }
  function validTrip(row,id){
    if(!row||String(row.id)!==id||!row.trip_serial||!/^\d{4}-\d{2}-\d{2}$/.test(row.trip_date||'')||!/^\d{2}:\d{2}(:\d{2}(\.\d+)?)?$/.test(row.start_time||'')||!['open','closed'].includes(row.status))throw error('incomplete');
    if(!Number.isFinite(Number(row.duration_hours))||Number(row.duration_hours)<=0||!Number.isInteger(Number(row.people_count))||Number(row.people_count)<0)throw error('incomplete');
    const value=cents(row.total_value),expenses=cents(row.trip_expenses),profit=cents(row.net_profit);
    if(value-expenses!==profit)throw error('changed','TRIP_SUMMARY_PARITY');
    return {value,expenses,profit};
  }
  async function readTrip(id,context){
    return read(()=>window.customerSupabase.from('sea_vibe_trip_financials').select(TRIP_FIELDS).eq('id',id).maybeSingle(),context);
  }
  async function load(id,context){
    guard(context);if(!UUID.test(id))throw error('unsynced');
    if(!window.customerSupabase)throw error('readFailed');
    const row=await readTrip(id,context),totals=validTrip(row,id);
    const expenses=await read(()=>window.PetatoeReadBatch.all(()=>window.customerSupabase.from('sea_vibe_expenses').select(EXPENSE_FIELDS).eq('trip_id',id).eq('expense_scope','trip').order('expense_date').order('id')),context);
    if(!Array.isArray(expenses))throw error('incomplete');
    const seen=new Set();let expenseSum=0;
    for(const expense of expenses){
      if(!UUID.test(expense.id)||seen.has(expense.id)||expense.trip_id!==id||expense.expense_scope!=='trip')throw error('incomplete');
      seen.add(expense.id);expenseSum+=cents(expense.amount);if(!Number.isSafeInteger(expenseSum))throw error('incomplete');
    }
    if(expenseSum!==totals.expenses)throw error('changed','TRIP_SUMMARY_PARITY');
    const catalogIds=[...new Set(expenses.map(e=>e.expense_catalog_id).filter(Boolean))];
    if(catalogIds.some(value=>!UUID.test(value))||!UUID.test(row.trip_type_id))throw error('incomplete');
    const catalog=await read(()=>window.PetatoeReadBatch.byIds(catalogIds,ids=>window.customerSupabase.from('sea_vibe_expense_catalog').select('id,name_ar,name_en').in('id',ids).order('id')),context);
    const type=await read(()=>window.customerSupabase.from('sea_vibe_trip_types').select('id,name_ar,name_en').eq('id',row.trip_type_id).maybeSingle(),context);
    if(!Array.isArray(catalog)||!type||type.id!==row.trip_type_id)throw error('incomplete');
    const latest=await readTrip(id,context),latestTotals=validTrip(latest,id);
    if(TRIP_FIELDS.split(',').some(key=>String(latest[key]??'')!==String(row[key]??'')))throw error('changed','TRIP_SUMMARY_PARITY');
    const lang=language(),byId=new Map(catalog.map(item=>[item.id,item]));
    if(expenses.some(item=>!item.commission_name_ar_snapshot&&!item.commission_name_en_snapshot&&!refName(byId.get(item.expense_catalog_id),lang)))throw error('incomplete');
    return {
      language:lang,id,serial:row.trip_serial,number:tripNumber(row.trip_serial),date:row.trip_date,startTime:String(row.start_time).slice(0,5),duration:Number(row.duration_hours),people:Number(row.people_count),
      type:refName(type,lang)||'—',status:row.status,customerName:row.customer_name||'—',customerNumber:row.customer_number||'—',notes:String(row.notes||''),totals:latestTotals,
      expenses:expenses.map(item=>({id:item.id,label:(lang==='en'?(item.commission_name_en_snapshot||item.commission_name_ar_snapshot):(item.commission_name_ar_snapshot||item.commission_name_en_snapshot))||refName(byId.get(item.expense_catalog_id),lang)||t('otherExpense'),description:[item.commission_beneficiary_name_snapshot,item.notes].filter(Boolean).join(' - ')||'—',amount:cents(item.amount)})),
      generatedAt:new Intl.DateTimeFormat(lang==='en'?'en-GB':'ar-SA-u-ca-gregory-nu-latn',{dateStyle:'medium',timeStyle:'short',timeZone:'Asia/Riyadh'}).format(new Date())
    };
  }
  async function pdf(data,context){
    guard(context);
    if(window.SeaVibeTripPdf?.version!=='18.56.159-SVTRIP02')throw error('pdfUnavailable');
    try{return await window.SeaVibeTripPdf.create(data,{assertCurrent:()=>guard(context)});}catch(failure){if(failure?.message==='TRIP_PDF_METADATA_TOO_LARGE')throw error('layoutFailed');throw failure;}
  }
  function show(message,type='info'){
    const node=document.getElementById('seaVibeTripSummaryStatus');if(!node)return;
    node.textContent=message;node.className='data-status '+(message?type:'hidden');
  }
  async function download(id,button){
    if(busy)return;busy=true;let context;
    try{
      context={owner:window.PetatoeReadBatch.captureOwner(),revision:contextRevision};guard(context);
      if(button){button.disabled=true;button.setAttribute('aria-busy','true');}show(t('preparing'));
      const data=await load(String(id),context),file=await pdf(data,context);guard(context);
      window.downloadDailyPerformancePdfFile(file);show(t('downloaded'),'success');
      return file;
    }catch(failure){
      if(context&&context.revision===contextRevision){try{window.PetatoeReadBatch.assertOwner(context.owner);show(failure?.code==='READ_SESSION_CHANGED'?t('cancelled'):t(failure?.summaryKey||'failed'),'error');}catch(_){show('');}}
    }finally{
      busy=false;if(button){button.disabled=!can('view')||!can('export');button.removeAttribute('aria-busy');}
    }
  }
  window.addEventListener('kyum-view-changed',()=>{contextRevision++;show('');});
  window.addEventListener('customer-auth-ready',()=>{contextRevision++;show('');});
  window.addEventListener('kyum-auth-state-changed',()=>{contextRevision++;show('');});
  window.addEventListener('petatoe-language-changed',()=>{contextRevision++;show('');});
  document.addEventListener('click',event=>{
    const button=event.target.closest?.('[data-sv-download-trip-summary]');
    if(button){event.preventDefault();if(!button.disabled)void download(button.dataset.svDownloadTripSummary,button);}
  });
  window.SeaVibeTripSummary=Object.freeze({version:VERSION,buttonLabel,tripNumber,download});
})();
