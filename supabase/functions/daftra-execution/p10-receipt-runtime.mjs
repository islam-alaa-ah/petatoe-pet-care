// Request-local runtime; durable ledger is the only authority to issue a POST.
// Receipt match is not evidence of tax settlement or an available segregated balance.
import {runReceiptCandidate,verifyReceiptReadback} from './p10-receipt-candidate.mjs';
import {createReceiptDispatchPort} from './p10-receipt-dispatch-port.mjs';
const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const money=x=>{if(!["number","string"].includes(typeof x)||!/^\d{1,12}(?:\.\d{1,2})?$/.test(String(x)))throw Error("P10_RECEIPT_MONEY_HOLD");const [a,b=""]=String(x).split(".");return BigInt(a)*100n+BigInt(b.padEnd(2,"0"))};
const samePlan=(a,b)=>a&&b&&Object.keys(a).length===Object.keys(b).length&&Object.keys(a).every(k=>a[k]===b[k]);
const matches=(x,p)=>x.notes===p.notes||x.transaction_id===p.transaction_id;
export async function receiptPreflight(ctx,transport,readRoutes,{diagnostic=false}={}){
 const p=ctx.plan;
 if((!diagnostic&&ctx.ready!==true)||!p||!Array.isArray(ctx.known)||ctx.known.length>1000)return "P10_RECEIPT_RELEASE_HOLD";
 const [invoices,payments,routes]=await Promise.all([transport.readClientInvoicesForReceipt(p.client_id),transport.readClientPaymentsForReceipt(p.client_id),readRoutes()]);
 const g=routes?.gateways,t=routes?.treasuries;
 if(g?.state!=="read_complete"||t?.state!=="read_complete"||!Array.isArray(g.rows)||!Array.isArray(t.rows))return "P10_RECEIPT_ROUTE_READ_HOLD";
 const method=g.rows.filter(x=>x.payment_gateway===p.payment_method&&String(x.branch_id)==="1"&&String(x.active)==="1");
 if(method.length!==1||String(method[0].treasury_id)!==String(p.treasury_id)||t.rows.filter(x=>String(x.id)===String(p.treasury_id)&&String(x.branch_id)==="1"&&String(x.active)==="1").length!==1)return "P10_RECEIPT_TREASURY_HOLD";
 if(!Array.isArray(invoices)||!Array.isArray(payments))return "P10_RECEIPT_COVERAGE_HOLD";
 // Conservative: any visible open sales invoice is a potential automatic allocation.
 // Draft/deleted sales invoices do not represent payable invoices.
 for(const x of invoices){
  if(!["0","1"].includes(String(x.draft))||!["0","5","6"].includes(String(x.type)))return "P10_RECEIPT_INVOICE_SHAPE_HOLD";
  if(String(x.type)==="0"&&String(x.draft)==="0"&&x.deleted_at===null&&money(x.summary_unpaid)>0n)return "P10_RECEIPT_OPEN_INVOICE_REVIEW";
 }
 if(payments.some(x=>matches(x,p)))return "P10_RECEIPT_REMOTE_REFERENCE_REVIEW";
 if(payments.length!==ctx.known.length||new Set(ctx.known.map(x=>String(x.remoteId))).size!==ctx.known.length||ctx.known.some(k=>payments.filter(x=>String(x.id)===String(k.remoteId)&&verifyReceiptReadback(k.plan,x)).length!==1))return "P10_RECEIPT_UNBOUND_CREDIT_REVIEW";
 return "P10_RECEIPT_PREFLIGHT_PASS";
}
export function createReceiptRuntimeHandler({authenticate,context,serviceDb,transportFor,readRoutes}){
 const reply=(state,reason,writeAttempts=0,extra={})=>({http:200,data:{state,reason,writeAttempts,dispatchAllowed:false,retryAllowed:false,financialPostingVerified:false,...extra}});
 return async(body,token)=>{
  if(!body||Object.keys(body).sort().join(",")!=="action,receiptId"||!["contract_receipt_status","contract_receipt_preflight","contract_receipt_send","contract_receipt_recover"].includes(body.action)||!uuid(body.receiptId))return reply("held","P10_RECEIPT_INPUT_HOLD");
  let actor;try{actor=await authenticate(token)}catch{return reply("held","P10_RECEIPT_AUTH_HOLD")}
  if(!uuid(actor))return reply("held","P10_RECEIPT_AUTH_HOLD");
  const read=()=>context(actor,body.receiptId);
  let ctx;try{ctx=await read()}catch{return reply("held","P10_RECEIPT_SCOPE_HOLD")}
  if(ctx?.receiptId!==body.receiptId||!["not_dispatched","sent_unknown","verified"].includes(ctx.state))return reply("held","P10_RECEIPT_CONTEXT_HOLD");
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
   const port=createReceiptDispatchPort(serviceDb);
   let networkAttempted=false;
   const adapter={
    async recordClientPayment(p,claim){
     // The claim was committed before any financial request. Recheck both local and remote state.
     const committed=await read();
     if(ctx.state!=="not_dispatched"||body.action!=="contract_receipt_send"||!samePlan(p,committed.plan)||committed.claimToken!==claim.claimToken||committed.state!=="sent_unknown"||committed.ready!==true)throw Error("P10_RECEIPT_CLAIM_HOLD");
     if(await receiptPreflight(committed,transport,readRoutes)!=="P10_RECEIPT_PREFLIGHT_PASS")throw Error("P10_RECEIPT_RECHECK_HOLD");
     networkAttempted=true;
     return transport.recordClientPaymentOnce(p,claim,committed);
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
