// P09.13 direct read-only Daftra transport and authenticated audit action.
export function createAuditHandler({fallback,authenticate,readScope,audit}){
 const uuid=v=>typeof v==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(v);
 const reply=(reason,http=409,extra={})=>({http,data:{buildTag:"P0913_REMOTE_AUDIT_V3",status:"HOLD",reason,writeAttempts:0,dispatchAllowed:false,retryAllowed:false,localConfirmationAllowed:false,financialPostingVerified:false,...extra}});
 const equal=(a,b)=>b?.reason==="AUDIT_SCOPE_READY"&&a.mode===b.mode&&a.revision===b.revision&&a.enabled===b.enabled&&a.queueState===b.queueState&&a.snapshot.operationId===b.snapshot?.operationId&&a.snapshot.fingerprint===b.snapshot?.fingerprint&&a.snapshot.ledgerState===b.snapshot?.ledgerState&&a.snapshot.ledgerRevision===b.snapshot?.ledgerRevision&&a.snapshot.remoteId===b.snapshot?.remoteId&&JSON.stringify(a.finalization)===JSON.stringify(b.finalization);
 return async(body,token)=>{
  if(!["audit","recover"].includes(body?.action))return fallback(body,token);
  if(typeof token!=="string"||!/^Bearer [^\s]+$/.test(token))return reply("AUTH_REQUIRED",401);
  if(!body||typeof body!=="object"||Array.isArray(body)||Object.keys(body).sort().join(",")!=="action,issueId,revision"||!uuid(body.issueId)||!Number.isSafeInteger(body.revision)||body.revision<0)return reply("INPUT_HOLD",400);
  try{
   const actor=await authenticate(token);
   if(!uuid(actor))return reply("DENIED",403);
   const s=await readScope(actor,body.issueId,body.revision);
   if(body.action==="recover"&&s?.snapshot?.ledgerState!=="complete")return fallback(body,token);
   if(s?.reason!=="AUDIT_SCOPE_READY"||s.dispatchAllowed!==false||s.revision!==body.revision||s.snapshot?.plan?.issueRequestId!==body.issueId||s.snapshot?.reason!=="STORED_PLAN_INTEGRITY_PASS"||!["complete","remote_verified"].includes(s.snapshot.ledgerState))return reply("AUDIT_SCOPE_HOLD");
   const a=await audit({...s,actor});
   if(!a||a.writeAttempts!==0||a.dispatchAllowed!==false||a.retryAllowed!==false||a.financialPostingVerified!==false)return reply("AUDIT_RESPONSE_HOLD");
   if(!equal(s,await readScope(actor,body.issueId,body.revision)))return reply("AUDIT_LEDGER_CHANGED");
   const flags={};for(const k of ["invoiceContentMatch","paymentContentMatch","electronicStatusValid","taxDetailMatch","journalArithmeticMatch","invoiceListMatch","paymentListMatch","journalHeaderMatch","localLinkVerified","referenceSearchMatch","accountMappingVerified","accountJournalMatch","linkedVisibleComplete","accountDetailMatch","linkedHistoricalCoverageMatch"])flags[k]=a[k]===true;
   const transportReasons=["TRANSPORT_SCOPE_HOLD","TRANSPORT_DOCUMENT_SCOPE_HOLD","TRANSPORT_JOURNAL_SCOPE_HOLD","TRANSPORT_READBACK_MATCH","TRANSPORT_READ_HOLD"];
   const transportReviewReason=transportReasons.includes(a.transportReviewReason)?a.transportReviewReason:"TRANSPORT_READ_HOLD";
   const reasons=["LIST_DOCUMENT_SCOPE_HOLD","JOURNAL_LIST_DETAIL_HOLD","REMOTE_LIST_READ_HOLD","AUDIT_SCOPE_HOLD","PAYMENT_CANDIDATE_HOLD","INVOICE_IDENTITY_HOLD","INVOICE_TOTAL_HOLD","INVOICE_LINES_HOLD","INVOICE_LINE_IDENTITY_HOLD","INVOICE_LINE_MISMATCH","INVOICE_TAX_HOLD","TAX_DETAIL_HOLD","PAYMENT_MISMATCH_HOLD","DOCUMENT_SCHEMA_HOLD","ELECTRONIC_STATUS_HOLD","JOURNAL_IDENTIFIERS_PENDING","JOURNAL_BINDING_HOLD","JOURNAL_ACCOUNT_CONFLICT","JOURNAL_SCHEMA_HOLD","JOURNAL_STRUCTURE_MATCH","LATER_COLLECTION_REMOTE_MATCH","LATER_COLLECTION_REVIEW_HOLD","LATER_COLLECTION_TOTAL_HOLD","LATER_COLLECTION_ACCOUNT_HOLD","LATER_COLLECTION_JOURNAL_HOLD","JOURNAL_API_HOLD","REMOTE_READ_HOLD"];
   const extendedReasons=["EXTENDED_SCOPE_HOLD","EXTENDED_DOCUMENT_HOLD","EXTENDED_TAX_OR_REFERENCE_HOLD","ACCOUNT_READ_HOLD","ACCOUNT_IDENTITY_HOLD","JOURNAL_BINDING_HOLD","ACCOUNT_JOURNAL_MATCH","ACCOUNT_JOURNAL_HOLD","EXTENDED_SCHEMA_HOLD"];
   const linkedCandidateCount=flags.linkedVisibleComplete&&Number.isSafeInteger(a.linkedCandidateCount)&&a.linkedCandidateCount>=0&&a.linkedCandidateCount<=200?a.linkedCandidateCount:null;
   const later=a.reason==="LATER_COLLECTION_REMOTE_MATCH"&&a.laterCollectionRemoteVerified===true&&a.localReceiptBindingVerified===false&&Number.isSafeInteger(a.laterPaymentCount)&&a.laterPaymentCount>0&&a.laterPaymentCount<=20&&[a.laterCollected,a.remoteOutstanding].every(v=>typeof v==="string"&&/^\d{1,12}\.\d{2}$/.test(v))?{laterCollectionRemoteVerified:true,localReceiptBindingVerified:false,laterPaymentCount:a.laterPaymentCount,laterCollected:a.laterCollected,remoteOutstanding:a.remoteOutstanding}:{};
   return reply(reasons.includes(a.reason)?a.reason:"AUDIT_RESPONSE_HOLD",200,{status:"REVIEW_REQUIRED",...flags,...later,contentMatch:flags.invoiceContentMatch,paymentContentMatch:flags.paymentContentMatch,zatcaVerified:flags.electronicStatusValid,transportReviewReason,accountDetailReason:a.accountDetailReason==="ACCOUNT_DETAIL_JOURNAL_MATCH"?"ACCOUNT_DETAIL_JOURNAL_MATCH":"ACCOUNT_DETAIL_HOLD",extendedReviewReason:extendedReasons.includes(a.extendedReviewReason)?a.extendedReviewReason:"EXTENDED_SCHEMA_HOLD",linkedCandidateCount,linkedCoverageReason:["LINK_BASELINE_HOLD","LINK_BASELINE_EXPIRED","LINK_IDENTITY_HOLD","LINK_CLIENT_SCOPE_HOLD","LINK_INVOICE_HOLD","LINK_INVOICE_SUMMARY_HOLD","LINK_POSITIVE_CONTROL_HOLD","LINK_BRANCH_BASELINE_CHANGED","LINK_CANDIDATE_HOLD","LINK_BRANCH_READ_HOLD","LINK_HISTORICAL_BASELINE_MATCH"].includes(a.linkedCoverageReason)?a.linkedCoverageReason:"LINK_BASELINE_HOLD",branchRefundCount:Number.isSafeInteger(a.branchRefundCount)&&a.branchRefundCount>=0&&a.branchRefundCount<=100?a.branchRefundCount:null,branchCreditCount:Number.isSafeInteger(a.branchCreditCount)&&a.branchCreditCount>=0&&a.branchCreditCount<=100?a.branchCreditCount:null,accountNativeReason:["ACCOUNT_NATIVE_MATCH","ACCOUNT_NATIVE_PERMISSION_HOLD","ACCOUNT_NATIVE_RATE_LIMIT_HOLD","ACCOUNT_NATIVE_SCHEMA_HOLD","ACCOUNT_NATIVE_EMPTY_HOLD","ACCOUNT_NATIVE_ROUTE_HOLD"].includes(a.accountNativeReason)?a.accountNativeReason:"ACCOUNT_NATIVE_ROUTE_HOLD",linkedDocumentsVerified:false,ledgerAdvanceAllowed:false,mode:s.mode,revision:s.revision,ledgerState:s.snapshot.ledgerState});
  }catch{return reply("AUTH_SCOPE_OR_UPSTREAM_HOLD",403);}
 };
}
export function createRemoteAuditReader({apiKey,getToken,readJson,fetcher=fetch,timeoutMs=12000}){
 const id=v=>{if(!["number","string"].includes(typeof v)||!/^[1-9]\d{0,14}$/.test(String(v)))throw Error("ID");return String(v);};
 const allowed={invoice:{path:n=>`/api2/invoices/${n}.json`,oauth:false},payment:{path:n=>`/api2/invoice_payments/${n}.json`,oauth:true},journal:{path:n=>`/v2/api/entity/journal/${n}/1`,oauth:true}};
 async function read(kind,value){
  const n=id(value),route=allowed[kind],url="https://petatoecare.daftra.com"+route.path(n)+"?request_branch_id=1";
  const headers={Accept:"application/json"};
  if(route.oauth){const a=await getToken();if(a?.ok!==true||typeof a.token!=="string"||!a.token||/\s/.test(a.token))throw Error("OAUTH");headers.Authorization="Bearer "+a.token;}
  else{const k=apiKey();if(typeof k!=="string"||!k||/\s/.test(k))throw Error("KEY");headers.apikey=k;}
  const r=await fetcher(url,{method:"GET",headers,redirect:"error",cache:"no-store",signal:AbortSignal.timeout(timeoutMs)});
  if(r.status!==200||!r.headers.get("content-type")?.toLowerCase().includes("application/json")){await r.body?.cancel();throw Error("REMOTE_HTTP_OR_FORMAT");}
  const body=await readJson(r,2097152);
  if(!body||typeof body!=="object"||Array.isArray(body)||body.success===false||body.result==="failed"||Number(body.code)>=400)throw Error("ENVELOPE");
  return body;
 }
 return {readInvoice:v=>read("invoice",v),readPayment:v=>read("payment",v),readJournal:v=>read("journal",v)};
}
