/* SEA VIBE trip summary: targeted, authorized reads and a local PDF download only. */
(function(){
  'use strict';
  const VERSION='18.56.158-SVTRIP01';
  const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  const LOGO='assets/images/sea-vibe-report-logo.webp';
  const TRIP_FIELDS='id,trip_serial,trip_date,start_time,duration_hours,people_count,trip_type_id,customer_id,customer_number,customer_name,total_value,trip_expenses,net_profit,notes,status,updated_at';
  const EXPENSE_FIELDS='id,trip_id,expense_scope,expense_catalog_id,amount,notes,expense_date,commission_name_ar_snapshot,commission_name_en_snapshot,commission_beneficiary_name_snapshot';
  let busy=false,contextRevision=0;
  const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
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
  const CSS=`
    .sv-summary-root{position:fixed;left:-20000px;top:0;z-index:-1;color-scheme:light;text-align:start}
    .sv-summary-root *{box-sizing:border-box}
    .sv-summary-page{width:794px;height:1123px;padding:32px 38px 28px;background:#fff;color:#102d52;font:14px/1.75 Cairo,Tahoma,Arial,sans-serif;display:flex;flex-direction:column;border-top:4px solid #2474d8}
    .sv-summary-header{display:flex;align-items:center;justify-content:space-between;gap:24px;border-bottom:2px solid #b88923;padding-bottom:14px;flex-shrink:0}
    .sv-summary-header img{width:144px;height:auto;object-fit:contain;display:block;background:#fff}
    .sv-summary-header.compact img{width:80px}
    .sv-summary-brand{font:24px Georgia,serif;letter-spacing:3px;direction:ltr;text-align:start}.sv-summary-brand span{color:#b88923}
    .sv-summary-root[dir=rtl] .sv-summary-brand,.sv-summary-root[dir=rtl] .sv-summary-total strong{text-align:right}
    .sv-summary-title{font-size:25px;margin:8px 0 0;line-height:1.6}.sv-summary-subtitle{font:11px Arial,sans-serif;letter-spacing:2px;color:#526783}
    .sv-summary-serial{direction:ltr;unicode-bidi:isolate;font:700 13px Arial,sans-serif;display:inline-block;margin-top:12px;color:#526783}
    .sv-summary-main{flex:1;min-height:0;overflow:hidden;padding-top:14px}.sv-summary-info{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:12px 20px;margin-bottom:20px}
    .sv-summary-label{font-size:12px;color:#526783}.sv-summary-value{display:block;font-weight:700;overflow-wrap:anywhere}.sv-summary-number{display:block;direction:ltr;unicode-bidi:isolate;text-align:start;font:13px/1.7 Arial,sans-serif}
    .sv-summary-totals{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:10px;margin:14px 0 20px}.sv-summary-total{background:#f3f7fd;border-radius:9px;padding:13px 11px;border-bottom:2px solid #dbe5f2}
    .sv-summary-total:last-child{border-color:#b88923}.sv-summary-total strong{display:block;font:700 22px/1.8 Arial,sans-serif;direction:ltr;text-align:start}.sv-summary-total small{font-size:10px;color:#526783}.sv-summary-positive{color:#116c53}.sv-summary-negative{color:#a32737}
    .sv-summary-section{font-size:15px;margin:14px 0 10px;font-weight:700}.sv-summary-table{width:100%;border-collapse:collapse;table-layout:fixed;font-size:12px;line-height:1.7}
    .sv-summary-table th{background:#18549a;color:white;padding:9px 10px;text-align:start;font-weight:700}.sv-summary-table th:first-child{width:27%}.sv-summary-table th:last-child{width:25%}
    .sv-summary-table td{padding:9px 10px;border-bottom:1px solid #dbe5f2;vertical-align:top;overflow-wrap:anywhere;white-space:pre-wrap}.sv-summary-table tbody tr:nth-child(even){background:#f3f7fd}
    .sv-summary-table td:last-child{direction:ltr;unicode-bidi:isolate;font-family:Arial,sans-serif;white-space:nowrap}.sv-summary-table tfoot td{border-top:2px solid #b88923;background:#f3f7fd;font-weight:700}
    .sv-summary-table td[colspan]{direction:inherit;font-family:inherit;white-space:normal}
    .sv-summary-note{border-inline-start:2px solid #b88923;padding:6px 12px;margin:6px 0;font-size:12px;white-space:pre-wrap;overflow-wrap:anywhere;color:#526783}
    .sv-summary-footer{display:flex;align-items:center;justify-content:space-between;gap:10px;border-top:1px solid #dbe5f2;margin-top:16px;padding-top:10px;flex-shrink:0;font-size:10px;color:#526783}.sv-summary-footer span{max-width:50%}
  `;
  function chunks(text,size=240){
    const result=[];let rest=String(text||'');
    while(rest.length>size){let at=rest.lastIndexOf(' ',size);if(at<size/2)at=size;result.push(rest.slice(0,at));rest=rest.slice(at);}
    result.push(rest);return result;
  }
  function dateText(date,lang){return new Intl.DateTimeFormat(lang==='en'?'en-GB':'ar-SA-u-ca-gregory-nu-latn',{year:'numeric',month:'long',day:'numeric',timeZone:'Asia/Riyadh'}).format(new Date(date+'T12:00:00+03:00'));}
  function buildPages(data){
    const host=document.createElement('section');host.className='sv-summary-root';host.dir=data.language==='en'?'ltr':'rtl';host.lang=data.language;host.setAttribute('aria-hidden','true');
    const style=document.createElement('style');style.textContent=CSS;host.append(style);document.body.append(host);
    const pages=[];let page,main,table;
    function makePage(){
      page=document.createElement('article');page.className='sv-summary-page';
      page.innerHTML=`<header class="sv-summary-header ${pages.length?'compact':''}"><div><div class="sv-summary-brand">SEA <span>VIBE</span></div><h1 class="sv-summary-title">${esc(t('title',{number:data.number}))}</h1><div class="sv-summary-subtitle">TRIP SUMMARY</div><bdi class="sv-summary-serial">${esc(data.serial)}</bdi></div><img src="${LOGO}" width="1284" height="1196" alt="SEA VIBE"></header><div class="sv-summary-main"></div><footer class="sv-summary-footer"><span>${esc(t('internal'))} · SEA VIBE<br>${esc(t('generatedAt'))}: ${esc(data.generatedAt)}</span><span data-sv-summary-page-number></span></footer>`;
      host.append(page);pages.push(page);main=page.querySelector('.sv-summary-main');table=null;
    }
    const overflows=()=>main.scrollHeight>main.clientHeight+1;
    function add(node){main.append(node);if(overflows()){node.remove();makePage();main.append(node);if(overflows())throw error('layoutFailed');}}
    function expenseTable(){
      if(table)return table;
      const heading=document.createElement('h2');heading.className='sv-summary-section';heading.textContent=t('expenseDetails');main.append(heading);
      table=document.createElement('table');table.className='sv-summary-table';table.innerHTML=`<thead><tr><th>${esc(t('item'))}</th><th>${esc(t('description'))}</th><th>${esc(t('amount'))}</th></tr></thead><tbody></tbody>`;main.append(table);return table;
    }
    function addExpense(html){
      const row=document.createElement('tr');row.innerHTML=html;expenseTable().tBodies[0].append(row);
      if(overflows()){row.remove();makePage();expenseTable().tBodies[0].append(row);if(overflows())throw error('layoutFailed');}
    }
    try{
      makePage();
      const info=document.createElement('section');info.className='sv-summary-info';
      const fields=[['date',dateText(data.date,data.language)],['time',data.startTime],['duration',data.duration===0.5?t('halfHour'):t('hours',{count:data.duration})],['type',data.type],['people',data.people]];
      info.innerHTML=fields.map(([label,value])=>`<div><span class="sv-summary-label">${esc(t(label))}</span><strong class="sv-summary-value">${esc(value)}</strong></div>`).join('')+`<div><span class="sv-summary-label">${esc(t('customer'))}</span><strong class="sv-summary-value">${esc(data.customerName)}</strong><span class="sv-summary-label">${esc(t('customerNumber'))}</span><bdi class="sv-summary-number">${esc(data.customerNumber)}</bdi></div>`;add(info);
      const totals=document.createElement('section');totals.className='sv-summary-totals';
      totals.innerHTML=[['tripValue',data.totals.value],['expenseTotal',data.totals.expenses],[data.totals.profit<0?'netLoss':'netProfit',data.totals.profit]].map(([key,value],i)=>`<div class="sv-summary-total"><span class="sv-summary-label">${esc(t(key))}</span><strong class="${i===2?(value<0?'sv-summary-negative':'sv-summary-positive'):''}">${esc(money(value))}</strong><small>${esc(t('sar'))}</small></div>`).join('');add(totals);
      const status=document.createElement('div');status.className='sv-summary-label';status.textContent=t('status')+': '+t(data.status);add(status);
      if(!data.expenses.length)addExpense(`<td colspan="3">${esc(t('noExpenses'))}</td>`);
      for(const expense of data.expenses){
        const labels=chunks(expense.label,100),descriptions=chunks(expense.description);
        for(let i=0;i<Math.max(labels.length,descriptions.length);i++)addExpense(`<td>${esc(labels[i]||(i?t('continued'):''))}</td><td>${esc(descriptions[i]||'')}</td><td>${i===0?esc(money(expense.amount)):''}</td>`);
      }
      const total=document.createElement('tfoot');total.innerHTML=`<tr><td colspan="2">${esc(t('expenseTotal'))}</td><td>${esc(money(data.totals.expenses))}</td></tr>`;expenseTable().append(total);
      if(overflows()){total.remove();makePage();expenseTable().append(total);}
      const noteParts=chunks(data.notes||'—',360),notesStart=document.createElement('section');
      const heading=document.createElement('h2');heading.className='sv-summary-section';heading.textContent=t('notes');notesStart.append(heading);
      const firstNote=document.createElement('p');firstNote.className='sv-summary-note';firstNote.textContent=noteParts.shift();notesStart.append(firstNote);add(notesStart);
      for(const part of noteParts){const note=document.createElement('p');note.className='sv-summary-note';note.textContent=part;add(note);}
      pages.forEach((sheet,i)=>sheet.querySelector('[data-sv-summary-page-number]').textContent=t('page',{number:i+1,total:pages.length}));
      return {host,pages};
    }catch(failure){host.remove();throw failure;}
  }
  async function pdf(data,context){
    guard(context);if(!window.html2canvas||!window.jspdf?.jsPDF)throw error('pdfUnavailable');
    if(document.fonts?.ready)await document.fonts.ready;guard(context);
    const {host,pages}=buildPages(data);
    try{
      const images=[...host.querySelectorAll('img')];
      await Promise.all(images.map(image=>image.decode()));
      if(document.fonts?.ready)await document.fonts.ready;guard(context);
      if(pages.some(sheet=>{const area=sheet.querySelector('.sv-summary-main');return area.scrollHeight>area.clientHeight+1;}))throw error('layoutFailed');
      const doc=new window.jspdf.jsPDF({orientation:'portrait',unit:'mm',format:'a4',compress:true});
      doc.setProperties({title:'SEA VIBE - Trip Summary '+data.serial,subject:'Trip summary',author:'SEA VIBE',creator:'SEA VIBE'});
      for(let i=0;i<pages.length;i++){
        guard(context);let canvas;
        try{canvas=await window.html2canvas(pages[i],{scale:2,useCORS:true,backgroundColor:'#ffffff',logging:false,windowWidth:1200,scrollX:0,scrollY:0});guard(context);if(i)doc.addPage();doc.addImage(canvas.toDataURL('image/jpeg',0.96),'JPEG',0,0,210,297,undefined,'FAST');}
        finally{if(canvas){canvas.width=0;canvas.height=0;}}
      }
      guard(context);
      const serial=String(data.serial).replace(/[^a-zA-Z0-9_-]/g,'_');
      return new File([doc.output('blob')],`SEA-VIBE-Trip-Summary-${serial}.pdf`,{type:'application/pdf'});
    }finally{host.remove();}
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
