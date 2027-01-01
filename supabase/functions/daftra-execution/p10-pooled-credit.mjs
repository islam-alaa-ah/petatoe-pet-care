// Pooled customer credit evidence: do not infer an available balance from receipts minus invoices.
// This audit observes documents, not source-specific allocation, journals or refund authority.
import {verifyReceiptReadback} from './p10-receipt-candidate.mjs';
import {calculateContractRefundEstimate} from './p10-contract-balance.mjs';
import {collectionInvoiceNotes,contractReceiptNotes} from './p10-document-notes.mjs';
const id=x=>["number","string"].includes(typeof x)&&/^[1-9]\d{0,14}$/.test(String(x));
const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const same=(a,b)=>String(a)===String(b);
const minor=x=>{if(!["number","string"].includes(typeof x)||!/^\d{1,12}(?:\.\d{1,2}0*)?$/.test(String(x)))throw Error("P10_POOLED_AMOUNT_HOLD");const [a,b=""]=String(x).split(".");return BigInt(a)*100n+BigInt(b.slice(0,2).padEnd(2,"0"))};
const fmt=x=>(x/100n)+"."+String(x%100n).padStart(2,"0");
const unique=a=>Array.isArray(a)&&a.length<=1000&&a.every(x=>id(x?.id))&&new Set(a.map(x=>String(x.id))).size===a.length;
const base={availableCredit:null,refundDue:null,allocationAllowed:false,refundAllowed:false,financialPostingVerified:false,dispatchAllowed:false,retryAllowed:false,writeAttempts:0};
const hold=reason=>({state:"review",reason,...base});
// Read-only per-session payment evidence bound to durable finalization IDs.
export function observeContractInvoiceRows(scope,invoices,payments){
 if(!id(scope?.clientId)||!Array.isArray(scope.sessions)||scope.sessions.length>120||!Array.isArray(invoices)||!Array.isArray(payments))return [];
 const rows=[],seen=new Set();
 for(const s of scope.sessions){
  try{
   if(s.state!=="linked"||!id(s.remoteId)||!Number.isInteger(s.ordinal)||s.ordinal<1||s.ordinal>120||seen.has(String(s.remoteId)))continue;
   seen.add(String(s.remoteId));
   const hits=invoices.filter(r=>same(r.id,s.remoteId));if(hits.length!==1)continue;
   const r=hits[0],total=minor(r.summary_total),paid=minor(r.summary_paid),due=minor(r.summary_unpaid);
   if(!same(r.client_id,scope.clientId)||!same(r.branch_id,1)||!same(r.type,0)||!same(r.draft,0)||r.deleted_at!==null||r.currency_code!=="SAR"||r.e_invoice_status!=="Valid"||!/^PETATOE-[a-f0-9]{64}$/.test(r.po_number??"")||!/^\d{1,20}$/.test(String(r.no))||!/^\d{4}-\d{2}-\d{2}$/.test(r.date??"")||total!==minor(s.amount)||paid+due!==total||minor(r.summary_refund??0)!==0n||minor(r.summary_credit_note??0)!==0n)continue;
   const ps=payments.filter(p=>same(p.invoice_id,r.id));if(!unique(ps))continue;
   let credit=0n;for(const p of ps){if(!same(p.branch_id,1)||(p.client_id!==null&&!same(p.client_id,scope.clientId))||p.currency_code!=="SAR"||p.payment_method!=="client_credit"||!same(p.status,1)||!(p.treasury_id===null||same(p.treasury_id,0)||same(p.treasury_id,1))||minor(p.amount)<=0n)throw Error("P10_INVOICE_PAYMENT_SCOPE");credit+=minor(p.amount)}
   if(credit>paid)continue;
   rows.push({ordinal:s.ordinal,id:String(r.id),number:String(r.no),date:r.date,total:fmt(total),paid:fmt(paid),credit:fmt(credit),due:fmt(due)});
  }catch{}
 }
 return rows.sort((a,b)=>a.ordinal-b.ordinal);
}
export function observePooledCredit(scope,invoices,receipts,payments,{reportOnly=false}={}){
 try{
  if(scope?.ready!==true||!uuid(scope.contractId)||!id(scope.clientId)||!Array.isArray(scope.sessions)||scope.sessions.length<1||scope.sessions.length>120||!Array.isArray(scope.knownReceipts)||scope.knownReceipts.length>1000||!Number.isSafeInteger(scope.pendingReceiptCount)||scope.pendingReceiptCount<0)return hold("P10_POOLED_SCOPE_HOLD");
  const client=scope.clientId,scoped=r=>same(r.client_id,client)&&same(r.branch_id,1);
  if(![invoices,receipts,payments].every(unique)||invoices.some(x=>!scoped(x))||receipts.some(x=>!scoped(x)))return hold("P10_POOLED_COVERAGE_HOLD");
  const sales=new Map();let otherOutstanding=0n,sessionGross=0n,sessionOutstanding=0n,sessionCredit=0n,otherCredit=0n,matchedReceipts=0n,contractReceiptTotal=0n;
  for(const r of invoices){
   if(!["0","1"].includes(String(r.draft))||!["0","5","6"].includes(String(r.type))||!Object.hasOwn(r,"deleted_at"))return hold("P10_POOLED_INVOICE_SHAPE_HOLD");
   if(same(r.type,0)&&same(r.draft,0)&&r.deleted_at===null&&r.currency_code==="SAR"){
    const gross=minor(r.summary_total),paid=minor(r.summary_paid),unpaid=minor(r.summary_unpaid);
    // Refund/credit-note effects need a separate reconciliation, not arithmetic subtraction.
    if(minor(r.summary_refund??0)!==0n||minor(r.summary_credit_note??0)!==0n||paid+unpaid!==gross)return hold("P10_POOLED_INVOICE_BALANCE_HOLD");
    sales.set(String(r.id),{row:r,gross,paid,unpaid,credit:0n});
   }
  }
  for(const p of payments){
   const i=sales.get(String(p.invoice_id));
   if(!i||!same(p.branch_id,1)||(p.client_id!==null&&!same(p.client_id,client))||p.currency_code!=="SAR"||p.payment_method!=="client_credit"||!same(p.status,1)||!(p.treasury_id===null||same(p.treasury_id,0)||(reportOnly&&same(p.treasury_id,1)))||minor(p.amount)<=0n)return hold("P10_POOLED_PAYMENT_SCOPE_HOLD");
   i.credit+=minor(p.amount);if(i.credit>i.paid)return hold("P10_POOLED_OVERALLOCATION_HOLD");
  }
  const known=new Set(),linked=new Set(),ord=new Set();let reviewCount=0,unissuedCount=0,linkedCount=0;
  for(const k of scope.knownReceipts){
   if(!id(k.remoteId)||!uuid(k.contractId)||known.has(String(k.remoteId))||!same(k.plan?.client_id,client)||!same(k.plan?.branch_id,1))return hold("P10_POOLED_KNOWN_RECEIPT_HOLD");
   known.add(String(k.remoteId));const hits=receipts.filter(r=>same(r.id,k.remoteId)&&verifyReceiptReadback(k.plan,r));if(hits.length!==1)return hold("P10_POOLED_KNOWN_RECEIPT_MISMATCH");
   const v=minor(k.plan.amount);matchedReceipts+=v;
   if(k.contractId!==scope.contractId&&typeof k.plan.notes==="string"&&k.plan.notes.includes("العقد رقم "+scope.contractNumber+" | "))return hold("P10_POOLED_CONTRACT_RECEIPT_DESCRIPTION_HOLD");
   if(k.contractId===scope.contractId){
    const marker=typeof k.plan.notes==="string"?k.plan.notes.match(/\| PETATOE-P10:([a-f0-9-]{36})$/):null;
    if(!marker||!uuid(marker[1])||k.plan.notes!==contractReceiptNotes(scope.contractNumber,marker[1]))return hold("P10_POOLED_CONTRACT_RECEIPT_DESCRIPTION_HOLD");
    contractReceiptTotal+=v;
   }
  }
  for(const s of scope.sessions){
   if(!Number.isInteger(s.ordinal)||s.ordinal<1||s.ordinal>120||ord.has(s.ordinal)||minor(s.amount)<0n)return hold("P10_POOLED_SESSION_SCOPE_HOLD");
   ord.add(s.ordinal);
   if(s.state==="review"&&s.remoteId===null){reviewCount++;continue}
   if(s.state==="unissued"&&s.remoteId===null){unissuedCount++;continue}
   if(s.state!=="linked"||!id(s.remoteId)||linked.has(String(s.remoteId)))return hold("P10_POOLED_SESSION_SCOPE_HOLD");
   const i=sales.get(String(s.remoteId)),r=i?.row;
   if(!r||i.gross!==minor(s.amount)||r.e_invoice_status!=="Valid"||!/^PETATOE-[a-f0-9]{64}$/.test(r.po_number??""))return hold("P10_POOLED_SESSION_INVOICE_HOLD");
   const notes=collectionInvoiceNotes({reference:r.po_number,contractSession:{contractNumber:scope.contractNumber,ordinal:s.ordinal,sessionCount:scope.sessions.length},...(s.invoiceDisplay?{invoiceDisplay:s.invoiceDisplay}:{})});
   if(r.notes!==notes)return hold("P10_POOLED_SESSION_INVOICE_HOLD");
   // No cash collection is accepted on a contract session by this audit.
   if(i.paid!==i.credit)return hold("P10_POOLED_SESSION_PAYMENT_REVIEW");
   linked.add(String(s.remoteId));linkedCount++;sessionGross+=i.gross;sessionOutstanding+=i.unpaid;sessionCredit+=i.credit;
  }
  // A note can discover an unbound document; it cannot substitute for a durable link.
  const ref="العقد رقم "+scope.contractNumber, mentions=x=>typeof x==="string"&&(x.endsWith(ref)||x.includes(ref+" | ")||(typeof scope.contractDisplayNumber==="string"&&x.startsWith("رقم العقد: "+scope.contractDisplayNumber+" | ")));
  if(invoices.some(x=>!linked.has(String(x.id))&&mentions(x.notes))||receipts.some(x=>!known.has(String(x.id))&&mentions(x.notes)))return hold("P10_POOLED_UNBOUND_CONTRACT_DOCUMENT");
  for(const [key,i] of sales)if(!linked.has(key)){otherOutstanding+=i.unpaid;otherCredit+=i.credit;}
  return {state:"review",reason:reviewCount||scope.pendingReceiptCount?"P10_POOLED_PENDING_LOCAL_EVIDENCE":"P10_POOLED_DOCUMENTS_OBSERVED",...base,observed:true,linkedCount,unissuedCount,reviewCount,pendingReceiptCount:scope.pendingReceiptCount,knownReceiptCount:known.size,otherReceiptCount:receipts.length-known.size,matchedReceipts:fmt(matchedReceipts),contractReceiptTotal:fmt(contractReceiptTotal),sessionGross:fmt(sessionGross),sessionOutstanding:fmt(sessionOutstanding),sessionCredit:fmt(sessionCredit),otherOutstanding:fmt(otherOutstanding),otherCredit:fmt(otherCredit)};
 }catch{return hold("P10_POOLED_EVIDENCE_HOLD")}
}
export function createPooledCreditHandler({authenticate,scope,transportFor}){
 return async(body,token)=>{
  const reply=data=>({http:200,data});
  const reportOnly=body?.reportOnly===true;
  if(!body||Object.keys(body).sort().join(",")!==(reportOnly?"action,contractId,reportOnly":"action,contractId")||body.action!=="contract_pooled_credit_audit"||!uuid(body.contractId))return reply(hold("P10_POOLED_INPUT_HOLD"));
  try{
   const actor=await authenticate(token);if(!uuid(actor))return reply(hold("P10_POOLED_AUTH_HOLD"));
   const a=await scope(actor,body.contractId);
   if(reportOnly&&a?.contractId===body.contractId&&a.ready===false&&a.ledgerReportReady===true&&a.reason==="P10_OPENING_CREDIT_LEDGER_REVIEW_REQUIRED"&&id(a.clientId)&&typeof a.singleActiveContract==="boolean"){
    const t=transportFor(),to=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Riyadh',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
    const first=await t.readContractLedger(a.clientId,'2000-01-01',to),second=await t.readContractLedger(a.clientId,'2000-01-01',to);
    if(JSON.stringify(first)!==JSON.stringify(second)||minor(second.customerCredit)*minor(second.customerDebit)!==0n)return reply(hold("P10_OPENING_CREDIT_LEDGER_CHANGED"));
    let invoiceRows=null;
    try{if(Array.isArray(a.sessions)){const inv=await t.readClientInvoicesForReceipt(a.clientId),payments=await t.readClientCreditPayments(a.clientId);invoiceRows=observeContractInvoiceRows(a,inv,payments)}}catch{}
    if(JSON.stringify(a)!==JSON.stringify(await scope(actor,body.contractId)))return reply(hold("P10_POOLED_SCOPE_CHANGED"));
    return reply({...hold("P10_OPENING_CREDIT_LEDGER_OBSERVED"),observed:true,ledgerOnly:true,singleActiveContract:a.singleActiveContract,customerLedger:{credit:fmt(minor(second.customerCredit)),debit:fmt(minor(second.customerDebit))},invoiceRows,asOf:new Date().toISOString()});
   }
   if(a?.contractId!==body.contractId||a.ready!==true||!id(a.clientId))return reply(hold("P10_POOLED_SCOPE_HOLD"));
   const t=transportFor(),invoices=await t.readClientInvoicesForReceipt(a.clientId),receipts=await t.readClientPaymentsForReceipt(a.clientId),payments=await t.readClientCreditPayments(a.clientId);
   if(JSON.stringify(a)!==JSON.stringify(await scope(actor,body.contractId)))return reply(hold("P10_POOLED_SCOPE_CHANGED"));
   const observed=observePooledCredit(a,invoices,receipts,payments,{reportOnly});
   if(observed.observed!==true)return reply(observed);
   if(reportOnly){
    let customerLedger=null;
    try{const to=new Intl.DateTimeFormat('en-CA',{timeZone:'Asia/Riyadh',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());const first=await t.readContractLedger(a.clientId,'2000-01-01',to),second=await t.readContractLedger(a.clientId,'2000-01-01',to);if(JSON.stringify(first)===JSON.stringify(second)&&minor(second.customerCredit)*minor(second.customerDebit)===0n)customerLedger={credit:second.customerCredit,debit:second.customerDebit};}catch{}
    if(JSON.stringify(a)!==JSON.stringify(await scope(actor,body.contractId)))return reply(hold('P10_POOLED_SCOPE_CHANGED'));
    return reply({...observed,customerLedger,invoiceRows:observeContractInvoiceRows(a,invoices,payments),asOf:new Date().toISOString()});
   }
   // The accounting credit is compared with matched contract amounts. It is
   // not certified as unused cash and never grants a financial permission.
   let balance;
   try{
    const to=new Intl.DateTimeFormat("en-CA",{timeZone:"Asia/Riyadh",year:"numeric",month:"2-digit",day:"2-digit"}).format(new Date());
    const first=await t.readContractLedger(a.clientId,"2000-01-01",to);
    const second=await t.readContractLedger(a.clientId,"2000-01-01",to);
    if(JSON.stringify(first)!==JSON.stringify(second))throw Error("P10_LEDGER_CHANGED");
    if(JSON.stringify(a)!==JSON.stringify(await scope(actor,body.contractId)))return reply(hold("P10_POOLED_SCOPE_CHANGED"));
    balance=calculateContractRefundEstimate(a,observed,second);
   }catch{balance={state:"hold",reason:"P10_BALANCE_LEDGER_READ_HOLD",proposedRefund:null,customerDebit:null,customerCredit:null,contractRemaining:null,protectedValue:null,priorObservedRefund:null,contractRefundEstimate:null}}
   return reply({...observed,balance});
  }catch{return reply(hold("P10_POOLED_READ_HOLD"))}
 };
}
