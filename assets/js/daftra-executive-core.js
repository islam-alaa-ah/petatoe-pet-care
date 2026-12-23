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
 function registry(rows,y,m=0){
  const out={billed:0,without:0,billedCents:0,withoutCents:0,unknown:0,monthly:Array.from({length:12},()=>0)},seen=new Set();
  for(const r of rows){
   if(r.status!=='صادرة'||!inPeriod(r.invoiceDate,y,m))continue;
   if(!r.id||seen.has(r.id))throw Error('BI_REGISTRY_DUPLICATE');seen.add(r.id);
   if(typeof r.isWithoutInvoice!=='boolean'||(!r.isWithoutInvoice&&!String(r.storedInvoiceNumber||r.invoiceNumber||'').trim())){out.unknown++;continue;}
   const c=grossCents({invoice_amount:r.invoiceAmountInclTax,final_amount:r.invoiceAmountInclTax});
   if(c===null){out.unknown++;continue;}
   const k=r.isWithoutInvoice?'without':'billed';out[k]++;out[k+'Cents']+=c;out.monthly[Number(r.invoiceDate.slice(5,7))-1]+=c;
  }
  out.total=out.billedCents+out.withoutCents;if(!Number.isSafeInteger(out.total))throw Error('BI_REGISTRY_LIMIT');return out;
 }
 function heatmap(visits,y,m=0){
  const cells=Array.from({length:7},()=>Array(24).fill(0));let missing=0,count=0;
  for(const v of visits){if(v.status==='ملغاة'||!inPeriod(v.scheduled_date,y,m))continue;
   const t=String(v.scheduled_time??'');if(!/^([01]\d|2[0-3]):[0-5]\d/.test(t)){missing++;continue;}
   const day=new Date(v.scheduled_date+'T00:00:00Z').getUTCDay(),hour=Number(t.slice(0,2));cells[day][hour]++;count++;}
  let peak=null;for(let d=0;d<7;d++)for(let h=0;h<24;h++)if(cells[d][h]&&(!peak||cells[d][h]>peak.count))peak={day:d,hour:h,count:cells[d][h]};
  return {cells,missing,count,peak};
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
  let value=0,paid=0,due=0,covered=0,excluded=0;
  for(const v of visits){if(v.status!=='مؤكدة'||!inPeriod(v.scheduled_date,y,m))continue;
   const id=v.installation_request_id,s=byVisit.get(v.id),c=cs.get(id);
   if(req.get(id)?.length!==1||s?.length!==1||s[0].installation_request_id!==id||!c){excluded++;continue;}
   const amount=grossCents(s[0]),p=grossCents({invoice_amount:c.amount_collected,final_amount:c.amount_collected});
   if(amount===null||p===null){excluded++;continue;}
   value+=amount;paid+=p;due+=Math.max(0,amount-p);covered++;
  }
  if(![value,paid,due].every(Number.isSafeInteger))throw Error('BI_COLLECTION_LIMIT');
  return {value,paid,due,covered,excluded};
 }
 root.PetatoeExecutiveCore=Object.freeze({KEYS,years,chooseYear,grossCents,aggregate,inPeriod,registry,heatmap,customers,collectionCohort});
})(typeof window==='object'?window:globalThis);
