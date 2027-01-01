// Request-local runtime; durable ledger is the only authority to issue a POST.
// Receipt match is not evidence of tax settlement or an available segregated balance.
import {runReceiptCandidate,verifyReceiptReadback} from './p10-receipt-candidate.mjs';
import {createReceiptDispatchPort} from './p10-receipt-dispatch-port.mjs';
import {observeAccountReceiptJournal} from './p10-receipt-accounting.mjs';
const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const money=x=>{if(!["number","string"].includes(typeof x)||!/^\d{1,12}(?:\.\d{1,2})?$/.test(String(x)))throw Error("P10_RECEIPT_MONEY_HOLD");const [a,b=""]=String(x).split(".");return BigInt(a)*100n+BigInt(b.padEnd(2,"0"))};
const samePlan=(a,b)=>a&&b&&Object.keys(a).length===Object.keys(b).length&&Object.keys(a).every(k=>a[k]===b[k]);
const matches=(x,p)=>x.notes===p.notes||x.transaction_id===p.transaction_id;
export async function receiptPreflight(ctx,transport,readRoutes,{diagnostic=false}={}){
 const p=ctx.plan;
 if((!diagnostic&&ctx.ready!==true)||ctx.creditPolicy!=="customer_pooled"||!p||!Array.isArray(ctx.known)||ctx.known.length>1000)return "P10_RECEIPT_RELEASE_HOLD";
 // Read sequentially to avoid bursts against the same Daftra account.
 const routes=await readRoutes();
 const invoices=await transport.readClientInvoicesForReceipt(p.client_id);
 const payments=await transport.readClientPaymentsForReceipt(p.client_id);
 const g=routes?.gateways,t=routes?.treasuries;
 if(g?.state!=="read_complete"||t?.state!=="read_complete"||!Array.isArray(g.rows)||!Array.isArray(t.rows))return "P10_RECEIPT_ROUTE_READ_HOLD";
 const method=g.rows.filter(x=>x.payment_gateway===p.payment_method&&String(x.branch_id)==="1"&&String(x.active)==="1");
 if(method.length!==1||String(method[0].treasury_id)!==String(p.treasury_id)||t.rows.filter(x=>String(x.id)===String(p.treasury_id)&&String(x.branch_id)==="1"&&String(x.active)==="1").length!==1)return "P10_RECEIPT_TREASURY_HOLD";
 const identity=x=>/^[1-9]\d{0,14}$/.test(String(x));
 const scoped=a=>Array.isArray(a)&&a.length<=1000&&a.every(x=>identity(x?.id)&&String(x.client_id)===String(p.client_id)&&String(x.branch_id)===String(p.branch_id))&&new Set(a.map(x=>String(x.id))).size===a.length;
 if(!scoped(invoices)||!scoped(payments))return "P10_RECEIPT_COVERAGE_HOLD";
 // Owner approved pooled customer credit: outstanding invoices are expected.
 // Still require complete, scoped, well-formed observations and exact receipt readback.
 for(const x of invoices){
  if(!["0","1"].includes(String(x.draft))||!["0","5","6"].includes(String(x.type)))return "P10_RECEIPT_INVOICE_SHAPE_HOLD";
  if(!Object.hasOwn(x,"deleted_at"))return "P10_RECEIPT_INVOICE_SHAPE_HOLD";
  if(String(x.type)==="0"&&String(x.draft)==="0"&&x.deleted_at===null)money(x.summary_unpaid);
 }
 if(payments.some(x=>matches(x,p)))return "P10_RECEIPT_REMOTE_REFERENCE_REVIEW";
 // Ordinary deposits and other contracts may coexist. Only exact duplicate references,
 // unknown local dispatch, and mismatch of a previously verified PETATOE receipt block.
 if(new Set(ctx.known.map(x=>String(x.remoteId))).size!==ctx.known.length||ctx.known.some(k=>!identity(k.remoteId)||String(k.plan?.client_id)!==String(p.client_id)||String(k.plan?.branch_id)!==String(p.branch_id)||payments.filter(x=>String(x.id)===String(k.remoteId)&&verifyReceiptReadback(k.plan,x)).length!==1))return "P10_RECEIPT_KNOWN_DOCUMENT_REVIEW";
 return "P10_RECEIPT_PREFLIGHT_PASS";
}
// Re-read existing evidence during settlement. A receipt on account is not an
// available credit balance. Unbound rows can belong to another contract or source.
async function auditReceipt(ctx,transport){
 const p=ctx.plan;
 if(!p||!Array.isArray(ctx.known)||ctx.known.length>1000||!["sent_unknown","verified"].includes(ctx.state))throw Error("P10_RECEIPT_AUDIT_SCOPE_HOLD");
 const payments=await transport.readClientPaymentsForReceipt(p.client_id);
 const invoices=await transport.readClientInvoicesForReceipt(p.client_id);
 const identity=x=>/^[1-9]\d{0,14}$/.test(String(x));
 if(!Array.isArray(payments)||!Array.isArray(invoices)||payments.length>1000||invoices.length>1000||payments.some(x=>!identity(x.id)||String(x.client_id)!==String(p.client_id)||String(x.branch_id)!=="1")||new Set(payments.map(x=>String(x.id))).size!==payments.length||invoices.some(x=>!identity(x.id)||String(x.client_id)!==String(p.client_id)||String(x.branch_id)!=="1")||new Set(invoices.map(x=>String(x.id))).size!==invoices.length)throw Error("P10_RECEIPT_AUDIT_COVERAGE_HOLD");
 const known=ctx.known;
 if(known.some(k=>!identity(k.remoteId)||!k.plan||String(k.plan.client_id)!==String(p.client_id)||String(k.plan.branch_id)!=="1")||new Set(known.map(k=>String(k.remoteId))).size!==known.length)throw Error("P10_RECEIPT_AUDIT_KNOWN_HOLD");
 if(ctx.state==="verified"&&(!identity(ctx.remoteId)||known.some(k=>String(k.remoteId)===String(ctx.remoteId))))throw Error("P10_RECEIPT_AUDIT_IDENTITY_HOLD");
 const hits=payments.filter(x=>matches(x,p)||(ctx.state==="verified"&&String(x.id)===String(ctx.remoteId)));
 let receiptMatch="absent";
 if(hits.length){
  receiptMatch="conflict";
  if(hits.length===1&&verifyReceiptReadback(p,hits[0])&&(ctx.state!=="verified"||String(hits[0].id)===String(ctx.remoteId))&&!known.some(k=>String(k.remoteId)===String(hits[0].id))){
   const detail=await transport.readClientPaymentDetail(hits[0].id);
   if(String(detail?.id)===String(hits[0].id)&&verifyReceiptReadback(p,detail))receiptMatch="matched";
  }
 }
 const knownReceiptMismatches=known.filter(k=>payments.filter(x=>String(x.id)===String(k.remoteId)&&verifyReceiptReadback(k.plan,x)).length!==1).length;
 const outsideKnownReceipts=payments.filter(x=>!known.some(k=>String(k.remoteId)===String(x.id)&&verifyReceiptReadback(k.plan,x))&&!(receiptMatch==="matched"&&String(x.id)===String(hits[0].id))).length;
 let openSalesInvoices=0;
 for(const x of invoices){
  if(!["0","1"].includes(String(x.draft))||!["0","5","6"].includes(String(x.type))||!Object.hasOwn(x,"deleted_at"))throw Error("P10_RECEIPT_AUDIT_INVOICE_HOLD");
  if(String(x.type)==="0"&&String(x.draft)==="0"&&x.deleted_at===null&&money(x.summary_unpaid)>0n)openSalesInvoices++;
 }
 // Journal observation is separate from receipt identity and never authorizes allocation.
 const journal=receiptMatch==="matched"?await observeAccountReceiptJournal(p,hits[0].id,transport):{status:"not_checked",journalId:null};
 return {receiptMatch,openSalesInvoices,outsideKnownReceipts,knownReceiptMismatches,journalStatus:journal.status,journalId:journal.journalId};
}
export function createReceiptRuntimeHandler({authenticate,context,serviceDb,transportFor,readRoutes}){
 const reply=(state,reason,writeAttempts=0,extra={})=>({http:200,data:{state,reason,writeAttempts,dispatchAllowed:false,retryAllowed:false,financialPostingVerified:false,...extra}});
 return async(body,token)=>{
  if(!body||Object.keys(body).sort().join(",")!=="action,receiptId"||!["contract_receipt_status","contract_receipt_preflight","contract_receipt_audit","contract_receipt_send","contract_receipt_recover"].includes(body.action)||!uuid(body.receiptId))return reply("held","P10_RECEIPT_INPUT_HOLD");
  let actor;try{actor=await authenticate(token)}catch{return reply("held","P10_RECEIPT_AUTH_HOLD")}
  if(!uuid(actor))return reply("held","P10_RECEIPT_AUTH_HOLD");
  const read=()=>context(actor,body.receiptId);
  let ctx;try{ctx=await read()}catch{return reply("held","P10_RECEIPT_SCOPE_HOLD")}
  if(ctx?.receiptId!==body.receiptId||!["not_dispatched","sent_unknown","verified"].includes(ctx.state))return reply("held","P10_RECEIPT_CONTEXT_HOLD");
  if(body.action==="contract_receipt_audit"){
   const base={audit:true,ready:false,allocationAllowed:false,refundAllowed:false,availableCredit:null};
   const unavailable=reason=>reply("review",reason,0,{...base,receiptMatch:"unknown",openSalesInvoices:null,outsideKnownReceipts:null,knownReceiptMismatches:null,journalStatus:"not_checked",journalId:null});
   if(!ctx.plan||!["sent_unknown","verified"].includes(ctx.state))return unavailable("P10_RECEIPT_AUDIT_SCOPE_HOLD");
   try{
    const observed=await auditReceipt(ctx,transportFor());
    const reason=observed.receiptMatch!=="matched"?"P10_RECEIPT_AUDIT_DOCUMENT_REVIEW":observed.knownReceiptMismatches?"P10_RECEIPT_AUDIT_ACCOUNT_REVIEW":"P10_RECEIPT_AUDIT_MATCH_ONLY";
    return reply("review",reason,0,{...base,...observed});
   }catch{return unavailable("P10_RECEIPT_AUDIT_READ_HOLD")}
  }
  if(body.action==="contract_receipt_preflight"){
   // GET-only diagnostic even while release is disabled; never calls claim/verify.
   const diagnosticReply=(reason,passed=false)=>reply("held",reason,0,{diagnostic:true,remoteChecksPassed:passed,ready:false});
   if(ctx.state!=="not_dispatched"||!ctx.plan||!["P10_RECEIPT_RELEASE_HOLD","P10_RECEIPT_PREFLIGHT_REQUIRED"].includes(ctx.reason))return diagnosticReply(ctx.reason||"P10_RECEIPT_DIAGNOSTIC_HOLD");
   try{
    const reason=await receiptPreflight(ctx,transportFor(),readRoutes,{diagnostic:true});
    return diagnosticReply(reason,reason==="P10_RECEIPT_PREFLIGHT_PASS");
   }catch{return diagnosticReply("P10_RECEIPT_REMOTE_READ_HOLD")}
  }
  if(ctx.state==="verified")return reply("verified","P10_RECEIPT_PREVIOUSLY_MATCHED",0,{remoteId:ctx.remoteId});
  if(body.action==="contract_receipt_status")return reply(ctx.state,ctx.reason,0,{ready:ctx.ready===true});
  if(!ctx.plan||ctx.state==="not_dispatched"&&(body.action!=="contract_receipt_send"||ctx.ready!==true))return reply("held",ctx.reason||"P10_RECEIPT_RELEASE_HOLD");
  const plan=ctx.plan,transport=transportFor();
  try{
   if(ctx.state==="not_dispatched"){
    const reason=await receiptPreflight(ctx,transport,readRoutes);
    if(reason!=="P10_RECEIPT_PREFLIGHT_PASS")return reply("held",reason);
   }
   const port=createReceiptDispatchPort(serviceDb,actor);
   let networkAttempted=false;
   const adapter={
    async recordClientPayment(p,claim){
     // The claim was committed before any financial request. Recheck both local and remote state.
     const committed=await read();
     if(ctx.state!=="not_dispatched"||body.action!=="contract_receipt_send"||!samePlan(p,committed.plan)||committed.claimToken!==claim.claimToken||committed.state!=="sent_unknown"||committed.ready!==true){console.warn("P10_RECEIPT_PREPOST_CLAIM_HOLD");throw Error("P10_RECEIPT_CLAIM_HOLD");}
     if(await receiptPreflight(committed,transport,readRoutes)!=="P10_RECEIPT_PREFLIGHT_PASS"){console.warn("P10_RECEIPT_PREPOST_RECHECK_HOLD");throw Error("P10_RECEIPT_RECHECK_HOLD");}
     networkAttempted=true;
     try{return await transport.recordClientPaymentOnce(p,claim,committed)}catch{console.warn("P10_RECEIPT_POST_UNCONFIRMED");throw Error("P10_RECEIPT_POST_UNCONFIRMED")}
    },
    async getClientPayment(id){return transport.readClientPaymentDetail(id)},
    async findByMarker(){
     const rows=await transport.readClientPaymentsForReceipt(plan.client_id);
     const hits=rows.filter(x=>matches(x,plan));
     if(hits.length!==1)return {complete:true,rows:hits};
     const detail=await transport.readClientPaymentDetail(hits[0].id);
     return {complete:true,rows:verifyReceiptReadback(plan,hits[0])&&verifyReceiptReadback(plan,detail)?[detail]:[]};
    }
   };
   const result=await runReceiptCandidate({plan,operationId:body.receiptId,port,adapter,dispatchApproved:true});
   return reply(result.state,result.state==="verified"?"P10_RECEIPT_READBACK_MATCH":result.state==="held"?"P10_RECEIPT_RELEASE_HOLD":"P10_RECEIPT_RECONCILE_ONLY",networkAttempted?1:0,result.id?{remoteId:result.id}:{});
  }catch{return reply("review","P10_RECEIPT_RECONCILE_ONLY")}
 };
}
