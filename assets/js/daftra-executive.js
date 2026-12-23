/* Executive BI: scoped, session-bound read-only dashboard; no financial dispatch. */
(function(){
 'use strict';
 const SCREEN='daftraExecutive',C=window.PetatoeExecutiveCore,F=window.PetatoeFinancialBI;
 const host=()=>document.getElementById('daftraExecutiveDashboard');
 const ar=()=>!document.documentElement.lang?.startsWith('en');
 const tr=(a,b)=>ar()?a:b;
 const profile=()=>window.CustomerAuth?.getState?.().profile;
 const can=()=>Boolean(profile()?.id&&window.PermissionEngine?.can?.(SCREEN,'view')&&window.PermissionEngine?.can?.('salesInvoices','view')&&window.PermissionEngine?.can?.('installationCompletion','view'));
 const financialAllowed=()=>can()&&profile()?.role==='super_admin';
 const online=()=>navigator.onLine!==false&&!window.CustomerAuth?.getState?.()?.offline;
 let active=false,seq=0,owner=null,model=null,busy=false,error='',year=null,month=0;
 const el=(tag,text,cls)=>{const n=document.createElement(tag);if(text!==undefined)n.textContent=text;if(cls)n.className=cls;return n;};
 const num=n=>new Intl.NumberFormat('en-US',{maximumFractionDigits:0}).format(n);
 const cash=n=>new Intl.NumberFormat('en-US',{minimumFractionDigits:2,maximumFractionDigits:2}).format(n/100)+' '+tr('ر.س','SAR');
 const percent=(a,b)=>b?((100*a/b).toFixed(1)+'%'):'—';
 const monthNames=()=>Array.from({length:12},(_,i)=>new Intl.DateTimeFormat(ar()?'ar-SA':'en',{month:'short',calendar:'gregory',timeZone:'UTC'}).format(new Date(Date.UTC(2020,i,1))));
 const thisYear=()=>Number(new Intl.DateTimeFormat('en',{year:'numeric',timeZone:'Asia/Riyadh'}).format(new Date()));
 const current=(s,u)=>active&&seq===s&&owner===u&&profile()?.id===u&&can()&&online();
 function clear(){seq++;owner=profile()?.id??null;model=null;busy=false;error='';year=null;month=0;}
 function section(title,note){const n=el('section',undefined,'bi-report');n.append(el('h4',title));if(note)n.append(el('p',note,'bi-note'));return n;}
 function button(label,fn,disabled=false){const n=el('button',label,'secondary-btn');n.type='button';n.disabled=disabled;n.addEventListener('click',fn);return n;}
 function select(label,values,selected,fn){const l=el('label',undefined,'bi-filter');l.append(el('span',label));const n=el('select');for(const [value,text] of values){const o=el('option',text);o.value=String(value);n.append(o);}n.value=String(selected??'');n.disabled=busy||!model||!values.length;n.addEventListener('change',()=>fn(Number(n.value)));l.append(n);return l;}
 function cards(items){const g=el('div',undefined,'bi-cards');for(const [label,value] of items){const c=el('article',undefined,'bi-card');c.append(el('span',label),el('strong',value));g.append(c);}return g;}
 function table(headers,rows){const wrap=el('div',undefined,'bi-table-wrap'),t=el('table',undefined,'bi-table'),head=el('thead'),body=el('tbody'),r=el('tr');for(const h of headers){const c=el('th',h);c.scope='col';r.append(c);}head.append(r);for(const row of rows){const tr=el('tr');row.forEach((v,i)=>{const c=el(i?'td':'th',String(v));if(!i)c.scope='row';tr.append(c);});body.append(tr);}t.append(head,body);wrap.append(t);return wrap;}
 function barChart(a){const div=el('div',undefined,'bi-bars'),months=monthNames(),rows=a.monthly.filter(r=>!month||r.month===month),max=Math.max(1,...rows.map(r=>r.count));for(const r of rows){const row=el('div',undefined,'bi-bar-row'),tracks=el('div',undefined,'bi-track'),bar=el('span');bar.style.inlineSize=(r.count/max*100)+'%';tracks.append(bar);row.append(el('span',months[r.month-1]),tracks,el('strong',num(r.count)));div.append(row);}return div;}
 function render(){
  const h=host();if(!h)return;h.replaceChildren();h.hidden=!active||!window.PermissionEngine?.can?.(SCREEN,'view');if(h.hidden)return;
  const top=el('div',undefined,'bi-toolbar');top.append(select(tr('السنة','Year'),(model?.years??[]).map(y=>[y,String(y)]),year,y=>{year=y;month=0;render();}),select(tr('الشهر','Month'),[[0,tr('جميع الشهور','All months')],...monthNames().map((n,i)=>[i+1,n])],month,m=>{month=m;render();}),button(tr('تحديث العرض','Refresh view'),load,busy||!can()||!online()));h.append(top);
  const status=el('p',!can()?tr('يلزم تصريح عرض لوحة القيادة وتأكيد المواعيد وفواتير المبيعات.','Executive, appointment confirmation and sales view permissions are required.'):!online()?tr('البيانات غير متاحة دون اتصال.','Data unavailable offline.'):busy?tr('جارٍ تحميل البيانات…','Loading data…'):error?tr('تعذرت قراءة البيانات كاملة. أعد التحديث.','Could not load the complete data. Refresh to retry.'):model?tr('قراءة فقط • نطاق صلاحياتك • تاريخ الموعد المجدول • آخر قراءة: ','Read only • Your permitted scope • Scheduled appointment date • Read: ')+model.at:'','bi-note');status.setAttribute('role','status');h.append(status);
  if(!can()||!online()||busy||error||!model)return;
  if(year===null){h.append(el('p',tr('لا توجد بيانات في نطاقك.','No data in your scope.')));return;}
  const a=C.aggregate(model.visits,model.sales,year,month),r=a.rows;
  const financialRow=financialAllowed()?model.financial.find(x=>x.period_year===year):null,fin=financialRow&&F?F.select(financialRow,month):null;
  h.append(cards([[tr('إجمالي المواعيد','All appointments'),num(a.total)],[tr('المواعيد المنفذة','Completed appointments'),num(a.executed)],[tr('مواعيد بسجل فاتورة','Appointments with invoice record'),num(r.billed.count)],[tr('بدون فاتورة','Without invoice'),num(r.without.count)],[tr('قيمة النشاط المسجل','Recorded activity value'),cash(a.activityCents)],[tr('صافي الربح المحاسبي (تقرير دفترة)','Accounting net profit (Daftra report)'),fin?cash(fin.profit):'—']]));
  const accounting=section(tr('المؤشرات المحاسبية من دفترة','Daftra accounting indicators'),tr('تقرير الأرباح والخسائر التقديري على أساس الاستحقاق؛ المدفوعات حسب تاريخ الدفع ولا تشمل تسويات رصيد العميل. لا تُجمع القيم مع نشاط بيتاتو.','Estimated accrual P&L; invoice payments by payment date, excluding client-credit settlements. Do not add to PETATOE activity.'));
  if(!financialAllowed())accounting.append(el('p',tr('البيانات المحاسبية الإجمالية متاحة للإدارة العليا فقط.','Company-wide accounting data is restricted to super administrators.'),'bi-note'));
  else if(!fin)accounting.append(el('p',model.financialError?tr('تعذر قراءة آخر نسخة مالية.','Could not read the financial snapshot.'):tr('لا توجد نسخة تقرير لهذه الفترة.','No report snapshot for this period.'),'bi-note'));
  else{
   const observed=new Date(financialRow.observed_at),stale=Date.now()-observed.getTime()>86400000;
   accounting.append(el('p',tr('آخر استخراج من دفترة: ','Daftra report extracted: ')+observed.toLocaleString('en-GB',{timeZone:'Asia/Riyadh'})+' • '+tr('التغطية: ','Coverage: ')+fin.from+' — '+fin.through+' • '+(stale?tr('نسخة محفوظة تحتاج تحديثًا','Stored snapshot needs refresh'):tr('نسخة محفوظة؛ ليست اتصالًا مباشرًا','Stored snapshot; not live')),'bi-note'));
   accounting.append(cards([[tr('الإيرادات المحاسبية','Accounting income'),cash(fin.income)],[tr('المصروفات وتكلفة المبيعات','Expenses and cost of sales'),cash(fin.expenses)],[tr('صافي الربح التقديري','Estimated net profit'),cash(fin.profit)],[tr('هامش الربح','Net margin'),fin.income>0?percent(fin.profit,fin.income):'—'],[tr('مدفوعات الفواتير','Invoice payments'),cash(fin.payments)]]));
   const periods=financialRow.payload.months.filter((x,i)=>!month||i+1===month);
   accounting.append(table([tr('الشهر','Month'),tr('الإيرادات','Income'),tr('المصروفات','Expenses'),tr('الربح / الخسارة','Profit / loss'),tr('المدفوعات','Payments')],periods.map(x=>[monthNames()[Number(x.key.slice(5))-1],cash(x.income),cash(x.expenses),cash(x.profit),cash(x.payments)])));
   accounting.append(el('p',tr('الإجماليات مأخوذة من التقرير السنوي نفسه؛ قد تختلف هللات عن مجموع الشهور المعروضة بسبب التقريب. زر تحديث العرض يعيد قراءة آخر نسخة محفوظة ولا يستخرج تقريرًا جديدًا من دفترة.','Totals come from the report itself; displayed monthly rounding may differ by halalas. Refresh view rereads the stored snapshot, not a new Daftra report.'),'bi-note'));
  }
  h.append(accounting);
  const trend=section(tr('تطور المواعيد وقيمة النشاط','Appointment and activity trend'),tr('القيم من سجلات مبيعات بيتاتو المرتبطة بالمواعيد، وليست إيرادات محاسبية من دفترة.','Values are linked PETATOE sales records, not Daftra accounting revenue.'));
  trend.append(barChart(a),table([tr('الشهر','Month'),tr('المواعيد','Appointments'),tr('المنفذة','Completed'),tr('قيمة بفواتير','Invoice-record value'),tr('قيمة بدون فاتورة','Without-invoice value')],a.monthly.filter(x=>!month||x.month===month).map(x=>[monthNames()[x.month-1],num(x.count),num(x.executed),cash(x.billed),cash(x.without)])));h.append(trend);
  const recon=section(tr('التطابق المالي والتشغيلي','Financial and operational reconciliation'),tr('المقارنة للتوضيح فقط: قيم بيتاتو تشمل الضريبة حسب تاريخ الموعد، وتقرير دفترة محاسبي حسب تاريخ القيد. لا نحسب الفرق باعتباره خطأ أو إيرادًا ضائعًا.','Context only: PETATOE values are gross by scheduled date; Daftra accounting uses journal dates. The difference is not an error or lost revenue.'));
  recon.append(cards([[tr('نشاط بسجل فاتورة – بيتاتو','Invoiced-record activity – PETATOE'),cash(r.billed.cents)],[tr('نشاط بدون فاتورة – بيتاتو','Without-invoice activity – PETATOE'),cash(r.without.cents)],[tr('إيرادات دفترة المحاسبية','Daftra accounting revenue'),fin?cash(fin.income):'—'],[tr('مدفوعات الفواتير – دفترة','Invoice payments – Daftra'),fin?cash(fin.payments):'—']]));h.append(recon);
  const services=section(tr('أداء الخدمات','Service performance'),tr('الكمية من بنود سجلات المبيعات المرتبطة فقط، دون توزيع خصم أو افتراض ربحية.','Quantity from linked sales lines only; no discount allocation or profitability assumption.'));
  const ids=new Set(a.salesIds),totals=new Map();for(const l of model.lines){if(!ids.has(l.sales_invoice_id)||!l.service_type_id)continue;const q=Number(l.quantity);if(Number.isSafeInteger(q)&&q>0)totals.set(l.service_type_id,(totals.get(l.service_type_id)||0)+q);}
  services.append(table([tr('الخدمة','Service'),tr('الكمية المسجلة','Recorded quantity')],[...totals].sort((a,b)=>b[1]-a[1]).slice(0,15).map(([id,q])=>[model.serviceNames.get(id)??tr('خدمة غير متاحة','Unavailable service'),num(q)])));h.append(services);
  const ops=section(tr('أداء السيارات والفرق','Vehicle and team activity'),tr('عدد المواعيد المنفذة لكل فريق والسيارة المسجلة حاليًا؛ ليس معدل استغلال أو تاريخ تعيين السيارة.','Completed appointments per team and currently recorded vehicle; not utilization or historical vehicle assignment.'));
  ops.append(table([tr('الفريق','Team'),tr('السيارة الحالية','Current vehicle'),tr('المنفذة','Completed')],a.teams.map(x=>[model.teams.get(x.id)?.name??tr('غير متاح','Unavailable'),model.teams.get(x.id)?.car_name??'—',num(x.count)])));h.append(ops);
  const clients=section(tr('مؤشرات العملاء','Customer indicators'),tr('العملاء الفريدون المرتبطون بالمواعيد المنفذة خلال الفترة، دون تقدير الاحتفاظ.','Unique clients linked to completed appointments in the period; retention not estimated.'));clients.append(cards([[tr('العملاء المخدومون','Customers served'),num(a.customers)]]));h.append(clients);
  const dist=section(tr('توزيع المواعيد حسب الفوترة','Appointments by billing status'),tr('العدد والنسبة من جميع المواعيد؛ القيمة تشمل الضريبة حسب سجل مبيعات بيتاتو، مع تقريب عشري لكل سجل. الحالات غير المحسومة لا تُحسب صفرًا.','Count and share of all appointments; gross value from PETATOE sales records, decimal-rounded per record. Unresolved amounts are not counted as zero.'));
  const names=[tr('مؤكد بسجل فاتورة','Confirmed with invoice record'),tr('مؤكد بدون فاتورة','Confirmed without invoice'),tr('مؤكد يحتاج مراجعة الربط','Confirmed – link review'),tr('غير مؤكد','Not confirmed'),tr('ملغى','Cancelled')];
  const strip=el('div',undefined,'bi-distribution');C.KEYS.forEach((k,i)=>{if(!r[k].count)return;const n=el('span');n.dataset.kind=k;n.style.flexGrow=String(r[k].count);n.title=names[i]+' '+percent(r[k].count,a.total);strip.append(n);});strip.setAttribute('aria-hidden','true');dist.append(strip);
  dist.append(table([tr('الحالة','Status'),tr('العدد','Count'),tr('نسبة العدد','Count share'),tr('قيمة النشاط','Activity value'),tr('نسبة القيمة المسجلة','Recorded value share')],[...C.KEYS.map((k,i)=>[names[i],num(r[k].count),percent(r[k].count,a.total),i<2?cash(r[k].cents):'—',i<2?percent(r[k].cents,a.activityCents):'—']),[tr('الإجمالي','Total'),num(a.total),percent(a.total,a.total),cash(a.activityCents),percent(a.activityCents,a.activityCents)]]));h.append(dist);
  const insight=section(tr('ملخص التحليل الآلي','Automated analysis summary'),tr('مؤشرات حسابية من البيانات الحالية، وليست نموذج ذكاء اصطناعي أو توصية ضريبية.','Rule-based indicators from current data, not an AI model or tax recommendation.'));
  insight.append(el('p',tr('المواعيد المؤكدة دون فاتورة: ','Confirmed without invoice: ')+num(r.without.count)+' ('+percent(r.without.count,a.confirmed)+').'),el('p',tr('مواعيد مؤكدة تحتاج مراجعة الربط: ','Confirmed appointments needing link review: ')+num(r.review.count)+'.'));h.append(insight);
 }
 async function load(){
  if(!active||!can()||!online()||busy)return;
  const s=++seq,u=profile().id;owner=u;busy=true;model=null;error='';render();
  try{
   const db=window.customerSupabase,B=window.PetatoeReadBatch;
   if(!db||!B||!window.KYUMDataAccessScope)throw Error('BI_CONNECTION');
   const scope=await window.KYUMDataAccessScope.resolve({domain:'customers'});
   if(!current(s,u))return;
   const read=async(factory)=>{const x=await B.all(factory);if(x.error||!Array.isArray(x.data))throw Error('BI_READ');return x.data;};
   const [v,ss]=await Promise.all([
    read(()=>db.from('installation_execution_visits').select('id,installation_request_id,scheduled_date,status,completed_at,installation_team_id,request:installation_requests!inner(id,customer_id,representative_id)').order('id')),
    read(()=>db.from('sales_invoices').select('id,installation_request_id,installation_execution_visit_id,invoice_number,invoice_amount,final_amount,tax_rate,is_without_invoice,status,source_type,representative_id').eq('status','صادرة').eq('source_type','installation').order('id'))
   ]);if(!current(s,u))return;
   const allowed=id=>window.KYUMDataAccessScope.allowsRepresentative(id,scope);
   const visits=v.filter(x=>x.request&&allowed(x.request.representative_id)),vIds=new Set(visits.map(x=>x.id));
   const sales=ss.filter(x=>vIds.has(x.installation_execution_visit_id)&&allowed(x.representative_id));
   const ids=sales.map(x=>x.id);const lineResult=await B.byIds(ids,batch=>db.from('sales_invoice_services').select('id,sales_invoice_id,service_type_id,quantity').in('sales_invoice_id',batch).order('id'));
   if(!current(s,u))return;if(lineResult.error||!Array.isArray(lineResult.data))throw Error('BI_LINES');
   const [names,teams]=await Promise.all([read(()=>db.from('installation_service_types').select('id,name').order('id')),read(()=>db.from('installation_teams').select('id,name,car_name').order('id'))]);
   if(!current(s,u))return;
   let financial=[],financialError=false;
   if(financialAllowed()&&F){
    try{
     const rows=await read(()=>db.from('daftra_bi_financial_snapshots').select('period_year,site_id,branch_id,currency,source_version,period_from,period_through,observed_at,payload').order('period_year',{ascending:false}));
     if(!current(s,u))return;
     if(!rows.every(x=>F.validate(x))||new Set(rows.map(x=>x.period_year)).size!==rows.length)throw Error('BI_FINANCIAL_CONTRACT');
     if(financialAllowed())financial=rows;
    }catch{financialError=true;}
   }
   if(!current(s,u))return;
   const ys=[...new Set([...C.years(visits),...(financialAllowed()&&F?F.years(financial):[])])].sort((a,b)=>b-a);year=ys.includes(year)?year:C.chooseYear(ys,thisYear());
   if(year!==null)C.aggregate(visits,sales,year,month);
   model={visits,sales,lines:lineResult.data,years:ys,financial,financialError,serviceNames:new Map(names.map(x=>[x.id,x.name])),teams:new Map(teams.map(x=>[x.id,x])),at:new Date().toLocaleString('en-GB',{timeZone:'Asia/Riyadh'})};
  }catch(e){if(current(s,u)){model=null;error='read';}}
  finally{if(current(s,u)){busy=false;render();}}
 }
 function onViewChanged(name){active=name===SCREEN;clear();render();if(active)load();}
 function invalidate(){if(active){clear();render();if(can()&&online())load();}}
 window.addEventListener('customer-auth-ready',invalidate);
 window.addEventListener('kyum-auth-state-changed',invalidate);
 window.addEventListener('kyum-navigation-permissions-applied',invalidate);
 window.addEventListener('offline',()=>{if(active){clear();render();}});
 window.addEventListener('online',invalidate);
 window.addEventListener('petatoe-language-changed',()=>{if(active)render();});
 window.PetatoeExecutiveUI=Object.freeze({onViewChanged});
})();
