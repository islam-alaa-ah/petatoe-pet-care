/* BI-04A: dedicated, read-only expense report; existing trusted accrual snapshots only. */
(function(){
 'use strict';
 const SCREEN='daftraExpenses',F=window.PetatoeFinancialBI,host=()=>document.getElementById('daftraExpensesReport');
 const ar=()=>!document.documentElement.lang?.startsWith('en'),t=(a,b)=>ar()?a:b;
 const profile=()=>window.CustomerAuth?.getState?.().profile;
 const can=()=>profile()?.is_active===true&&profile()?.role==='super_admin'&&window.PermissionEngine?.can?.(SCREEN,'view')===true&&window.PermissionEngine?.can?.('daftraExecutive','view')===true;
 const online=()=>navigator.onLine!==false&&!window.CustomerAuth?.getState?.().offline;
 let active=false,owner=null,seq=0,busy=false,error=false,rows=null,details=[],year=null,month=0;
 const el=(tag,value,cls)=>{const n=document.createElement(tag);if(value!==undefined)n.textContent=String(value);if(cls)n.className=cls;return n;};
 const cash=n=>n===null||n===undefined?'—':new Intl.NumberFormat('en-US',{minimumFractionDigits:2,maximumFractionDigits:2}).format(n/100)+' '+t('ر.س','SAR');
 const fmt=s=>new Date(s).toLocaleString('en-GB',{timeZone:'Asia/Riyadh'});
 const monthName=m=>new Intl.DateTimeFormat(ar()?'ar-SA-u-ca-gregory-nu-latn':'en',{month:'long',calendar:'gregory',timeZone:'UTC'}).format(new Date(Date.UTC(2020,m-1,1)));
 function clear(){upload=null;uploadBusy=false;uploadMsg='';seq++;owner=profile()?.id??null;busy=false;error=false;rows=null;details=[];year=null;month=0;}
 function current(g,u){return active&&seq===g&&owner===u&&profile()?.id===u&&can()&&online();}
 function bounded(fn,ms){let timer;return Promise.race([Promise.resolve().then(fn),new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error('timeout')),ms)})]).finally(()=>clearTimeout(timer));}
 function button(label,fn,disabled=false){const x=el('button',label,'bi-button');x.type='button';x.disabled=disabled;x.addEventListener('click',fn);return x;}
 function select(label,values,value,fn){const l=el('label',undefined,'bi-filter');l.append(el('span',label));const s=el('select');for(const [k,v] of values){const o=el('option',v);o.value=String(k);s.append(o);}s.value=String(value??'');s.disabled=busy||uploadBusy||!values.length;s.addEventListener('change',()=>fn(Number(s.value)));l.append(s);return l;}
 function card(g,label,value,note){const c=el('article',undefined,'bi-card');c.append(el('span',label,'bi-card-label'),el('strong',value),el('span',note,'bi-card-note'));g.append(c);}

 let upload=null,uploadBusy=false,uploadMsg='';
 const canImport=()=>active&&can()&&online()&&window.PermissionEngine?.can?.(SCREEN,'edit')===true&&window.KYUMDataAccessScope?.current?.(owner)?.mode==='all'&&Array.isArray(rows);
 const parser=()=>import('./daftra-expense-import.mjs?v=18.56.257-BI04B4');
 const todayISO=()=>{const p=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Riyadh',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date());return ['year','month','day'].map(k=>p.find(x=>x.type===k).value).join('-');};
 const message=e=>{const m=String(e?.message||'');if(m.includes('CONFLICT'))return t('تغيرت النسخة؛ حدّث التقرير وأعد المعاينة.','Snapshot changed; refresh and preview again.');if(m.includes('OLDER_COVERAGE'))return t('لا يمكن استبدال نسخة بتغطية أقدم.','Older coverage cannot replace current data.');if(m.includes('REUSED_FILE'))return t('الملف مستخدم بالفعل؛ صدّر ملفًا جديدًا بالتغطية الصحيحة.','File already used; export a new report with correct coverage.');return t('تعذر التحقق من الملف أو الحفظ؛ حدّث التقرير للتحقق قبل إعادة المحاولة.','Validation or save could not be confirmed; refresh before retrying.');};
 async function chooseFile(file){
  if(!canImport()||uploadBusy||busy||!file)return;
  const g=seq,u=owner;upload=null;uploadBusy=true;uploadMsg='';render();
  try{if(!/\.xls$/i.test(file.name)||file.size>2097152)throw Error('BI_XLS_FORMAT');const [bytes,P]=await Promise.all([file.arrayBuffer(),parser()]);
   if(!current(g,u)||!canImport())return;
   const report=P.inspectExpenseRows(P.readExpenseXls(bytes)),sha=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',bytes)),x=>x.toString(16).padStart(2,'0')).join('');
   if(!current(g,u)||!canImport())return;
   upload={report,sha,name:file.name,year:report.years.at(-1),through:'',attested:false,preview:null};
  }catch(e){if(current(g,u))uploadMsg=t('الملف غير مطابق لتصدير قائمة الدخل الشهري XLS المدعوم. لم تُعدّل البيانات.','Unsupported monthly accrual XLS export. No data changed.');}
  finally{if(current(g,u)){uploadBusy=false;render();}}
 }
 async function previewImport(){
  if(!canImport()||!upload||uploadBusy||busy||!upload.attested||!upload.through)return;
  const g=seq,u=owner,d=upload;uploadBusy=true;uploadMsg='';render();
  try{const P=await parser();if(!current(g,u)||!canImport()||upload!==d)return;
   if(d.through>todayISO())throw Error('BI_IMPORT_COVERAGE');
   const base=rows.find(r=>r.period_year===d.year),prepared=P.prepareExpenseImport(d.report,d.year,d.through);
   if(base&&d.through<base.period_through)throw Error('BI_IMPORT_OLDER_COVERAGE');
   const values=prepared.payload.values,last=Number(d.through.slice(5,7)),val=expenses=>({expenses,income:null,profit:null,payments:null});
   const snapshot={period_year:d.year,site_id:4481171,branch_id:1,currency:'SAR',source_version:'DAFTRA_ACCRUAL_XLS_V1',period_from:d.year+'-01-01',period_through:d.through,observed_at:new Date().toISOString(),payload:{total:val(values[12]),months:values.slice(0,last).map((v,i)=>({key:d.year+'-'+String(i+1).padStart(2,'0'),...val(v)}))}};
   if(!F.validate(snapshot)||!F.validateExpenseDetail({period_year:d.year,matched_through:d.through,source_sha256:d.sha,imported_at:snapshot.observed_at,payload:prepared.payload},snapshot))throw Error('BI_IMPORT_VALUES');
   d.preview={prepared,base,expected:base?.observed_at??null};
  }catch(e){if(current(g,u)){d.preview=null;uploadMsg=message(e);}}
  finally{if(current(g,u)){uploadBusy=false;render();}}
 }
 async function saveImport(){
  if(!canImport()||!upload?.preview||!upload.attested||uploadBusy||busy)return;
  const g=seq,u=owner,d=upload,p=d.preview;uploadBusy=true;uploadMsg='';render();let saved=false;
  try{const scope=await bounded(()=>window.KYUMDataAccessScope.resolve({domain:'customers',requireFresh:true}),12000);if(!current(g,u)||!canImport()||scope?.mode!=='all'||upload!==d)return;
   const result=await bounded(()=>window.customerSupabase.rpc('daftra_bi_save_expense_import_v1',{p_year:d.year,p_through:d.through,p_sha:d.sha,p_payload:p.prepared.payload,p_expected_at:p.expected,p_attested:true}),20000);
   if(!current(g,u)||!canImport())return;if(result.error)throw result.error;
   if(!['imported','unchanged'].includes(result.data?.status))throw Error('BI_IMPORT_RESULT');
   uploadMsg=result.data.status==='unchanged'?t('الملف مطابق؛ لا توجد بيانات مكررة.','Unchanged; no duplicate data saved.'):t('تم حفظ نسخة المصروفات المستوردة.','Imported expense snapshot saved.');saved=true;upload=null;
  }catch(e){if(current(g,u)){uploadMsg=message(e);d.preview=null;}}
  finally{if(current(g,u)){uploadBusy=false;render();if(saved){window.dispatchEvent(new CustomEvent('petatoe-expense-imported'));await load();}}}
 }
 function importPanel(h){
  if(!canImport())return;
  const p=el('section',undefined,'bi-report');p.append(el('h4',t('استيراد وتحديث المصروفات','Import and update expenses')),el('p',t('بديل يدوي مؤقت للمزامنة. صدّر قائمة الدخل على أساس الاستحقاق شهريًا بصيغة XLS من أول يناير؛ لا تتغير الفواتير أو التحصيل.','Temporary manual sync alternative. Export monthly accrual income statement as XLS from January 1; invoices and payments are not changed.'),'bi-note'));
  const file=el('input');file.type='file';file.accept='.xls';file.hidden=true;file.addEventListener('change',()=>void chooseFile(file.files?.[0]));
  p.append(file,button(t('اختيار ملف XLS','Choose XLS file'),()=>file.click(),uploadBusy||busy));
  if(uploadBusy)p.append(el('p',t('جارٍ التحقق أو الحفظ…','Validating or saving…'),'bi-status'));
  if(uploadMsg){const note=el('p',uploadMsg,'bi-status');note.setAttribute('role','status');p.append(note);}
  if(!upload){h.append(p);return;}const d=upload;
  p.append(el('p',d.name,'bi-note'));const change=()=>{d.preview=null;uploadMsg='';render();};
  const bar=el('div',undefined,'bi-toolbar');
  bar.append(select(t('سنة الاستيراد','Import year'),d.report.years.map(y=>[y,y]),d.year,v=>{d.year=v;d.through='';d.attested=false;change();}));
  const dl=el('label',undefined,'bi-filter'),date=el('input');date.type='date';date.min=d.year+'-01-01';date.max=d.year===Number(todayISO().slice(0,4))?todayISO():d.year+'-12-31';date.value=d.through;date.disabled=uploadBusy||busy;date.addEventListener('change',()=>{d.through=date.value;d.attested=false;change();});dl.append(el('span',t('تاريخ نهاية التقرير الفعلي','Actual report end date')),date);bar.append(dl);p.append(bar);
  const label=el('label'),check=el('input');check.type='checkbox';check.checked=d.attested;check.disabled=uploadBusy||busy||!d.through;check.addEventListener('change',()=>{d.attested=check.checked;change();});
  label.append(check,el('span',t(' أؤكد أن الملف يخص حساب بيتاتو، الفرع 1، الريال السعودي، الاستحقاق، ويغطي من 1 يناير حتى التاريخ المحدد. الملف لا يتضمن هذه الفلاتر.',' I confirm PETATOE account, branch 1, SAR, accrual basis, January 1 to stated date. The workbook does not include these filters.')));p.append(label);
  p.append(button(t('معاينة الفروق','Preview differences'),()=>void previewImport(),uploadBusy||busy||!d.attested||!d.through));
  if(d.preview){const q=d.preview,values=q.prepared.payload.values,base=q.base,old=base?.payload?.total?.expenses??null;
   p.append(el('p',t('التغطية الجديدة: ','New coverage: ')+d.year+'-01-01 — '+d.through+' • '+t('المحفوظ: ','Stored: ')+cash(old)+' • '+t('الملف: ','File: ')+cash(values[12])+' • '+t('الفرق: ','Difference: ')+cash(old===null?null:values[12]-old),'bi-note'));
   const wrap=el('div',undefined,'table-scroll'),tb=el('table',undefined,'data-table'),head=el('thead'),hr=el('tr');for(const x of [t('الشهر','Month'),t('المحفوظ','Stored'),t('الملف','File'),t('الفرق','Difference')])hr.append(el('th',x));head.append(hr);tb.append(head);const body=el('tbody');
   for(let i=0;i<Number(d.through.slice(5,7));i++){const r=el('tr'),v=base?.payload?.months?.[i]?.expenses??null;for(const x of [monthName(i+1),cash(v),cash(values[i]),cash(v===null?null:values[i]-v)])r.append(el('td',x));body.append(r);}tb.append(body);wrap.append(tb);p.append(wrap);
   const prev=details.find(x=>x.period_year===d.year)?.payload?.groups??[],accountMap=gs=>new Map(gs.flatMap(g=>g.accounts.map(a=>[JSON.stringify([g.name,a.name]),JSON.stringify(a.values)]))),a=accountMap(prev),b=accountMap(q.prepared.payload.groups),changed=[...new Set([...a.keys(),...b.keys()])].filter(k=>a.get(k)!==b.get(k)).length;
   p.append(el('p',t('المجموعات: ','Groups: ')+q.prepared.payload.groups.length+' • '+t('الحسابات: ','Accounts: ')+b.size+' • '+t('حسابات جديدة أو مختلفة أو محذوفة: ','New, changed or removed accounts: ')+changed+' • '+t('الحفظ يستبدل نسخة السنة فقط دون مضاعفة الأرقام.','Saving replaces the effective year snapshot; no addition to old totals.'),'bi-note'));
   p.append(button(t('تأكيد حفظ المصروفات','Confirm expense import'),()=>void saveImport(),uploadBusy||busy));
  }
  p.append(button(t('إلغاء الاستيراد','Cancel import'),()=>{upload=null;uploadMsg='';render();},uploadBusy||busy));h.append(p);
 }

 function detailPanel(h){
  const p=el('section',undefined,'bi-report');p.append(el('h4',t('تفاصيل بنود المصروفات','Expense account breakdown')));
  const d=window.KYUMDataAccessScope?.current?.(owner)?.mode==='all'&&F.expenseDetailReport(details,rows,year,month);
  if(!d){p.append(el('p',t('لا توجد تفاصيل معتمدة مطابقة لهذه النسخة والفترة. لا يتم عرض تفاصيل قديمة عند تغير التغطية أو الأرقام.','No validated detail matches this snapshot and period. Stale detail is not shown after coverage or values change.'),'bi-note'));h.append(p);return;}
  p.append(el('p',t('المصدر: ملف قائمة الدخل الشهري على أساس الاستحقاق من دفترة، مطابق لأرقام المصروفات المحفوظة. ليس استخراجًا مباشرًا. تاريخ التغطية من النسخة المطابقة أو إقرار المستورد؛ الملف لا يتضمن الفلاتر الأصلية.','Source: Daftra monthly accrual income statement export matched to stored expense values; not a live extraction. Coverage date is from the matched snapshot or operator attestation; the export does not include original filters.'),'bi-note'));
  p.append(el('p',t('آخر استيراد: ','Imported: ')+fmt(d.importedAt)+' • '+t('التغطية المطابقة حتى: ','Matched through: ')+d.through,'bi-note'));
  if(d.comparisonMonths.length)p.append(el('p',t('المقارنة السنوية للأشهر المكتملة المتكافئة فقط: ','Year-over-year comparison uses complete matching months only: ')+d.comparisonMonths.map(monthName).join('، ')+'. '+t('مطابقة الحسابات بالاسم والمجموعة كما في الملف؛ عدم وجود اسم مطابق ليس صفرًا.','Accounts matched by exact source name and group; an absent match is not zero.'),'bi-note'));
  const makeTable=(items)=>{const wrap=el('div',undefined,'table-scroll'),tb=el('table',undefined,'data-table'),head=el('thead'),hr=el('tr');const heads=[t('الحساب / المجموعة','Account / group'),t('قيمة الفترة','Selected amount'),...(d.comparisonMonths.length?[t('الحالية المتكافئة','Current comparable'),t('السابقة المتكافئة','Prior comparable'),t('التغير','Change')]:[])];for(const text of heads)hr.append(el('th',text));head.append(hr);tb.append(head);const body=el('tbody');for(const item of items){const tr=el('tr'),values=[item.name,cash(item.amount),...(d.comparisonMonths.length?[cash(item.currentComparable),cash(item.priorComparable),cash(item.delta)]:[])];for(const x of values)tr.append(el('td',x));body.append(tr);}tb.append(body);wrap.append(tb);return wrap;};
  p.append(makeTable(d.groups));p.append(el('p',t('إجمالي المصدر: ','Source total: ')+cash(d.sourceTotal)+(d.rounding?' • '+t('فرق تقريب المجموعات: ','Group rounding: ')+cash(d.rounding):''),'bi-note'));
  for(const g of d.groups){const sub=el('details');sub.append(el('summary',g.name+' — '+cash(g.amount)+' ('+g.accounts.length+')'));sub.append(makeTable([...g.accounts].sort((a,b)=>Math.abs(b.amount)-Math.abs(a.amount)||a.name.localeCompare(b.name))));if(g.rounding)sub.append(el('p',t('فرق تقريب الحسابات عن إجمالي المجموعة: ','Account rounding vs group subtotal: ')+cash(g.rounding),'bi-note'));p.append(sub);}
  p.append(el('p',t('الحسابات والمجموعات معروضة كما وردت في المصدر، دون إعادة تصنيف أو تخصيص للفرق والسيارات. الصفر هو القيمة المسجلة في التقرير وليس إثبات عدم وجود مصروف فعلي. لا تُضاف التفاصيل إلى الإجمالي مرة أخرى.','Source account labels and groups are preserved, without reclassification or vehicle/team allocation. Zero is the reported value, not proof of no actual expense. Details are not added to expenses again.'),'bi-note'));h.append(p);
 }

 function render(){
  const h=host();if(!h)return;h.replaceChildren();h.hidden=!active||!can();if(h.hidden)return;
  const top=el('section',undefined,'bi-hero'),left=el('div');left.append(el('h3',t('المصروفات والتكاليف','Expenses and costs')),el('p',t('دفترة مؤقتًا • تقرير الاستحقاق المحفوظ • استيراد يدوي للإدارة','Daftra temporarily • stored accrual report • admin manual import')));top.append(left);
  const actions=el('div',undefined,'bi-toolbar');
  actions.append(button(t('تحديث النسخة المحفوظة','Refresh stored snapshot'),load,busy||uploadBusy||!online()));
  if(rows){actions.prepend(select(t('السنة','Year'),rows.map(r=>[r.period_year,r.period_year]),year,v=>{year=v;month=0;render();}),select(t('الشهر','Month'),[[0,t('الفترة المتاحة من السنة','Available year period')],...(rows.find(x=>x.period_year===year)?.payload.months||[]).map((_,i)=>[i+1,monthName(i+1)])],month,v=>{month=v;render();}));}
  top.append(actions);h.append(top);
  if(!online()){h.append(el('p',t('يتطلب التقرير اتصالًا للتحقق من الصلاحيات.','Connect to verify permissions.'),'bi-note'));return;}
  if(busy)h.append(el('p',t('جارٍ قراءة التقرير المحفوظ…','Reading stored report…'),'bi-status'));
  if(error)h.append(el('p',t('تعذر التحقق من التقرير أو الصلاحيات. أعد المحاولة.','Report or permissions could not be verified. Retry.'),'bi-status'));
  importPanel(h);
  const r=rows&&F.expenseReport(rows,year,month);if(!r){if(!busy&&!error)h.append(el('p',t('لا توجد نسخة مالية معتمدة للعرض.','No validated financial snapshot.'),'bi-note'));return;}
  const g=el('div',undefined,'bi-cards');
  card(g,t('المصروفات وتكلفة المبيعات','Expenses and cost of sales'),cash(r.expenses),r.from+' — '+r.through);
  card(g,r.source==='DAFTRA_ACCRUAL_XLS_V1'?t('آخر استيراد يدوي','Last manual import'):t('آخر استخراج من دفترة','Last Daftra extraction'),fmt(r.observedAt),t('تحديث الشاشة لا يستخرج تقريرًا جديدًا من دفترة','Refreshing does not extract a new Daftra report'));
  card(g,t('الفترة المقارنة من العام السابق','Prior-year comparable period'),cash(r.comparison?.prior??null),r.comparison?r.comparison.months+' '+t('شهر مكتمل','complete month(s)'):t('لا توجد فترة متكافئة','No comparable period'));
  card(g,t('التغير للفترات المتكافئة','Like-for-like change'),cash(r.comparison?.delta??null),r.comparison?.percent!=null?r.comparison.percent.toFixed(1)+'%':t('غير متاح','Unavailable'));h.append(g);
  const p=el('section',undefined,'bi-report');p.append(el('h4',t('تحليل شهري للمصروفات','Monthly expense analysis')),el('p',t('الإجمالي من تقرير الاستحقاق، وليس إجمالي المدفوعات النقدية. مقارنة العام السابق والشهر السابق تستبعد الشهر غير المكتمل من الطرفين، بما في ذلك الانتقال بين عامين.','Accrual report total, not cash outflow. Year-over-year and month-over-month comparisons exclude incomplete months on either side, including across year boundaries.'),'bi-note'));
  const wrap=el('div',undefined,'table-scroll'),table=el('table',undefined,'data-table'),thead=el('thead'),hr=el('tr');for(const x of [t('الشهر','Month'),t('حتى تاريخ','Through'),t('الحالة','Coverage'),t('مصروفات الفترة','Expenses'),t('السنة السابقة','Prior year'),t('الفرق عن العام السابق','YoY change'),t('الشهر السابق','Previous month'),t('الفرق عن الشهر السابق','MoM change')])hr.append(el('th',x));thead.append(hr);table.append(thead);
  const body=el('tbody');for(const x of r.monthly){const tr=el('tr');const move=F.expenseMovement(rows,year,x.month);for(const v of [monthName(x.month),x.through,x.full?t('شهر كامل','Full month'):t('جزئي','Partial'),cash(x.expenses),cash(x.prior),cash(x.delta),cash(move?.prior??null),cash(move?.delta??null)])tr.append(el('td',v));body.append(tr);}table.append(body);wrap.append(table);p.append(wrap);
  if(r.annualDelta!==null&&r.annualDelta!==0)p.append(el('p',t('فرق تقريب بين إجمالي المصدر وتجميع الأشهر: ','Source total vs monthly rounding: ')+cash(r.annualDelta),'bi-note'));
  p.append(el('p',t('تفاصيل حسابات المصروفات المعتمدة تظهر أدناه عند تطابقها مع النسخة. لا تتوفر مراكز تكلفة مثبتة. لا يتم توزيع الإجمالي على الخدمات أو السيارات أو الفرق، ولا يُجمع مع مصروفات المواعيد أو الخزائن لتجنب التكرار.','Validated expense account detail is shown below when it matches the snapshot. Verified cost centers are not available. Totals are not allocated to services, vehicles or teams, or added to appointment/treasury expenses to avoid double counting.'),'bi-note'));h.append(p);detailPanel(h);
 }
 async function load(){
  if(!active||!can()||!online()||busy||uploadBusy||!F)return;
  const u=profile().id,g=++seq;owner=u;busy=true;error=false;if(upload)upload.preview=null;rows=null;details=[];render();
  try{const scope=await bounded(()=>window.KYUMDataAccessScope.resolve({domain:'customers',requireFresh:true}),12000);if(!current(g,u)||scope?.mode!=='all')throw Error('scope');
   const [r,d]=await Promise.all([bounded(()=>window.customerSupabase.from('daftra_bi_expense_snapshots_v1').select('period_year,site_id,branch_id,currency,source_version,period_from,period_through,observed_at,payload').order('period_year',{ascending:false}),15000),bounded(()=>window.customerSupabase.from('daftra_bi_expense_details_v1').select('period_year,matched_through,source_sha256,imported_at,payload').order('period_year',{ascending:false}),15000).catch(()=>null)]);
   if(!current(g,u)||window.KYUMDataAccessScope?.current?.(u)?.mode!=='all')throw Error('scope');
   if(r.error||!Array.isArray(r.data)||!r.data.every(F.validate)||new Set(r.data.map(x=>x.period_year)).size!==r.data.length)throw Error('snapshot');
   rows=r.data;details=!d?.error&&Array.isArray(d?.data)?d.data.filter(x=>F.validateExpenseDetail(x,rows.find(s=>s.period_year===x.period_year))):[];year=rows.some(x=>x.period_year===year)?year:rows[0]?.period_year??null;month=0;
  }catch(_){if(current(g,u)){rows=null;details=[];error=true;}}finally{if(seq===g){busy=false;render();}}
 }
 function invalidate(){clear();render();if(active&&can()&&online())void load();}
 window.addEventListener('kyum-view-changed',e=>{const next=e.detail?.view===SCREEN;if(next===active)return;active=next;invalidate();});
 for(const event of ['customer-auth-ready','kyum-auth-state-changed','offline','online'])window.addEventListener(event,()=>{if(active)invalidate();});
 window.addEventListener('kyum-navigation-permissions-applied',()=>{if(active&&(!can()||owner!==profile()?.id||rows&&window.KYUMDataAccessScope?.current?.(owner)?.mode!=='all'))invalidate();});
 window.addEventListener('petatoe-language-changed',()=>{if(active)render();});
})();
