(() => {
  'use strict';
  const $ = id => document.getElementById(id);
  const t = (key, vars={}) => window.PetatoeLocalization?.t?.(`servicesReports.${key}`,vars) || key;
  const esc = s => String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const money = cents => `${(cents/100).toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2})} SAR`;
  const number = n => Number(n).toLocaleString('en-US',{maximumFractionDigits:3});
  const cents = n => {const v=Number(n);if(!Number.isFinite(v)||!Number.isSafeInteger(Math.round(v*100)))throw Error('INVALID_MONEY');return Math.round(v*100);};
  const allowed = () => window.PermissionEngine?.canView?.('servicesReports')===true && window.PermissionEngine?.canView?.('salesReports')===true;
  const PAGE=500, MAX=200;
  const serviceLabel=item=>{const loc=window.PetatoeLocalization;return typeof loc?.entityText==='function'?loc.entityText('service',item):String(item?.name||item?.service_code||item?.id||'');};
  let serviceCatalog=new Map();
  let rows=[], catalogue=new Map(), ready=false, busy=false, shown=10;
  let executed=[], executionReady=false, executionBusy=false, detailShown=10;
  let detailMeta=new Map();
  const status = msg => {if($('a16Status'))$('a16Status').textContent=msg;};
  const empty = () => {for(const id of ['a16Kpis','a16ClassificationBody','a16ClassificationTotal','a16ServicesBody','a16ServicesTotal','a16MonthsBody','a16MonthsTotal','a16Ranking'])$(id)?.replaceChildren();if($('a16ServicesMore'))$('a16ServicesMore').hidden=true;};
  async function all(query,name){let result=[],seen=new Set(),completed=false;for(let i=0;i<MAX;i++){const {data,error}=await query.range(i*PAGE,(i+1)*PAGE-1);if(error)throw error;if(!Array.isArray(data))throw Error(`${name}: INVALID_DATA`);for(const r of data){if(!r.id||seen.has(r.id))throw Error(`${name}: DUPLICATE_ID`);seen.add(r.id);result.push(r);}if(data.length<PAGE){completed=true;break;}}if(!completed)throw Error(`${name}: INCOMPLETE_PAGINATION`);return result;}
  async function load(){if(busy)return;if(!allowed()){ready=false;empty();status(t('noAccess'));return;}busy=true;ready=false;executionReady=false;executed=[];detailMeta.clear();clearExecution();empty();renderDetails();status(t('loading'));$('a16Refresh').disabled=true;
    try{
      if(!window.customerSupabase?.rpc || navigator.onLine===false)throw Error('OFFLINE');
      const rpc=[],seen=new Set();let complete=false;
      for(let i=0;i<MAX;i++){
        const {data,error}=await window.customerSupabase.rpc('sales_reports_rows_r44r38r20r35').range(i*PAGE,(i+1)*PAGE-1);
        if(error)throw error;if(!Array.isArray(data))throw Error('INVALID_RPC');
        for(const r of data){const key=`${r.is_historical?'h':'c'}:${r.row_id}`;if(!r.row_id||seen.has(key))throw Error('DUPLICATE_RPC');seen.add(key);rpc.push(r);}
        if(data.length<PAGE){complete=true;break;}
      }
      if(!complete||!rpc.length)throw Error('INCOMPLETE_RPC');
      // Direct reads may be RLS-restricted; never silently display partial classification.
      const historical=await all(window.customerSupabase.from('appointment_historical_sales_reporting').select('id,service_type_id,quantity,sales_inclusive,record_type,item_is_unspecified'), 'HISTORICAL');
      const byId=new Map(historical.map(r=>[r.id,r]));
      const historicalRPC=rpc.filter(r=>r.is_historical);
      if(historical.length!==historicalRPC.length||historicalRPC.some(r=>!byId.has(r.row_id)))throw Error('HISTORICAL_SCOPE_MISMATCH');
      const types=await all(window.customerSupabase.from('installation_service_types').select('id,name,service_code'), 'CATALOG');
      serviceCatalog=new Map(types.map(x=>[x.id,x]));
      window.PetatoeLocalization?.registerEntityCatalog?.({services:types});
      const map=new Map(types.map(x=>[x.id,serviceLabel(x)]));
      const built=[];detailMeta.clear();
      for(const r of rpc){const id=r.row_id, historicalRecord=!!r.is_historical, source=historicalRecord?byId.get(id):null;const a=cents(r.amount_incl_tax);
        if(historicalRecord&&cents(source.sales_inclusive)!==a)throw Error('HISTORICAL_AMOUNT_MISMATCH');
        const classified=historicalRecord&&r.record_type!=='cash_aggregate'&&!!source.service_type_id;
        if(classified&&!map.has(source.service_type_id))throw Error('UNKNOWN_SERVICE_REFERENCE');
        const category=classified?'historicalClassified':!historicalRecord?'current':r.record_type==='cash_aggregate'?'cash':'historicalUnspecified';
        const date=String(r.invoice_date||'').slice(0,10);if(!/^\d{4}-\d{2}-\d{2}$/.test(date)||Number.isNaN(Date.parse(`${date}T00:00:00Z`)))throw Error('INVALID_DATE');
        built.push({id,category,serviceId:classified?source.service_type_id:'',date,amount:a,qty:classified?Number(source.quantity||0):0});
        detailMeta.set(id,{reference:String(r.invoice_number||r.request_number||id), car:String(r.car_name||''),team:String(r.team_name||''),unitPrice:classified&&source.quantity&&Number(source.quantity)>0?a/100/Number(source.quantity):null});
      }
      rows=built;catalogue=map;ready=true;populate();render();status(t('loaded',{count:number(rows.length)}));
    }catch(e){console.error('A16 reporting',e);ready=false;rows=[];empty();status(t('failed',{reason:e.message}));}
    finally{busy=false;$('a16Refresh').disabled=false;}
  }
  function select(id,values,allLabel){const el=$(id),old=el.value;el.replaceChildren();for(const [value,name] of [['',allLabel],...values]){const opt=document.createElement('option');opt.value=value;opt.textContent=name;el.appendChild(opt);}if([...el.options].some(o=>o.value===old))el.value=old;}
  function populate(){
    // The filter covers both verified historical sales and confirmed execution records.
    // Never infer a service for unclassified historical or current invoice amounts.
    const executionRows=executionReady&&executionAllowed()?executed:[];
    const years=[...new Set([...rows,...executionRows].map(x=>x.date.slice(0,4)))];
    select('a16Year',years.sort().reverse().map(v=>[v,v]),t('allYears'));
    select('a16Month',Array.from({length:12},(_,i)=>[String(i+1).padStart(2,'0'),new Intl.DateTimeFormat(window.PetatoeLocalization?.effectiveLanguage?.()==='en'?'en-US':'ar-EG-u-ca-gregory-nu-latn',{month:'long'}).format(new Date(2026,i,1))]),t('allMonths'));
    const ids=[...new Set([...rows,...executionRows].map(x=>x.serviceId).filter(Boolean))];
    ids.sort((a,b)=>String(catalogue.get(a)||a).localeCompare(String(catalogue.get(b)||b)));
    select('a16Service',ids.map(id=>[id,catalogue.get(id)||id]),t('allServices'));
  }
  function subset(){const y=$('a16Year').value,m=$('a16Month').value,s=$('a16Service').value;return rows.filter(r=>(!y||r.date.startsWith(y))&&(!m||r.date.slice(5,7)===m)&&(!s||r.serviceId===s));}
  const sum=arr=>arr.reduce((n,r)=>n+r.amount,0);
  function draw(id,data,cols){$(id).innerHTML=data.length?data.map(x=>`<tr>${x.map(v=>`<td>${esc(v)}</td>`).join('')}</tr>`).join(''):`<tr><td colspan="${cols}">${esc(t('none'))}</td></tr>`;}
  function render(){if(!ready||!allowed()){empty();return;}const data=subset(),total=sum(data),classified=data.filter(r=>r.category==='historicalClassified'),known=sum(classified),unknown=total-known;
    const groups=['historicalClassified','historicalUnspecified','cash','current'].map(key=>({key,rs:data.filter(x=>x.category===key)}));
    if(groups.reduce((n,g)=>n+sum(g.rs),0)!==total||known+unknown!==total){empty();status(t('incomplete'));return;}
    $('a16Kpis').innerHTML=[['totalKpi',money(total)],['classifiedKpi',money(known)],['unknownKpi',money(unknown)],['coverageKpi',total?`${(known/total*100).toFixed(2)}%`:'—']].map(([k,v])=>`<div class="a16-kpi"><span>${esc(t(k))}</span><strong>${esc(v)}</strong></div>`).join('');
    draw('a16ClassificationBody',groups.map(g=>[t(g.key),number(g.rs.length),money(sum(g.rs))]),3);draw('a16ClassificationTotal',[[t('total'),number(data.length),money(total)]],3);
    const byService=new Map();for(const r of classified){if(!byService.has(r.serviceId))byService.set(r.serviceId,{count:0,qty:0,cents:0});const g=byService.get(r.serviceId);g.count++;g.qty+=r.qty;g.cents+=r.amount;}
    const list=[...byService].map(([id,g])=>({id,name:catalogue.get(id),count:g.count,qty:g.qty,amount:g.cents})).sort((a,b)=>b.amount-a.amount||String(a.name).localeCompare(String(b.name)));
    if(list.reduce((n,g)=>n+g.amount,0)!==known){empty();status(t('incomplete'));return;}
    const pct=n=>known?`${(100*n/known).toFixed(2)}%`:'—';
    draw('a16ServicesBody',list.slice(0,shown).map(g=>[g.name,number(g.count),number(g.qty),money(g.amount),pct(g.amount)]),5);
    draw('a16ServicesTotal',[[t('total'),number(classified.length),number(classified.reduce((n,r)=>n+r.qty,0)),money(known),known?'100.00%':'—']],5);
    $('a16ServicesMore').hidden=list.length<=shown;
    const ranking=$('a16Ranking');ranking.replaceChildren();
    if(!list.length){ranking.textContent=t('none');}
    else for(const g of list.slice(0,10)){
      const item=document.createElement('div');item.className='a16-rank-item';item.setAttribute('role','listitem');
      const label=document.createElement('div');label.className='a16-rank-label';
      const name=document.createElement('span');name.textContent=g.name;
      const value=document.createElement('strong');value.className='a16-rank-value';value.dir='ltr';
      const amount=document.createElement('span');amount.textContent=money(g.amount);
      const separator=document.createElement('span');separator.className='a16-rank-separator';separator.textContent='|';separator.setAttribute('aria-hidden','true');
      const share=document.createElement('span');share.textContent=pct(g.amount);
      value.append(amount,separator,share);
      label.append(name,value);
      const track=document.createElement('div');track.className='a16-rank-track';
      const fill=document.createElement('div');fill.className='a16-rank-fill';fill.style.width=`${Math.min(100,Math.max(0,known?100*g.amount/known:0))}%`;
      track.appendChild(fill);item.append(label,track);ranking.appendChild(item);
    }
    const byMonth=new Map();for(const r of data){const key=r.date.slice(0,7);if(!byMonth.has(key))byMonth.set(key,{total:0,known:0});const m=byMonth.get(key);m.total+=r.amount;if(r.category==='historicalClassified')m.known+=r.amount;}
    draw('a16MonthsBody',[...byMonth].sort(([a],[b])=>a.localeCompare(b)).map(([month,g])=>[month,money(g.known),money(g.total-g.known),money(g.total)]),4);
    draw('a16MonthsTotal',[[t('total'),money(known),money(unknown),money(total)]],4);
    renderExecution();
    renderYearComparison();
    renderDetails();
  }
  const executionAllowed=()=>allowed()&&window.PermissionEngine?.canView?.('installationReports')===true;
  const executionIds=['a16ExecutionServiceBody','a16ExecutionServiceTotal','a16ExecutionCarBody','a16ExecutionCarTotal','a16ExecutionTeamBody','a16ExecutionTeamTotal','a16ExecutionMonthlyBody','a16ExecutionMonthlyTotal'];
  const clearExecution=()=>executionIds.forEach(id=>$(id)?.replaceChildren());
  const validQuantity=n=>{const x=Number(n);if(!Number.isFinite(x)||x<0)throw Error('INVALID_EXECUTION_QUANTITY');return x;};
  async function loadExecution(){
    if(executionBusy)return;
    executionReady=false;executed=[];clearExecution();
    if(!executionAllowed()){$('a16ExecutionStatus').textContent=t('executionNoAccess');return;}
    if(!ready){$('a16ExecutionStatus').textContent=t('executionNeedSales');return;}
    executionBusy=true;$('a16ExecutionRefresh').disabled=true;$('a16ExecutionStatus').textContent=t('executionLoading');
    try{
      if(navigator.onLine===false||!window.customerSupabase?.from)throw Error('OFFLINE');
      const db=window.customerSupabase;
      // A visit is the unit of execution. Never infer execution from requested quantities.
      const [visits,lines,requestServices]=await Promise.all([
        all(db.from('installation_execution_visits').select('id,installation_request_id,installation_team_id,status,scheduled_date,completed_at'),'EXECUTION_VISITS'),
        all(db.from('installation_execution_visit_services').select('id,visit_id,request_service_id,executed_quantity'),'EXECUTION_LINES'),
        all(db.from('installation_request_services').select('id,installation_request_id,service_type_id,unit_price'),'REQUEST_SERVICES')
      ]);
      const visitsById=new Map(visits.map(v=>[v.id,v]));
      const servicesById=new Map(requestServices.map(r=>[r.id,r]));
      // The canonical appointment report is used for team/car display attribution; never infer a car from a current team assignment.
      const report=await window.InstallationsServiceSafe?.operationalReport?.({});
      if(!report||!Array.isArray(report.rows))throw Error('OPERATIONAL_SCOPE_UNAVAILABLE');
      const reportByRequest=new Map(report.rows.map(r=>[r.id,r]));
      const built=[];
      for(const line of lines){
        const v=visitsById.get(line.visit_id);if(!v)throw Error('MISSING_EXECUTION_VISIT');
        if(String(v.status||'').trim()!=='مؤكدة')continue;
        const rs=servicesById.get(line.request_service_id);if(!rs||rs.installation_request_id!==v.installation_request_id)throw Error('EXECUTION_SERVICE_LINK_MISMATCH');
        if(!rs.service_type_id||!catalogue.has(rs.service_type_id))throw Error('UNKNOWN_EXECUTION_SERVICE');
        const op=reportByRequest.get(v.installation_request_id);if(!op)throw Error('EXECUTION_OUTSIDE_REPORT_SCOPE');
        const date=String(v.scheduled_date||'').slice(0,10);
        if(!/^\d{4}-\d{2}-\d{2}$/.test(date))throw Error('INVALID_EXECUTION_DATE');
        const qty=validQuantity(line.executed_quantity||0);if(!qty)continue;
        // This is a booked-price execution valuation, NOT invoiced revenue (VAT/discounts excluded).
        if(rs.unit_price===null||rs.unit_price===undefined||rs.unit_price==='')throw Error('MISSING_EXECUTION_UNIT_PRICE');
        const unitPrice=Number(rs.unit_price);if(!Number.isFinite(unitPrice)||unitPrice<0)throw Error('INVALID_EXECUTION_UNIT_PRICE');
        const valueCents=cents(unitPrice*qty);
        const sameTeam=String(op.teamId||'')===String(v.installation_team_id||'');
        built.push({serviceId:rs.service_type_id,visitId:v.id,requestId:v.installation_request_id,date,qty,valueCents,unitPrice,
          teamId:v.installation_team_id||'',teamName:sameTeam?op.teamName||'':'',
          carId:sameTeam?op.teamCarId||'':'',carName:sameTeam?op.teamCarName||'':''});
      }
      executed=built;executionReady=true;populate();render();
      $('a16ExecutionStatus').textContent=t('executionLoaded',{count:number(built.length)});
    }catch(e){console.error('A16 execution reports',e);executionReady=false;executed=[];clearExecution();if(ready){populate();render();}else renderDetails();$('a16ExecutionStatus').textContent=t('executionFailed',{reason:e.message});}
    finally{executionBusy=false;$('a16ExecutionRefresh').disabled=false;}
  }
  function renderExecution(){
    clearExecution();if(!executionReady||!executionAllowed())return;
    const y=$('a16Year').value,m=$('a16Month').value,service=$('a16Service').value;
    const data=executed.filter(r=>(!y||r.date.startsWith(y))&&(!m||r.date.slice(5,7)===m)&&(!service||r.serviceId===service));
    function table(kind,body,total){
      const groups=new Map();
      for(const r of data){const id=kind==='service'?r.serviceId:kind==='car'?r.carId:r.teamId;
        const name=kind==='service'?catalogue.get(id):kind==='car'?r.carName:r.teamName;
        const key=id||'__unassigned__';let g=groups.get(key);if(!g){g={name:name||t('unassigned'),visits:new Set(),qty:0,valueCents:0};groups.set(key,g);}
        g.visits.add(r.visitId);g.qty+=r.qty;g.valueCents+=r.valueCents;
      }
      const list=[...groups.values()].sort((a,b)=>b.qty-a.qty||a.name.localeCompare(b.name));
      draw(body,list.map(g=>[g.name,number(g.visits.size),number(g.qty),money(g.valueCents)]),4);
      const totalCents=data.reduce((n,r)=>n+r.valueCents,0);
      if(list.reduce((n,g)=>n+g.valueCents,0)!==totalCents)throw Error('EXECUTION_VALUE_RECONCILIATION_FAILED');
      draw(total,[[t('total'),number(new Set(data.map(r=>r.visitId)).size),number(data.reduce((n,r)=>n+r.qty,0)),money(totalCents)]],4);
    }
    table('service','a16ExecutionServiceBody','a16ExecutionServiceTotal');
    table('car','a16ExecutionCarBody','a16ExecutionCarTotal');
    table('team','a16ExecutionTeamBody','a16ExecutionTeamTotal','a16ExecutionMonthlyBody','a16ExecutionMonthlyTotal');
  }
  function renderYearComparison(){
    for(const id of ['a16YearCompareBody','a16YearCompareTotal'])$(id)?.replaceChildren();
    if(!ready||!allowed())return;
    const financial=subset();
    const groups=new Map();
    const group=year=>{let g=groups.get(year);if(!g){g={known:0,other:0,qty:0,visits:new Set()};groups.set(year,g);}return g;};
    for(const r of financial){const g=group(r.date.slice(0,4));if(r.category==='historicalClassified')g.known+=r.amount;else g.other+=r.amount;}
    if(executionReady&&executionAllowed()){
      const y=$('a16Year').value,m=$('a16Month').value,service=$('a16Service').value;
      for(const r of executed){if((y&&!r.date.startsWith(y))||(m&&r.date.slice(5,7)!==m)||(service&&r.serviceId!==service))continue;
        const g=group(r.date.slice(0,4));g.qty+=r.qty;g.visits.add(r.visitId);
      }
    }
    const list=[...groups].sort(([a],[b])=>a.localeCompare(b));
    const isExec=executionReady&&executionAllowed();
    draw('a16YearCompareBody',list.map(([year,g])=>[year,money(g.known),money(g.other),money(g.known+g.other),isExec?number(g.qty):t('notLoaded'),isExec?number(g.visits.size):t('notLoaded')]),6);
    const totalSales=sum(financial),known=sum(financial.filter(r=>r.category==='historicalClassified'));
    if(list.reduce((a,[,g])=>a+g.known+g.other,0)!==totalSales)throw Error('YEAR_RECONCILIATION_FAILED');
    const ey=$('a16Year').value,em=$('a16Month').value,es=$('a16Service').value;
    const ex=isExec?executed.filter(r=>(!ey||r.date.startsWith(ey))&&(!em||r.date.slice(5,7)===em)&&(!es||r.serviceId===es)):[];
    draw('a16YearCompareTotal',[[t('total'),money(known),money(totalSales-known),money(totalSales),isExec?number(ex.reduce((a,r)=>a+r.qty,0)):t('notLoaded'),isExec?number(new Set(ex.map(r=>r.visitId)).size):t('notLoaded')]],6);
  }
  const detailIds=['a16DetailBody','a16DetailTotals'];
  function detailRows(){
    if(!ready||!allowed())return [];
    const y=$('a16Year').value,m=$('a16Month').value,service=$('a16Service').value;
    const accept=r=>(!y||r.date.startsWith(y))&&(!m||r.date.slice(5,7)===m)&&(!service||r.serviceId===service);
    const type=$('a16DetailType')?.value||'all',search=String($('a16DetailSearch')?.value||'').trim().toLocaleLowerCase();
    const result=[];
    if(type!=='execution')for(const r of rows.filter(accept)){
      const meta=detailMeta.get(r.id)||{};
      const serviceName=r.serviceId?catalogue.get(r.serviceId):t(r.category);
      result.push({date:r.date,reference:meta.reference||r.id,type:'sale',service:serviceName,car:meta.car||t('unassigned'),team:meta.team||t('unassigned'),qty:r.category==='historicalClassified'?r.qty:null,unit:meta.unitPrice,amount:r.amount});
    }
    if(type!=='sale'&&executionReady&&executionAllowed())for(const r of executed.filter(accept)){
      result.push({date:r.date,reference:r.requestId||r.visitId,type:'execution',service:catalogue.get(r.serviceId)||r.serviceId,car:r.carName||t('unassigned'),team:r.teamName||t('unassigned'),qty:r.qty,unit:r.unitPrice,amount:r.valueCents});
    }
    return result.filter(r=>!search||[r.reference,r.service,r.car,r.team].some(v=>String(v).toLocaleLowerCase().includes(search))).sort((a,b)=>b.date.localeCompare(a.date)||a.reference.localeCompare(b.reference));
  }
  // Localize the display label only; keep the canonical invoice reference unchanged for search and CSV export.
  const displayInvoiceReference = reference => String(reference??'').trim()==='بدون فاتورة'
    ? (window.PetatoeLocalization?.t?.('appointments.common.noInvoice') || 'بدون فاتورة')
    : reference;
  const detailValues=r=>[r.date,r.type==='sale'?displayInvoiceReference(r.reference):r.reference,t(r.type==='sale'?'detailSales':'detailExecution'),r.service,r.car,r.team,r.qty===null?'—':number(r.qty),r.unit===null?'—':money(cents(r.unit)),money(r.amount)];
  function renderDetails(){
    detailIds.forEach(id=>$(id)?.replaceChildren());if(!$('a16DetailBody'))return;
    const available=ready&&allowed();const data=detailRows();
    draw('a16DetailBody',data.slice(0,detailShown).map(detailValues),9);
    $('a16DetailMore').hidden=data.length<=detailShown;
    // Sales and booked-price execution are different measures: never add them together.
    const sales=data.filter(r=>r.type==='sale'),exec=data.filter(r=>r.type==='execution');
    draw('a16DetailTotals',[[t('detailSales'),number(sales.length),'—','—','—','—','—','—',money(sales.reduce((n,r)=>n+r.amount,0))],
      [t('detailExecution'),number(exec.length),'—','—','—','—',number(exec.reduce((n,r)=>n+r.qty,0)),'—',money(exec.reduce((n,r)=>n+r.amount,0))]],9);
    $('a16DetailStatus').textContent=!available?t('noAccess'):!executionReady?t('detailExecutionNotLoaded',{count:number(data.length)}):t('detailCount',{count:number(data.length)});
    $('a16DetailCSV').disabled=!available||!data.length;
    $('a16DetailPrint').disabled=!available||!data.length;
  }
  const csvCell=v=>{
    // Prevent spreadsheet formula execution from user-supplied service names and references.
    const raw=String(v??'');
    const safe=/^[\s\uFEFF]*[=+@-]/.test(raw) ? "'"+raw : raw;
    return '"'+safe.replace(/"/g,'""')+'"';
  };
  function exportDetails(){
    if(!ready||!allowed())return;
    const data=detailRows();if(!data.length)return;
    const headers=['detailDate','detailReference','detailType','service','car','team','quantity','detailUnitPrice','detailValue'].map(t);
    const line=r=>[r.date,r.reference,t(r.type==='sale'?'detailSales':'detailExecution'),r.service,r.car,r.team,r.qty===null?'':r.qty,r.unit===null?'':r.unit.toFixed(2),(r.amount/100).toFixed(2)];
    const csv='\uFEFF'+[headers,...data.map(line)].map(r=>r.map(csvCell).join(',')).join('\r\n');
    const url=URL.createObjectURL(new Blob([csv],{type:'text/csv;charset=utf-8;'}));const a=document.createElement('a');a.href=url;a.download='petatoe-services-details.csv';document.body.append(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),5000);
  }
  function printDetails(){
    if(!ready||!allowed())return;
    const data=detailRows();if(!data.length)return;
    const header=['detailDate','detailReference','detailType','service','car','team','quantity','detailUnitPrice','detailValue'].map(t);
    const headers=header.map(v=>`<th>${esc(v)}</th>`).join('');
    const body=data.map(r=>`<tr>${detailValues(r).map(v=>`<td>${esc(v)}</td>`).join('')}</tr>`).join('');
    const sales=data.filter(r=>r.type==='sale').reduce((n,r)=>n+r.amount,0),exec=data.filter(r=>r.type==='execution').reduce((n,r)=>n+r.amount,0);
    const win=window.open('','_blank');if(!win){$('a16DetailStatus').textContent=t('detailPrintBlocked');return;}
    win.document.open();win.document.write(`<!doctype html><html lang="${esc(window.PetatoeLocalization?.effectiveLanguage?.()||'ar')}" dir="${window.PetatoeLocalization?.effectiveLanguage?.()==='en'?'ltr':'rtl'}"><head><meta charset="UTF-8"><title>${esc(t('detailTitle'))}</title><style>body{font:12px Arial;padding:18px}table{border-collapse:collapse;width:100%}td,th{border:1px solid #bbb;padding:5px;text-align:start}thead{display:table-header-group}@page{size:landscape;margin:10mm}</style></head><body><h2>${esc(t('detailTitle'))}</h2><p>${esc(t('detailNote'))}</p><table><thead><tr>${headers}</tr></thead><tbody>${body}</tbody></table><p>${esc(t('detailSales'))}: ${esc(money(sales))} | ${esc(t('detailExecution'))}: ${esc(money(exec))}</p></body></html>`);win.document.close();win.focus();win.print();
  }
  function activate(){if(!allowed()){empty();status(t('noAccess'));return;}if(!ready&&!busy)load();else render();}
  document.addEventListener('DOMContentLoaded',()=>{$('a16Refresh')?.addEventListener('click',load);$('a16ExecutionRefresh')?.addEventListener('click',loadExecution);$('a16Apply')?.addEventListener('click',()=>{shown=10;detailShown=10;render();renderExecution();renderYearComparison();renderDetails();});$('a16Reset')?.addEventListener('click',()=>{for(const id of ['a16Year','a16Month','a16Service'])$(id).value='';shown=10;detailShown=10;render();renderExecution();renderYearComparison();renderDetails();});$('a16ServicesMore')?.addEventListener('click',()=>{shown+=10;render();});$('a16DetailType')?.addEventListener('change',()=>{detailShown=10;renderDetails();});$('a16DetailSearch')?.addEventListener('input',()=>{detailShown=10;renderDetails();});$('a16DetailMore')?.addEventListener('click',()=>{detailShown+=10;renderDetails();});$('a16DetailCSV')?.addEventListener('click',exportDetails);$('a16DetailPrint')?.addEventListener('click',printDetails);});
  window.addEventListener('petatoe-language-changed',()=>{if(ready){catalogue=new Map([...serviceCatalog].map(([id,item])=>[id,serviceLabel(item)]));populate();render();}renderExecution();renderYearComparison();renderDetails();});
  window.ServicesReportsUI=Object.freeze({activate,render});
})();
