// Staged pure readback proof. No transport, dispatch, financial mutation, or ownership claim.
// client_credit treasury_id=1 was observed in Daftra with no invoice_payment journal.
// It is not proof of new cash. The historical samples came from credit notes.
const id=x=>["string","number"].includes(typeof x)&&/^[1-9]\d{0,14}$/.test(String(x));
const same=(a,b)=>id(a)&&id(b)&&String(a)===String(b);
const minor=x=>{if(!["string","number"].includes(typeof x)||!/^\d{1,12}(?:\.\d{1,2}0*)?$/.test(String(x)))throw Error("MONEY");const [a,b=""]=String(x).split(".");return BigInt(a)*100n+BigInt(b.slice(0,2).padEnd(2,"0"))};
const fmt=x=>String(x/100n)+"."+String(x%100n).padStart(2,"0");
const stamp=x=>typeof x==="string"&&/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/.test(x)&&Number.isFinite(Date.parse(x.replace(" ","T")+"Z"));
const unique=a=>Array.isArray(a)&&a.length<=1000&&a.every(x=>id(x?.id))&&new Set(a.map(x=>String(x.id))).size===a.length;
const base={dispatchAllowed:false,retryAllowed:false,finalizeAllowed:false,operationOwned:false,cashReceiptProven:false,availableCredit:null,writeAttempts:0};
const hold=reason=>({state:"hold",reason,...base});
export function observeCreditDistribution(scope,e,{historical=false}={}){
 try{
  if(!scope||!id(scope.invoiceId)||!id(scope.clientId)||scope.branchId!=="1"||scope.currency!=="SAR")return hold("SCOPE_HOLD");
  const i=e?.invoice,c=e?.coverage;
  if(!i||!same(i.id,scope.invoiceId)||!same(i.client_id,scope.clientId)||!same(i.branch_id,scope.branchId)||i.currency_code!==scope.currency||String(i.type)!=="0"||String(i.draft)!=="0"||i.deleted_at!==null)return hold("INVOICE_SCOPE_HOLD");
  if(!historical&&(i.e_invoice_status!=="Valid"||!/^PETATOE-[a-f0-9]{64}$/.test(scope.reference??"")||i.po_number!==scope.reference||minor(i.summary_refund)!==0n||minor(i.summary_credit_note)!==0n))return hold("SESSION_DOCUMENT_HOLD");
  const gross=minor(i.summary_total),paid=minor(i.summary_paid),unpaid=minor(i.summary_unpaid);
  if(gross<=0n||gross!==minor(scope.gross)||paid+unpaid!==gross)return hold("INVOICE_TOTAL_HOLD");
  const p=e.payments,d=e.distributions,j=e.journalReads;
  if(c?.payments!==true||c.distributions!==true||c.journals!==true||!unique(p)||!unique(d)||p.length!==d.length||!Array.isArray(j)||j.length!==p.length||new Set(j.map(x=>String(x?.paymentId))).size!==j.length)return hold("COVERAGE_HOLD");
  let total=0n;const linked=new Set();
  for(const x of p){
   if(!same(x.invoice_id,i.id)||!(x.client_id===null||same(x.client_id,i.client_id))||!same(x.branch_id,scope.branchId)||x.currency_code!==scope.currency||x.payment_method!=="client_credit"||String(x.status)!=="1"||!(x.treasury_id===null||["0","1"].includes(String(x.treasury_id)))||!stamp(x.created)||!stamp(x.modified))return hold("PAYMENT_SCOPE_HOLD");
   const amount=minor(x.amount);if(amount<=0n)return hold("PAYMENT_AMOUNT_HOLD");
   const ds=d.filter(y=>same(y.invoice_payment_id,x.id));
   if(ds.length!==1)return hold("DISTRIBUTION_LINK_HOLD");
   const z=ds[0],oldPaid=minor(z.paid_amount),oldUnpaid=minor(z.unpaid_amount);
   if(!same(z.invoice_id,i.id)||z.client_credit_invoice_payment_id!==null||minor(z.invoice_amount)!==gross||oldPaid+oldUnpaid!==gross||minor(z.distribution_amount)!==amount||amount>oldUnpaid||!stamp(z.created)||!stamp(z.modified)||z.created!==x.created||linked.has(String(z.id)))return hold("DISTRIBUTION_DETAIL_HOLD");
   linked.add(String(z.id));total+=amount;
   const js=j.filter(y=>same(y.paymentId,x.id));
   if(js.length!==1||js[0].complete!==true||!Array.isArray(js[0].journals)||js[0].journals.length!==0)return hold("PAYMENT_JOURNAL_REVIEW");
  }
  if(total>paid||(!historical&&total!==paid))return hold("PAYMENT_TOTAL_HOLD");
  // Historical mode describes a document only; it never proves contract receipt attribution.
  return {state:historical?"historical_observation":"observed",reason:"CREDIT_DOCUMENTS_MATCH",creditTotal:fmt(total),paid:fmt(paid),unpaid:fmt(unpaid),distributionCount:d.length,...base};
 }catch{return hold("READBACK_HOLD")}
}
export function matchCreditAllocationDelta(scope,before,after,expected){
 try{
  const a=observeCreditDistribution(scope,before),b=observeCreditDistribution(scope,after);
  if(a.state!=="observed"||b.state!=="observed")return hold("DELTA_SCOPE_HOLD");
  const value=minor(expected);if(value<=0n||value>minor(a.unpaid)||minor(b.paid)-minor(a.paid)!==value||minor(a.unpaid)-minor(b.unpaid)!==value||minor(b.creditTotal)-minor(a.creditTotal)!==value)return hold("DELTA_AMOUNT_HOLD");
  // Existing evidence must remain byte-for-byte stable (key order is a conservative hold).
  const sameOld=(old,now)=>old.every(x=>now.filter(y=>same(y.id,x.id)&&JSON.stringify(x)===JSON.stringify(y)).length===1);
  if(after.payments.length!==before.payments.length+1||after.distributions.length!==before.distributions.length+1||!sameOld(before.payments,after.payments)||!sameOld(before.distributions,after.distributions))return hold("DELTA_CONCURRENT_HOLD");
  const p=after.payments.find(x=>!before.payments.some(y=>same(y.id,x.id))),d=after.distributions.find(x=>!before.distributions.some(y=>same(y.id,x.id)));
  if(!p||!d||!same(d.invoice_payment_id,p.id)||minor(d.paid_amount)!==minor(a.paid)||minor(d.unpaid_amount)!==minor(a.unpaid)||minor(p.amount)!==value)return hold("DELTA_LINK_HOLD");
  // A matching outcome may be concurrent/manual; never infer ownership or authorize retry.
  return {state:"observed_delta",reason:"CREDIT_DELTA_MATCH_REVIEW_ONLY",amount:fmt(value),unpaidAfter:b.unpaid,paymentId:String(p.id),distributionId:String(d.id),...base};
 }catch{return hold("DELTA_READBACK_HOLD")}
}
