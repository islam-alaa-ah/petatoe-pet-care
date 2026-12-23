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
 let active=false,seq=0,owner=null,model=null,busy=false,error='',year=null,month=0,metric='activity',compare=false,distMode='count',chosen=-1;
 const el=(tag,text,cls)=>{const n=document.createElement(tag);if(text!==undefined)n.textContent=text;if(cls)n.className=cls;return n;};
 const num=n=>new Intl.NumberFormat('en-US',{maximumFractionDigits:0}).format(n);
 const cash=n=>new Intl.NumberFormat('en-US',{minimumFractionDigits:2,maximumFractionDigits:2}).format(n/100)+' '+tr('ر.س','SAR');
 const percent=(a,b)=>b?((100*a/b).toFixed(1)+'%'):'—';
 const monthNames=()=>Array.from({length:12},(_,i)=>new Intl.DateTimeFormat(ar()?'ar-SA':'en',{month:'short',calendar:'gregory',timeZone:'UTC'}).format(new Date(Date.UTC(2020,i,1))));
 const thisYear=()=>Number(new Intl.DateTimeFormat('en',{year:'numeric',timeZone:'Asia/Riyadh'}).format(new Date()));
 const current=(s,u)=>active&&seq===s&&owner===u&&profile()?.id===u&&can()&&online();
 function clear(){seq++;owner=profile()?.id??null;model=null;busy=false;error='';year=null;month=0;metric='activity';compare=false;distMode='count';chosen=-1;}

 const palette=['#7950d8','#e99736','#d65c71','#4288c9','#9aa4b8'];
 const icons={activity:'M3 17l5-5 4 3 8-10M16 5h4v4',calendar:'M4 5h16v16H4zM4 9h16M8 3v4M16 3v4',check:'M4 12l5 5L20 6',receipt:'M6 3h12v18l-3-2-3 2-3-2-3 2zM9 8h6M9 12h6',wallet:'M3 6h17v14H3zM15 11h6v5h-6z',users:'M16 21v-3a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v3M14 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0M17 14a4 4 0 0 1 4 4v3',spark:'M12 2l2 7 7 3-7 2-2 8-2-8-7-2 7-3z',refresh:'M20 8a8 8 0 1 0 0 8M20 3v5h-5',chart:'M4 20V10M10 20V4M16 20v-7M22 20H2',shield:'M12 3l8 3v6c0 5-4 8-8 10-4-2-8-5-8-10V6zM8 12l3 3 5-6'};
 function svg(tag,attrs={}){const n=document.createElementNS('http://www.w3.org/2000/svg',tag);for(const [k,v] of Object.entries(attrs))n.setAttribute(k,String(v));return n;}
 function icon(name){const s=svg('svg',{viewBox:'0 0 24 24',fill:'none',stroke:'currentColor','stroke-width':1.8,'stroke-linecap':'round','stroke-linejoin':'round','aria-hidden':'true'});s.append(svg('path',{d:icons[name]||icons.chart}));return s;}
 function button(label,fn,disabled=false,style=''){const n=el('button',label,'bi-button '+style);n.type='button';n.disabled=disabled;n.addEventListener('click',fn);return n;}
 function select(label,values,selected,fn){const l=el('label',undefined,'bi-filter');l.append(el('span',label));const n=el('select');for(const [value,text] of values){const o=el('option',text);o.value=String(value);n.append(o);}n.value=String(selected??'');n.disabled=busy||!model||!values.length;n.addEventListener('change',()=>fn(Number(n.value)));l.append(n);return l;}
 function section(title,note,symbol='chart'){const n=el('section',undefined,'bi-report'),hd=el('div',undefined,'bi-report-heading');hd.append(icon(symbol),el('h4',title));n.append(hd);if(note)n.append(el('p',note,'bi-note'));return n;}
 function toggle(items,value,fn){const g=el('div',undefined,'bi-segment');for(const [k,label] of items){const b=button(label,()=>fn(k));b.setAttribute('aria-pressed',String(k===value));g.append(b);}return g;}
 function spark(values){const s=svg('svg',{viewBox:'0 0 120 30',preserveAspectRatio:'none','aria-hidden':'true',class:'bi-spark'});const max=Math.max(1,...values),min=Math.min(0,...values),range=Math.max(1,max-min);const p=values.map((v,i)=>[i/Math.max(1,values.length-1)*120,27-(v-min)/range*24]);if(p.length>1){s.append(svg('polygon',{points:'0,30 '+p.map(x=>x.join(',')).join(' ')+' 120,30',fill:'currentColor',opacity:.09}),svg('polyline',{points:p.map(x=>x.join(',')).join(' '),stroke:'currentColor','stroke-width':1.7,fill:'none','vector-effect':'non-scaling-stroke'}));}return s;}
 function cards(items){const g=el('div',undefined,'bi-cards');for(const x of items){const c=el('article',undefined,'bi-card '+(x.tone||'violet')),t=el('div',undefined,'bi-card-label');t.append(el('span',x.label),icon(x.icon||'activity'));c.append(t,el('strong',x.value));if(x.note)c.append(el('span',x.note,'bi-card-note'));if(x.series?.length>1)c.append(spark(x.series));g.append(c);}return g;}
 function table(headers,rows){const wrap=el('div',undefined,'bi-table-wrap'),t=el('table',undefined,'bi-table'),head=el('thead'),body=el('tbody'),r=el('tr');for(const h of headers){const c=el('th',h);c.scope='col';r.append(c);}head.append(r);for(const row of rows){const rr=el('tr');row.forEach((v,i)=>{const c=el(i?'td':'th',String(v));if(!i)c.scope='row';rr.append(c);});body.append(rr);}t.append(head,body);wrap.append(t);return wrap;}
 function trendChart(rows,prior,fmt){const wrap=el('div',undefined,'bi-chart-scroll'),s=svg('svg',{viewBox:'0 0 900 270',role:'img','aria-label':tr('رسم الأداء الشهري','Monthly performance chart'),class:'bi-chart'}),months=monthNames(),max=Math.max(1,...rows.map(r=>r.v),...prior.map(r=>r.v)),step=810/Math.max(1,rows.length),x=i=>65+(i+.5)*step,y=v=>218-v/max*180;
  for(let i=0;i<=4;i++){const v=max*i/4,yy=y(v);s.append(svg('line',{x1:65,x2:875,y1:yy,y2:yy,class:'bi-gridline'}));const t=svg('text',{x:59,y:yy+4,'text-anchor':'end',class:'bi-axis'});t.textContent=fmt(v);s.append(t);}
  const points=[];rows.forEach((r,i)=>{const xx=x(i),b=svg('rect',{x:xx-Math.min(26,step*.29),y:y(r.v),width:Math.min(52,step*.58),height:Math.max(0,218-y(r.v)),rx:5,fill:'#7950d8',opacity:chosen===-1||chosen===r.m?'.9':'.35',tabindex:0,role:'button','aria-label':months[r.m-1]+' '+fmt(r.v)});const tip=svg('title');tip.textContent=months[r.m-1]+' — '+fmt(r.v);b.append(tip);const pick=()=>{chosen=chosen===r.m?-1:r.m;render();};b.addEventListener('click',pick);b.addEventListener('keydown',e=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();pick();}});s.append(b);const t=svg('text',{x:xx,y:243,'text-anchor':'middle',class:'bi-axis'});t.textContent=months[r.m-1];s.append(t);const p=prior.find(p=>p.m===r.m);if(p)points.push([xx,y(p.v)]);});
  if(points.length){s.append(svg('polyline',{points:points.map(p=>p.join(',')).join(' '),fill:'none',stroke:'#169e86','stroke-width':3,'stroke-dasharray':'6 4'}));for(const [xx,yy] of points)s.append(svg('circle',{cx:xx,cy:yy,r:4,fill:'#169e86'}));}
  wrap.append(s);return wrap;
 }
 function ranking(rows,fmt){const g=el('div',undefined,'bi-ranking'),max=Math.max(1,...rows.map(x=>x.value));if(!rows.length)g.append(el('p',tr('لا توجد بيانات لهذه الفترة.','No data for this period.'),'bi-note'));for(const r of rows){const line=el('div',undefined,'bi-rank-row'),track=el('div',undefined,'bi-track'),bar=el('span');bar.style.inlineSize=(r.value/max*100)+'%';track.append(bar);line.append(el('span',r.label,'bi-rank-name'),track,el('strong',fmt(r.value)));g.append(line);}return g;}
 function donut(r,total,activity,names){const box=el('div',undefined,'bi-donut'),s=svg('svg',{viewBox:'0 0 180 180',role:'img','aria-label':tr('توزيع المواعيد','Appointment distribution')});s.append(svg('circle',{cx:90,cy:90,r:66,fill:'none',stroke:'currentColor','stroke-opacity':.08,'stroke-width':24}));let start=0;const denominator=distMode==='count'?total:activity;C.KEYS.forEach((k,i)=>{const val=distMode==='count'?r[k].count:(i<2?r[k].cents:0);if(!denominator||!val)return;const ratio=val/denominator,c=svg('circle',{cx:90,cy:90,r:66,fill:'none',stroke:palette[i],'stroke-width':24,'stroke-dasharray':ratio*414.69+' 414.69','stroke-dashoffset':-start*414.69,transform:'rotate(-90 90 90)'});const title=svg('title');title.textContent=names[i]+' '+percent(val,denominator);c.append(title);s.append(c);start+=ratio;});const label=svg('text',{x:90,y:85,'text-anchor':'middle',class:'bi-donut-value'});label.textContent=distMode==='count'?num(total):new Intl.NumberFormat('en-US',{notation:'compact',maximumFractionDigits:1}).format(activity/100);const unit=svg('text',{x:90,y:105,'text-anchor':'middle',class:'bi-axis'});unit.textContent=distMode==='count'?tr('موعد','Appointments'):tr('ريال مسجل','Recorded SAR');s.append(label,unit);box.append(s);return box;}
 function render(){
  const h=host();if(!h)return;h.replaceChildren();h.hidden=!active||!window.PermissionEngine?.can?.(SCREEN,'view');if(h.hidden)return;
  const top=el('div',undefined,'bi-hero'),heading=el('div',undefined,'bi-hero-title'),filters=el('div',undefined,'bi-toolbar');heading.append(icon('chart'),el('div',undefined,'bi-hero-copy'));heading.lastChild.append(el('h3',tr('لوحة القيادة التنفيذية','Executive dashboard')),el('p',tr('متابعة النشاط والفوترة والتحصيل والمطابقة','Activity, billing, collections and reconciliation')));
  filters.append(select(tr('السنة','Year'),(model?.years??[]).map(y=>[y,String(y)]),year,y=>{year=y;month=0;chosen=-1;render();}),select(tr('الشهر','Month'),[[0,tr('جميع الشهور','All months')],...monthNames().map((n,i)=>[i+1,n])],month,m=>{month=m;chosen=-1;render();}));const refresh=button(tr('تحديث البيانات','Refresh data'),load,busy||!can()||!online(),'bi-primary');refresh.prepend(icon('refresh'));filters.append(refresh);top.append(heading,filters);h.append(top);
  const status=el('p',!can()?tr('يلزم تصريح عرض لوحة القيادة وتأكيد المواعيد وفواتير المبيعات.','Executive, confirmation and sales view permissions are required.'):!online()?tr('البيانات غير متاحة دون اتصال.','Data unavailable offline.'):busy?tr('جارٍ تحميل البيانات…','Loading data…'):error?tr('تعذرت قراءة البيانات كاملة. أعد التحديث.','Could not load complete data. Refresh to retry.'):model?tr('مصدر النشاط: بيتاتو • آخر قراءة: ','Activity source: PETATOE • Last read: ')+model.at:'','bi-status');status.setAttribute('role','status');h.append(status);
  if(busy){const skeleton=el('div',undefined,'bi-skeleton');for(let i=0;i<6;i++)skeleton.append(el('div'));h.append(skeleton);}
  if(!can()||!online()||busy||error||!model)return;
  if(year===null){h.append(el('p',tr('لا توجد بيانات في نطاقك.','No data in your scope.')));return;}
  const a=C.aggregate(model.visits,model.sales,year,month),r=a.rows,full=C.aggregate(model.visits,model.sales,year),pr=C.aggregate(model.visits,model.sales,year-1,month);
  const financialRow=financialAllowed()?model.financial.find(x=>x.period_year===year):null,fin=financialRow&&F?F.select(financialRow,month):null;
  const reg=model.registry?C.registry(model.registry,year,month):null,col=model.collections?C.collectionCohort(model.visits,model.sales,model.collections,year,month):null;
  const hasPrior=C.years(model.visits).includes(year-1),delta=(v,p)=>hasPrior&&p>0?((v-p)/p*100>=0?'+':'')+((v-p)/p*100).toFixed(1)+'% '+tr('عن الفترة المماثلة','vs comparable period'):tr('لا مقارنة متاحة','No comparable period');
  const kpi=[{label:tr('قيمة نشاط المواعيد','Appointment activity'),value:cash(a.activityCents),note:delta(a.activityCents,pr.activityCents),icon:'activity',series:full.monthly.map(x=>x.billed+x.without)},
   {label:tr('المواعيد المنفذة','Completed appointments'),value:num(a.executed),note:delta(a.executed,pr.executed),icon:'check',tone:'green',series:full.monthly.map(x=>x.executed)},
   {label:tr('فواتير العملاء الصادرة','Issued customer invoices'),value:reg?num(reg.billed):'—',note:reg?cash(reg.billedCents):tr('سجل الفواتير غير متاح','Registry unavailable'),icon:'receipt',tone:'blue'},
   {label:tr('مواعيد بدون فاتورة','Appointments without invoice'),value:num(r.without.count),note:cash(r.without.cents),icon:'calendar',tone:'amber',series:full.monthly.map(x=>x.without)},
   {label:tr('تحصيل المواعيد المغطاة','Covered appointment collections'),value:col&&col.covered?cash(col.paid):'—',note:col?num(col.covered)+' '+tr('موعد مغطى','covered appointments'):tr('غير متاح','Unavailable'),icon:'wallet',tone:'teal'},
   {label:tr('المصروفات — دفترة مؤقتًا','Expenses — Daftra temporarily'),value:fin?cash(fin.expenses):'—',note:fin?tr('تشمل تكلفة المبيعات','Includes cost of sales'):tr('لا توجد نسخة متاحة','No snapshot available'),icon:'receipt',tone:'rose',series:financialRow?.payload.months.map(x=>x.expenses)}];
  h.append(cards(kpi));
  const insight=section(tr('رؤى وتنبيهات ذكية','Operational insights'),tr('تحليل حسابي من بيانات بيتاتو، وليس تنبؤًا بالذكاء الاصطناعي.','Rule-based PETATOE analysis, not an AI prediction.'),'spark');insight.append(cards([{label:tr('مواعيد تحتاج مراجعة الربط','Appointments needing link review'),value:num(r.review.count),tone:'amber',icon:'shield',note:tr('بدون فاتورة اختيار مقصود، وليس خطأ','Intentional without-invoice is not an error')},{label:tr('نسبة التنفيذ','Completion share'),value:percent(a.executed,a.total),icon:'check',tone:'green'},{label:tr('متوسط قيمة الموعد المسجل','Average recorded appointment value'),value:r.billed.valued+r.without.valued?cash(Math.round(a.activityCents/(r.billed.valued+r.without.valued))):'—',icon:'activity'}]));h.append(insight);
  const trend=section(tr('تطور النشاط والمواعيد شهريًا','Monthly activity and appointments'),tr('حسب تاريخ الموعد المجدول؛ الضغط على الأعمدة يعرض قيمة الشهر دون تغيير بقية التقارير.','Scheduled appointment date; select a bar to inspect the month.'),'chart');
  const controls=el('div',undefined,'bi-chart-controls');controls.append(toggle([['activity',tr('قيمة النشاط','Activity value')],['count',tr('عدد المواعيد','Appointments')],['executed',tr('المنفذة','Completed')]],metric,k=>{metric=k;chosen=-1;render();}));const cb=button(tr('مقارنة بالفترة المماثلة','Compare equivalent period'),()=>{compare=!compare;render();},!hasPrior);cb.setAttribute('aria-pressed',String(compare));controls.append(cb);trend.append(controls);
  const val=x=>metric==='activity'?x.billed+x.without:metric==='count'?x.count:x.executed,fmt=v=>metric==='activity'?new Intl.NumberFormat('en-US',{notation:'compact',maximumFractionDigits:1}).format(v/100):num(v),rows=a.monthly.filter(x=>!month||x.month===month).map(x=>({m:x.month,v:val(x)}));trend.append(trendChart(rows,compare&&hasPrior?pr.monthly.map(x=>({m:x.month,v:val(x)})):[],fmt));if(chosen!==-1){const d=rows.find(x=>x.m===chosen);if(d)trend.append(el('p',monthNames()[chosen-1]+' • '+(metric==='activity'?cash(d.v):num(d.v)),'bi-detail'));}h.append(trend);
  const names=[tr('مؤكد بسجل فاتورة','Confirmed with invoice'),tr('مؤكد بدون فاتورة','Confirmed without invoice'),tr('تحتاج مراجعة الربط','Link review'),tr('غير مؤكد','Not confirmed'),tr('ملغى','Cancelled')],dist=section(tr('توزيع المواعيد حسب الفوترة','Appointments by billing status'),tr('القيمة المعروفة من بيتاتو شاملة الضريبة؛ الحالات غير المحسومة ليست صفرًا.','Known gross PETATOE values; unresolved values are not zero.'),'receipt');dist.append(toggle([['count',tr('العدد','Count')],['value',tr('القيمة','Value')]],distMode,k=>{distMode=k;render();}));
  const split=el('div',undefined,'bi-donut-layout'),rowsD=C.KEYS.map((k,i)=>[names[i],num(r[k].count),percent(r[k].count,a.total),i<2?cash(r[k].cents):'—',i<2?percent(r[k].cents,a.activityCents):'—']);split.append(donut(r,a.total,a.activityCents,names),table([tr('الحالة','Status'),tr('العدد','Count'),tr('نسبة العدد','Count share'),tr('القيمة','Value'),tr('نسبة القيمة','Value share')],[...rowsD,[tr('الإجمالي','Total'),num(a.total),percent(a.total,a.total),cash(a.activityCents),percent(a.activityCents,a.activityCents)]]));dist.append(split);h.append(dist);
  const finance=section(tr('التحصيل والذمم المالية','Collections and balances'),tr('بيتاتو: رصيد التحصيل المسجل للمواعيد المؤكدة ذات الطلب الواحد والفاتورة الواحدة؛ ليس إجمالي المقبوضات حسب تاريخ الدفع.','PETATOE: recorded collection balance for confirmed single-visit, single-invoice requests; not cash flow by payment date.'),'wallet');
  finance.append(cards([{label:tr('قيمة النشاط المغطى','Covered value'),value:col&&col.covered?cash(col.value):'—'},{label:tr('المحصل المسجل','Recorded collected'),value:col&&col.covered?cash(col.paid):'—',tone:'teal'},{label:tr('المتبقي على المواعيد المغطاة','Remaining covered amount'),value:col&&col.covered?cash(col.due):'—',tone:'amber'},{label:tr('تغطية المواعيد المؤكدة','Confirmed appointment coverage'),value:col?percent(col.covered,a.confirmed):'—',note:col?num(col.excluded)+' '+tr('مستبعدة من الحساب','excluded'):''}]));finance.append(el('p',tr('إجمالي تحصيل العملاء والمديونيات الكاملة ينتظر التحقق من سجل الحركات والتسويات والعقود.','Full customer collections and receivables await movement, settlement and contract validation.'),'bi-note'));h.append(finance);
  const expense=section(tr('المصروفات وتكلفة المبيعات','Expenses and cost of sales'),tr('مصدر المصروفات: دفترة مؤقتًا، لحين إضافة شاشة تقرير المصروفات داخل قسم دفترة والذكاء الاصطناعي.','Expense source: Daftra temporarily, until the expense report is added to the BI module.'),'wallet');expense.append(cards([{label:tr('إجمالي المصروفات','Total expenses'),value:fin?cash(fin.expenses):'—',tone:'rose',icon:'receipt'},{label:tr('تغطية التقرير','Report coverage'),value:fin?fin.from+' — '+fin.through:'—',note:financialRow?tr('آخر استخراج: ','Extracted: ')+new Date(financialRow.observed_at).toLocaleString('en-GB',{timeZone:'Asia/Riyadh'}):tr('لا توجد نسخة متاحة أو صلاحية','No snapshot or permission')}]));
  expense.append(el('p',tr('نسخة محفوظة من تقرير الاستحقاق التقديري. لا نطرح مصروفات الاستحقاق من قيمة النشاط الشاملة للضريبة لإنتاج ربح غير صحيح.','Stored estimated accrual report. Gross activity is not subtracted from accrual expenses to invent profit.'),'bi-note'));h.append(expense);
  const ops=section(tr('أداء الفرق','Team performance'),tr('عدد المواعيد المنفذة حسب الفريق؛ السيارة الحالية تظهر مع اسم الفريق دون تقرير مكرر.','Completed appointments by team; current vehicle shown with team name.'),'users');ops.append(ranking(a.teams.map(x=>({label:(model.teams.get(x.id)?.name??tr('غير متاح','Unavailable'))+(model.teams.get(x.id)?.car_name?' · '+model.teams.get(x.id).car_name:''),value:x.count})),num));h.append(ops);
  const services=section(tr('أداء الخدمات — أعلى 5','Service performance — top 5'),tr('حسب كمية بنود سجلات المبيعات المرتبطة، دون افتراض توزيع الخصم أو الربحية.','By linked sales-line quantity; no assumed discount allocation or profit.'),'chart');const ids=new Set(a.salesIds),totals=new Map();for(const l of model.lines){if(!ids.has(l.sales_invoice_id)||!l.service_type_id)continue;const q=Number(l.quantity);if(Number.isSafeInteger(q)&&q>0)totals.set(l.service_type_id,(totals.get(l.service_type_id)||0)+q);}services.append(ranking([...totals].sort((a,b)=>b[1]-a[1]).slice(0,5).map(([id,value])=>({label:model.serviceNames.get(id)??tr('خدمة غير متاحة','Unavailable service'),value})),num));h.append(services);
  const heat=section(tr('أوقات الذروة','Peak appointment times'),tr('المواعيد غير الملغاة حسب اليوم والساعة المجدولة.','Non-cancelled appointments by scheduled weekday and hour.'),'calendar'),hm=C.heatmap(model.visits,year,month),days=ar()?['الأحد','الإثنين','الثلاثاء','الأربعاء','الخميس','الجمعة','السبت']:['Sun','Mon','Tue','Wed','Thu','Fri','Sat'];heat.append(cards([{label:tr('أعلى فترة طلب','Peak demand'),value:hm.peak?days[hm.peak.day]+' '+String(hm.peak.hour).padStart(2,'0')+':00':'—',note:hm.peak?num(hm.peak.count)+' '+tr('موعد','appointments'):''},{label:tr('مواعيد بوقت معروف','Appointments with known time'),value:num(hm.count),note:num(hm.missing)+' '+tr('بدون وقت محدد','without time')}]));
  const hw=el('div',undefined,'bi-chart-scroll'),grid=el('div',undefined,'bi-heatmap');grid.append(el('span',''));for(let j=0;j<24;j++)grid.append(el('span',String(j).padStart(2,'0'),'bi-heat-label'));hm.cells.forEach((row,i)=>{grid.append(el('span',days[i],'bi-heat-day'));row.forEach((v,j)=>{const c=el('span',String(v),'bi-heat-cell');c.style.setProperty('--intensity',String(v/Math.max(1,hm.peak?.count??0)));c.title=days[i]+' '+String(j).padStart(2,'0')+':00 — '+v;grid.append(c);});});hw.append(grid);heat.append(hw);const legend=el('div',undefined,'bi-heat-legend');legend.append(el('span',tr('كثافة منخفضة','Low density')));for(const opacity of [0,.25,.5,.75,1]){const n=el('span','', 'bi-heat-cell');n.style.setProperty('--intensity',String(opacity));legend.append(n);}legend.append(el('span',tr('كثافة مرتفعة','High density')));heat.append(legend);h.append(heat);
  const clients=section(tr('العملاء وتكرار الحجز','Customers and repeat bookings'),tr('من تاريخ المواعيد المتاح في بيتاتو، وليس معدل احتفاظ طويل الأجل.','From available PETATOE appointment history, not long-term retention.'),'users'),cc=C.customers(model.visits,year,month);clients.append(cards([{label:tr('العملاء المخدومون','Customers served'),value:num(cc.total),icon:'users'},{label:tr('أول زيارة مسجلة','First recorded visit'),value:num(cc.fresh),tone:'blue'},{label:tr('عملاء متكررون','Repeat customers'),value:num(cc.repeat),tone:'green'},{label:tr('نسبة العملاء المتكررين','Repeat customer share'),value:percent(cc.repeat,cc.total),tone:'teal'}]));h.append(clients);
  const forecast=section(tr('التنبؤات والمستهدفات','Forecasts and targets'),tr('الرسم يعرض الأداء التاريخي الفعلي فقط. المستهدف والتنبؤ غير متاحين حتى اعتماد بياناتهما ومنهجيتهما.','Chart shows actual history only. Targets and forecasts are unavailable until approved inputs and methods exist.'),'activity');forecast.append(cards([{label:tr('النشاط المسجل','Recorded activity'),value:cash(a.activityCents)},{label:tr('المستهدف المعتمد','Approved target'),value:'—'},{label:tr('التوقع','Forecast'),value:'—'}]),trendChart(a.monthly.filter(x=>!month||x.month===month).map(x=>({m:x.month,v:x.billed+x.without})),[],v=>new Intl.NumberFormat('en-US',{notation:'compact',maximumFractionDigits:1}).format(v/100)));h.append(forecast);
  const recon=section(tr('ملخص المطابقة مع دفترة','Daftra reconciliation summary'),tr('دفترة للرقابة والمطابقة فقط. بدون فاتورة لا تدخل في المطابقة. لا نعلن التطابق دون فحص المستندات.','Daftra for reconciliation only. Without-invoice excluded. No match claim without document evidence.'),'shield');recon.append(cards([{label:tr('فواتير بيتاتو الصادرة','PETATOE issued invoices'),value:reg?num(reg.billed):'—',icon:'receipt'},{label:tr('فواتير متطابقة مع دفترة','Matched Daftra invoices'),value:'—',tone:'green'},{label:tr('فروق مؤكدة','Verified discrepancies'),value:'—',tone:'amber'},{label:tr('حالة المطابقة','Reconciliation status'),value:tr('غير متحقق','Not verified'),tone:'blue'}]));h.append(recon);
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
    read(()=>db.from('installation_execution_visits').select('id,installation_request_id,scheduled_date,scheduled_time,status,completed_at,installation_team_id,request:installation_requests!inner(id,customer_id,representative_id)').order('id')),
    read(()=>db.from('sales_invoices').select('id,installation_request_id,installation_execution_visit_id,invoice_number,invoice_amount,final_amount,tax_rate,is_without_invoice,status,source_type,representative_id').eq('status','صادرة').eq('source_type','installation').order('id'))
   ]);if(!current(s,u))return;
   const allowed=id=>window.KYUMDataAccessScope.allowsRepresentative(id,scope);
   const visits=v.filter(x=>x.request&&allowed(x.request.representative_id)),vIds=new Set(visits.map(x=>x.id));
   const sales=ss.filter(x=>vIds.has(x.installation_execution_visit_id)&&allowed(x.representative_id));
   const ids=sales.map(x=>x.id);const lineResult=await B.byIds(ids,batch=>db.from('sales_invoice_services').select('id,sales_invoice_id,service_type_id,quantity').in('sales_invoice_id',batch).order('id'));
   if(!current(s,u))return;if(lineResult.error||!Array.isArray(lineResult.data))throw Error('BI_LINES');
   const [names,teams]=await Promise.all([read(()=>db.from('installation_service_types').select('id,name').order('id')),read(()=>db.from('installation_teams').select('id,name,car_name').order('id'))]);
   if(!current(s,u))return;
   let registry=null,collections=null;
   try{
    const rows=await window.SalesInvoicesService?.list?.({force:true});
    const status=window.SalesInvoicesService?.getReadStatus?.('list');
    if(!current(s,u))return;
    if(Array.isArray(rows)&&status&&!status.stale&&status.source!=='cache'){
     // Canonical sales registry applies its own permission and data scope.
     registry=rows.filter(x=>x.isHistorical?scope.mode==='all':allowed(x.representativeId));
     C.registry(registry,thisYear());
    }
   }catch{}
   try{
    const reqIds=[...new Set(visits.map(x=>x.installation_request_id))];
    const result=await B.byIds(reqIds,batch=>db.from('installation_request_collection').select('installation_request_id,amount_collected').in('installation_request_id',batch).order('installation_request_id'));
    if(!current(s,u))return;
    if(!result.error&&Array.isArray(result.data))collections=result.data;
   }catch{}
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
   const ys=[...new Set([...C.years(visits),...(registry??[]).filter(x=>x.status==='صادرة'&&/^\d{4}-\d{2}-\d{2}$/.test(x.invoiceDate)).map(x=>Number(x.invoiceDate.slice(0,4))),...(financialAllowed()&&F?F.years(financial):[])])].sort((a,b)=>b-a);year=ys.includes(year)?year:C.chooseYear(ys,thisYear());
   if(year!==null)C.aggregate(visits,sales,year,month);
   model={visits,sales,lines:lineResult.data,years:ys,financial,financialError,registry,collections,serviceNames:new Map(names.map(x=>[x.id,x.name])),teams:new Map(teams.map(x=>[x.id,x])),at:new Date().toLocaleString('en-GB',{timeZone:'Asia/Riyadh'})};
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
