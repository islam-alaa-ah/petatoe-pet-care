/* Executive BI: scoped, session-bound read-only dashboard; no financial dispatch. */
(function(){
 'use strict';
 const SCREEN='daftraExecutive',C=window.PetatoeExecutiveCore,F=window.PetatoeFinancialBI;
 const host=()=>document.getElementById('daftraExecutiveDashboard');
 const ar=()=>!document.documentElement.lang?.startsWith('en');
 const tr=(a,b)=>ar()?a:b;
 const profile=()=>window.CustomerAuth?.getState?.().profile;
 const can=()=>Boolean(profile()?.is_active===true&&profile()?.id&&window.PermissionEngine?.can?.(SCREEN,'view')&&window.PermissionEngine?.can?.('salesInvoices','view')&&window.PermissionEngine?.can?.('installationCompletion','view'));
 const financialAllowed=()=>can()&&profile()?.role==='super_admin';
 const online=()=>navigator.onLine!==false&&!window.CustomerAuth?.getState?.()?.offline;
 let active=false,seq=0,owner=null,model=null,busy=false,error='',year=null,month=0,metric='sales',compare=false,distMode='count',registryDistMode='count',chosen=-1;
 const el=(tag,text,cls)=>{const n=document.createElement(tag);if(text!==undefined)n.textContent=text;if(cls)n.className=cls;return n;};
 const integerFormat=new Intl.NumberFormat('en-US',{maximumFractionDigits:0}),moneyFormat=new Intl.NumberFormat('en-US',{minimumFractionDigits:2,maximumFractionDigits:2});
 const num=n=>integerFormat.format(n);
 const cash=n=>moneyFormat.format(n/100)+' '+tr('ر.س','SAR');
 const percent=(a,b)=>b?((100*a/b).toFixed(1)+'%'):'—';
 const monthLabels=new Map();
 const monthNames=()=>{const locale=ar()?'ar-SA-u-ca-gregory-nu-latn':'en';if(!monthLabels.has(locale)){const fmt=new Intl.DateTimeFormat(locale,{month:'short',calendar:'gregory',timeZone:'UTC'});monthLabels.set(locale,Array.from({length:12},(_,i)=>fmt.format(new Date(Date.UTC(2020,i,1)))));}return monthLabels.get(locale);};
 const syncTime=ms=>new Date(ms).toLocaleString('en-GB',{timeZone:'Asia/Riyadh'});
 const thisYear=()=>Number(new Intl.DateTimeFormat('en',{year:'numeric',timeZone:'Asia/Riyadh'}).format(new Date()));
 const current=(s,u)=>active&&seq===s&&owner===u&&profile()?.id===u&&can()&&online();
 let expenseImportDirty=false;
 const derived=C.createDashboardMemo();
 const memo=(m,key,compute)=>derived.read(m,JSON.stringify([owner,m.role,m.scopeKey,financialAllowed()]),key,compute);
 function clear(){derived.clear();clearTargets();hideTip();seq++;owner=profile()?.id??null;model=null;busy=false;error='';year=null;month=0;metric='sales';compare=false;distMode='count';registryDistMode='count';chosen=-1;}

 const palette=['#7950d8','#e99736','#d65c71','#4288c9','#9aa4b8'];
 const icons={activity:'M3 17l5-5 4 3 8-10M16 5h4v4',calendar:'M4 5h16v16H4zM4 9h16M8 3v4M16 3v4',check:'M4 12l5 5L20 6',receipt:'M6 3h12v18l-3-2-3 2-3-2-3 2zM9 8h6M9 12h6',wallet:'M3 6h17v14H3zM15 11h6v5h-6z',users:'M16 21v-3a4 4 0 0 0-4-4H8a4 4 0 0 0-4 4v3M14 7a4 4 0 1 1-8 0 4 4 0 0 1 8 0M17 14a4 4 0 0 1 4 4v3',spark:'M12 2l2 7 7 3-7 2-2 8-2-8-7-2 7-3z',refresh:'M20 8a8 8 0 1 0 0 8M20 3v5h-5',chart:'M4 20V10M10 20V4M16 20v-7M22 20H2',shield:'M12 3l8 3v6c0 5-4 8-8 10-4-2-8-5-8-10V6zM8 12l3 3 5-6'};
 function svg(tag,attrs={}){const n=document.createElementNS('http://www.w3.org/2000/svg',tag);for(const [k,v] of Object.entries(attrs))n.setAttribute(k,String(v));return n;}
 function icon(name){const s=svg('svg',{viewBox:'0 0 24 24',fill:'none',stroke:'currentColor','stroke-width':1.8,'stroke-linecap':'round','stroke-linejoin':'round','aria-hidden':'true'});s.append(svg('path',{d:icons[name]||icons.chart}));return s;}
 function button(label,fn,disabled=false,style=''){const n=el('button',label,'bi-button '+style);n.type='button';n.disabled=disabled;n.addEventListener('click',fn);return n;}
 function select(label,values,selected,fn){const l=el('label',undefined,'bi-filter');l.append(el('span',label));const n=el('select');for(const [value,text] of values){const o=el('option',text);o.value=String(value);n.append(o);}n.value=String(selected??'');n.disabled=!model||!values.length;n.addEventListener('change',()=>fn(Number(n.value)));l.append(n);return l;}
 function section(title,note,symbol='chart'){const n=el('section',undefined,'bi-report'),hd=el('div',undefined,'bi-report-heading');hd.append(icon(symbol),el('h4',title));n.append(hd);if(note)n.append(el('p',note,'bi-note'));return n;}
 function toggle(items,value,fn){const g=el('div',undefined,'bi-segment');for(const [k,label] of items){const b=button(label,()=>fn(k));b.setAttribute('aria-pressed',String(k===value));g.append(b);}return g;}
 function spark(values){const s=svg('svg',{viewBox:'0 0 120 30',preserveAspectRatio:'none','aria-hidden':'true',class:'bi-spark'});const max=Math.max(1,...values),min=Math.min(0,...values),range=Math.max(1,max-min);const p=values.map((v,i)=>[i/Math.max(1,values.length-1)*120,27-(v-min)/range*24]);if(p.length>1){s.append(svg('polygon',{points:'0,30 '+p.map(x=>x.join(',')).join(' ')+' 120,30',fill:'currentColor',opacity:.09}),svg('polyline',{points:p.map(x=>x.join(',')).join(' '),stroke:'currentColor','stroke-width':1.7,fill:'none','vector-effect':'non-scaling-stroke'}));}return s;}

 // A single viewport-clamped tooltip, shared by all dashboard values.
 let tipNode=null,tipAnchor=null,tipTimer=null;
 function hideTip(){if(tipTimer!==null){clearTimeout(tipTimer);tipTimer=null;}tipAnchor?.removeAttribute?.('aria-describedby');tipAnchor=null;if(tipNode){tipNode.remove();tipNode=null;}}
 function deferHide(){if(tipTimer!==null)clearTimeout(tipTimer);tipTimer=setTimeout(hideTip,160);}
 function showTip(anchor,text){
  if(!active||!can()||!anchor.isConnected||!text)return;hideTip();
  const frame=host()?.getBoundingClientRect(),viewport=window.visualViewport;
  if(!frame)return;
  const vl=viewport?.offsetLeft??0,vt=viewport?.offsetTop??0,vw=viewport?.width??window.innerWidth,vh=viewport?.height??window.innerHeight;
  const bounds={left:Math.max(vl,frame.left),right:Math.min(vl+vw,frame.right),top:Math.max(vt,frame.top),bottom:Math.min(vt+vh,frame.bottom)};
  const w=bounds.right-bounds.left-16,h=bounds.bottom-bounds.top-16;if(w<45||h<35)return;
  tipNode=el('div',text,'petatoe-bi-tooltip');tipNode.id='petatoe-bi-tooltip';tipNode.setAttribute('role','tooltip');tipNode.dir=ar()?'rtl':'ltr';
  tipNode.style.maxWidth=Math.min(w,340)+'px';tipNode.style.maxHeight=h+'px';tipNode.style.visibility='hidden';document.body.append(tipNode);
  const size=tipNode.getBoundingClientRect(),p=C.tooltipPlacement(anchor.getBoundingClientRect(),bounds,size.width,size.height);
  tipNode.style.left=p.left+'px';tipNode.style.top=p.top+'px';tipNode.style.visibility='visible';tipAnchor=anchor;
  anchor.setAttribute('aria-describedby',tipNode.id);
  tipNode.addEventListener('pointerenter',()=>{if(tipTimer!==null){clearTimeout(tipTimer);tipTimer=null;}});
  tipNode.addEventListener('pointerleave',deferHide);
 }
 function explain(node,text,interactive=false){
  if(!interactive)node.setAttribute('tabindex','0');
  node.setAttribute('data-bi-tip','true');
  node.addEventListener('pointerenter',()=>showTip(node,text));
  node.addEventListener('pointerleave',deferHide);
  node.addEventListener('focus',()=>showTip(node,text));
  node.addEventListener('blur',deferHide);
  if(!interactive)node.addEventListener('click',()=>showTip(node,text));
  node.addEventListener('keydown',e=>{if(e.key==='Escape')hideTip();else if(!interactive&&(e.key==='Enter'||e.key===' ')){e.preventDefault();showTip(node,text);}});
 }
 window.addEventListener('resize',hideTip);window.addEventListener('scroll',e=>{if(tipNode&&(!e.target?.nodeType||!tipNode.contains(e.target)))hideTip();},true);
 window.visualViewport?.addEventListener('resize',hideTip);window.visualViewport?.addEventListener('scroll',hideTip);
 document.addEventListener('pointerdown',e=>{if(tipNode&&(!e.target?.nodeType||(!tipNode.contains(e.target)&&!tipAnchor?.contains(e.target))))hideTip();},true);
 document.addEventListener('keydown',e=>{if(e.key==='Escape')hideTip();});
 const periodText=()=>String(year)+' • '+(month?monthNames()[month-1]:tr('جميع الشهور','All months'));
 const tipBase=()=>tr('الفترة: ','Period: ')+periodText()+'\n'+tr('آخر مزامنة للوحة: ','Dashboard sync: ')+(model?.at??'—');
 const tipFor=x=>{
  const labels=[
   ['قيمة نشاط المواعيد','Appointment activity','بيتاتو: مجموع القيم الشاملة للضريبة للمواعيد المؤكدة ذات سجل مبيعات واحد صالح. لا يشمل التاريخي غير المرتبط بالتنفيذ.','PETATOE: gross linked sales for confirmed appointments with one valid sales record; excludes unrelated historical records.'],
   ['المواعيد المنفذة','Completed appointments','بيتاتو: المواعيد المؤكدة أو المسجل لها وقت اكتمال، باستثناء الملغاة، حسب تاريخ الموعد المجدول.','PETATOE: confirmed or completed visits, excluding cancelled, by scheduled date.'],
   ['فواتير العملاء الصادرة','Issued customer invoices','بيتاتو: عدد الفواتير الصادرة وقيمتها شاملة الضريبة من سجل الفواتير الحالي والتاريخي؛ دون سجلات بدون فاتورة.','PETATOE: current and historical issued invoice count and gross value; excludes without-invoice records.'],
   ['مواعيد بدون فاتورة','Appointments without invoice','بيتاتو: مواعيد مؤكدة ذات سجل مبيعات مصنف بدون فاتورة، والقيمة شاملة الضريبة. الاختيار مقصود وليس خطأ.','PETATOE: confirmed visits with an explicit without-invoice sales record, gross. Intentional, not an error.'],
   ['تحصيل المواعيد المغطاة','Covered appointment collections','بيتاتو: مجموع التحصيل المسجل للمواعيد المؤكدة ذات الطلب الواحد وسجل المبيعات الواحد والتحصيل المرتبط؛ ليس إجمالي المقبوضات.','PETATOE: recorded collections for confirmed single-visit requests with one linked sale and collection; not total cash receipts.'],
   ['المصروفات — دفترة مؤقتًا','Expenses — Daftra temporarily','دفترة مؤقتًا: المصروفات وتكلفة المبيعات من تقرير الاستحقاق المحفوظ. ليس استخراجًا مباشرًا عند تحديث العرض.','Daftra temporarily: expenses and cost of sales from stored accrual report; not a live report extraction.'],
   ['الربحية التقديرية','Estimated profitability','صافي فواتير بيتاتو المطابقة لدليل دفترة قبل الضريبة + المبيعات بدون فاتورة شاملة الضريبة − مصروفات دفترة. لا يمثل صافي الربح المحاسبي النهائي.','Matched PETATOE pre-tax invoices + gross without-invoice sales − Daftra expenses. Not final accounting profit.'],
   ['مواعيد تحتاج مراجعة الربط','Appointments needing link review','بيتاتو: مواعيد مؤكدة لم يتثبت لها سجل مبيعات واحد صالح؛ بدون فاتورة لا تعتبر خطأ.','PETATOE: confirmed appointments without one valid linked sale; intentional without-invoice is not an error.'],
   ['نسبة التنفيذ','Completion share','عدد المواعيد المنفذة ÷ إجمالي المواعيد المجدولة × 100.','Completed appointments / all scheduled appointments × 100.'],
   ['متوسط قيمة الموعد المسجل','Average recorded appointment value','قيمة النشاط الشاملة للضريبة ÷ عدد المواعيد المؤكدة ذات القيمة المعروفة.','Known gross activity / number of confirmed visits with known values.'],
   ['إجمالي قيمة السجلات','Total registry value','بيتاتو: قيمة سجلات المبيعات بفواتير وبدون فاتورة، شاملة الضريبة؛ لا تُجمع مع قيمة نشاط المواعيد.','PETATOE: gross invoice and without-invoice registry values; do not add to appointment activity.'],
   ['قيمة السجلات بفواتير','Invoiced registry value','بيتاتو: قيمة الفواتير الصادرة شاملة الضريبة حسب تاريخ الفاتورة؛ تشمل التاريخي.','PETATOE: gross issued invoices by invoice date, including historical.'],
   ['قيمة السجلات بدون فاتورة','Without-invoice registry value','بيتاتو: مجموع القيمة الشاملة للضريبة لسجلات المبيعات بدون فاتورة فقط.','PETATOE: gross sum of explicitly without-invoice sales records only.'],
   ['سجلات غير محسومة','Unresolved records','سجلات لا تستوفي شروط تحديد الفوترة أو القيمة؛ لا تعد صفرًا.','Records with unresolved invoice classification or amount; not zero.'],
   ['قيمة النشاط المغطى','Covered value','بيتاتو: إجمالي قيمة سجلات المبيعات الشاملة للضريبة للمواعيد التي تدخل في مجموعة التحصيل المغطاة.','PETATOE: gross sales value for covered collection cohort.'],
   ['المحصل المسجل','Recorded collected','بيتاتو: مجموع amount_collected للطلبات المؤهلة؛ يشمل أي زيادة مسجلة، ولا يعبر عن تاريخ قبض مستقل.','PETATOE: sum of amount_collected for eligible requests, including recorded excess; not cash receipt-date reporting.'],
   ['المتبقي على المواعيد المغطاة','Remaining covered amount','مجموع المتبقي الموجب لكل موعد: الحد الأكبر بين صفر والقيمة ناقص التحصيل. لا تخصم زيادة موعد من مديونية موعد آخر.','Sum of positive balances per visit: max(0, value minus collection). No cross-visit offset.'],
   ['زيادة التحصيل المسجلة','Recorded collection excess','مجموع الزيادة الموجبة لكل موعد: الحد الأكبر بين صفر والتحصيل ناقص القيمة؛ معروض منفصلًا ولا يغير القيود.','Sum of positive collection excess per visit: max(0, collected minus value); separate, no ledger changes.'],
   ['تغطية المواعيد المؤكدة','Confirmed appointment coverage','المواعيد المغطاة ÷ جميع المواعيد المؤكدة × 100. المستبعدة لا تدخل في مبالغ المجموعة.','Covered visits / all confirmed visits × 100; excluded visits do not enter cohort values.'],
   ['مجمع النقدية التاريخي المستورد','Imported historical cash aggregate','بيتاتو: صفوف مجمع النقدية التاريخية منفصلة عن سجل الفواتير والتحصيل؛ لا تضاف للربحية أو للتحصيل بدون مطابقة.','PETATOE historical cash aggregate rows, separate from registry and collections; not added without reconciliation.'],
   ['إجمالي المصروفات','Total expenses','دفترة مؤقتًا: المصروفات وتكلفة المبيعات في النسخة المحفوظة للفترة الموضحة.','Daftra temporarily: expenses and cost of sales from stored report for stated coverage.'],
   ['تغطية التقرير','Report coverage','الفترة المحاسبية الفعلية التي تغطيها نسخة مصروفات دفترة المحفوظة.','Actual accounting date range covered by stored Daftra expense report.'],
   ['صافي الفواتير المطابقة قبل الضريبة','Matched invoices before tax','بيتاتو: الصافي قبل الضريبة لفواتير لها تطابق رقم وتاريخ وقيمة فريد في نسخة دفترة المقروءة.','PETATOE pre-tax amount for uniquely matched invoice number, date and gross in Daftra read cache.'],
   ['المبيعات بدون فاتورة شاملة الضريبة','Gross without-invoice sales','بيتاتو: سجلات المبيعات الصادرة المصنفة بدون فاتورة، شاملة الضريبة، ضمن تغطية المصروفات.','PETATOE: active explicitly without-invoice gross sales within expense coverage.'],
   ['قيمة فواتير مستبعدة من التقدير','Invoice value excluded from estimate','القيمة المعروفة شاملة الضريبة لسجلات لم يثبت تطابقها أو صافيها؛ ليست فرقًا محاسبيًا مؤكدًا.','Known gross value of unresolved matches or net amounts; not a verified accounting discrepancy.'],
   ['أعلى فترة طلب','Peak demand','بيتاتو: أكبر عدد مواعيد غير ملغاة في خلية اليوم وإحدى ساعات الجلسات المعتمدة.','PETATOE: maximum count of non-cancelled visits by weekday and displayed approved session hour.'],
   ['مواعيد بوقت معروف','Appointments with known time','بيتاتو: المواعيد غير الملغاة ذات ساعة مجدولة صالحة.','PETATOE: non-cancelled appointments with valid scheduled time.'],
   ['العملاء المخدومون','Customers served','بيتاتو: عملاء فريدون مرتبطون بمواعيد منفذة في الفترة.','PETATOE: unique linked customers with completed visits in period.'],
   ['أول زيارة مسجلة','First recorded visit','بيتاتو: عملاء أول زيارة منفذة لهم ضمن التاريخ المتاح تقع في الفترة.','PETATOE: first recorded completed visit within available history is in period.'],
   ['عملاء متكررون','Repeat customers','بيتاتو: عملاء لهم أكثر من زيارة في الفترة أو زيارة مسجلة أقدم منها.','PETATOE: customers with repeated visits in period or an earlier recorded visit.'],
   ['نسبة العملاء المتكررين','Repeat customer share','العملاء المتكررون ÷ العملاء المخدومون؛ ليس معدل احتفاظ طويل الأجل.','Repeat customers / served customers; not long-term retention.'],
   ['عملاء مرتبطون بسجل','Linked customers','بيتاتو: عملاء فريدون لهم سجلات مبيعات مرتبطة، بما فيها التاريخي.','PETATOE: unique linked sales registry customers, including history.'],
   ['أول سجل خلال الفترة','First recorded sale in period','بيتاتو: أول سجل مبيعات في التاريخ المتاح للعميل يقع في الفترة.','PETATOE: customer first available sales record is in period.'],
   ['عملاء بسجلات متكررة','Customers with repeat records','بيتاتو: عميل له أكثر من سجل في الفترة أو سجل سابق، وليس عدد الزيارات.','PETATOE: repeat sales records in period or earlier record; not visits.'],
   ['سجلات دون عميل مرتبط','Records without linked customer','بيتاتو: سجلات مبيعات لا تحتوي معرف عميل مرتبط.','PETATOE: sales records without a linked customer ID.'],
   ['المستهدف المعتمد','Approved target','غير متاح حتى اعتماد مستهدف إداري للفترة.','Unavailable until a management target is approved.'],
   ['التوقع','Forecast','تقدير إحصائي مع اختبار رجعي؛ لا ضمان لنتائج مستقبلية.','Statistical estimate with backtesting, not a guarantee.'],
   ['فواتير بيتاتو الصادرة','PETATOE issued invoices','بيتاتو: الفواتير الصادرة من السجل الحالي والتاريخي، بدون سجلات بدون فاتورة.','PETATOE: issued invoices from current and historical registry, excluding without-invoice.'],
   ['فواتير متطابقة مع دفترة','Matched Daftra invoices','تطابق فريد لرقم الفاتورة وتاريخها وقيمتها الشاملة للضريبة في النسخة المقروءة من دفترة. ليس تدقيق حالة الفاتورة أو المرتجع.','Unique match of invoice number, date and gross in Daftra read cache; not invoice-status or return audit.'],
   ['فروق مؤكدة','Verified discrepancies','غير متاحة حتى اكتمال المطابقة التفصيلية. عدم العثور على تطابق في الكاش ليس فرقًا مؤكدًا.','Unavailable until full reconciliation; unmatched cache records are not verified discrepancies.'],
   ['حالة المطابقة','Reconciliation status','مراجعة مستندات من نسخة دفترة المخزنة؛ لا تعني تطابقًا نهائيًا كاملًا.','Stored Daftra evidence; not full final reconciliation.'],
   ['مبيعات السجل الفعلية','Actual registry sales','بيتاتو: إجمالي المبيعات المسجلة الحالية والتاريخية شاملة الضريبة.','PETATOE: actual gross current and historical sales registry.'],
   ['النشاط المسجل','Recorded activity','بيتاتو: القيمة الشاملة للضريبة للمواعيد المؤكدة ذات سجل مبيعات مؤهل.','PETATOE: gross value of confirmed visits with an eligible linked sale.']
  ];
  const row=labels.find(r=>x.label===tr(r[0],r[1]));
  return [x.label+' — '+x.value,x.tip??(row?tr(row[2],row[3]):tr('قيمة من المصدر الموضح في التقرير.','Value from the source stated in this report.')),x.note,tipBase()].filter(Boolean).join('\n');
 };
 function cards(items){const g=el('div',undefined,'bi-cards');for(const x of items){const c=el('article',undefined,'bi-card '+(x.tone||'violet')),t=el('div',undefined,'bi-card-label');t.append(el('span',x.label),icon(x.icon||'activity'));c.append(t,el('strong',x.value));if(x.note)c.append(el('span',x.note,'bi-card-note'));if(x.series?.length>1)c.append(spark(x.series));explain(c,tipFor(x));g.append(c);}return g;}
 function table(headers,rows){const wrap=el('div',undefined,'bi-table-wrap'),t=el('table',undefined,'bi-table'),head=el('thead'),body=el('tbody'),r=el('tr');for(const h of headers){const c=el('th',h);c.scope='col';r.append(c);}head.append(r);for(const row of rows){const rr=el('tr');row.forEach((v,i)=>{const c=el(i?'td':'th',String(v));if(!i)c.scope='row';else explain(c,String(row[0])+' — '+headers[i]+': '+String(v)+'\n'+tr('المصدر: بيتاتو؛ العدد والنسبة والقيمة حسب نوع السجل الموضح في التقرير. النسبة من الإجمالي المعروض.','Source: PETATOE; count, share and amount for the record type in the report; share of displayed total.')+'\n'+tipBase());rr.append(c);});body.append(rr);}t.append(head,body);wrap.append(t);return wrap;}
 function trendChart(rows,prior,fmt,interactive=true,exact=fmt){const wrap=el('div',undefined,'bi-chart-scroll'),s=svg('svg',{viewBox:'0 0 900 270',role:'img','aria-label':tr('رسم الأداء الشهري','Monthly performance chart'),class:'bi-chart'}),months=monthNames(),max=Math.max(1,...rows.map(r=>r.v),...prior.map(r=>r.v)),min=Math.min(0,...rows.map(r=>r.v),...prior.map(r=>r.v)),plotLeft=104,plotRight=875,step=(plotRight-plotLeft)/Math.max(1,rows.length),x=i=>plotLeft+(i+.5)*step,y=v=>218-(v-min)/(max-min)*180;
  for(let i=0;i<=4;i++){const v=min+(max-min)*i/4,yy=y(v);s.append(svg('line',{x1:plotLeft,x2:plotRight,y1:yy,y2:yy,class:'bi-gridline'}));const t=svg('text',{x:plotLeft-12,y:yy+4,direction:'ltr','text-anchor':'end',class:'bi-axis bi-axis-number'});t.textContent=fmt(v);s.append(t);}
  const points=[];rows.forEach((r,i)=>{const xx=x(i),b=svg('rect',{x:xx-Math.min(26,step*.29),y:Math.min(y(r.v),y(0)),width:Math.min(52,step*.58),height:Math.abs(y(0)-y(r.v)),rx:5,fill:r.v<0?'#d65c71':'#7950d8',opacity:chosen===-1||chosen===r.m?'.9':'.35',...(interactive?{tabindex:0,role:'button'}:{}),'aria-label':months[r.m-1]+' '+fmt(r.v)});explain(b,months[r.m-1]+' '+year+' — '+exact(r.v)+'\n'+tr('المصدر: بيتاتو؛ المؤشر المختار حسب التاريخ الموضح في التقرير.','Source: PETATOE; selected metric by report date basis.')+'\n'+tipBase(),interactive);const pick=()=>{chosen=chosen===r.m?-1:r.m;render();};if(interactive){b.addEventListener('click',pick);b.addEventListener('keydown',e=>{if(e.key==='Enter'||e.key===' '){e.preventDefault();pick();}});}s.append(b);const t=svg('text',{x:xx,y:243,'text-anchor':'middle',class:'bi-axis bi-axis-month'});t.textContent=months[r.m-1];s.append(t);const p=prior.find(p=>p.m===r.m);if(p)points.push([xx,y(p.v)]);});
  if(points.length){s.append(svg('polyline',{points:points.map(p=>p.join(',')).join(' '),fill:'none',stroke:'#169e86','stroke-width':3,'stroke-dasharray':'6 4'}));for(const [xx,yy] of points){const p=svg('circle',{cx:xx,cy:yy,r:5,fill:'#169e86'});const index=rows.findIndex((_,i)=>x(i)===xx),row=prior.find(a=>a.m===rows[index]?.m);if(row)explain(p,months[row.m-1]+' '+(year-1)+' — '+exact(row.v)+'\n'+tr('الفترة المقارنة — بيتاتو','Comparison period — PETATOE'));s.append(p);}}
  wrap.append(s);return wrap;
 }
 function ranking(rows,fmt){const g=el('div',undefined,'bi-ranking'),max=Math.max(1,...rows.map(x=>x.value));if(!rows.length)g.append(el('p',tr('لا توجد بيانات لهذه الفترة.','No data for this period.'),'bi-note'));for(const r of rows){const line=el('div',undefined,'bi-rank-row'),track=el('div',undefined,'bi-track'),bar=el('span');bar.style.inlineSize=(r.value/max*100)+'%';track.append(bar);line.append(el('span',r.label,'bi-rank-name'),track,el('strong',fmt(r.value)));explain(line,r.label+' — '+fmt(r.value)+'\n'+tr('المصدر: بيتاتو؛ عدد المواعيد المنفذة أو كمية بنود الخدمات حسب عنوان التقرير.','Source: PETATOE; completed visit count or service-line quantity according to report.')+'\n'+tipBase());g.append(line);}return g;}
 function donut(r,total,activity,names,registryMode=false){const mode=registryMode?registryDistMode:distMode,box=el('div',undefined,'bi-donut'),s=svg('svg',{viewBox:'0 0 180 180',role:'img','aria-label':registryMode?tr('توزيع سجل المبيعات','Sales registry distribution'):tr('توزيع المواعيد','Appointment distribution')});s.append(svg('circle',{cx:90,cy:90,r:66,fill:'none',stroke:'currentColor','stroke-opacity':.08,'stroke-width':24}));let start=0;const denominator=mode==='count'?total:activity;C.KEYS.forEach((k,i)=>{const val=mode==='count'?r[k].count:(i<2?r[k].cents:0);if(!denominator||!val)return;const ratio=val/denominator,c=svg('circle',{cx:90,cy:90,r:66,fill:'none',stroke:palette[i],'stroke-width':24,'stroke-dasharray':ratio*414.69+' 414.69','stroke-dashoffset':-start*414.69,transform:'rotate(-90 90 90)'});explain(c,names[i]+' — '+(mode==='count'?num(val):cash(val))+' • '+percent(val,denominator)+'\n'+tr('المصدر: بيتاتو. النسبة من إجمالي المؤشر المختار؛ القيمة المعروفة شاملة الضريبة.','Source: PETATOE. Share of selected total; known gross amount.')+'\n'+tipBase());s.append(c);start+=ratio;});const label=svg('text',{x:90,y:85,direction:'ltr','text-anchor':'middle',class:'bi-donut-value'});label.textContent=mode==='count'?num(total):new Intl.NumberFormat('en-US',{notation:'compact',maximumFractionDigits:1}).format(activity/100);const unit=svg('text',{x:90,y:105,'text-anchor':'middle',class:'bi-axis'});unit.textContent=mode==='count'?(registryMode?tr('سجل مبيعات','Sales records'):tr('موعد','Appointments')):tr('ريال مسجل','Recorded SAR');explain(label,tr('الإجمالي','Total')+' — '+(mode==='count'?num(total):cash(activity))+'\n'+tipBase());s.append(label,unit);box.append(s);return box;}
function collectionDetails(finance,model,year,month){
  if(!model.operationsAvailable||!Array.isArray(model.collections))return;
  const d=memo(model,'collection-detail:'+year+':'+month,()=>C.collectionBreakdown(model.visits,model.sales,model.collections,year,month));
  if(!d.total.covered&&!d.total.excluded)return;
  finance.append(el('h4',tr('تفصيل الأرصدة حسب نوع الفوترة','Balances by invoice type')));
  const table=(headers,rows)=>{const w=el('div',undefined,'bi-chart-scroll'),tb=el('table',undefined,'data-table'),head=el('thead'),hr=el('tr');headers.forEach(x=>hr.append(el('th',x)));head.append(hr);tb.append(head);const body=el('tbody');for(const row of rows){const trw=el('tr');row.forEach(x=>trw.append(el('td',x)));body.append(trw);}tb.append(body);w.append(tb);return w;};
  const hdr=[tr('الفئة','Category'),tr('مواعيد مغطاة','Covered'),tr('قيمة النشاط','Value'),tr('المحصل المسجل','Recorded collected'),tr('المتبقي','Remaining'),tr('زيادة التحصيل','Excess')];
  finance.append(table(hdr,[['billed',tr('بفاتورة','With invoice')],['without',tr('بدون فاتورة','Without invoice')]].map(([k,label])=>{const r=d.groups[k];return [label,num(r.covered),cash(r.value),cash(r.paid),cash(r.due),cash(r.excess)];})));
  finance.append(cards([{label:tr('مسدد دون زيادة','Settled'),value:num(d.status.settled)},{label:tr('تحصيل جزئي','Partial'),value:num(d.status.partial),tone:'amber'},{label:tr('غير محصل','Unpaid'),value:num(d.status.unpaid),tone:'rose'},{label:tr('زيادة تحصيل','Excess'),value:num(d.status.excess),tone:'teal'}]));
  finance.append(el('h4',tr('أرصدة المواعيد حسب شهر الجدولة','Appointment balances by scheduled month')));
  finance.append(table([tr('الشهر','Month'),...hdr.slice(1),tr('مستبعد','Excluded')],d.monthly.filter(x=>!month||x.month===month).map(r=>[monthNames()[r.month-1],num(r.covered),cash(r.value),cash(r.paid),cash(r.due),cash(r.excess),num(r.excluded)])));
  finance.append(el('p',tr('الرصيد هنا هو المتبقي المسجل وقت المزامنة حسب شهر الموعد، لا تاريخ الاستحقاق أو القبض. ليس كشف حساب العميل أو أعمار الديون؛ العقود والدفعات المقدمة والتسويات لا تضاف دون مطابقة مستقلة.','Balances are recorded at snapshot time by scheduled month, not due date or receipt date. This is not a customer ledger or aging report; contracts, advances and settlements are not added without independent reconciliation.'),'bi-note'));
 }
 
function monthlyProfitTable(expense,model,financialRow,year,month,evidence){
  if(!financialAllowed()||!financialRow||!F||!Array.isArray(model.registry))return;
  const rows=memo(model,'monthly-profit:'+year+':'+month,()=>C.monthlyProfitAnalysis(model.registry,financialRow,F,year,month,evidence));if(!rows?.length)return;
  expense.append(el('h4',tr('الربحية التشغيلية التقديرية حسب الشهر','Estimated operational profitability by month')));
  expense.append(el('p',tr('نفس المعادلة المعتمدة أعلاه. أساس الإيراد التشغيلي: صافي الفواتير قبل الضريبة بعد التسويات + المبيعات بدون فاتورة شاملة الضريبة. كل شهر مقيد بتاريخ تغطية مصروفاته، ولا تستخدم بيانات دفترة كمصدر للمبيعات. الهامش تقديري وليس محاسبيًا نهائيًا.','Same approved formula above. Operational revenue basis: pre-tax invoices net of adjustments + gross without-invoice sales. Each month is capped by its expense coverage date; Daftra is not the sales source. Margin is an estimate, not final accounting margin.'),'bi-note'));
  const wrap=el('div',undefined,'bi-chart-scroll'),tb=el('table',undefined,'data-table'),head=el('thead'),hr=el('tr');
  for(const h of [tr('الشهر','Month'),tr('حتى تاريخ','Through'),tr('التغطية','Coverage'),tr('أساس الإيراد','Revenue basis'),tr('المصروفات','Expenses'),tr('الربح التقديري','Estimated profit'),tr('الهامش التقديري','Estimated margin'),tr('أدلة الربط','Link evidence')])hr.append(el('th',h));head.append(hr);tb.append(head);
  const body=el('tbody');for(const r of rows){const line=el('tr');for(const value of [monthNames()[r.month-1],r.through,r.full?tr('كامل','Complete'):tr('جزئي','Partial'),r.revenue===null?'—':cash(r.revenue),cash(r.expenses),r.amount===null?'—':cash(r.amount),r.margin===null?'—':r.margin.toFixed(1)+'%',r.amount===null?tr('غير كافية','Insufficient'):r.verified?tr('أدلة مطابقة','Matched evidence'):tr('مشروط','Conditional')])line.append(el('td',value));body.append(line);}
  tb.append(body);wrap.append(tb);expense.append(wrap);
 }
 
 // Targets are management configuration, independent of the read-only sales/financial snapshots.
 let targetRows=null,targetDraft=null,targetEditYear=null,targetBusy=false,targetMsg='',targetEpoch=0;
 const targetFields='period_year,monthly_cents,revision,updated_at';
 function clearTargets(){targetEpoch++;targetRows=null;targetDraft=null;targetEditYear=null;targetBusy=false;targetMsg='';}
 const targetAllowed=()=>active&&online()&&financialAllowed()&&profile()?.is_active===true&&model?.role==='super_admin'&&window.KYUMDataAccessScope?.current?.(profile()?.id)?.mode==='all'&&model.scopeKey===JSON.stringify(['all',[...(window.KYUMDataAccessScope.current(profile().id)?.representativeIds||[])].sort()]);
 function targetToday(){const p=new Intl.DateTimeFormat('en',{year:'numeric',month:'2-digit',day:'2-digit',timeZone:'Asia/Riyadh'}).formatToParts(new Date());return ['year','month','day'].map(k=>p.find(x=>x.type===k)?.value).join('-');}
 function targetGuard(g,u){return targetEpoch===g&&profile()?.id===u&&targetAllowed();}
 function setTargetDraft(y){targetEditYear=y;const row=targetRows?.find(r=>r.period_year===y);targetDraft=(row?.monthly_cents??Array(12).fill(null)).map(v=>v===null?'':(v/100).toFixed(2));}
 async function readTargets(){
  if(!targetAllowed()||targetBusy)return;
  const g=++targetEpoch,u=profile().id;targetBusy=true;targetMsg='';targetRows=null;targetDraft=null;render();
  try{const S=window.KYUMDataAccessScope,s=await bounded(()=>S.resolve({domain:'customers',requireFresh:true}),12000,'target scope');if(s?.mode!=='all'||!targetGuard(g,u))throw Error('scope');
   const r=await bounded(()=>window.customerSupabase.from('petatoe_bi_sales_targets').select(targetFields).order('period_year'),10000,'targets');
   if(!targetGuard(g,u))return;
   if(r.error||!Array.isArray(r.data)||!r.data.every(C.validTarget)||new Set(r.data.map(x=>x.period_year)).size!==r.data.length)throw Error('targets');
   targetRows=r.data;setTargetDraft(targetEditYear??year??thisYear());
  }catch(_){if(targetGuard(g,u))targetMsg=tr('تعذر قراءة المستهدفات؛ أعد المحاولة.','Targets could not be read; retry.');}
  finally{if(targetEpoch===g){targetBusy=false;if(active&&can())render();}}
 }
 async function saveTargets(){
  if(!targetAllowed()||targetBusy||!Array.isArray(targetRows)||!targetDraft)return;
  const values=targetDraft.map(C.parseTarget);
  if(values.some(x=>x===undefined)){targetMsg=tr('أدخل مبلغًا موجبًا بحد أقصى منزلتين عشريتين، أو اترك الشهر فارغًا.','Use a positive amount with at most two decimals, or leave a month blank.');render();return;}
  const y=targetEditYear,old=targetRows.find(r=>r.period_year===y);
  if(!old&&values.every(x=>x===null)){targetMsg=tr('لم يتم تحديد أي مستهدف؛ لا يوجد تغيير للحفظ.','No target entered; nothing to save.');render();return;}
  if(old&&JSON.stringify(old.monthly_cents)===JSON.stringify(values)){targetMsg=tr('لا توجد تغييرات للحفظ.','No changes to save.');render();return;}
  const u=profile().id,g=++targetEpoch;targetBusy=true;targetMsg='';render();
  try{const S=window.KYUMDataAccessScope,s=await bounded(()=>S.resolve({domain:'customers',requireFresh:true}),12000,'target scope');if(s?.mode!=='all'||!targetGuard(g,u))throw Error('scope');
   const table=window.customerSupabase.from('petatoe_bi_sales_targets');
   const r=await bounded(()=>old?table.update({monthly_cents:values}).eq('period_year',y).eq('revision',old.revision).select(targetFields):table.insert({period_year:y,monthly_cents:values}).select(targetFields),15000,'save targets');
   if(!targetGuard(g,u))return;
   if(r.error||!Array.isArray(r.data)||r.data.length!==1||!C.validTarget(r.data[0])||r.data[0].period_year!==y||r.data[0].revision!==(old?old.revision+1:1)||JSON.stringify(r.data[0].monthly_cents)!==JSON.stringify(values))throw Error('save unconfirmed');
   targetRows=[...targetRows.filter(x=>x.period_year!==y),r.data[0]];setTargetDraft(y);targetMsg=tr('تم حفظ المستهدفات والتحقق من النسخة المحفوظة.','Targets saved and returned revision verified.');
  }catch(_){if(targetGuard(g,u)){targetRows=null;targetDraft=null;targetMsg=tr('تعذر تأكيد الحفظ أو تغيرت النسخة من مستخدم آخر. أعد قراءة المستهدفات قبل إعادة المحاولة.','Save unconfirmed or another user changed the revision. Reload targets before retrying.');}}
  finally{if(targetEpoch===g){targetBusy=false;if(active&&can())render();}}
 }
 function targetPanel(h){
  if(!targetAllowed())return;
  const p=section(tr('مستهدفات المبيعات وقياس الأداء','Sales targets and performance'),tr('المبيعات الفعلية من سجل بيتاتو شاملة الضريبة، بفواتير وبدون فاتورة وبعد التسويات التاريخية. المستهدفات إعداد إداري فقط؛ لا تدخل في الفواتير أو المحاسبة.','Actual PETATOE registry sales include VAT, invoiced and unbilled sales, net of historical adjustments. Targets are management configuration, never accounting entries.'),'activity');
  p.id='bi08-targets';p.append(button(tr('قراءة / تحديث المستهدفات','Read / refresh targets'),readTargets,targetBusy));
  if(targetBusy)p.append(el('p',tr('جارٍ التحقق…','Verifying…'),'bi-note'));
  if(targetMsg)p.append(el('p',targetMsg,'bi-note'));
  if(!targetRows){h.append(p);return;}
  const today=targetToday(),plan=targetRows.find(r=>r.period_year===year),performance=m=>memo(model,'target:'+year+':'+m+':'+today+':'+JSON.stringify(plan??null),()=>C.targetPerformance(model.registry,plan,year,m,today)),v=performance(month),amount=x=>x==null?'—':cash(x),ratio=x=>x==null?'—':x.toFixed(1)+'%';
  if(v){
   p.append(cards([{label:tr('المبيعات الفعلية المسجلة','Actual recorded sales'),value:amount(v.actual),note:tr('حسب الفلتر ووقت مزامنة السجل','Based on filter and registry snapshot')},{label:tr('المستهدف المعتمد','Approved target'),value:amount(v.target),note:month?tr('مستهدف الشهر الكامل','Full-month target'):v.configured+'/12 '+tr('شهرًا محددًا','months configured')},{label:tr('نسبة الإنجاز','Achievement'),value:ratio(v.achievement),tone:v.achievement!=null&&v.achievement>=100?'green':'amber'},{label:tr('المتبقي لتحقيق المستهدف','Remaining to target'),value:amount(v.remaining),tone:'teal'}]));
   if(!month&&v.configured>0&&v.configured<12)p.append(el('p',tr('مجموع المستهدفات المحددة فقط: ','Configured targets only: ')+amount(v.configuredTotal)+' • '+tr('لا يُعرض مستهدف سنوي أو نسبة إنجاز سنوية قبل تحديد الشهور الـ12.','Annual target and annual achievement require all 12 months.'),'bi-note'));
   p.append(el('p',tr('الأشهر المستقبلية والمبيعات غير المتحققة من السجل لا تُحسب صفرًا. نسبة الإنجاز مقابل كامل مستهدف الفترة، وليست توقعًا أو قياسًا خطيًا للوقت.','Future months and unavailable registry amounts are not zero. Achievement is against the full period target, not a forecast or linear time-based pacing.'),'bi-note'));
   const w=el('div',undefined,'bi-chart-scroll'),tb=el('table',undefined,'data-table'),head=el('thead'),hr=el('tr');for(const x of [tr('الشهر','Month'),tr('المستهدف','Target'),tr('الفعلي','Actual'),tr('الإنجاز','Achievement'),tr('المتبقي','Remaining')])hr.append(el('th',x));head.append(hr);tb.append(head);
   const body=el('tbody');for(let m=1;m<=12;m++){if(month&&month!==m)continue;const r=performance(m),line=el('tr');for(const x of [monthNames()[m-1],amount(r?.target),amount(r?.actual),ratio(r?.achievement),amount(r?.remaining)])line.append(el('td',x));body.append(line);}tb.append(body);w.append(tb);p.append(w);
  }
  const editor=el('details',undefined,'bi-target-editor');editor.open=true;editor.append(el('summary',tr('إعداد المستهدفات الشهرية','Configure monthly targets')));
  editor.append(el('p',tr('اختر سنة التخطيط بشكل مستقل عن فلتر اللوحة (بما في ذلك السنة القادمة). اترك الشهر فارغًا إذا لم تعتمد مستهدفه. الحفظ دفعة واحدة لجميع الشهور.','Choose a planning year independently of the dashboard filter, including next year. Leave unapproved months blank. Save the entire year together.'),'bi-note'));
  const ys=[...new Set([...(model.years??[]),...targetRows.map(x=>x.period_year),thisYear(),Math.min(2100,thisYear()+1),targetEditYear])].filter(x=>Number.isInteger(x)&&x>=2025&&x<=2100).sort((a,b)=>b-a);
  const yr=el('label',undefined,'bi-filter');yr.append(el('span',tr('سنة التخطيط','Planning year')));const sel=el('select');for(const y of ys){const o=el('option',String(y));o.value=String(y);sel.append(o);}sel.value=String(targetEditYear);sel.disabled=targetBusy;sel.addEventListener('change',()=>{setTargetDraft(Number(sel.value));targetMsg='';render();});yr.append(sel);editor.append(yr);
  const grid=el('div',undefined,'bi-target-grid'),summary=el('p',undefined,'bi-note');const preview=()=>{const a=targetDraft.map(C.parseTarget),n=a.filter(x=>x!==null&&x!==undefined).length;summary.textContent=a.some(x=>x===undefined)?tr('راجع القيم المدخلة.','Check entered amounts.'):tr('مجموع المدخلات: ','Entered total: ')+cash(a.reduce((s,x)=>s+(x??0),0))+' • '+n+'/12';};
  for(let i=0;i<12;i++){const l=el('label',undefined,'bi-filter');l.append(el('span',monthNames()[i]+' — '+tr('ر.س','SAR')));const input=el('input');input.type='text';input.inputMode='decimal';input.maxLength=14;input.value=targetDraft[i];input.placeholder=tr('غير محدد','Not set');input.disabled=targetBusy;input.addEventListener('input',()=>{targetDraft[i]=input.value;preview();});l.append(input);grid.append(l);}
  editor.append(grid,summary);preview();editor.append(button(tr('حفظ مستهدفات السنة','Save annual plan'),saveTargets,targetBusy,'primary'));p.append(editor);h.append(p);
 }

 function forecastPanel(h){
  const p=section(tr('التوقعات والتحليل المبكر','Forecasts and early insights'),tr('تقدير إحصائي من آخر الأشهر المكتملة، مستقل عن المستهدفات. المقارنة بين آخر شهر ومتوسط 3 و6 أشهر باختبار رجعي لثلاث فترات، لكل أفق توقع. لا يعد وعدًا بنتيجة مستقبلية.','Statistical estimates from closed months, independent of targets. Last month, 3- and 6-month means are compared using three rolling backtests for each horizon. Not a guarantee of future results.'),'activity');
  p.id='bi08-forecast';
  const allowed=financialAllowed()&&profile()?.is_active===true&&window.KYUMDataAccessScope?.current?.(profile()?.id)?.mode==='all';
  if(!allowed||busy||error||!model?.complete||!Number.isFinite(model.syncedAt)||Date.now()-model.syncedAt>86400000||!Array.isArray(model.registry)){
   p.append(el('p',tr('التوقع يحتاج نسخة مكتملة حديثة وصلاحية الإدارة؛ أعد تحديث اللوحة.','Forecasts require a recent complete snapshot and admin access; refresh the dashboard.'),'bi-note'));h.append(p);return;
  }
  let report=null;try{const today=targetToday();report=memo(model,'forecast:'+today,()=>C.forecastReport(C.forecastInputs(model.registry,model.financial,F,today)));}catch(_){}
  if(!report){p.append(el('p',tr('تعذر التحقق من مدخلات التوقع.','Forecast inputs could not be validated.'),'bi-note'));h.append(p);return;}
  p.append(el('p',tr('التوقع يغطي الشهر الجاري والشهر التالي بناءً على آخر شهر مكتمل: ','Forecast covers the current and next month from the latest closed month: ')+report.last+' • '+tr('نسخة البيانات: ','Snapshot: ')+model.at+'. '+tr('مستقل عن فلتر السنة والشهر.','Independent of year/month filters.'),'bi-note'));
  const method=k=>({last:tr('آخر شهر','Last month'),mean3:tr('متوسط 3 أشهر','3-month mean'),mean6:tr('متوسط 6 أشهر','6-month mean')})[k]||'—';
  const fmt=x=>x==null?'—':cash(x),pc=x=>x==null?'—':x.toFixed(1)+'%';
  const table=(headers,rows)=>{const w=el('div',undefined,'bi-chart-scroll'),tb=el('table',undefined,'data-table'),hd=el('thead'),hr=el('tr');headers.forEach(x=>hr.append(el('th',x)));hd.append(hr);tb.append(hd);const body=el('tbody');for(const row of rows){const line=el('tr');row.forEach(x=>line.append(el('td',x)));body.append(line);}tb.append(body);w.append(tb);return w;};
  p.append(table([tr('الفترة','Period'),tr('المبيعات المتوقعة شاملة الضريبة','Expected gross sales'),tr('المصروفات المتوقعة','Expected expenses'),tr('الربح التشغيلي التقديري','Estimated operational profit')],report.periods.map(r=>[r.key,fmt(r.sales?.value),fmt(r.expenses?.value),fmt(r.profit)])));
  const sourceDates=(model.financial??[]).filter(x=>F?.validate(x)).map(x=>String(x.period_year)+': '+x.period_through+' ('+(x.source_version==='DAFTRA_ACCRUAL_XLS_V1'?tr('استيراد','Imported'):tr('استخراج','Extracted'))+' '+syncTime(Date.parse(x.observed_at))+')');if(sourceDates.length)p.append(el('p',tr('نسخ المصروفات المحفوظة (وليست تاريخ تحديث اللوحة): ','Stored expense snapshots (not dashboard refresh time): ')+sourceDates.join(' • '),'bi-note'));
  p.append(el('p',tr('الربح التقديري المتوقع = توقع أساس الإيراد التشغيلي المعتمد (قبل الضريبة للفواتير + بدون فاتورة شامل الضريبة) ناقص توقع المصروفات، فقط عند تطابق نافذة التدريب. المصروفات من نسخة دفترة المحفوظة. ليس ربحًا محاسبيًا نهائيًا.','Estimated profit uses forecast operational revenue (pre-tax invoices plus gross unbilled sales) less forecast expenses, only when training windows align. Expenses come from stored Daftra data. Not final accounting profit.'),'bi-note'));
  const details=el('details');details.append(el('summary',tr('منهج التوقع ونتائج الاختبار الرجعي','Forecast method and backtest results')));
  const lines=[];for(const r of report.periods)for(const [label,x] of [[tr('المبيعات','Sales'),r.sales],[tr('المصروفات','Expenses'),r.expenses],[tr('أساس الإيراد التشغيلي','Operational revenue basis'),r.revenue]])lines.push([r.key,label,method(x?.method),x?x.from+' — '+x.through:'—',pc(x?.error),x?fmt(x.lower)+' – '+fmt(x.upper):'—',x?x.candidates.map(c=>method(c.method)+': '+pc(c.error)).join(' / '):'—']);
  details.append(table([tr('الفترة','Period'),tr('المؤشر','Metric'),tr('النموذج','Model'),tr('أشهر التدريب','Training months'),tr('خطأ الاختبار WAPE','Backtest WAPE'),tr('نطاق استرشادي','Illustrative range'),tr('مقارنة النماذج','Model comparison')],lines));
  details.append(el('p',tr('يتطلب كل أفق 9 أو 10 أشهر متصلة موجبة، بحد أقصى 12. الصفر أو الشهر الناقص يقطع السلسلة. الخطأ هو مجموع الأخطاء المطلقة مقسومًا على القيم الفعلية في 3 اختبارات؛ النطاق = التقدير ± أكبر خطأ مطلق فيها، ليس فترة ثقة إحصائية. اختيار النموذج على نفس الاختبارات قد يقلل الخطأ الظاهر. لا يُعرض تقدير عند غياب الأدلة.','Each horizon needs 9 or 10 contiguous positive months, at most 12. Zero or missing months break the series. WAPE is total absolute error divided by actuals across three tests; the illustrative range is estimate ± largest absolute test error, not a confidence interval. Selecting a model on the same tests can underestimate error. No estimate without evidence.'),'bi-note'));p.append(details);
  if(report.alert){const a=report.alert;p.append(el('h4',tr('تنبيه هامش الربحية','Profit margin alert')),el('p',tr('تغير المصروفات النسبي تجاوز تغير الإيراد التشغيلي وانخفض الهامش التقديري بين ','Expense percentage change exceeded operational revenue percentage change and estimated margin fell between ')+a.prior+' / '+a.key+' • '+tr('تغير المصروفات: ','Expense change: ')+pc(a.expenseChange)+' • '+tr('تغير الإيراد: ','Revenue change: ')+pc(a.revenueChange)+' • '+tr('تغير الهامش بالنقاط المئوية: ','Margin change (percentage points): ')+a.marginChange.toFixed(1),'bi-note'));}
  else p.append(el('p',tr('تنبيه الهامش يظهر فقط عند توفر شهرين مكتملين متكافئين وحدوث تراجع الهامش مع تغير المصروفات النسبي بصورة أعلى من تغير الإيراد، حتى عند انخفاضهما معًا.','Margin alert appears only for two comparable closed months when expense percentage change exceeds revenue percentage change and margin falls, including when both decline.'),'bi-note'));
  h.append(p);
 }

 function reportShortcut(section,key,label){
  const resolve=()=>document.querySelector('button.nav-item[data-view="'+key+'"]');
  const permitted=()=>can()&&online()&&window.PermissionEngine?.can?.(key,'view')===true;
  const nav=resolve();if(!permitted()||!nav||nav.disabled||nav.hidden||nav.classList.contains('hidden'))return;
  const b=button(label,()=>{const n=resolve();if(permitted()&&n&&!n.disabled&&!n.hidden&&!n.classList.contains('hidden'))n.click();});b.classList.add('bi-report-shortcut');section.append(b);
 }
 function addDashboardNav(h,before){
  const links=[['summary',tr('الملخص','Overview')],['sales',tr('المبيعات','Sales')],['billing',tr('الفوترة','Billing')],['registry',tr('سجل المبيعات','Sales registry')],['finance',tr('التحصيل','Collections')],['expenses',tr('المصروفات والربحية','Expenses & profit')],['targets',tr('المستهدفات','Targets')],['forecast',tr('التوقعات','Forecast')],['operations',tr('التشغيل','Operations')],['reconciliation',tr('المطابقة','Reconciliation')]];
  const nav=el('nav',undefined,'bi-section-nav');nav.setAttribute('aria-label',tr('الانتقال إلى تقارير اللوحة','Jump to dashboard reports'));
  for(const [id,label] of links){const target=h.querySelector('#bi08-'+id);if(!target)continue;target.tabIndex=-1;nav.append(button(label,()=>{if(!active||!can()||!online()||!C.dashboardSnapshotAllowed(model,profile(),window.KYUMDataAccessScope?.current?.(owner),owner))return;const current=host()?.querySelector('#bi08-'+id);if(current){current.focus({preventScroll:true});current.scrollIntoView({block:'start',behavior:'auto'});}}));}
  h.insertBefore(nav,before);
 }
 function render(){
  hideTip();const h=host();if(!h)return;h.replaceChildren();h.hidden=!active||!window.PermissionEngine?.can?.(SCREEN,'view');if(h.hidden)return;
  const top=el('div',undefined,'bi-hero'),heading=el('div',undefined,'bi-hero-title'),filters=el('div',undefined,'bi-toolbar');heading.append(icon('chart'),el('div',undefined,'bi-hero-copy'));heading.lastChild.append(el('h3',tr('لوحة القيادة التنفيذية','Executive dashboard')),el('p',tr('متابعة النشاط والفوترة والتحصيل والمطابقة','Activity, billing, collections and reconciliation')));
  filters.append(select(tr('السنة','Year'),(model?.years??[]).map(y=>[y,String(y)]),year,y=>{year=y;month=0;chosen=-1;render();}),select(tr('الشهر','Month'),[[0,tr('جميع الشهور','All months')],...monthNames().map((n,i)=>[i+1,n])],month,m=>{month=m;chosen=-1;render();}));const refresh=button(tr('تحديث البيانات','Refresh data'),load,busy||!can()||!online(),'bi-primary');refresh.prepend(icon('refresh'));filters.append(refresh);top.append(heading,filters);h.append(top);
  const status=el('p',!can()?tr('يلزم تصريح عرض لوحة القيادة وتأكيد المواعيد وفواتير المبيعات.','Executive, confirmation and sales view permissions are required.'):!online()?tr('البيانات غير متاحة دون اتصال.','Data unavailable offline.'):busy?(model?tr('جارٍ مزامنة البيانات — عرض نسخة آخر مزامنة: ','Syncing — showing last synchronized snapshot: ')+model.at:tr('جارٍ تحميل البيانات…','Loading data…')):error?(model?tr('تعذر إكمال المزامنة؛ يتم عرض آخر بيانات ناجحة. ','Sync incomplete; displaying last successful data. ')+model.at:tr('تعذرت قراءة البيانات. أعد التحديث.','Could not load data. Refresh to retry.')):model?tr('مصدر النشاط: بيتاتو • آخر مزامنة للوحة: ','Activity source: PETATOE • Last dashboard sync: ')+model.at+' • '+model.syncLabel:'','bi-status');status.setAttribute('role','status');h.append(status);
  if(busy&&!model){const skeleton=el('div',undefined,'bi-skeleton');for(let i=0;i<6;i++)skeleton.append(el('div'));h.append(skeleton);}
  if(!can()||!online()||!model){derived.clear();return;}
  if(!C.dashboardSnapshotAllowed(model,profile(),window.KYUMDataAccessScope?.current?.(owner),owner)){derived.clear();clearTargets();h.append(el('p',tr('يجب التحقق من نطاق الصلاحيات قبل عرض البيانات.','Data is hidden until permission scope is verified.'),'bi-note'));return;}
  if(year===null){h.append(el('p',tr('لا توجد بيانات في نطاقك.','No data in your scope.')));return;}
  const ag=(y,m=0)=>memo(model,'aggregate:'+y+':'+m,()=>C.aggregate(model.visits,model.sales,y,m)),registryFor=(y,m=0)=>model.registry?memo(model,'registry:'+y+':'+m,()=>C.registry(model.registry,y,m)):null;
  const a=ag(year,month),r=a.rows,full=ag(year),pr=ag(year-1,month);
  const financialRow=financialAllowed()?model.financial.find(x=>x.period_year===year):null,fin=financialRow&&F?F.select(financialRow,month):null;
  const reg=registryFor(year,month),col=model.collections?memo(model,'cohort:'+year+':'+month,()=>C.collectionCohort(model.visits,model.sales,model.collections,year,month)):null;
  const hasOps=model.operationsAvailable&&a.total>0,history=model.history?memo(model,'history:'+year+':'+month,()=>C.historicalSummary(model.history,year,month)):null,regPrior=registryFor(year-1,month);
  const evidence=model.profitEvidence?.find(x=>x.from===financialRow?.period_from),match=financialAllowed()&&fin?memo(model,'profit-evidence:'+year+':'+month,()=>C.profitEstimate(evidence,fin,year,month)):null;
  const profit=financialAllowed()&&fin&&model.registry?memo(model,'profit:'+year+':'+month,()=>C.registryProfit(model.registry,fin,year,month,evidence)):null;
  const profitTip=profit?tr('تقدير من كامل سجل بيتاتو قبل الضريبة (مشروط بتأكيد ارتباط الفواتير بدفترة).','Full PETATOE registry estimate before tax, conditional on confirming invoice links to Daftra.')+'\n'+tr('صافي الفواتير الموجبة: ','Positive invoice net: ')+cash(profit.positiveNet)+'\n'+tr('تسويات تاريخية سالبة غير مصنفة: ','Unclassified negative historical adjustments: ')+cash(profit.adjustmentNet)+'\n'+tr('مبيعات بدون فاتورة شاملة الضريبة: ','Gross without-invoice sales: ')+cash(profit.withoutGross)+'\n'+tr('المصروفات من دفترة: ','Daftra expenses: ')+cash(profit.expenses)+'\n'+tr('المطابقة الدقيقة: ','Exact matches: ')+(match?num(match.count):'—')+' / '+num(profit.count)+'\n'+tr('الفترة: ','Coverage: ')+profit.from+' — '+profit.through+'\n'+tr('فروق المطابقة لا تخصم المبيعات تلقائيًا؛ لا يعد ربحًا محاسبيًا نهائيًا.','Matching differences do not automatically remove sales; not final accounting profit.'):tr('لا توجد بيانات سجل ومصروفات صالحة للفترة.','Valid registry and expenses unavailable for period.');
  const collectionTip=col?tr('بيتاتو: تحصيل مسجل للمواعيد المؤكدة ذات طلب وموعد وسجل مبيعات واحد، وحركة تحصيل مرتبطة.','PETATOE: recorded collections for confirmed visits with one request, visit, linked sale and collection.')+'\n'+tr('المغطاة: ','Covered: ')+num(col.covered)+' / '+num(a.confirmed)+' • '+tr('المستبعدة: ','Excluded: ')+num(col.excluded)+'\n'+tr('متعددة المواعيد: ','Multiple visits: ')+num(col.reasons.multipleVisits)+' • '+tr('سجل مبيعات غير صالح: ','Invalid sale: ')+num(col.reasons.invalidSale)+' • '+tr('تحصيل مفقود: ','Missing collection: ')+num(col.reasons.missingCollection)+' • '+tr('مبلغ غير صالح: ','Invalid amount: ')+num(col.reasons.invalidAmount)+'\n'+tr('الزيادة: ','Excess: ')+cash(col.excess)+' ('+num(col.overpaid)+')':tr('لا توجد تغطية تحصيل موثقة.','No documented collection coverage.');
  const noOps=model.operationsAvailable?tr('لا توجد بيانات مواعيد تنفيذية لهذه الفترة','No execution appointment history for this period'):tr('مصدر المواعيد غير متاح حاليًا','Appointment source currently unavailable'),hasPrior=C.years(model.visits).includes(year-1),delta=(v,p)=>hasPrior&&p>0?((v-p)/p*100>=0?'+':'')+((v-p)/p*100).toFixed(1)+'% '+tr('عن نفس اختيار الشهور في السنة السابقة (لا يُوحّد الأيام)','vs same months last year (not elapsed-day aligned)'):tr('لا مقارنة متاحة','No comparable period');
  const kpi=[{label:tr('إجمالي مبيعات بيتاتو','Total PETATOE sales'),value:reg?cash(reg.total):'—',note:reg?tr('شامل الضريبة وبعد التسويات التاريخية','Gross, net of historical adjustments')+(reg.unknown?' • '+num(reg.unknown)+' '+tr('سجل غير محسوم','unresolved records'):''):tr('سجل الفواتير غير متاح','Registry unavailable'),icon:'activity',tone:reg?.unknown?'amber':'blue'},{label:tr('قيمة نشاط المواعيد','Appointment activity'),value:hasOps?cash(a.activityCents):'—',note:hasOps?delta(a.activityCents,pr.activityCents):noOps,icon:'activity',series:full.monthly.map(x=>x.billed+x.without)},
   {label:tr('المواعيد المنفذة','Completed appointments'),value:hasOps?num(a.executed):'—',note:hasOps?delta(a.executed,pr.executed):noOps,icon:'check',tone:'green',series:full.monthly.map(x=>x.executed)},
   {label:tr('فواتير العملاء الصادرة','Issued customer invoices'),value:reg?num(reg.billed):'—',note:reg?cash(reg.billedCents)+' • '+tr('قبل التسويات','Before adjustments'):tr('سجل الفواتير غير متاح','Registry unavailable'),icon:'receipt',tone:'blue'},
   {label:tr('مواعيد بدون فاتورة','Appointments without invoice'),value:hasOps?num(r.without.count):'—',note:hasOps?cash(r.without.cents):noOps,icon:'calendar',tone:'amber',series:full.monthly.map(x=>x.without)},
   {label:tr('تحصيل المواعيد المغطاة','Covered appointment collections'),value:col&&col.covered?cash(col.paid):'—',note:col?num(col.covered)+' / '+num(a.confirmed)+' '+tr('موعد مغطى','covered appointments'):tr('غير متاح','Unavailable'),tip:collectionTip,icon:'wallet',tone:'teal'},
   {label:tr('المصروفات — دفترة مؤقتًا','Expenses — Daftra temporarily'),value:fin?cash(fin.expenses):'—',note:fin?tr('تشمل تكلفة المبيعات','Includes cost of sales'):tr('لا توجد نسخة متاحة','No snapshot available'),icon:'receipt',tone:'rose',series:financialRow?.payload.months.map(x=>x.expenses)},{label:tr('الربحية التقديرية','Estimated profitability'),value:profit?cash(profit.amount):'—',note:profit?(profit.verified?tr('تقديرية حسب التغطية','Estimated for coverage'):tr('من كامل السجل — ارتباط دفترة قيد التحقق','Full registry — Daftra links pending verification'))+' • '+profit.through:tr('لا توجد أدلة كافية للفترة','Insufficient evidence for period'),tip:profitTip,icon:'activity',tone:profit&&!profit.verified?'amber':profit&&profit.amount<0?'rose':'green'}];
  const summary=cards(kpi);summary.id='bi08-summary';summary.tabIndex=-1;h.append(summary);
  const insight=section(tr('رؤى وتنبيهات ذكية','Operational insights'),tr('تحليل حسابي من بيانات بيتاتو، وليس تنبؤًا بالذكاء الاصطناعي.','Rule-based PETATOE analysis, not an AI prediction.'),'spark');insight.append(cards([{label:tr('مواعيد تحتاج مراجعة الربط','Appointments needing link review'),value:hasOps?num(r.review.count):'—',tone:'amber',icon:'shield',note:tr('بدون فاتورة اختيار مقصود، وليس خطأ','Intentional without-invoice is not an error')},{label:tr('نسبة التنفيذ','Completion share'),value:hasOps?percent(a.executed,a.total):'—',icon:'check',tone:'green'},{label:tr('متوسط قيمة الموعد المسجل','Average recorded appointment value'),value:r.billed.valued+r.without.valued?cash(Math.round(a.activityCents/(r.billed.valued+r.without.valued))):'—',icon:'activity'}]));h.append(insight);
  const trend=section(tr('تطور المبيعات والنشاط شهريًا','Monthly sales and activity'),tr('المبيعات حسب تاريخ الفاتورة من سجل بيتاتو الحالي والتاريخي؛ المواعيد حسب تاريخ الجدولة. المقارنة لنفس اختيار الشهور في السنة السابقة، وليست مقارنة بنفس الأيام المنقضية للشهر أو السنة الجارية.','Sales by invoice date from the current and historical PETATOE registry; visits by scheduled date. Comparison uses the same month selection last year, not elapsed-day alignment for an open month or year.'),'chart');
  const controls=el('div',undefined,'bi-chart-controls');controls.append(toggle([['sales',tr('مبيعات فواتير العملاء','Customer invoice sales')],['activity',tr('قيمة نشاط المواعيد','Appointment activity')],['count',tr('عدد المواعيد','Appointments')],['executed',tr('المنفذة','Completed')]],metric,k=>{metric=k;chosen=-1;render();}));
  const salesMetric=metric==='sales',available=salesMetric?!!reg:hasOps,previousAvailable=salesMetric?!!regPrior&&(regPrior.billed+regPrior.without)>0:hasPrior;
  const cb=button(tr('مقارنة بالسنة السابقة','Compare previous year'),()=>{compare=!compare;render();},!previousAvailable);cb.setAttribute('aria-pressed',String(compare));controls.append(cb);trend.append(controls);
  const moneyMetric=salesMetric||metric==='activity',fmt=v=>moneyMetric?new Intl.NumberFormat('en-US',{notation:'compact',maximumFractionDigits:1}).format(v/100):num(v);
  const val=x=>metric==='activity'?x.billed+x.without:metric==='count'?x.count:x.executed;
  const rows=(salesMetric?(reg?.monthly??[]).map((v,i)=>({m:i+1,v})):a.monthly.map(x=>({m:x.month,v:val(x)}))).filter(x=>!month||x.m===month);
  const past=salesMetric?(regPrior?.monthly??[]).map((v,i)=>({m:i+1,v})):pr.monthly.map(x=>({m:x.month,v:val(x)}));
  if(available){trend.append(trendChart(rows,compare&&previousAvailable?past:[],fmt,true,moneyMetric?cash:num));if(chosen!==-1){const d=rows.find(x=>x.m===chosen);if(d)trend.append(el('p',monthNames()[chosen-1]+' • '+(moneyMetric?cash(d.v):num(d.v)),'bi-detail'));}}
  else trend.append(el('p',salesMetric?tr('سجل فواتير العملاء غير متاح','Customer invoice registry unavailable'):noOps,'bi-note'));trend.id='bi08-sales';h.append(trend);
  const names=[tr('مؤكد بسجل فاتورة','Confirmed with invoice'),tr('مؤكد بدون فاتورة','Confirmed without invoice'),tr('تحتاج مراجعة الربط','Link review'),tr('غير مؤكد','Not confirmed'),tr('ملغى','Cancelled')],dist=section(tr('توزيع المواعيد حسب الفوترة','Appointments by billing status'),tr('القيمة المعروفة من بيتاتو شاملة الضريبة؛ الحالات غير المحسومة ليست صفرًا.','Known gross PETATOE values; unresolved values are not zero.'),'receipt');if(!hasOps)dist.append(el('p',noOps+' • '+tr('راجع توزيع سجلات المبيعات أدناه.','See the sales registry distribution below.'),'bi-note'));else{dist.append(toggle([['count',tr('العدد','Count')],['value',tr('القيمة','Value')]],distMode,k=>{distMode=k;render();}));
  const split=el('div',undefined,'bi-donut-layout'),rowsD=C.KEYS.map((k,i)=>[names[i],num(r[k].count),percent(r[k].count,a.total),i<2?cash(r[k].cents):'—',i<2?percent(r[k].cents,a.activityCents):'—']);split.append(donut(r,a.total,a.activityCents,names),table([tr('الحالة','Status'),tr('العدد','Count'),tr('نسبة العدد','Count share'),tr('القيمة','Value'),tr('نسبة القيمة','Value share')],[...rowsD,[tr('الإجمالي','Total'),num(a.total),percent(a.total,a.total),cash(a.activityCents),percent(a.activityCents,a.activityCents)]]));dist.append(split);}dist.id='bi08-billing';h.append(dist);
  const salesReport=section(tr('المبيعات من سجل فواتير العملاء','Sales from customer invoice registry'),tr('المصدر: شاشة فواتير العملاء في بيتاتو، بما فيها السجلات التاريخية المتاحة. التاريخ هو تاريخ الفاتورة؛ لا تُجمع هذه القيمة مع قيمة نشاط المواعيد.','Source: PETATOE customer invoice registry, including available historical records. Invoice date; do not add to appointment activity.'),'receipt');
  salesReport.append(cards([{label:tr('قيمة السجلات بفواتير','Invoiced registry value'),value:reg?cash(reg.billedCents):'—',tone:'blue',note:reg?num(reg.billed)+' '+tr('فاتورة','invoices'):''},{label:tr('قيمة السجلات بدون فاتورة','Without-invoice registry value'),value:reg?cash(reg.withoutCents):'—',tone:'amber',note:reg?num(reg.without)+' '+tr('سجل','records'):''},{label:tr('تسويات تاريخية سالبة','Negative historical adjustments'),value:reg?cash(reg.adjustmentCents):'—',note:reg?num(reg.adjustments)+' '+tr('سجل غير مصنف كمرتجع','records not classified as returns'):'',tone:'rose'},{label:tr('سجلات غير محسومة','Unresolved records'),value:reg?num(reg.unknown):'—',tone:'rose'}]));if(reg){const rr={billed:{count:reg.billed,cents:reg.billedCents},without:{count:reg.without,cents:reg.withoutCents},review:{count:reg.unknown,cents:0},pending:{count:0,cents:0},cancelled:{count:0,cents:0}},total=reg.billed+reg.without+reg.unknown;
   const labels=[tr('بفاتورة','With invoice'),tr('بدون فاتورة','Without invoice'),tr('غير محسوم','Unresolved'),'', ''];salesReport.append(toggle([['count',tr('العدد','Count')],['value',tr('القيمة','Value')]],registryDistMode,k=>{registryDistMode=k;render();}));const g=el('div',undefined,'bi-donut-layout');g.append(donut(rr,total,reg.billedCents+reg.withoutCents,labels,true),table([tr('حالة سجل المبيعات','Registry status'),tr('العدد','Count'),tr('نسبة العدد','Count share'),tr('القيمة','Value'),tr('نسبة القيمة','Value share')],C.KEYS.slice(0,3).map((k,i)=>[labels[i],num(rr[k].count),percent(rr[k].count,total),i<2?cash(rr[k].cents):'—',i<2?percent(rr[k].cents,reg.billedCents+reg.withoutCents):'—'])));salesReport.append(g);
   salesReport.append(el('p',tr('هذه سجلات مبيعات وليست أعداد مواعيد تنفيذية. التوزيع يعرض القيم الموجبة قبل التسويات السالبة؛ الإجمالي الصافي يشملها.','These are sales records, not execution appointment counts. Distribution uses positive values before negative adjustments; the net total includes them.'),'bi-note'));
  }salesReport.id='bi08-registry';h.append(salesReport);
  const finance=section(tr('التحصيل والذمم المالية','Collections and balances'),tr('بيتاتو: رصيد التحصيل المسجل للمواعيد المؤكدة ذات الطلب والموعد وسجل المبيعات الواحد؛ يشمل بفواتير وبدون فاتورة، وليس إجمالي المقبوضات حسب تاريخ الدفع.','PETATOE: recorded collection balance for confirmed single-visit requests with one sales record, with or without invoice; not cash flow by payment date.'),'wallet');
  finance.append(cards([{label:tr('قيمة النشاط المغطى','Covered value'),value:col&&col.covered?cash(col.value):'—'},{label:tr('المحصل المسجل','Recorded collected'),value:col&&col.covered?cash(col.paid):'—',tone:'teal'},{label:tr('المتبقي على المواعيد المغطاة','Remaining covered amount'),value:col&&col.covered?cash(col.due):'—',tone:'amber'},{label:tr('زيادة التحصيل المسجلة','Recorded collection excess'),value:col&&col.covered?cash(col.excess):'—',note:col?num(col.overpaid)+' '+tr('حالة','cases'):'',tone:'rose'},{label:tr('تغطية المواعيد المؤكدة','Confirmed appointment coverage'),value:col?percent(col.covered,a.confirmed):'—',note:col?num(col.excluded)+' '+tr('مستبعدة من الحساب','excluded'):'',tip:collectionTip}]));if(history?.cashRows)finance.append(cards([{label:tr('مجمع النقدية التاريخي المستورد','Imported historical cash aggregate'),value:cash(history.cashAggregate),note:tr('معروض منفصلًا، لا يضاف للتحصيل دون مطابقة','Shown separately; not added to collections without reconciliation'),tone:'teal'}]));collectionDetails(finance,model,year,month);finance.append(el('p',tr('إجمالي تحصيل العملاء والمديونيات الكاملة ينتظر التحقق من سجل الحركات والتسويات والعقود.','Full customer collections and receivables await movement, settlement and contract validation.'),'bi-note'));finance.id='bi08-finance';h.append(finance);
  const expense=section(tr('المصروفات وتكلفة المبيعات','Expenses and cost of sales'),tr('مصدر المصروفات: دفترة مؤقتًا، وتفاصيل النسخة الشهرية في شاشة المصروفات والتكاليف.','Expense source: Daftra temporarily; monthly snapshot detail is in Expenses and Costs.'),'wallet');expense.append(cards([{label:tr('إجمالي المصروفات','Total expenses'),value:fin?cash(fin.expenses):'—',tone:'rose',icon:'receipt'},{label:tr('تغطية التقرير','Report coverage'),value:fin?fin.from+' — '+fin.through:'—',note:financialRow?(financialRow.source_version==='DAFTRA_ACCRUAL_XLS_V1'?tr('آخر استيراد يدوي: ','Last manual import: '):tr('آخر استخراج: ','Extracted: '))+new Date(financialRow.observed_at).toLocaleString('en-GB',{timeZone:'Asia/Riyadh'}):tr('لا توجد نسخة متاحة أو صلاحية','No snapshot or permission')}]));
  expense.append(el('p',tr('التقدير من سجل بيتاتو = صافي الفواتير قبل الضريبة بعد التسويات التاريخية + المبيعات بدون فاتورة شاملة الضريبة − مصروفات دفترة للفترة نفسها. ارتباط الفواتير بدفترة يجب التحقق منه مستقلًا؛ لا يضاف مجمع النقدية التاريخي.','Registry estimate = pre-tax invoice net after historical adjustments + gross without-invoice sales − Daftra expenses for the same period. Invoice links require separate verification; historical cash aggregates are not added.'),'bi-note'));
  if(profit){expense.append(cards([{label:tr('صافي الفواتير من السجل قبل الضريبة','Registry invoices before tax'),value:cash(profit.revenue),note:num(profit.count)+' '+tr('فاتورة موجبة','positive invoices')},{label:tr('تسويات تاريخية قبل الضريبة','Historical pre-tax adjustments'),value:cash(profit.adjustmentNet),note:num(profit.adjustments)+' '+tr('سجل غير مصنف','unclassified records'),tone:'rose'},{label:tr('المبيعات بدون فاتورة شاملة الضريبة','Gross without-invoice sales'),value:cash(profit.withoutGross),note:num(profit.withoutCount)+' '+tr('سجل','records'),tone:'amber'},{label:tr('الربحية التقديرية','Estimated profitability'),value:cash(profit.amount),tone:profit.verified?(profit.amount<0?'rose':'green'):'amber',note:profit.verified?profit.from+' — '+profit.through:tr('مشروطة بتأكيد ارتباط الفواتير','Conditional on confirming invoice links'),tip:profitTip}]));
   if(!profit.verified)expense.append(el('p',tr('التقدير مشروط بأن تكون الفواتير من سجل بيتاتو مرتبطة بدفترة؛ لم تُثبت جميع الروابط أو طبيعة التسويات التاريخية.','Estimate assumes the registry invoices are linked to Daftra; not all links or historical adjustment types have been established.'),'bi-note'));}
monthlyProfitTable(expense,model,financialRow,year,month,evidence);expense.id='bi08-expenses';reportShortcut(expense,'daftraExpenses',tr('فتح تقرير المصروفات التفصيلي','Open detailed expense report'));h.append(expense);
  targetPanel(h);
  forecastPanel(h);
  const ops=section(tr('أداء الفرق','Team performance'),tr('عدد المواعيد المنفذة حسب الفريق؛ السيارة الحالية تظهر مع اسم الفريق دون تقرير مكرر.','Completed appointments by team; current vehicle shown with team name.'),'users');if(!hasOps)ops.append(el('p',noOps,'bi-note'));else ops.append(ranking(a.teams.map(x=>({label:(model.teams.get(x.id)?.name??tr('غير متاح','Unavailable'))+(model.teams.get(x.id)?.car_name?' · '+model.teams.get(x.id).car_name:''),value:x.count})),num));ops.id='bi08-operations';h.append(ops);
  const services=section(tr('أداء الخدمات — أعلى 5','Service performance — top 5'),tr('حسب كمية بنود سجلات المبيعات المرتبطة، دون افتراض توزيع الخصم أو الربحية.','By linked sales-line quantity; no assumed discount allocation or profit.'),'chart');const ids=new Set(a.salesIds),totals=new Map();for(const l of model.lines){if(!ids.has(l.sales_invoice_id)||!l.service_type_id)continue;const q=Number(l.quantity);if(Number.isSafeInteger(q)&&q>0)totals.set(l.service_type_id,(totals.get(l.service_type_id)||0)+q);}services.append(ranking([...totals].sort((a,b)=>b[1]-a[1]).slice(0,5).map(([id,value])=>({label:model.serviceNames.get(id)??tr('خدمة غير متاحة','Unavailable service'),value})),num));if(history?.lines){services.append(el('p',tr('الخدمات التاريخية حسب تاريخ الفاتورة — بنود معروفة: ','Historical services by invoice date — identified lines: ')+num(history.lines-history.unspecified)+' / '+num(history.lines),'bi-note'));services.append(ranking(history.services.slice(0,5).map(x=>({label:(x.id&&model.serviceNames.get(x.id))||x.name||tr('خدمة غير محددة','Unspecified service'),value:x.value})),n=>new Intl.NumberFormat('en-US',{maximumFractionDigits:2}).format(n)));if(history.unspecified)services.append(el('p',num(history.unspecified)+' '+tr('بند تاريخي دون اسم خدمة محدد؛ لا يتم توزيعها افتراضيًا.','Historical lines without specified service; not artificially allocated.'),'bi-note'));}h.append(services);
  const heat=section(tr('أوقات الذروة','Peak appointment times'),tr('المواعيد غير الملغاة حسب اليوم وفترات الجلسات المعتمدة.','Non-cancelled appointments by weekday and approved session hours.'),'calendar'),hm=memo(model,'heat:'+year+':'+month,()=>C.heatmap(model.visits,year,month)),sessionView=C.heatmapSessionView(hm),days=ar()?['الأحد','الإثنين','الثلاثاء','الأربعاء','الخميس','الجمعة','السبت']:['Sun','Mon','Tue','Wed','Thu','Fri','Sat'];if(!hasOps)heat.append(el('p',noOps,'bi-note'));else{heat.append(cards([{label:tr('أعلى فترة طلب','Peak demand'),value:sessionView.peak?days[sessionView.peak.day]+' '+String(sessionView.peak.hour).padStart(2,'0')+':00':'—',note:sessionView.peak?num(sessionView.peak.count)+' '+tr('موعد','appointments'):''},{label:tr('مواعيد بوقت معروف','Appointments with known time'),value:num(hm.count),note:num(hm.missing)+' '+tr('بدون وقت محدد','without time')}]));
  if(sessionView.outsideCount)heat.append(el('p',num(sessionView.outsideCount)+' '+tr('موعد بوقت معروف خارج ساعات الجلسات المعروضة؛ محسوبة في إجمالي المواعيد بوقت معروف.','appointments with known time outside the displayed session hours; included in the known-time total.'),'bi-note'));
  const hw=el('div',undefined,'bi-chart-scroll'),grid=el('div',undefined,'bi-heatmap');grid.style.gridTemplateColumns='minmax(74px, 1.1fr) repeat('+sessionView.hours.length+', minmax(54px, 1fr))';grid.append(el('span',''));for(const j of sessionView.hours)grid.append(el('span',String(j).padStart(2,'0')+':00','bi-heat-label'));hm.cells.forEach((row,i)=>{grid.append(el('span',days[i],'bi-heat-day'));sessionView.hours.forEach(j=>{const v=row[j];const c=el('span',String(v),'bi-heat-cell');c.style.setProperty('--intensity',String(v/Math.max(1,sessionView.peak?.count??0)));explain(c,days[i]+' '+String(j).padStart(2,'0')+':00 — '+num(v)+' '+tr('موعد','appointments')+'\n'+tr('المصدر: بيتاتو، المواعيد غير الملغاة حسب ساعة الجدولة.','Source: PETATOE, non-cancelled visits by scheduled hour.')+'\n'+tipBase());grid.append(c);});});hw.append(grid);heat.append(hw);const legend=el('div',undefined,'bi-heat-legend');legend.append(el('span',tr('كثافة منخفضة','Low density')));for(const opacity of [0,.25,.5,.75,1]){const n=el('span','', 'bi-heat-cell');n.style.setProperty('--intensity',String(opacity));legend.append(n);}legend.append(el('span',tr('كثافة مرتفعة','High density')));heat.append(legend);}h.append(heat);
  const clients=section(tr('العملاء وتكرار الحجز','Customers and repeat bookings'),tr('من تاريخ المواعيد المتاح في بيتاتو، وليس معدل احتفاظ طويل الأجل.','From available PETATOE appointment history, not long-term retention.'),'users'),cc=memo(model,'customers:'+year+':'+month,()=>C.customers(model.visits,year,month));if(!hasOps)clients.append(el('p',noOps,'bi-note'));else clients.append(cards([{label:tr('العملاء المخدومون','Customers served'),value:num(cc.total),icon:'users'},{label:tr('أول زيارة مسجلة','First recorded visit'),value:num(cc.fresh),tone:'blue'},{label:tr('عملاء متكررون','Repeat customers'),value:num(cc.repeat),tone:'green'},{label:tr('نسبة العملاء المتكررين','Repeat customer share'),value:percent(cc.repeat,cc.total),tone:'teal'}]));if(model.registry){const rc=memo(model,'registry-customers:'+year+':'+month,()=>C.registryCustomers(model.registry,year,month));clients.append(el('p',tr('عملاء سجل الفواتير الحالي والتاريخي (ليس عدد زيارات)','Current and historical invoice registry customers (not visit count)'),'bi-note'),cards([{label:tr('عملاء مرتبطون بسجل','Linked customers'),value:num(rc.total),icon:'users'},{label:tr('أول سجل خلال الفترة','First recorded sale in period'),value:num(rc.fresh),tone:'blue'},{label:tr('عملاء بسجلات متكررة','Customers with repeat records'),value:num(rc.repeat),tone:'green'},{label:tr('سجلات دون عميل مرتبط','Records without linked customer'),value:num(rc.unknown),tone:'amber'}]));}h.append(clients);
  const recon=section(tr('ملخص المطابقة مع دفترة','Daftra reconciliation summary'),tr('دفترة للرقابة والمطابقة فقط. بدون فاتورة لا تدخل في المطابقة. لا نعلن التطابق دون فحص المستندات.','Daftra for reconciliation only. Without-invoice excluded. No match claim without document evidence.'),'shield');recon.append(cards([{label:tr('فواتير بيتاتو الصادرة','PETATOE issued invoices'),value:reg?num(reg.billed):'—',icon:'receipt'},{label:tr('فواتير متطابقة مع دفترة','Matched Daftra invoices'),value:match?num(match.count):'—',note:match?match.from+' — '+match.through:'',tone:'green'},{label:tr('سجلات تحتاج تحققًا','Records requiring verification'),value:match?num(match.excluded):'—',note:match?cash(match.excludedGross)+' • '+match.from+' — '+match.through:'',tone:'amber'},{label:tr('فروق مؤكدة','Verified discrepancies'),value:'—',tone:'amber'},{label:tr('حالة المطابقة','Reconciliation status'),value:match?tr('مطابقة أولية','Preliminary match'):tr('غير متحقق','Not verified'),tone:'blue'}]));recon.id='bi08-reconciliation';reportShortcut(recon,'daftraCenter',tr('فتح المطابقة التفصيلية','Open detailed reconciliation'));h.append(recon);
  addDashboardNav(h,summary);
 }

 function bounded(factory,ms,label){
  let timer;return Promise.race([Promise.resolve().then(factory),new Promise((_,reject)=>{timer=setTimeout(()=>reject(Object.assign(Error(label+' timeout'),{code:'BI_TIMEOUT'})),ms);})]).finally(()=>clearTimeout(timer));
 }
 async function syncBundles(kind,db,scope,assertScope,u){
  const E=window.KYUMSyncEngine,K=window.KYUMSmartCache;
  if(!E?.syncManifest||!K)throw Error('BI_SYNC_UNAVAILABLE');
  const namespace='user:'+u,scopeKey='bi-dashboard:v1:'+kind+':'+profile().role+':'+scope.mode+':'+[...(scope.representativeIds||[])].sort().join(',');
  const args={p_kind:kind,p_scope_mode:scope.mode,p_rep_ids:scope.representativeIds||[]};
  const call=async extra=>{assertScope();const result=await bounded(()=>db.rpc('daftra_bi_delta_v1',{...args,...extra}),12000,kind);assertScope();if(result.error)throw result.error;return result.data;};
  const hit=await bounded(()=>K.get(scopeKey,{namespace,allowStale:true,staleMaxMs:7*86400000}),5000,'BI cache read');assertScope();
  return E.syncManifest({entity:'daftra_bi_'+kind,namespace,scopeKey,kind,cached:hit?.hit?hit.data:null,
   fetchManifest:digest=>call({p_known_digest:digest}),
   fetchRows:async ids=>{const rows=[];for(let i=0;i<ids.length;i+=75){const batch=await call({p_ids:ids.slice(i,i+75)});if(!Array.isArray(batch))throw Error('BI_SYNC_ROWS');rows.push(...batch);}return rows;},
   validateRows:(rows,ids)=>C.validBundles(rows,ids,kind),
   commit:async bundle=>{assertScope();await bounded(()=>K.set(scopeKey,bundle,{namespace,source:'supabase',ttlMs:15*60000,staleMaxMs:7*86400000,schemaVersion:1}),5000,'BI cache write');assertScope();}
  });
 }
 async function load({lifecycle=false}={}){
  if(!active||!can()||!online()||busy)return;
  const s=++seq,u=profile().id,role=profile().role;const signature=x=>JSON.stringify([x?.mode,[...(x?.representativeIds||[])].sort()]);
  if(model&&(owner!==u||model.role!==role||model.scopeKey!==signature(window.KYUMDataAccessScope?.current?.(u)))){model=null;derived.clear();clearTargets();}
  owner=u;busy=true;error='';render();
  let failure=null,scopeConfirmed=false,runLive=true;
  try{
   const db=window.customerSupabase,B=window.PetatoeReadBatch,S=window.KYUMDataAccessScope;
   if(!db||!B||!S)throw Error('BI_CONNECTION');
   const scope=await bounded(()=>S.resolve({domain:'customers',requireFresh:true}),12000,'BI scope'),scopeKey=signature(scope);
   const assertScope=()=>{if(!runLive||!current(s,u)||profile()?.role!==role||(S.current&&signature(S.current(u))!==scopeKey))throw Object.assign(Error('BI_SESSION_CHANGED'),{code:'READ_SESSION_CHANGED'});};
   assertScope();scopeConfirmed=true;
   if(model&&(model.scopeKey!==scopeKey||model.role!==role)){model=null;derived.clear();clearTargets();render();}
   // Restore a complete, scope-validated snapshot before any remote report read.
   const K=window.KYUMSmartCache,key=C.snapshotKey(role,scope),namespace='user:'+u;
   if(!model&&K&&!expenseImportDirty){
    try{
     const hit=await bounded(()=>K.get(key,{namespace,allowStale:true,staleMaxMs:C.SNAPSHOT_MAX_AGE}),2000,'BI display cache');
     assertScope();
     const cached=hit?.hit?C.decodeSnapshot(hit.data,profile(),scope,F):null;
     if(cached){model={...cached,at:syncTime(cached.syncedAt),syncLabel:tr('نسخة آخر مزامنة ناجحة','Last successful synchronized snapshot')};year=model.years.includes(year)?year:C.chooseYear(model.years,thisYear());render();}
    }catch(e){assertScope();/* A cache miss or local failure never blocks live reads. */}
   }
   const previous=model;
   const allowed=id=>S.allowsRepresentative(id,scope);
   const read=async(factory,guard)=>{const x=await B.all(factory);guard();if(x.error||!Array.isArray(x.data))throw Error('BI_READ');return x.data;};
   const parts={},failed=[];
   const admin=financialAllowed()&&scope.mode==='all';
   const stage=async(name,ms,fn)=>{
    let live=true;const guard=()=>{assertScope();if(!live)throw Error('BI_STAGE_EXPIRED');};
    try{const value=await bounded(()=>fn(guard),ms,name);guard();parts[name]=value;}
    catch(e){assertScope();failed.push(name);if(e?.code==='42501'||e?.status===401||e?.status===403)throw e;}
    finally{live=false;}
   };
   const publish=(final=false)=>{
    assertScope();
    // Never combine stale and fresh revenue/expense components into a new estimate.
    const o=parts.operations,reg=parts.registry,fin=parts.financial,history=parts.history;
    if(!o&&!reg&&!fin&&!history){if(final&&previous){model=previous;error='partial';}return;}
    const visits=o?.visits??[],sales=o?.sales??[],lines=o?.lines??[],collections=o?.collections??null,registry=reg?.rows??null,financial=fin?.rows??[],historyRows=history?.rows??null;
    const ys=[...new Set([...C.years(visits),...(registry??[]).filter(x=>x.status==='صادرة'&&/^\d{4}-\d{2}-\d{2}$/.test(x.invoiceDate)).map(x=>Number(x.invoiceDate.slice(0,4))),...(historyRows??[]).filter(x=>/^\d{4}-\d{2}-\d{2}$/.test(x.date)).map(x=>Number(x.date.slice(0,4))),...(admin&&F?F.years(financial):[])])].sort((a,b)=>b-a);
    year=ys.includes(year)?year:C.chooseYear(ys,thisYear());
    const partial=failed.length>0||!o||!reg||!parts.catalog||(admin&&(!fin||!history||!parts.evidence));
    const labels={operations:tr('المواعيد','Appointments'),registry:tr('المبيعات','Sales'),catalog:tr('القوائم المرجعية','Reference lists'),history:tr('التاريخي','History'),financial:tr('المصروفات','Expenses'),evidence:tr('المطابقة','Reconciliation')};
    model={visits,sales,lines,collections,registry,financial,operationsAvailable:!!o,history:historyRows,profitEvidence:parts.evidence??[],years:ys,serviceNames:parts.catalog?.names??new Map(),teams:parts.catalog?.teams??new Map(),scopeKey,role,complete:final&&!partial,syncedAt:Date.now(),at:syncTime(Date.now()),syncLabel:(partial?tr('مزامنة جزئية','Partial sync'):tr('مزامنة مكتملة','Sync complete'))+(failed.length?' • '+tr('تعذر: ','Failed: ')+failed.map(k=>labels[k]||k).join('، '):'')+(o?' • '+num(o.changed)+' '+tr('طلب متغير','changed requests'):'')+(reg?.status?.metadata?.changedRows!=null?' • '+num(reg.status.metadata.changedRows)+' '+tr('سجل مبيعات متغير','changed sales records'):'')};
    if(final)error='';
    render();
   };
   // Initial progressive display; on an ordinary refresh keep the previous whole snapshot until settlement.
   const task=(name,ms,fn)=>stage(name,ms,fn).then(()=>{if(!previous)publish();});
   const opTask=task('operations',42000,async guard=>{
    let op;try{op=await syncBundles('biOperations',db,scope,guard,u);}catch(e){guard();if(!/MANIFEST_CHANGED_DURING_READ/.test(String(e?.message)))throw e;op=await syncBundles('biOperations',db,scope,guard,u);}
    guard();const visits=op.rows.flatMap(x=>x.visits).filter(v=>v.request&&allowed(v.request.representative_id)),vIds=new Set(visits.map(v=>v.id));
    const sales=op.rows.flatMap(x=>x.sales).filter(x=>vIds.has(x.installation_execution_visit_id)&&allowed(x.representative_id)),ids=new Set(sales.map(x=>x.id)),reqIds=new Set(visits.map(x=>x.installation_request_id));
    const lines=op.rows.flatMap(x=>x.lines).filter(x=>ids.has(x.sales_invoice_id)),collections=op.rows.flatMap(x=>x.collections).filter(x=>reqIds.has(x.installation_request_id));
    for(const y of C.years(visits)){C.collectionCohort(visits,sales,collections,y);C.aggregate(visits,sales,y);}
    return {visits,sales,lines,collections,changed:op.changedRows};
   });
   const regTask=task('registry',35000,async guard=>{
    const rows=await window.SalesInvoicesService?.list?.({force:true}),status=window.SalesInvoicesService?.getReadStatus?.('list');guard();
    if(!Array.isArray(rows)||!status||status.stale||status.source!=='network')throw Error('BI_REGISTRY_UNAVAILABLE');
    const filtered=rows.filter(x=>x.isHistorical?scope.mode==='all':allowed(x.representativeId));
    for(const y of new Set(filtered.map(x=>Number(String(x.invoiceDate).slice(0,4))).filter(Number.isInteger)))C.registry(filtered,y);
    return {rows:filtered,status};
   });
   const catalogTask=task('catalog',15000,async guard=>{const [names,teams]=await Promise.all([read(()=>db.from('installation_service_types').select('id,name').order('id'),guard),read(()=>db.from('installation_teams').select('id,name,car_name').order('id'),guard)]);return {names:new Map(names.map(x=>[x.id,x.name])),teams:new Map(teams.map(x=>[x.id,x]))};});
   const historyTask=admin?task('history',30000,async guard=>{const r=await syncBundles('biHistory',db,scope,guard,u);guard();const rows=r.rows.flatMap(x=>x.history);for(const y of new Set(rows.map(x=>Number(String(x.date).slice(0,4))).filter(Number.isInteger)))C.historicalSummary(rows,y);return {rows};}):Promise.resolve();
   const expenseTask=admin&&F?task('financial',15000,async guard=>{const rows=await read(()=>db.from('daftra_bi_expense_snapshots_v1').select('period_year,site_id,branch_id,currency,source_version,period_from,period_through,observed_at,payload').order('period_year',{ascending:false}),guard);if(!rows.every(x=>F.validate(x))||new Set(rows.map(x=>x.period_year)).size!==rows.length)throw Error('BI_FINANCIAL_CONTRACT');return {rows};}):Promise.resolve();
   const evidenceTask=expenseTask.then(()=>{if(admin&&parts.financial)return task('evidence',18000,async guard=>{
    const values=await Promise.all(parts.financial.rows.map(async f=>{const x=await db.rpc('daftra_bi_profit_evidence_v1',{p_from:f.period_from,p_through:f.period_through});guard();if(x.error||!C.validProfitEvidence(x.data)||x.data.from!==f.period_from||x.data.through!==f.period_through)throw Error('BI_PROFIT_EVIDENCE');return x.data;}));return values;
   });});
   await Promise.all([opTask,regTask,catalogTask,historyTask,evidenceTask]);assertScope();
   if(!parts.operations&&!parts.registry&&!parts.financial&&!parts.history){failure=Error('BI_ALL_SOURCES_FAILED');if(!previous)model=null;error='read';}
   else if(previous?.complete&&failed.length){model=previous;error='partial';failure=Error('BI_PARTIAL_SYNC');}
   else{publish(true);if(model?.complete)expenseImportDirty=false;if(failed.length)failure=Error('BI_PARTIAL_SYNC');
    if(model?.complete&&K){const snapshot=C.encodeSnapshot(model,profile(),scope);if(snapshot){try{assertScope();await bounded(()=>K.set(key,snapshot,{namespace,source:'bi-display',ttlMs:15*60000,staleMaxMs:C.SNAPSHOT_MAX_AGE,schemaVersion:1}),2000,'BI display cache save');assertScope();}catch(e){assertScope();/* Fresh reports remain usable if local persistence is unavailable. */}}}
   }
  }catch(e){failure=e;if(current(s,u)){if(!scopeConfirmed||e?.code==='42501'||e?.status===401||e?.status===403||e?.code==='READ_SESSION_CHANGED')model=null;error='read';}}
  finally{runLive=false;if(current(s,u)){busy=false;render();if(targetRows===null&&!targetBusy&&!targetMsg&&targetAllowed())void readTargets();}}
  if(failure){if(lifecycle)throw failure;if(current(s,u))window.KYUMSyncEngine?.reportFailure?.('daftra_executive_read',failure);}else if(current(s,u))window.KYUMSyncEngine?.reportSuccess?.('daftra_executive_read');
 }
 function onViewChanged(name){const next=name===SCREEN;if(next&&active){if(!busy&&!model)load();return;}active=next;clear();render();if(active)load();}
 function invalidate(){if(active){clear();render();if(can()&&online())load();}}
 window.addEventListener('customer-auth-ready',invalidate);
 window.addEventListener('kyum-auth-state-changed',invalidate);
 window.addEventListener('kyum-navigation-permissions-applied',()=>{if(!active)return;if(!can()||owner!==profile()?.id||model&&(model.role!==profile()?.role||model.scopeKey!==JSON.stringify([window.KYUMDataAccessScope?.current?.(owner)?.mode,[...(window.KYUMDataAccessScope?.current?.(owner)?.representativeIds||[])].sort()]))){invalidate();return;}if(!busy&&!model)load();});
 window.addEventListener('offline',()=>{if(active){clear();render();}});
 window.addEventListener('online',invalidate);
 window.addEventListener('petatoe-expense-imported',()=>{expenseImportDirty=true;invalidate();});
 window.KYUMSyncEngine?.register?.('daftra_executive_read',()=>load({lifecycle:true}),{isActive:()=>active&&can()&&online(),views:[SCREEN]});
 window.addEventListener('petatoe-language-changed',()=>{if(active)render();});
 window.PetatoeExecutiveUI=Object.freeze({onViewChanged});
})();
