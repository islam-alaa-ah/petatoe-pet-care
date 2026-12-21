// Read-only audit of observed source-specific credit distributions.
// No send, refund, or claim API. A matched report is NOT authority to allocate or refund.
const id=x=>typeof x==='string'&&/^[1-9]\d{0,14}$/.test(x);
const uuid=x=>typeof x==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const money=x=>{if(typeof x!=='string'||!/^\d{1,12}\.\d{2}$/.test(x))throw Error('MONEY');return BigInt(x.replace('.',''))};
const fmt=x=>(x/100n).toString()+'.'+(x%100n).toString().padStart(2,'0');
export function auditContractCredit({contractId,clientId,local,remote}={}){
 const hold=reason=>({state:'review_required',reason,allocationAllowed:false,refundAllowed:false,availableCredit:null});
 try{
  if(!uuid(contractId)||!id(clientId)||local?.complete!==true||remote?.complete!==true||remote?.clientId!==clientId||remote?.currency!=='SAR'||remote?.branchId!=='1')return hold('COVERAGE_INCOMPLETE');
  const {receipts,invoices}=local,{payments,distributions,invoiceBalances}=remote;
  if(![receipts,invoices,payments,distributions,invoiceBalances].every(a=>Array.isArray(a)&&a.length<=10000))return hold('COVERAGE_INCOMPLETE');
  const unique=(a,k)=>a.every(x=>id(x?.[k]))&&new Set(a.map(x=>x[k])).size===a.length;
  if(!unique(receipts,'remoteId')||!unique(invoices,'remoteId')||!unique(payments,'id')||!unique(distributions,'id')||!unique(invoiceBalances,'id'))return hold('DUPLICATE_IDENTITY');
  if(receipts.some(r=>!uuid(r.contractId)||r.clientId!==clientId||money(r.amount)<=0n)||invoices.some(r=>!uuid(r.contractId)||r.clientId!==clientId||money(r.amount)<=0n))return hold('LOCAL_SCOPE_MISMATCH');
  if(payments.some(p=>p.clientId!==clientId||p.currency!=='SAR'||p.branchId!=='1'||p.status!=='1'||p.invoiceId!==null||money(p.amount)<=0n))return hold('REMOTE_PAYMENT_SCOPE');
  if(payments.length!==receipts.length||receipts.some(r=>!payments.some(p=>p.id===r.remoteId&&money(p.amount)===money(r.amount))))return hold('UNBOUND_CLIENT_CREDIT');
  const rmap=new Map(receipts.map(r=>[r.remoteId,r])),imap=new Map(invoices.map(i=>[i.remoteId,i])),used=new Map(),applied=new Map();
  const paymentIds=new Set();
  for(const d of distributions){
   if(!id(d.sourcePaymentId)||!id(d.invoiceId)||!id(d.invoicePaymentId)||paymentIds.has(d.invoicePaymentId))return hold('DISTRIBUTION_IDENTITY');
   paymentIds.add(d.invoicePaymentId);
   const r=rmap.get(d.sourcePaymentId),i=imap.get(d.invoiceId),v=money(d.amount);
   if(!r||!i||r.contractId!==i.contractId||v<=0n)return hold('CROSS_CONTRACT_OR_UNBOUND_DISTRIBUTION');
   used.set(r.remoteId,(used.get(r.remoteId)||0n)+v);applied.set(i.remoteId,(applied.get(i.remoteId)||0n)+v);
   if(used.get(r.remoteId)>money(r.amount)||applied.get(i.remoteId)>money(i.amount))return hold('OVERALLOCATION');
  }
  if(invoiceBalances.length!==invoices.length)return hold('INVOICE_COVERAGE');
  for(const i of invoices){
   const b=invoiceBalances.find(x=>x.id===i.remoteId);
   if(!b||b.clientId!==clientId||b.currency!=='SAR'||b.branchId!=='1'||b.valid!==true||money(b.gross)!==money(i.amount)||money(b.paid)!==(applied.get(i.remoteId)||0n)||money(b.outstanding)+money(b.paid)!==money(b.gross))return hold('INVOICE_BALANCE_MISMATCH');
  }
  const rr=receipts.filter(r=>r.contractId===contractId),ii=invoices.filter(i=>i.contractId===contractId);
  const received=rr.reduce((s,r)=>s+money(r.amount),0n),allocated=rr.reduce((s,r)=>s+(used.get(r.remoteId)||0n),0n),issued=ii.reduce((s,i)=>s+money(i.amount),0n);
  return {state:'observed_match',reason:'SOURCE_AND_DESTINATION_MATCH',received:fmt(received),allocated:fmt(allocated),issued:fmt(issued),observedUnallocated:fmt(received-allocated),observedOutstanding:fmt(issued-allocated),availableCredit:null,allocationAllowed:false,refundAllowed:false};
 }catch{return hold('INVALID_EVIDENCE')}
}
