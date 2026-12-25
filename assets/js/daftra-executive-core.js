/* Executive BI: pure read-only aggregation, visit cohort (scheduled date). */
(function(root){
 'use strict';
 const KEYS=['billed','without','review','pending','cancelled'];
 const validDate=v=>typeof v==='string'&&/^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$/.test(v);
 const years=visits=>[...new Set(visits.filter(v=>validDate(v.scheduled_date)).map(v=>Number(v.scheduled_date.slice(0,4))))].sort((a,b)=>b-a);
 const chooseYear=(list,current)=>list.includes(current)?current:(list[0]??null);
 // Existing sales gross basis, but exact decimal half-up rounding at the record boundary.
 // This is reporting only; it does not modify saved values or the invoicing calculator.
 function decimal(v){
  if(typeof v!=='number'&&typeof v!=='string')return null;
  if(typeof v==='number'&&!Number.isFinite(v))return null;
  const m=String(v).match(/^(\d{1,16})(?:\.(\d{1,16}))?$/);
  if(!m)return null;
  return [BigInt(m[1]+(m[2]||'')),10n**BigInt((m[2]||'').length)];
 }
 function grossCents(s){
  const base=decimal(s.invoice_amount);
  if(!base)return null;
  let n,d;
  if(s.final_amount!=null){const f=decimal(s.final_amount);if(!f)return null;[n,d]=f;}
  else{const tax=decimal(s.tax_rate??15);if(!tax)return null;const [t,u]=tax;n=base[0]*(100n*u+t);d=base[1]*100n*u;}
  const c=(n*200n+d)/(2n*d);
  return c<=BigInt(Number.MAX_SAFE_INTEGER)?Number(c):null;
 }
 function aggregate(visits,sales,year,month=0){
  if(!Number.isInteger(year)||!Number.isInteger(month)||month<0||month>12)throw Error('BI_FILTER');
  const seen=new Set(),byVisit=new Map();
  for(const s of sales){
   if(s.status!=='صادرة'||s.source_type!=='installation'||!s.installation_execution_visit_id)continue;
   if(seen.has(s.id))throw Error('BI_DUPLICATE_SALE');
   seen.add(s.id);const k=s.installation_execution_visit_id;
   if(!byVisit.has(k))byVisit.set(k,[]);byVisit.get(k).push(s);
  }
  const out={total:0,executed:0,confirmed:0,customers:0,rows:Object.fromEntries(KEYS.map(k=>[k,{count:0,cents:0,valued:0}])),monthly:Array.from({length:12},(_,i)=>({month:i+1,count:0,executed:0,billed:0,without:0})),teams:[],salesIds:[]};
  const visitsSeen=new Set(),clients=new Set(),teams=new Map();
  for(const v of visits){
   if(!validDate(v.scheduled_date))throw Error('BI_DATE');
   if(visitsSeen.has(v.id))throw Error('BI_DUPLICATE_VISIT');visitsSeen.add(v.id);
   const y=Number(v.scheduled_date.slice(0,4)),m=Number(v.scheduled_date.slice(5,7));
   if(y!==year||(month&&m!==month))continue;
   out.total++;const slot=out.monthly[m-1];slot.count++;
   const confirmed=v.status==='مؤكدة',cancelled=v.status==='ملغاة',executed=!cancelled&&Boolean(v.completed_at||confirmed);
   if(executed){out.executed++;slot.executed++;if(v.request?.customer_id)clients.add(v.request.customer_id);if(v.installation_team_id)teams.set(v.installation_team_id,(teams.get(v.installation_team_id)||0)+1);}
   if(confirmed)out.confirmed++;
   const candidates=byVisit.get(v.id)||[],s=candidates.length===1?candidates[0]:null;
   let k=cancelled?'cancelled':!confirmed?'pending':'review',c=null;
   if(confirmed&&s&&s.installation_request_id===v.installation_request_id&&typeof s.is_without_invoice==='boolean'&&(s.is_without_invoice||String(s.invoice_number??'').trim())){
    c=grossCents(s);if(c!==null){k=s.is_without_invoice?'without':'billed';out.salesIds.push(s.id);}
   }
   const row=out.rows[k];row.count++;
   if(c!==null&&(k==='billed'||k==='without')){row.cents+=c;row.valued++;if(!Number.isSafeInteger(row.cents))throw Error('BI_AMOUNT_LIMIT');slot[k]+=c;}
  }
  out.customers=clients.size;out.teams=[...teams].map(([id,count])=>({id,count})).sort((a,b)=>b.count-a.count||a.id.localeCompare(b.id));
  out.activityCents=out.rows.billed.cents+out.rows.without.cents;
  if(!Number.isSafeInteger(out.activityCents))throw Error('BI_AMOUNT_LIMIT');
  return out;
 }

 // Pure reporting helpers, independent of issuing, payment and return paths.
 const inPeriod=(date,y,m=0)=>validDate(date)&&Number(date.slice(0,4))===y&&(!m||Number(date.slice(5,7))===m);
 function signedCents(v){if(typeof v!=='number'&&typeof v!=='string')return null;const s=String(v),negative=s.startsWith('-'),n=decimal(negative?s.slice(1):s);if(!n)return null;const c=(n[0]*200n+n[1])/(2n*n[1]);return c<=BigInt(Number.MAX_SAFE_INTEGER)?Number(c)*(negative?-1:1):null;}
 function registry(rows,y,m=0){
  const out={billed:0,without:0,billedCents:0,withoutCents:0,adjustments:0,adjustmentCents:0,unknown:0,monthly:Array.from({length:12},()=>0)},seen=new Set();
  for(const r of rows){
   if(r.status!=='صادرة'||!inPeriod(r.invoiceDate,y,m))continue;
   if(!r.id||seen.has(r.id))throw Error('BI_REGISTRY_DUPLICATE');seen.add(r.id);
   if(typeof r.isWithoutInvoice!=='boolean'||(!r.isWithoutInvoice&&!String(r.storedInvoiceNumber||r.invoiceNumber||'').trim())){out.unknown++;continue;}
   const c=signedCents(r.invoiceAmountInclTax);
   if(c===null){out.unknown++;continue;}
   if(c<0){if(!r.isHistorical||r.isWithoutInvoice){out.unknown++;continue;}out.adjustments++;out.adjustmentCents+=c;out.monthly[Number(r.invoiceDate.slice(5,7))-1]+=c;continue;}
   const k=r.isWithoutInvoice?'without':'billed';out[k]++;out[k+'Cents']+=c;out.monthly[Number(r.invoiceDate.slice(5,7))-1]+=c;
  }
  out.total=out.billedCents+out.withoutCents+out.adjustmentCents;if(![out.total,out.billedCents,out.withoutCents,out.adjustmentCents,...out.monthly].every(Number.isSafeInteger))throw Error('BI_REGISTRY_LIMIT');return out;
 }
 // Monthly management sales targets; no forecast or accounting adjustment.
 function parseTarget(raw){
  if(typeof raw!=='string')return undefined;
  const v=raw.trim().replace(/[٠-٩]/g,x=>String(x.charCodeAt(0)-1632)).replace(/[۰-۹]/g,x=>String(x.charCodeAt(0)-1776)).replace('٫','.');
  if(v==='')return null;
  if(!/^[0-9]{1,10}(?:\.[0-9]{1,2})?$/.test(v))return undefined;
  const [whole,dec='']=v.split('.'),c=Number(whole)*100+Number(dec.padEnd(2,'0'));
  return Number.isSafeInteger(c)&&c>0&&c<=100000000000?c:undefined;
 }
 function validTarget(r){return !!r&&Number.isInteger(r.period_year)&&r.period_year>=2025&&r.period_year<=2100&&Number.isSafeInteger(r.revision)&&r.revision>0&&typeof r.updated_at==='string'&&Number.isFinite(Date.parse(r.updated_at))&&Array.isArray(r.monthly_cents)&&r.monthly_cents.length===12&&r.monthly_cents.every(v=>v===null||Number.isSafeInteger(v)&&v>0&&v<=100000000000);}
 function targetPerformance(rows,plan,y,m=0,today){
  if(!Number.isInteger(y)||y<2025||y>2100||!Number.isInteger(m)||m<0||m>12||!validDate(today))return null;
  if(plan&&(!validTarget(plan)||plan.period_year!==y))return null;
  const vals=plan?.monthly_cents??Array(12).fill(null),configured=vals.filter(x=>x!==null).length,configuredTotal=configured?vals.reduce((n,x)=>n+(x??0),0):null;
  const target=m?vals[m-1]:configured===12?configuredTotal:null;
  let actual=null;
  if(Array.isArray(rows)&&(y<thisYearFromDate(today)||y===thisYearFromDate(today)&&(!m||m<=Number(today.slice(5,7))))){
   try{const scoped=rows.filter(r=>typeof r.invoiceDate==='string'&&r.invoiceDate<=today),reg=registry(scoped,y,m);if(!reg.unknown)actual=reg.total;}catch{}
  }
  return {target,actual,configured,configuredTotal,achievement:actual!==null&&target!==null?100*actual/target:null,remaining:actual!==null&&target!==null?Math.max(target-actual,0):null};
 }
 const thisYearFromDate=d=>Number(d.slice(0,4));

 // BI07: transparent rolling-origin model selection. No trained AI, external service or writes.
 function shiftMonth(key,delta){if(!/^(20[0-9]{2})-(0[1-9]|1[0-2])$/.test(key))return null;const d=new Date(Date.UTC(Number(key.slice(0,4)),Number(key.slice(5,7))-1+delta,1));return d.toISOString().slice(0,7);}
 function backtestForecast(series,last,horizon=1){
  if(!Array.isArray(series)||!shiftMonth(last,0)||![1,2].includes(horizon))return null;
  const map=new Map();
  for(const r of series){if(!r||!shiftMonth(r.key,0)||map.has(r.key)||!(r.value===null||Number.isSafeInteger(r.value)&&r.value>0))return null;map.set(r.key,r.value);}
  const sample=[];
  for(let i=0;i<12;i++){const k=shiftMonth(last,-i),v=map.get(k);if(!Number.isSafeInteger(v)||v<=0)break;sample.unshift({key:k,value:v});}
  // All methods use identical three held-out origins and at least six prior observations.
  if(sample.length<8+horizon)return null;
  const values=sample.map(x=>x.value),methods=[['last',1],['mean3',3],['mean6',6]],predict=(xs,n)=>Math.round(xs.slice(-n).reduce((a,b)=>a+b,0)/n);
  const candidates=methods.map(([method,n])=>{
   const residuals=[];let denominator=0;
   for(let i=values.length-3;i<values.length;i++){const predicted=predict(values.slice(0,i-horizon+1),n);residuals.push(Math.abs(values[i]-predicted));denominator+=values[i];}
   const absolute=residuals.reduce((a,b)=>a+b,0);
   return {method,n,error:100*absolute/denominator,maxError:Math.max(...residuals),absolute};
  }).sort((a,b)=>a.absolute-b.absolute);
  const best=candidates[0],value=predict(values,best.n);
  return {key:shiftMonth(last,horizon),from:sample[0].key,through:last,months:sample.length,tests:3,horizon,method:best.method,value,error:best.error,maxError:best.maxError,candidates:candidates.map(x=>({method:x.method,error:x.error})),lower:Math.max(0,value-best.maxError),upper:value+best.maxError};
 }
 function forecastInputs(registryRows,financial,F,today){
  if(!Array.isArray(registryRows)||!validDate(today))return null;
  const last=shiftMonth(today.slice(0,7),-1);if(!last)return null;
  const sales=[],expenses=[],revenue=[];
  for(let i=11;i>=0;i--){
   const key=shiftMonth(last,-i),y=Number(key.slice(0,4)),m=Number(key.slice(5,7)),r=registry(registryRows,y,m);
   sales.push({key,value:!r.unknown&&(r.billed+r.without+r.adjustments)>0&&r.total>0?r.total:null});
   const f=Array.isArray(financial)&&F?financial.find(x=>x.period_year===y):null,e=f&&F.validate(f)?F.select(f,m):null;
   const full=e&&e.through===new Date(Date.UTC(y,m,0)).toISOString().slice(0,10)&&e.expenses>0;
   const p=full?registryProfit(registryRows,e,y,m):null;
   expenses.push({key,value:full?e.expenses:null});
   revenue.push({key,value:p&&p.revenue+p.withoutGross>0?p.revenue+p.withoutGross:null});
  }
  return {last,sales,expenses,revenue};
 }
 function forecastReport(inputs){
  if(!inputs)return null;
  const {last,sales,expenses,revenue}=inputs;
  const periods=[1,2].map(h=>{
   const s=backtestForecast(sales,last,h),e=backtestForecast(expenses,last,h),r=backtestForecast(revenue,last,h);
   // Profit basis is the existing operational revenue less expenses, NOT gross sales less expenses.
   const aligned=e&&r&&e.from===r.from&&e.through===r.through;
   return {key:shiftMonth(last,h),sales:s,expenses:e,revenue:aligned?r:null,profit:aligned?r.value-e.value:null,profitLower:aligned?r.lower-e.upper:null,profitUpper:aligned?r.upper-e.lower:null};
  });
  const a=revenue.at(-1)?.value,b=revenue.at(-2)?.value,c=expenses.at(-1)?.value,d=expenses.at(-2)?.value;
  let alert=null;
  if([a,b,c,d].every(v=>Number.isSafeInteger(v)&&v>0)){
   const revenueChange=100*(a-b)/b,expenseChange=100*(c-d)/d,marginChange=100*((a-c)/a-(b-d)/b);
   if(expenseChange>revenueChange&&marginChange<0)alert={key:last,prior:shiftMonth(last,-1),revenueChange,expenseChange,marginChange};
  }
  return {last,periods,alert};
 }

 function heatmap(visits,y,m=0){
  const cells=Array.from({length:7},()=>Array(24).fill(0));let missing=0,count=0;
  for(const v of visits){if(v.status==='ملغاة'||!inPeriod(v.scheduled_date,y,m))continue;
   const t=String(v.scheduled_time??'');if(!/^([01]\d|2[0-3]):[0-5]\d/.test(t)){missing++;continue;}
   const day=new Date(v.scheduled_date+'T00:00:00Z').getUTCDay(),hour=Number(t.slice(0,2));cells[day][hour]++;count++;}
  let peak=null;for(let d=0;d<7;d++)for(let h=0;h<24;h++)if(cells[d][h]&&(!peak||cells[d][h]>peak.count))peak={day:d,hour:h,count:cells[d][h]};
  return {cells,missing,count,peak};
 }
 // Fixed session hours follow installation-scheduling.js timeOptions and service validation.
 const SESSION_HOURS=Object.freeze([12,14,16,18,20,22]);
 function heatmapSessionView(hm){
  let visibleCount=0,peak=null;
  for(let day=0;day<7;day++)for(const hour of SESSION_HOURS){
   const count=hm.cells[day][hour];visibleCount+=count;
   if(count&&(!peak||count>peak.count))peak={day,hour,count};
  }
  return {hours:SESSION_HOURS,visibleCount,outsideCount:hm.count-visibleCount,peak};
 }
 function customers(visits,y,m=0){
  const first=new Map(),selected=new Map();
  for(const v of visits){const id=v.request?.customer_id;if(!id||v.status==='ملغاة'||!(v.completed_at||v.status==='مؤكدة')||!validDate(v.scheduled_date))continue;
   if(!first.has(id)||first.get(id)>v.scheduled_date)first.set(id,v.scheduled_date);
   if(inPeriod(v.scheduled_date,y,m))selected.set(id,(selected.get(id)||0)+1);}
  let fresh=0,repeat=0;for(const [id,n] of selected){if(inPeriod(first.get(id),y,m))fresh++;if(n>1||!inPeriod(first.get(id),y,m))repeat++;}
  return {total:selected.size,fresh,repeat};
 }
 function collectionCohort(visits,sales,collections,y,m=0){
  const req=new Map(),byVisit=new Map(),cs=new Map();
  for(const v of visits){if(v.status==='ملغاة')continue;const id=v.installation_request_id;if(!req.has(id))req.set(id,[]);req.get(id).push(v);}
  for(const s of sales){if(s.status!=='صادرة'||s.source_type!=='installation')continue;const id=s.installation_execution_visit_id;if(!byVisit.has(id))byVisit.set(id,[]);byVisit.get(id).push(s);}
  for(const c of collections){if(cs.has(c.installation_request_id))throw Error('BI_COLLECTION_DUPLICATE');cs.set(c.installation_request_id,c);}
  let value=0,paid=0,due=0,covered=0,excluded=0,excess=0,overpaid=0;const reasons={multipleVisits:0,invalidSale:0,missingCollection:0,invalidAmount:0};
  for(const v of visits){if(v.status!=='مؤكدة'||!inPeriod(v.scheduled_date,y,m))continue;
   const id=v.installation_request_id,s=byVisit.get(v.id),c=cs.get(id);
   if(req.get(id)?.length!==1){excluded++;reasons.multipleVisits++;continue;}
   if(s?.length!==1||s[0].installation_request_id!==id||typeof s[0].is_without_invoice!=='boolean'||(!s[0].is_without_invoice&&!String(s[0].invoice_number||'').trim())){excluded++;reasons.invalidSale++;continue;}
   if(!c){excluded++;reasons.missingCollection++;continue;}
   const amount=grossCents(s[0]),p=grossCents({invoice_amount:c.amount_collected,final_amount:c.amount_collected});
   if(amount===null||p===null){excluded++;reasons.invalidAmount++;continue;}
   value+=amount;paid+=p;due+=Math.max(0,amount-p);excess+=Math.max(0,p-amount);if(p>amount)overpaid++;covered++;
  }
  if(![value,paid,due,excess].every(Number.isSafeInteger)||value-paid!==due-excess)throw Error('BI_COLLECTION_LIMIT');
  return {value,paid,due,covered,excluded,excess,overpaid,reasons};
 }

 // Derive detail from the same guarded cohort, not from a second financial ledger.
 function collectionBreakdown(visits,sales,collections,y,m=0){
  const total=collectionCohort(visits,sales,collections,y,m);
  const empty=()=>({value:0,paid:0,due:0,excess:0,covered:0,excluded:0});
  const groups={billed:empty(),without:empty()},status={settled:0,partial:0,unpaid:0,excess:0};
  const monthly=Array.from({length:12},(_,i)=>({month:i+1,...empty()}));
  const byRequest=new Map(),byVisit=new Map(),byCollection=new Map();
  for(const v of visits){if(v.status==='ملغاة')continue;const k=v.installation_request_id;if(!byRequest.has(k))byRequest.set(k,[]);byRequest.get(k).push(v);}
  for(const s of sales){if(s.status!=='صادرة'||s.source_type!=='installation')continue;const k=s.installation_execution_visit_id;if(!byVisit.has(k))byVisit.set(k,[]);byVisit.get(k).push(s);}
  for(const c of collections)byCollection.set(c.installation_request_id,c);
  // Reuse exact cohort eligibility for each request, including visits outside the filter.
  for(const v of visits){if(v.status!=='مؤكدة'||!inPeriod(v.scheduled_date,y,m))continue;
   const k=v.installation_request_id,rows=byRequest.get(k)||[],s=byVisit.get(v.id)||[],c=byCollection.get(k);
   const one=collectionCohort(rows,s,c?[c]:[],y,m);
   const bucket=monthly[Number(v.scheduled_date.slice(5,7))-1];
   if(!bucket)throw Error('BI_COLLECTION_MONTH');
   // Multiple confirmed visits are excluded per visit, not once per request.
   if(rows.length!==1||one.covered!==1){bucket.excluded++;continue;}
   const g=groups[s[0].is_without_invoice?'without':'billed'];
   for(const target of [bucket,g]){for(const k of ['value','paid','due','excess','covered'])target[k]+=one[k];}
   status[one.excess>0?'excess':one.due===0?'settled':one.paid===0?'unpaid':'partial']++;
  }
  for(const k of ['value','paid','due','excess','covered','excluded'])if(monthly.reduce((n,x)=>n+x[k],0)!==total[k])throw Error('BI_COLLECTION_BREAKDOWN_MISMATCH');
  for(const k of ['value','paid','due','excess','covered'])if(groups.billed[k]+groups.without[k]!==total[k])throw Error('BI_COLLECTION_GROUP_MISMATCH');
  return {total,groups,status,monthly};
 }

 // Owner-approved operational estimate; only exact matched invoice evidence plus explicit unbilled gross.
 const EVIDENCE_FIELDS=['matched','without_invoice','excluded','linked_net','without_gross','excluded_gross'];
 function validProfitEvidence(e){
  if(!e||e.version!==1||!validDate(e.from)||!validDate(e.through)||e.from>e.through||!Array.isArray(e.days)||!e.readSyncAt||!Number.isFinite(Date.parse(e.readSyncAt))||!validDate(e.cacheFrom)||!validDate(e.cacheThrough)||e.cacheFrom>e.cacheThrough)return false;
  const seen=new Set();return e.days.every(d=>validDate(d.report_date)&&d.report_date>=e.from&&d.report_date<=e.through&&!seen.has(d.report_date)&&(seen.add(d.report_date),true)&&EVIDENCE_FIELDS.every(k=>Number.isSafeInteger(d[k])&&d[k]>=0));
 }
 function profitEstimate(e,expense,y,m=0){
  if(!validProfitEvidence(e)||!expense||!Number.isSafeInteger(expense.expenses)||!validDate(expense.from)||!validDate(expense.through)||expense.from>expense.through||expense.from<e.from||expense.through>e.through||!inPeriod(expense.from,y,m)||!inPeriod(expense.through,y,m))return null;
  const t=Object.fromEntries(EVIDENCE_FIELDS.map(k=>[k,0]));
  for(const d of e.days){if(d.report_date<expense.from||d.report_date>expense.through)continue;for(const k of EVIDENCE_FIELDS)t[k]+=d[k];}
  const amount=t.linked_net+t.without_gross-expense.expenses;
  if(!Object.values(t).every(Number.isSafeInteger)||!Number.isSafeInteger(amount)||!(t.matched+t.without_invoice))return null;
  return {amount,revenue:t.linked_net,withoutGross:t.without_gross,expenses:expense.expenses,count:t.matched,withoutCount:t.without_invoice,excluded:t.excluded,excludedGross:t.excluded_gross,partial:t.excluded>0||e.cacheFrom>expense.from||e.cacheThrough<expense.through,from:expense.from,through:expense.through,readSyncAt:e.readSyncAt,cacheFrom:e.cacheFrom,cacheThrough:e.cacheThrough};
 }
 // Pure geometry: keep a tooltip fully inside the intersection of viewport and screen.
 function tooltipPlacement(anchor,bounds,width,height,gap=8){
  const l=bounds.left+gap,r=bounds.right-gap,t=bounds.top+gap,b=bounds.bottom-gap;
  const availableWidth=Math.max(0,r-l),availableHeight=Math.max(0,b-t);
  const w=Math.min(Math.max(0,width),availableWidth),h=Math.min(Math.max(0,height),availableHeight);
  const clamp=(v,min,max)=>Math.min(Math.max(v,min),Math.max(min,max));
  const below=anchor.bottom+gap,above=anchor.top-gap-h;
  const preferred=below+h<=b?below:above>=t?above:below;
  return {left:clamp((anchor.left+anchor.right-w)/2,l,r-w),top:clamp(preferred,t,b-h),width:w,height:h};
 }
 // Full registry scenario, distinct from the strictly matched reconciliation evidence.
 function registryProfit(rows,expense,y,m=0,evidence=null){
  if(!Array.isArray(rows)||!expense||!Number.isSafeInteger(expense.expenses)||!validDate(expense.from)||!validDate(expense.through)||expense.from>expense.through||!inPeriod(expense.from,y,m)||!inPeriod(expense.through,y,m))return null;
  const scoped=rows.filter(r=>r.invoiceDate>=expense.from&&r.invoiceDate<=expense.through&&r.status==='صادرة');
  const totals=registry(scoped,y,m);if(totals.unknown||!(totals.billed+totals.without+totals.adjustments))return null;
  let net=0,adjustmentNet=0;const numbers=new Set();let duplicateNumbers=0;
  for(const r of scoped){if(r.isWithoutInvoice)continue;const n=signedCents(r.invoiceAmount),g=signedCents(r.invoiceAmountInclTax);
   if(n===null||g===null||(g<0?(n>0||n<g):(n<0||n>g)))return null;
   if(g<0)adjustmentNet+=n;else{net+=n;const k=String(r.storedInvoiceNumber||r.invoiceNumber||'').trim();if(numbers.has(k))duplicateNumbers++;numbers.add(k);}
  }
  const amount=net+adjustmentNet+totals.withoutCents-expense.expenses;
  if(![net,adjustmentNet,amount].every(Number.isSafeInteger))return null;
  const match=profitEstimate(evidence,expense,y,m);
  const verified=!!match&&!match.partial&&!duplicateNumbers&&!totals.adjustments&&match.count===totals.billed&&match.revenue===net&&match.withoutGross===totals.withoutCents;
  return {amount,revenue:net+adjustmentNet,positiveNet:net,adjustmentNet,withoutGross:totals.withoutCents,expenses:expense.expenses,count:totals.billed,withoutCount:totals.without,adjustments:totals.adjustments,duplicateNumbers,verified,from:expense.from,through:expense.through,match};
 }
 // Monthly operational profitability uses precisely the existing registryProfit formula.
 function monthlyProfitAnalysis(rows,financial,F,y,m=0,evidence=null){
  if(!Array.isArray(rows)||!F?.validate(financial)||financial.period_year!==y||!Number.isInteger(m)||m<0||m>12)return null;
  const result=[];
  for(let i=1;i<=financial.payload.months.length;i++){
   if(m&&i!==m)continue;
   const fin=F.select(financial,i);if(!fin)return null;
   const p=registryProfit(rows,fin,y,i,evidence);
   const revenue=p?p.revenue+p.withoutGross:null;
   result.push({month:i,from:fin.from,through:fin.through,full:fin.through===new Date(Date.UTC(y,i,0)).toISOString().slice(0,10),expenses:fin.expenses,revenue,amount:p?.amount??null,margin:p&&revenue>0?100*p.amount/revenue:null,verified:p?.verified===true});
  }
  return result;
 }

 function registryCustomers(rows,y,m=0){
  const first=new Map(),period=new Map();let unknown=0;
  for(const r of rows||[]){if(r.status!=='صادرة'||!validDate(r.invoiceDate))continue;const id=r.customerId;if(!id){if(inPeriod(r.invoiceDate,y,m))unknown++;continue;}
   if(!first.has(id)||first.get(id)>r.invoiceDate)first.set(id,r.invoiceDate);
   if(inPeriod(r.invoiceDate,y,m))period.set(id,(period.get(id)||0)+1);
  }
  let fresh=0,repeat=0;for(const [id,n] of period){if(inPeriod(first.get(id),y,m))fresh++;if(n>1||!inPeriod(first.get(id),y,m))repeat++;}
  return {total:period.size,fresh,repeat,unknown};
 }
 function historicalSummary(rows,y,m=0){
  const services=new Map();let lines=0,unspecified=0,cashAggregate=0,cashRows=0;
  for(const r of rows||[]){if(!inPeriod(r.date,y,m))continue;
   const n=Number(r.count);if(!Number.isSafeInteger(n)||n<1)throw Error('BI_HISTORY_COUNT');
   if(r.type==='cash_aggregate'){const c=grossCents({invoice_amount:r.gross,final_amount:r.gross});if(c===null)throw Error('BI_HISTORY_AMOUNT');cashAggregate+=c;cashRows+=n;continue;}
   if(r.type!=='invoice_line')throw Error('BI_HISTORY_TYPE');lines+=n;
   const q=Number(r.quantity);if(!r.service_id&&!r.service_name){unspecified+=n;continue;}
   if(!Number.isFinite(q)||q<0)throw Error('BI_HISTORY_QUANTITY');
   const key=r.service_id||'name:'+r.service_name,old=services.get(key)||{id:r.service_id,name:r.service_name,value:0};old.value+=q;services.set(key,old);
  }
  if(!Number.isSafeInteger(cashAggregate))throw Error('BI_HISTORY_LIMIT');
  return {lines,unspecified,cashAggregate,cashRows,services:[...services.values()].sort((a,b)=>b.value-a.value)};
 }
 function validBundles(rows,ids,kind){
  if(!Array.isArray(rows)||rows.length!==ids.length)return false;
  const wanted=new Set(ids);
  return rows.every(r=>r&&wanted.delete(String(r.id))&&(kind==='biHistory'?Array.isArray(r.history):['visits','sales','lines','collections'].every(k=>Array.isArray(r[k]))))&&wanted.size===0;
 }

 // The display snapshot is deliberately smaller than the source caches.
 // It contains only the fields used by the read-only dashboard, not customer contact data.
 const SNAPSHOT_VERSION=1,SNAPSHOT_MAX_AGE=7*86400000;
 const pick=(r,keys)=>Object.fromEntries(keys.map(k=>[k,r[k]??null]));
 const scopeSignature=s=>JSON.stringify([s?.mode,[...(s?.representativeIds||[])].sort()]);
 const snapshotKey=(role,scope)=>'bi-executive-display:v'+SNAPSHOT_VERSION+':'+role+':'+scopeSignature(scope);
 function encodeSnapshot(model,user,scope,now=Date.now()){
  if(!model?.complete||!model.operationsAvailable||!Array.isArray(model.registry)||!Array.isArray(model.collections)||!user?.id||model.role!==user.role||model.scopeKey!==scopeSignature(scope)||!Number.isFinite(model.syncedAt)||model.syncedAt>now)return null;
  const admin=user.role==='super_admin'&&scope.mode==='all';
  return {version:SNAPSHOT_VERSION,owner:user.id,role:user.role,scopeKey:model.scopeKey,syncedAt:model.syncedAt,
   visits:model.visits.map(v=>({...pick(v,['id','installation_request_id','scheduled_date','scheduled_time','status','completed_at','installation_team_id']),request:pick(v.request||{},['customer_id','representative_id'])})),
   sales:model.sales.map(r=>pick(r,['id','installation_request_id','installation_execution_visit_id','invoice_number','invoice_amount','final_amount','tax_rate','is_without_invoice','status','source_type','representative_id'])),
   lines:model.lines.map(r=>pick(r,['id','sales_invoice_id','service_type_id','quantity'])),
   collections:model.collections.map(r=>pick(r,['installation_request_id','amount_collected'])),
   registry:model.registry.map(r=>pick(r,['id','invoiceDate','invoiceNumber','storedInvoiceNumber','invoiceAmount','invoiceAmountInclTax','isWithoutInvoice','status','isHistorical','representativeId','customerId'])),
   financial:admin?model.financial:[],history:admin?model.history:null,profitEvidence:admin?model.profitEvidence:[],
   names:[...model.serviceNames].map(([id,name])=>[id,name]),teams:[...model.teams].map(([id,r])=>[id,pick(r,['name','car_name'])]),years:[...model.years]};
 }
 function decodeSnapshot(s,user,scope,F,now=Date.now()){
  try{
   if(!s||s.version!==SNAPSHOT_VERSION||!user?.id||s.owner!==user.id||s.role!==user.role||s.scopeKey!==scopeSignature(scope)||!Number.isFinite(s.syncedAt)||s.syncedAt>now||now-s.syncedAt>SNAPSHOT_MAX_AGE)return null;
   const admin=user.role==='super_admin'&&scope.mode==='all',allowed=id=>scope.mode==='all'||scope.mode==='selected'&&scope.representativeIds.includes(id);
   if(!['visits','sales','lines','collections','registry','financial','profitEvidence','names','teams','years'].every(k=>Array.isArray(s[k])))return null;
   if(!admin&&(s.financial.length||s.profitEvidence.length||s.history!==null))return null;
   if(admin&&(!Array.isArray(s.history)||!F||!s.financial.every(r=>F.validate(r))||!s.profitEvidence.every(validProfitEvidence)||new Set(s.financial.map(r=>r.period_year)).size!==s.financial.length||s.profitEvidence.length!==s.financial.length||s.financial.some(r=>!s.profitEvidence.some(e=>e.from===r.period_from&&e.through===r.period_through))))return null;
   if(!s.visits.every(v=>v.id&&v.request&&allowed(v.request.representative_id)&&validDate(v.scheduled_date))||!s.sales.every(r=>r.id&&allowed(r.representative_id))||!s.registry.every(r=>r.id&&(r.isHistorical?scope.mode==='all':allowed(r.representativeId))))return null;
   const vIds=new Set(s.visits.map(v=>v.id)),saleIds=new Set(s.sales.map(r=>r.id)),reqIds=new Set(s.visits.map(v=>v.installation_request_id));
   if(!s.sales.every(r=>vIds.has(r.installation_execution_visit_id))||!s.lines.every(r=>saleIds.has(r.sales_invoice_id))||!s.collections.every(r=>reqIds.has(r.installation_request_id)))return null;
   const expected=[...new Set([...years(s.visits),...s.registry.filter(r=>r.status==='صادرة'&&validDate(r.invoiceDate)).map(r=>Number(r.invoiceDate.slice(0,4))),...(s.history||[]).filter(r=>validDate(r.date)).map(r=>Number(r.date.slice(0,4))),...(admin?F.years(s.financial):[])])].sort((a,b)=>b-a);
   if(JSON.stringify(expected)!==JSON.stringify(s.years))return null;
   for(const y of expected){aggregate(s.visits,s.sales,y);collectionCohort(s.visits,s.sales,s.collections,y);registry(s.registry,y);if(admin)historicalSummary(s.history,y);}
   const names=new Map(s.names),teams=new Map(s.teams);
   if(names.size!==s.names.length||teams.size!==s.teams.length)return null;
   return {visits:s.visits,sales:s.sales,lines:s.lines,collections:s.collections,registry:s.registry,financial:s.financial,history:s.history,profitEvidence:s.profitEvidence,years:expected,serviceNames:names,teams,operationsAvailable:true,complete:true,scopeKey:s.scopeKey,role:s.role,syncedAt:s.syncedAt,fromCache:true};
  }catch{return null;}
 }
 // BI08: bounded per-snapshot memory of derived values, no persistent data.
 function createDashboardMemo(limit=64){
  if(!Number.isInteger(limit)||limit<1||limit>128)throw Error('BI_MEMO_LIMIT');
  let snapshot=null,scope=null;const entries=new Map();
  const clear=()=>{snapshot=null;scope=null;entries.clear();};
  return Object.freeze({clear,read(next,signature,key,compute){
   if(!next||typeof signature!=='string'||typeof key!=='string'||typeof compute!=='function')throw Error('BI_MEMO_INPUT');
   if(next!==snapshot||signature!==scope){clear();snapshot=next;scope=signature;}
   if(entries.has(key)){const value=entries.get(key);entries.delete(key);entries.set(key,value);return value;}
   const value=compute();entries.set(key,value);if(entries.size>limit)entries.delete(entries.keys().next().value);return value;
  }});
 }
 function dashboardSnapshotAllowed(model,profile,scope,owner){
  return !!(model&&profile?.id&&profile.id===owner&&profile.is_active===true&&profile.role===model.role&&typeof scope?.mode==='string'&&scope.mode&&model.scopeKey===JSON.stringify([scope.mode,[...(scope.representativeIds||[])].sort()]));
 }

 root.PetatoeExecutiveCore=Object.freeze({createDashboardMemo,dashboardSnapshotAllowed,KEYS,years,chooseYear,grossCents,aggregate,inPeriod,registry,signedCents,registryProfit,monthlyProfitAnalysis,parseTarget,validTarget,targetPerformance,backtestForecast,forecastInputs,forecastReport,heatmap,heatmapSessionView,customers,collectionCohort,collectionBreakdown,profitEstimate,validProfitEvidence,tooltipPlacement,registryCustomers,historicalSummary,validBundles,snapshotKey,encodeSnapshot,decodeSnapshot,SNAPSHOT_MAX_AGE});
})(typeof window==='object'?window:globalThis);
