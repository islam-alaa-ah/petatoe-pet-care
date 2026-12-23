/* Executive BI: pure read-only aggregation, visit cohort (scheduled date). */
(function(root){
 'use strict';
 const KEYS=['billed','without','review','pending','cancelled'];
 const validDate=v=>typeof v==='string'&&/^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$/.test(v);
 const years=visits=>[...new Set(visits.filter(v=>validDate(v.scheduled_date)).map(v=>Number(v.scheduled_date.slice(0,4))))].sort((a,b)=>b-a);
 const chooseYear=(list,current)=>list.includes(current)?current:(list[0]??null);
 // Same gross presentation basis as sales-invoices-service; integer halalas for summation.
 function grossCents(s){
  const base=Number(s.invoice_amount),tax=Number(s.tax_rate??15);
  const value=s.final_amount==null?base*(1+Math.max(0,tax)/100):Number(s.final_amount);
  if(s.invoice_amount==null||!Number.isFinite(value)||value<0||!Number.isSafeInteger(Math.round((value+Number.EPSILON)*100)))return null;
  return Math.round((value+Number.EPSILON)*100);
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
 root.PetatoeExecutiveCore=Object.freeze({KEYS,years,chooseYear,grossCents,aggregate});
})(typeof window==='object'?window:globalThis);
