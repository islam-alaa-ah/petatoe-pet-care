// Exact-ID read-only evidence; never authorizes a financial operation.
const id=x=>/^[1-9][0-9]{0,14}$/.test(String(x??''));
const same=(a,b)=>id(a)&&id(b)&&String(a)===String(b);
const day=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}(?: 00:00:00)?$/.test(x)?x.slice(0,10):null;
function cents(v){const m=String(v??'').match(/^(-?)(\d{1,12})(?:\.(\d{1,2})0*|\.0+)?$/);if(!m)return null;return (m[1]? -1:1)*(Number(m[2])*100+Number((m[3]??'').padEnd(2,'0')));}
const money=v=>{const c=cents(v);return c===null?null:c/100;};
export function localReady(x,kind){return x?.eligible===true&&id(x.id)&&id(x.invoice)&&cents(x.amount)>0&&day(x.evidence_date)===x.evidence_date&&(kind==='payments'?typeof x.method==='string'&&x.method.length>0&&id(x.treasury)&&typeof x.reference==='string'&&x.reference.length>0:cents(x.reversed)!==null&&cents(x.reversed)>=0);}
export function publicRow(x,status,remote=null,checks=[]){return {id:id(x.id)?String(x.id):null,invoice:id(x.invoice)?String(x.invoice):null,date:day(x.evidence_date),local:money(x.amount),remote:money(remote),origin:x.origin,status,checks};}
export function compare(x,r,kind){
 if(!localReady(x,kind))return publicRow(x,'local_hold');
 if(!r||!same(r.id,x.id)||String(r.branch_id)!=='1'||!(kind==='payments'?same(r.invoice_id,x.invoice):same(r.subscription_id,x.invoice)&&String(r.type)==='6'))return publicRow(x,'identity_hold');
 const fields=kind==='payments'?
 [['amount',cents(r.amount)!==null&&cents(r.amount)===cents(x.amount)],['date',day(r.date)===x.evidence_date],['currency',r.currency_code==='SAR'],['status',String(r.status)==='1'],['method',r.payment_method===x.method],['treasury',same(r.treasury_id,x.treasury)],['reference',r.transaction_id===x.reference]]:
 [['amount',cents(r.summary_total)!==null&&cents(r.summary_total)===cents(x.amount)],['date',day(r.date)===x.evidence_date],['currency',r.currency_code==='SAR'],['status',String(r.draft)==='0'&&r.e_invoice_status==='Valid']];
 if(kind==='returns'){
   const p=r.payment;
   const valid=Array.isArray(p)&&p.length<=40&&new Set(p.map(y=>String(y.id))).size===p.length&&p.every(y=>id(y.id)&&same(y.invoice_id,x.id)&&String(y.status)==='1'&&String(y.branch_id)==='1'&&y.currency_code==='SAR'&&cents(y.amount)!==null&&cents(y.amount)<0);
   fields.push(['reversal_total',valid&&p.reduce((n,y)=>n-cents(y.amount),0)===cents(x.reversed)]);
 }
 const checks=fields.filter(y=>!y[1]).map(y=>y[0]);return publicRow(x,checks.length?'difference':'field_match',kind==='payments'?r.amount:r.summary_total,checks);
}
export async function reviewPage(scope,read){
 const rows=scope.rows,out=[];
 for(let i=0;i<rows.length;i+=4){
  const batch=await Promise.all(rows.slice(i,i+4).map(async x=>{
   if(!localReady(x,scope.kind))return publicRow(x,'local_hold');
   try{return compare(x,await read(scope.kind,x.id),scope.kind)}catch{return publicRow(x,'read_hold')}
  }));
  out.push(...batch);
 }
 return {version:1,kind:scope.kind,year:scope.year,offset:scope.offset,total:scope.total,fullCoverageProven:false,rows:out,checkedAt:new Date().toISOString()};
}
