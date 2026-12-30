import {createAccountRefundReviewHandler} from './p10-account-refund-review.mjs';
import {buildAccountRefundCandidate} from './p10-account-refund-evidence.mjs';
import {observeAccountRefundRecovery} from './p10-account-refund-recovery.mjs';
import {createReceiptRuntimeHandler} from './p10-receipt-runtime.mjs';
import {createContractCustomerHandler} from './p10-contract-customer.mjs';
import {createPooledCreditHandler} from './p10-pooled-credit.mjs';
import {createContractCustomerCreateHandler} from './p10-contract-customer-create.mjs';
import {multiMarker,isMultiServiceV2,verifyMultiMath,verifyMultiIssueDate,verifyMultiTax,verifyMultiArithmetic,verifyMultiJournals} from './multi-service-v2.mjs';
import {createIndividualCustomerHandler,createCustomerPost,createIndividualTypeReader} from './customer-create-individual.mjs';
import {isSingleServiceV2Precision,verifySingleServiceV2Journals} from './service-precision-v2.mjs';
import {buildFixedDiscountPayload,verifyFixedDiscountJournals} from './fixed-discount-v3.mjs';
import {createAppointmentPreflight,reviewCustomerIdentity} from './appointment-preflight.mjs';
import {createLinkedCustomerUpdateHandler,createLinkedCustomerTransport} from './customer-update-plan.mjs';
import {createExistingCustomerLink} from './customer-match-link.mjs';
import {createProbeTrace} from './acceptance-trace.mjs';
import {createAcceptanceProbe} from './acceptance-probe.mjs';
import {canonicalStockCoverage} from './expanded-execution.mjs';
import {verifyStockReadback} from './stock-readback.mjs';
import {reviewExpandedCandidate} from './expanded-candidate.mjs';
import {verifyHistoricalLinkedCoverage,canonicalLinkedRows} from './historical-linked-coverage.mjs';
import {generalHandler,makeOperationEvidence} from './general-execution.mjs';
import {collectResource} from './catalog-snapshot.mjs';
import {createReadAdapter} from './daftra-read.mjs';
import {runExtendedAudit} from './extended-financial-audit.mjs';
import {verifyPaidServiceJournals} from './paid-service-journal-verifier.mjs';
import {createPaidServiceTransport,reviewTransportEvidence} from './production-transport.mjs';
import {auditRemoteScope,auditCompletedLists,verifyDocumentEvidence,verifyJournalStructure} from './remote-audit.mjs';
import {createAuditHandler,createRemoteAuditReader} from './remote-audit-runtime.mjs';
import {createSourceOAuth} from './oauth.mjs';
import {warehouseDetailHandler} from './warehouse-detail.mjs';
import {warehouseWorkflowHandler} from './warehouse-workflow.mjs';
// P09.13 v2: authenticated status, historical/dynamic preview and read-only recovery. Dispatch deliberately not wired.
import {buildDynamicPayload} from './dynamic-dispatch.mjs';
import {collectionMarker,collectionAccountSpecs,auditCollectionScope} from './collection-v4.mjs';
import {createLaterCollectionHandler} from './later-collection.mjs';
import {createRefundReviewHandler} from './refund-review.mjs';
import {createRefundExecutionHandler} from './refund-execution.mjs';
import {createPaymentReversalPreview} from './refund-reversal-preview.mjs';
import {createCorrectionRefundHandler} from './correction-refund-handler.mjs';
const buildExecutionPayload=(s,id)=>s?.plan?.schemaVersion===3?buildFixedDiscountPayload(s,id):buildDynamicPayload(s,id);
function createExecutionHandler({authenticate,readStatus,recover,readPreview,buildPayload}) {
 const uuid=v=>typeof v==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(v);
 const revision=v=>Number.isSafeInteger(v)&&v>=0;
 const states=["none","reserved","sent_unknown","hold","remote_verified","complete"];
 const stop=(reason,http=409,extra={})=>({http,data:{buildTag:"P0913_EXECUTION_PREVIEW_V2",status:"HOLD",reason,writeAttempts:0,dispatchAllowed:false,retryAllowed:false,localConfirmationAllowed:false,...extra}});
 const valid=s=>s&&["manual","simulation","live"].includes(s.mode)&&revision(s.revision)&&typeof s.enabled==="boolean"&&typeof s.queueState==="string"&&s.ledger&&typeof s.ledger.reason==="string";
 const summary=s=>({mode:s.mode,revision:s.revision,activationEnabled:s.enabled,queueState:s.queueState,ledgerState:states.includes(s.ledger.ledgerState)?s.ledger.ledgerState:s.ledger.reason==="NO_EXISTING_OPERATION"?"none":"unknown",ledgerRevision:revision(s.ledger.ledgerRevision)?s.ledger.ledgerRevision:null,storedPlanIntegrityVerified:s.ledger.reason==="STORED_PLAN_INTEGRITY_PASS"});
 const same=(a,b)=>valid(b)&&a.mode===b.mode&&a.revision===b.revision&&a.enabled===b.enabled&&a.queueState===b.queueState&&a.ledger.reason===b.ledger.reason&&a.ledger.operationId===b.ledger.operationId&&a.ledger.fingerprint===b.ledger.fingerprint&&a.ledger.ledgerState===b.ledger.ledgerState&&a.ledger.ledgerRevision===b.ledger.ledgerRevision&&a.ledger.remoteId===b.ledger.remoteId;
 return async (body,authorization)=>{
  if(typeof authorization!=="string"||!/^Bearer [^\s]+$/.test(authorization))return stop("AUTH_REQUIRED",401);
  if(!body||typeof body!=="object"||Array.isArray(body)||Object.keys(body).sort().join(",")!=="action,issueId,revision"||!["status","recover","issue","preview"].includes(body.action)||!uuid(body.issueId)||!revision(body.revision))return stop("INPUT_HOLD",400);
  try{
   const actor=await authenticate(authorization);
   if(!uuid(actor))return stop("DENIED",403);
   const s=await readStatus(actor,body.issueId,body.revision);
   if(!valid(s)||s.revision!==body.revision)return stop("SCOPE_OR_REVISION_HOLD");
   const info=summary(s);
   if(body.action==="status")return {http:200,data:{...stop("STATUS_READ_ONLY",200,info).data,status:"READ_ONLY"}};
   if(body.action==="issue")return stop(s.mode!=="live"||!s.enabled?"LIVE_NOT_AUTHORIZED":"GENERAL_FINALIZATION_NOT_VERIFIED",409,info);
   if(body.action==="preview"){
    const p=await readPreview(actor,body.issueId,body.revision);
    if(!p||p.mode!==s.mode||p.revision!==s.revision||p.enabled!==s.enabled||p.queueState!==s.queueState||p.dispatchAllowed!==false||p.reservationAllowed!==false)return stop("PREVIEW_SCOPE_HOLD",409,info);
    const allowed=["ALREADY_COMPLETE","LOCAL_PLAN_PREVIEW","COMPLETED_EVIDENCE_HOLD","EXISTING_OPERATION_REVIEW","REQUEST_BUSY","LOCAL_READINESS_HOLD","LOCAL_REFERENCE_HOLD","EXECUTION_DATE_HOLD","P0913_ITEM_REVIEW_REQUIRED","P0913_UNSUPPORTED_PLAN","P0913_LINE_AMOUNT","P0913_LINE_ROUNDING","P0913_FINANCIAL_TOTAL","MAPPING_MISSING_OR_AMBIGUOUS","PLAN_BUILD_HOLD"];
    if(!allowed.includes(p.reason))return stop("PREVIEW_RESPONSE_HOLD",409,info);
    if(!["ALREADY_COMPLETE","LOCAL_PLAN_PREVIEW"].includes(p.reason))return stop(p.reason,409,info);
    const snap=p.snapshot;
    if(p.reason==="ALREADY_COMPLETE"&&(s.ledger.ledgerState!=="complete"||snap?.operationId!==s.ledger.operationId||snap?.fingerprint!==s.ledger.fingerprint||snap?.ledgerRevision!==s.ledger.ledgerRevision))return stop("COMPLETED_PREVIEW_CONFLICT",409,info);
    if(p.reason==="LOCAL_PLAN_PREVIEW"&&(s.ledger.reason!=="NO_EXISTING_OPERATION"||p.remoteEvidenceVerified!==false||snap?.reason!=="UNRESERVED_PLAN_PREVIEW"))return stop("UNRESERVED_PREVIEW_CONFLICT",409,info);
    let candidate;try{candidate=buildPayload(snap,body.issueId);}catch{return stop("PAYLOAD_CONTRACT_HOLD",409,info);}
    if(candidate?.dispatchAllowed!==false||candidate?.remoteEvidenceVerified!==false)return stop("PAYLOAD_CONTRACT_HOLD",409,info);
    if(!same(s,await readStatus(actor,body.issueId,body.revision)))return stop("PREVIEW_LEDGER_CHANGED",409,info);
    const intent=snap.plan.intent;
    return {http:200,data:{...stop(p.reason,200,{...info,payloadShapeVerified:true,remoteEvidenceVerified:false,financialPostingVerified:false,reservationAllowed:false,totals:{net:intent.net,vat:intent.vat,gross:intent.gross,currency:"SAR"},lineCount:candidate.body.InvoiceItem.length,paymentCount:candidate.body.Payment.length}).data,status:p.reason==="ALREADY_COMPLETE"?"COMPLETE_READ_ONLY":"PREVIEW_ONLY"}};
   }
   const l=s.ledger,p=l.plan;
   if(!info.storedPlanIntegrityVerified||!["sent_unknown","hold","remote_verified","complete"].includes(l.ledgerState)||!uuid(l.operationId)||!revision(l.ledgerRevision)||typeof l.fingerprint!=="string"||!/^[a-f0-9]{64}$/.test(l.fingerprint)||p?.issueRequestId!==body.issueId||!uuid(p.requestId)||!uuid(p.anchorVisitId))return stop("RECOVERY_SCOPE_HOLD",409,info);
   const result=await recover(authorization,p.requestId,p.anchorVisitId);
   if(!result||result.code!=="P09_FINANCIAL_RECOVERY_REVIEW"||result.requestId!==p.requestId||result.visitId!==p.anchorVisitId||result.mode!==s.mode||result.revision!==s.revision||result.ledgerState!==l.ledgerState||result.writeAttempts!==0||result.dispatchAllowed!==false||result.localConfirmationAllowed!==false||result.retryAllowed!==false)return stop("RECOVERY_RESPONSE_HOLD",409,info);
   if(!same(s,await readStatus(actor,body.issueId,body.revision)))return stop("RECOVERY_LEDGER_CHANGED",409,info);
   const flags={};for(const k of ["remoteReadComplete","contentMatch","paymentContentMatch","zatcaVerified","linkedDocumentsVerified","lifecycleVerified"])flags[k]=result[k]===true;
   return {http:200,data:{...stop("RECOVERY_REVIEW_ONLY",200,{...info,...flags,financialPostingVerified:false,ledgerAdvanceAllowed:false}).data,status:"REVIEW_REQUIRED"}};
  }catch{return stop("AUTH_SCOPE_OR_UPSTREAM_HOLD",403);}
 };
}
const origin="https://islam-alaa-ah.github.io";
const headers={"Access-Control-Allow-Origin":origin,"Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info","Access-Control-Allow-Methods":"POST, OPTIONS","Cache-Control":"no-store","Vary":"Origin"};
const env=k=>Deno.env.get(k)||"";
async function limitedJson(response,max=262144){
 const reader=response.body?.getReader();if(!reader)throw Error("BODY");
 let size=0,raw="";const decoder=new TextDecoder("utf-8",{fatal:true});
 try{while(true){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>max){await reader.cancel();throw Error("SIZE");}raw+=decoder.decode(value,{stream:true});}raw+=decoder.decode();return JSON.parse(raw);}finally{reader.releaseLock();}
}
function config(){
 const base=env("SUPABASE_URL"),anon=env("SUPABASE_ANON_KEY"),service=env("SUPABASE_SERVICE_ROLE_KEY");
 if(!base||!anon||!service||new URL(base).protocol!=="https:")throw Error("CONFIG");
 return {base:base.replace(/\/$/,""),anon,service};
}
async function call(path,{token,key,body,timeout=12000}){
 const {base}=config();const r=await fetch(base+path,{method:body===undefined?"GET":"POST",headers:{Authorization:token,apikey:key,Accept:"application/json","Content-Type":"application/json"},...(body===undefined?{}:{body:JSON.stringify(body)}),redirect:"error",cache:"no-store",signal:AbortSignal.timeout(timeout)});
 if(!r.ok){await r.body?.cancel();throw Error("UPSTREAM");}
 return limitedJson(r);
}
const baseHandler=createExecutionHandler({
 authenticate:async token=>{const {anon}=config();const user=await call("/auth/v1/user",{token,key:anon});return user?.id;},
 readStatus:async (actor,issue,revision)=>{const {service}=config();return call("/rest/v1/rpc/daftra_p0913_execution_port",{token:"Bearer "+service,key:service,body:{p_actor:actor,p_issue:issue,p_action:"status",p_revision:revision}});},
 readPreview:async (actor,issue,revision)=>{const {service}=config();return call("/rest/v1/rpc/daftra_p0913_execution_port",{token:"Bearer "+service,key:service,body:{p_actor:actor,p_issue:issue,p_action:"preview",p_revision:revision}});},
 buildPayload:buildExecutionPayload,
 recover:async (token,requestId,visitId)=>{const {anon}=config();return call("/functions/v1/daftra-connection",{token,key:anon,body:{action:"financial_recovery_preflight",requestId,visitId},timeout:45000});}
});
const getAuditToken=createSourceOAuth({getCredentials:()=>({client_id:env("DAFTRA_OAUTH_CLIENT_ID"),client_secret:env("DAFTRA_OAUTH_CLIENT_SECRET"),username:env("DAFTRA_OAUTH_USERNAME"),password:env("DAFTRA_OAUTH_PASSWORD")})});
const auditReader=createRemoteAuditReader({apiKey:()=>env("DAFTRA_API_KEY"),getToken:getAuditToken,readJson:limitedJson});
const auditHandler=createAuditHandler({
 fallback:baseHandler,
 authenticate:async token=>{const {anon}=config();const user=await call("/auth/v1/user",{token,key:anon});return user?.id;},
 readScope:async(actor,issue,revision)=>{const {service}=config();return call("/rest/v1/rpc/daftra_p0913_execution_port",{token:"Bearer "+service,key:service,body:{p_actor:actor,p_issue:issue,p_action:"audit",p_revision:revision}});},
 audit:async scope=>{
  const transport=createPaidServiceTransport({apiKey:()=>env("DAFTRA_API_KEY"),getToken:getAuditToken,readJson:limitedJson});
  if(collectionMarker(scope.snapshot?.plan?.intent)){
   const audit=await auditCollectionScope(scope,transport),a=audit.result,l=scope.snapshot;
   if(a.laterCollectionRemoteVerified===true||!a.invoiceContentMatch)return a;
   let localLinkVerified=false,historical={linkedHistoricalCoverageMatch:false,linkedCoverageReason:'LINK_BASELINE_HOLD'};
   try{
    const {service}=config(),rpc=(name,body)=>call("/rest/v1/rpc/"+name,{token:"Bearer "+service,key:service,body});
    const proof=await rpc("daftra_p0915_commit_verified",{p_actor:scope.actor,p_issue:l.plan.issueRequestId,p_settings_revision:scope.revision,p_operation:l.operationId,p_fingerprint:l.fingerprint,p_ledger_revision:l.ledgerRevision,p_proof:null});
    localLinkVerified=proof?.state==="complete"&&proof.replay===true&&proof.localLinkVerified===true&&proof.operationId===l.operationId&&proof.revision===l.ledgerRevision&&String(proof.remoteId)===String(l.remoteId)&&proof.dispatchAllowed===false;
    const baseline=await rpc("daftra_p0915_linked_audit_baseline",{p_actor:scope.actor,p_issue:l.plan.issueRequestId,p_revision:scope.revision});
    const usernameDigest=async()=>{const name=env("DAFTRA_OAUTH_USERNAME");if(!name)return "";return Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(name.trim().toLowerCase()))),b=>b.toString(16).padStart(2,"0")).join("");};
    historical=await verifyHistoricalLinkedCoverage({scope,baseline,documents:audit.documents,visible:a,readBranch:()=>transport.readBranchLinkedDocuments(),usernameDigest});
   }catch{}
   return {...a,...historical,localLinkVerified};
  }
  const shared=scope.snapshot?.ledgerState==="complete"?await auditCompletedLists(scope,transport,verifyDocumentEvidence,verifyJournalStructure):null;
  const audit=shared?.result??await auditRemoteScope(scope,auditReader);
  const transportReview=shared?{...audit,reason:audit.invoiceListMatch&&audit.paymentListMatch&&audit.journalHeaderMatch?"TRANSPORT_READBACK_MATCH":"TRANSPORT_READ_HOLD"}:await reviewTransportEvidence(scope,transport);
  const extended=await runExtendedAudit(scope,transport,auditReader,scope.snapshot?.plan?.schemaVersion===3?verifyFixedDiscountJournals:isMultiServiceV2(scope.snapshot?.plan)?(expected,ij,pj)=>verifyMultiJournals(scope.snapshot.plan,expected,ij,pj):isSingleServiceV2Precision(scope.snapshot?.plan)?(expected,ij,pj)=>verifySingleServiceV2Journals(scope.snapshot.plan,expected,ij,pj):verifyPaidServiceJournals,shared);
  let historical={linkedHistoricalCoverageMatch:false,linkedCoverageReason:"LINK_BASELINE_HOLD"};
  if(scope.snapshot?.ledgerState==="complete"){
   try{
    const {service}=config(),l=scope.snapshot;
    const baseline=await call("/rest/v1/rpc/daftra_p0915_linked_audit_baseline",{token:"Bearer "+service,key:service,body:{p_actor:scope.actor,p_issue:l.plan.issueRequestId,p_revision:scope.revision}});
    const usernameDigest=async()=>{const name=env("DAFTRA_OAUTH_USERNAME");if(!name)return "";const h=await crypto.subtle.digest("SHA-256",new TextEncoder().encode(name.trim().toLowerCase()));return Array.from(new Uint8Array(h),b=>b.toString(16).padStart(2,"0")).join("");};
    historical=await verifyHistoricalLinkedCoverage({scope,baseline,documents:shared?.documents,visible:extended,readBranch:()=>transport.readBranchLinkedDocuments(),usernameDigest});
   }catch{}
  }
  let localLinkVerified=false;
  if(scope.snapshot?.ledgerState==="complete"){
   try{
    const {service}=config(),l=scope.snapshot;
    const proof=await call("/rest/v1/rpc/daftra_p0915_commit_verified",{token:"Bearer "+service,key:service,body:{p_actor:scope.actor,p_issue:l.plan.issueRequestId,p_settings_revision:scope.revision,p_operation:l.operationId,p_fingerprint:l.fingerprint,p_ledger_revision:l.ledgerRevision,p_proof:null}});
    localLinkVerified=proof?.state==="complete"&&proof.replay===true&&proof.localLinkVerified===true&&proof.operationId===l.operationId&&proof.revision===l.ledgerRevision&&String(proof.remoteId)===String(l.remoteId)&&proof.dispatchAllowed===false;
   }catch{}
  }
  return {...audit,invoiceListMatch:transportReview.invoiceListMatch===true,paymentListMatch:transportReview.paymentListMatch===true,journalHeaderMatch:transportReview.journalHeaderMatch===true,transportReviewReason:transportReview.reason,localLinkVerified,
   taxDetailMatch:audit.taxDetailMatch===true||extended.taxDetailMatch===true,
   referenceSearchMatch:extended.referenceSearchMatch===true,
   accountMappingVerified:extended.accountMappingVerified===true,
   accountJournalMatch:extended.accountJournalMatch===true,accountDetailMatch:extended.accountDetailMatch===true,accountDetailReason:extended.accountDetailReason,accountNativeReason:extended.accountNativeReason,
   linkedVisibleComplete:extended.linkedVisibleComplete===true,linkedCandidateCount:extended.linkedVisibleComplete===true?extended.linkedCandidateCount:null,
   extendedReviewReason:extended.reason,...historical,dispatchAllowed:false,financialPostingVerified:false,linkedDocumentsVerified:false};
 }
});
const authenticateGeneral=async token=>{const {anon}=config();return (await call("/auth/v1/user",{token,key:anon}))?.id;};
function generalPorts(args){
 const rpc=(name,body)=>{const {service}=config();return call("/rest/v1/rpc/"+name,{token:"Bearer "+service,key:service,body});};
 const port=(action,a)=>rpc("daftra_p0913_execution_port",{p_actor:a.actor,p_issue:a.issueId,p_action:action,p_revision:a.revision,...(a.operationId?{p_operation:a.operationId,p_fingerprint:a.fingerprint}:{}),...(a.ticket?{p_ticket:a.ticket}:{})});
 const transport=createPaidServiceTransport({apiKey:()=>env("DAFTRA_API_KEY"),getToken:getAuditToken,readJson:limitedJson});
 const catalog=async()=>{const adapter=createReadAdapter({environment:"production",key:env("DAFTRA_API_KEY"),sourceTokenProvider:getAuditToken});const names=["catalog","taxes","stores","sources","treasuries","gateways"];return Object.fromEntries(await Promise.all(names.map(async k=>[k,await collectResource(adapter,k,{maxPages:4})])));};
 const usernameDigest=async()=>{const name=env("DAFTRA_OAUTH_USERNAME");if(!name)return "";return Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(name.trim().toLowerCase()))),b=>b.toString(16).padStart(2,"0")).join("");};
 const stockScans=async(i,inv=null)=>{
  const needed=!!inv&&i.lines.some(l=>l.stock===true),store=i.storeId;
  if(!['2','3'].includes(store))throw Error('STOCK_SCOPE_HOLD');
  const reads=await Promise.all(['1','2','3'].map(id=>needed&&id===store?transport.readStockChain(inv.id,id):transport.readStockCoverage(id)));
  const target=reads.find(r=>r.requisitions.storeId===store);
  const chain=needed?verifyStockReadback({expected:{branchId:i.branchId,invoiceId:String(inv.id),storeId:store,executionDate:i.executionDate,lines:i.lines},invoice:inv,...target}):null;
  return {stores:reads.map(r=>r.coverage??r),chain};
 };
 const replacementHistory=()=>rpc("daftra_p0930_replacement_history",{p_actor:args.actor,p_issue:args.issueId,p_revision:args.revision});
 const knownCustomerDocuments=()=>rpc("daftra_p0930_known_customer_documents",{p_actor:args.actor,p_issue:args.issueId,p_revision:args.revision});
 const evidencePorts={catalog,stockScans,replacementHistory,knownCustomerDocuments,stockPolicy:()=>rpc('daftra_p0919f_stock_coverage',{p_actor:args.actor,p_issue:args.issueId,p_revision:args.revision}),stockBalances:(store,ids)=>transport.readCurrentStockBalances(store,ids),productUnit:id=>transport.readProductUnitIdentity(id),reviewCandidate:reviewExpandedCandidate,accounts:plan=>Promise.all((collectionMarker(plan.intent)?collectionAccountSpecs(plan):[["sales","0"],["income_tax","1"],["treasury",plan.paymentEvents[0].treasuryId],["client",plan.intent.clientId]]).map(([k,id])=>transport.readAccountsByEntity(k,id))),coverage:()=>rpc("daftra_p0915_dispatch_coverage",{p_actor:args.actor,p_issue:args.issueId,p_revision:args.revision}),branch:()=>transport.readBranchLinkedDocuments(),linked:i=>transport.readLinkedDocuments(i),references:p=>transport.readReferenceDocuments(p),documents:(i,events)=>transport.readDocuments(i,events),creditPayments:id=>transport.readClientCreditPayments(id),paymentDetail:id=>transport.readInvoicePaymentDetail(id),customer:id=>transport.readClientIdentity(id),journals:(k,id)=>transport.readJournalHeaders(k,id),usernameDigest,canonical:canonicalLinkedRows,verifyDocuments:verifyDocumentEvidence,verifyJournals:verifyPaidServiceJournals};
 const runId=crypto.randomUUID();
 return {progress:(stage,state,reason)=>rpc("daftra_p0922_progress_write",{p_actor:args.actor,p_issue:args.issueId,p_run:runId,p_action:args.action,p_stage:stage,p_state:state,p_reason:reason}),status:a=>port("status",a),preview:a=>port("preview",a),reserve:a=>port("reserve",a),claim:a=>port("claim",a),consume:a=>port("consume",a),build:buildExecutionPayload,evidence:(s,o)=>makeOperationEvidence(s,evidencePorts,o),send:(...a)=>transport.sendOnce(...a),commit:(a,l,proof)=>rpc("daftra_p0915_commit_verified",{p_actor:a.actor,p_issue:a.issueId,p_settings_revision:a.revision,p_operation:l.operationId,p_fingerprint:l.fingerprint,p_ledger_revision:l.ledgerRevision,p_proof:proof})};
}
async function expandedPreviewHandler(body,token){
 const stop=(reason,http=200)=>({http,data:{buildTag:"P0919C_EXPANDED_PREVIEW",status:"HOLD",reason,writeAttempts:0,dispatchAllowed:false,financialApproved:false,inventoryPostingVerified:false}});
 const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
 if(typeof token!=="string"||!/^Bearer [^\s]+$/.test(token))return stop("AUTH_REQUIRED",401);
 if(!body||Object.keys(body).sort().join(",")!=="action,groupVisitIds,lines,requestId,scopeSha256,visitId"||!uuid(body.requestId)||!uuid(body.visitId)||!/^[a-f0-9]{64}$/.test(body.scopeSha256??"")||!Array.isArray(body.groupVisitIds)||body.groupVisitIds.length<1||body.groupVisitIds.length>100||!body.groupVisitIds.every(uuid)||new Set(body.groupVisitIds).size!==body.groupVisitIds.length||!body.groupVisitIds.includes(body.visitId)||!Array.isArray(body.lines)||body.lines.length<1||body.lines.length>100||body.lines.some(x=>!x||Object.keys(x).sort().join(",")!=="executedQuantity,requestServiceId,scheduledQuantity"||!uuid(x.requestServiceId)||![x.executedQuantity,x.scheduledQuantity].every(v=>Number.isSafeInteger(v)&&v>=0&&v<=999999))||new Set(body.lines.map(x=>x.requestServiceId)).size!==body.lines.length)return stop("INPUT_HOLD",400);
 try{
  const {anon}=config(),actor=await authenticateGeneral(token);
  if(!uuid(actor))return stop("DENIED",403);
  const review=()=>call("/rest/v1/rpc/daftra_p0915_review_handoff",{token,key:anon,body:{p_request:body.requestId,p_visit:body.visitId,p_expected_visit_ids:body.groupVisitIds,p_lines:body.lines}});
  const valid=r=>r?.code==="P090607B_HANDOFF_REVIEW"&&r.requestId===body.requestId&&r.visitId===body.visitId&&r.scopeReady===true&&r.scopeSha256===body.scopeSha256&&r.dispatchAllowed===false&&r.writeAttempts===0;
  const a=await review(),p=a?.expandedPreview;if(!valid(a)||p?.status!=="PREVIEW_ONLY"||!Array.isArray(p.invoiceLines)||p.invoiceLines.length<1||p.invoiceLines.length>100)return stop("EXPANDED_SCOPE_HOLD");
  const transport=createPaidServiceTransport({apiKey:()=>env("DAFTRA_API_KEY"),getToken:getAuditToken,readJson:limitedJson});
  const ids=[...new Set(p.invoiceLines.map(x=>x.productId))],stock=[...new Set(p.invoiceLines.filter(x=>x.stock===true).map(x=>x.productId))],products=[];
  // Avoid a long or unbounded remote request. No financial operation is started.
  if(ids.length>20)return stop("EXPANDED_READ_LIMIT_HOLD");
  const balancePromise=stock.length?transport.readCurrentStockBalances(p.storeId,stock).catch(()=>null):Promise.resolve(null);
  for(let i=0;i<ids.length;i+=4){const rows=await Promise.all(ids.slice(i,i+4).map(id=>transport.readProductUnitIdentity(id).catch(()=>null)));products.push(...rows.filter(Boolean));}
  const balance=await balancePromise,b=await review();
  if(!valid(b)||a.revision!==b.revision||JSON.stringify(p)!==JSON.stringify(b.expandedPreview))return stop("EXPANDED_SCOPE_CHANGED");
  return {http:200,data:{buildTag:"P0919C_EXPANDED_PREVIEW",scopeSha256:body.scopeSha256,...reviewExpandedCandidate(p,products,balance)}};
 }catch{return stop("EXPANDED_READ_HOLD");}
}
const acceptanceProbe=createAcceptanceProbe({
 authenticate:authenticateGeneral,
 isAdmin:async actor=>{
  const {service}=config();
  const rows=await call("/rest/v1/user_profiles?select=id,role,is_active&id=eq."+actor+"&limit=2",{token:"Bearer "+service,key:service});
  return Array.isArray(rows)&&rows.length===1&&rows[0].id===actor&&rows[0].role==="super_admin"&&rows[0].is_active===true;
 },
 transportFor:()=>{
  const observer=createProbeTrace({fetcher:fetch,readJson:limitedJson});
  const transport=createPaidServiceTransport({apiKey:()=>env("DAFTRA_API_KEY"),getToken:getAuditToken,readJson:observer.readJson,fetcher:observer.fetcher});
  return {transport,trace:observer.trace};
 },
 canonicalCoverage:canonicalStockCoverage,reviewCandidate:reviewExpandedCandidate,
 digest:async value=>Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(value))),b=>b.toString(16).padStart(2,"0")).join("")
});
async function readAppointmentPreflightScope(requestNumber,actor){
 const {service}=config(),auth={token:"Bearer "+service,key:service};
 const scope=await call("/rest/v1/rpc/daftra_p0920_appointment_read_port",{...auth,body:{p_actor:actor,p_request_number:requestNumber}});
 if(scope?.scopeReady!==true)return scope;
 // The existing authorized port is the sole source of request/customer IDs.
 // Supplement only that exact scope with address metadata, and let existing
 // double-read equality checks reject a concurrent change.
 const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
 const request=scope.request?.id,customer=scope.request?.customer_id;
 if(!uuid(request)||!uuid(customer))throw Error("P0931_CUSTOMER_SCOPE_HOLD");
 const [rr,cc]=await Promise.all([
  call("/rest/v1/installation_requests?select=id,customer_id,installation_address,neighborhood_id&id=eq."+request+"&limit=2",auth),
  call("/rest/v1/customers?select=id,customer_number,customer_type,email,address,city,district,region,neighborhood_id&id=eq."+customer+"&limit=2",auth)
 ]);
 if(!Array.isArray(rr)||rr.length!==1||rr[0].id!==request||rr[0].customer_id!==customer||!Array.isArray(cc)||cc.length!==1||cc[0].id!==customer)throw Error("P0931_CUSTOMER_SCOPE_HOLD");
 const q=rr[0],local=cc[0];
 const neighborhoodId=q.neighborhood_id??local.neighborhood_id;
 let area=null,city=null;
 if(neighborhoodId!=null){
  if(!uuid(neighborhoodId))throw Error("P0931_ADDRESS_SCOPE_HOLD");
  const rows=await call("/rest/v1/installation_neighborhoods?select=id,name,city,region,city_id,region_id&id=eq."+neighborhoodId+"&limit=2",auth);
  if(!Array.isArray(rows)||rows.length!==1||rows[0].id!==neighborhoodId)throw Error("P0931_ADDRESS_SCOPE_HOLD");
  area=rows[0];
  if(area.city_id!=null){
   if(!uuid(area.city_id))throw Error("P0931_ADDRESS_SCOPE_HOLD");
   const cities=await call("/rest/v1/installation_cities?select=id,name&id=eq."+area.city_id+"&limit=2",auth);
   if(!Array.isArray(cities)||cities.length!==1||cities[0].id!==area.city_id)throw Error("P0931_ADDRESS_SCOPE_HOLD");
   city=cities[0];
  }
 }
 const clean=(x,max=500)=>{if(x==null)return "";if(typeof x!=="string"||x.length>max)throw Error("P0931_ADDRESS_VALUE_HOLD");return x.trim()};
 if(!uuid(scope.visit?.id))throw Error("P0931_CUSTOMER_SCOPE_HOLD");
 const duplicateApproval=await call("/rest/v1/rpc/daftra_p0933d_reviewed_duplicate_customer_read",{...auth,body:{p_actor:actor,p_request:request,p_visit:scope.visit.id,p_crm:customer}});
 if(duplicateApproval!==null&&(typeof duplicateApproval!=="object"||Array.isArray(duplicateApproval)))throw Error("CUSTOMER_DUPLICATE_APPROVAL_READ_HOLD");
 return {...scope,...(duplicateApproval?{duplicateApproval}:{}),customer:{...scope.customer,customer_number:clean(local.customer_number,100),customer_type:clean(local.customer_type,100),email:clean(local.email,254),appointment_address:clean(q.installation_address),customer_address:clean(local.address),city:clean(city?.name)||clean(area?.city)||clean(local.city),district:clean(area?.name)||clean(local.district),region:clean(area?.region)||clean(local.region)}};
}
async function canManageInvoiceCustomer(actor){
 const {service}=config();return (await call("/rest/v1/rpc/daftra_p0932_customer_actor_check",{token:"Bearer "+service,key:service,body:{p_actor:actor}}))===true;
}
const appointmentPreflight=createAppointmentPreflight({
 authenticate:authenticateGeneral,
 isAdmin:canManageInvoiceCustomer,
 readScope:readAppointmentPreflightScope,
 readCustomers:()=>createPaidServiceTransport({apiKey:()=>env("DAFTRA_API_KEY"),getToken:getAuditToken,readJson:limitedJson}).readCustomerCoverage()
});
const customerMatchLink=createExistingCustomerLink({
 authenticate:authenticateGeneral,
 isAdmin:canManageInvoiceCustomer,
 readScope:readAppointmentPreflightScope,
 readCustomers:()=>createPaidServiceTransport({apiKey:()=>env("DAFTRA_API_KEY"),getToken:getAuditToken,readJson:limitedJson}).readCustomerCoverage(),
 digest:async value=>Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(value))),b=>b.toString(16).padStart(2,"0")).join(""),
 commit:body=>{const {service}=config();const path=Object.hasOwn(body,"p_duplicate_approval")?"/rest/v1/rpc/daftra_p0933d_reviewed_duplicate_match_commit":"/rest/v1/rpc/daftra_p0925_customer_match_commit";return call(path,{token:"Bearer "+service,key:service,body});},
 recoverOnly:(body,token)=>individualCustomerHandler(body,token,true)
});
const individualCustomerHandler=(body,token,recoveryOnly=false)=>createIndividualCustomerHandler({
 recoveryOnly,
 authenticate:authenticateGeneral,
 isAdmin:canManageInvoiceCustomer,
 readScope:readAppointmentPreflightScope,
 readCustomers:()=>createPaidServiceTransport({apiKey:()=>env("DAFTRA_API_KEY"),getToken:getAuditToken,readJson:limitedJson}).readCustomerCoverage(),
 digest:async value=>Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(value))),b=>b.toString(16).padStart(2,"0")).join(""),
 step:body=>{const {service}=config();return call("/rest/v1/rpc/daftra_p0925_customer_create_step",{token:"Bearer "+service,key:service,body});},
 sendOnce:createCustomerPost({getToken:getAuditToken,readJson:limitedJson}),
 readIndividual:createIndividualTypeReader({getToken:getAuditToken,readJson:limitedJson})
})(body,token);
const linkedCustomerUpdate=(body,token)=>createLinkedCustomerUpdateHandler({
 authenticate:authenticateGeneral,
 isAdmin:canManageInvoiceCustomer,
 readScope:readAppointmentPreflightScope,
 readMode:(token,id)=>{const {anon}=config();return call("/rest/v1/rpc/daftra_p0931_confirmation_mode",{token,key:anon,body:{p_request:id}});},
 readCustomers:()=>createPaidServiceTransport({apiKey:()=>env("DAFTRA_API_KEY"),getToken:getAuditToken,readJson:limitedJson}).readCustomerCoverage(),
 reviewIdentity:reviewCustomerIdentity,
 ...createLinkedCustomerTransport({getToken:getAuditToken,readJson:limitedJson})
})(body,token);
const warehousePorts={authenticate:authenticateGeneral,scope:(token,issueId)=>{const {anon}=config();return call("/rest/v1/rpc/daftra_p0927_inventory_scope",{token,key:anon,body:{p_issue:issueId}});},transport:()=>{const t=createPaidServiceTransport({apiKey:()=>env("DAFTRA_API_KEY"),getToken:getAuditToken,readJson:limitedJson});return {invoice:t.readWarehouseInvoice,requisitions:t.readInvoiceRequisitions,balances:t.readCurrentStockBalances,availability:t.readWarehouseAvailability,chain:t.readStockChain,transfer:t.readWarehouseTransfer,createTransfer:t.createTransferOnce};}};
const warehouseWorkflowPorts={...warehousePorts,claim:(actor,issueId,actionId,plan)=>{const {service}=config();return call("/rest/v1/rpc/daftra_p0927_claim_transfer",{token:"Bearer "+service,key:service,body:{p_actor:actor,p_issue:issueId,p_action:actionId,p_plan:plan}});},local:(actor,issueId,action,payload)=>{const {service}=config();return call("/rest/v1/rpc/daftra_p0927_warehouse_workflow",{token:"Bearer "+service,key:service,body:{p_actor:actor,p_issue:issueId,p_action:action,p_payload:payload}});}};
const laterCollectionHandler=createLaterCollectionHandler({
 authenticate:authenticateGeneral,
 port:(actor,issue,revision,action,payload)=>{const {service}=config();return call("/rest/v1/rpc/daftra_p0928_later_collection_port",{token:"Bearer "+service,key:service,body:{p_actor:actor,p_issue:issue,p_revision:revision,p_action:action,p_payload:payload}});},
 transportFor:()=>createPaidServiceTransport({apiKey:()=>env("DAFTRA_API_KEY"),getToken:getAuditToken,readJson:limitedJson}),
 coverage:async(actor,issue,revision,scope,a,transport)=>{
  const {service}=config(),baseline=await call("/rest/v1/rpc/daftra_p0915_linked_audit_baseline",{token:"Bearer "+service,key:service,body:{p_actor:actor,p_issue:issue,p_revision:revision}});
  const usernameDigest=async()=>{const name=env("DAFTRA_OAUTH_USERNAME");if(!name)return "";return Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(name.trim().toLowerCase()))),b=>b.toString(16).padStart(2,"0")).join("");};
  const proof=await verifyHistoricalLinkedCoverage({scope,baseline,documents:a.documents,visible:a.result,readBranch:()=>transport.readBranchLinkedDocuments(),usernameDigest});
  return proof.linkedHistoricalCoverageMatch===true;
 },
 routeActive:async(method,treasury)=>{
  const adapter=createReadAdapter({environment:"production",key:env("DAFTRA_API_KEY"),sourceTokenProvider:getAuditToken});
  const [g,t]=await Promise.all([collectResource(adapter,'gateways',{maxPages:4}),collectResource(adapter,'treasuries',{maxPages:4})]);
  const hits=g.rows?.filter(x=>x.payment_gateway===method),ts=t.rows?.filter(x=>String(x.id)===treasury);
  return g.state==='read_complete'&&t.state==='read_complete'&&hits.length===1&&ts.length===1&&String(hits[0].active)==='1'&&String(hits[0].treasury_id)===treasury&&String(hits[0].branch_id)==='1'&&String(ts[0].active)==='1'&&String(ts[0].branch_id)==='1';
 }
});
const refundReviewHandler=createRefundReviewHandler({
 authenticate:authenticateGeneral,
 readScope:(actor,issue,revision)=>{const {service}=config();return call("/rest/v1/rpc/daftra_p0913_execution_port",{token:"Bearer "+service,key:service,body:{p_actor:actor,p_issue:issue,p_action:"audit",p_revision:revision}});},
 transportFor:()=>createPaidServiceTransport({apiKey:()=>env("DAFTRA_API_KEY"),getToken:getAuditToken,readJson:limitedJson}),
 auditOriginal:async(body,token)=>(await auditHandler({action:"audit",issueId:body.issueId,revision:body.revision},token)).data,
  coverage:(actor,issue,revision)=>{const {service}=config();return call("/rest/v1/rpc/daftra_p0915_dispatch_coverage",{token:"Bearer "+service,key:service,body:{p_actor:actor,p_issue:issue,p_revision:revision}});},
  usernameDigest:async()=>{const name=env("DAFTRA_OAUTH_USERNAME");if(!name)return "";return Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(name.trim().toLowerCase()))),b=>b.toString(16).padStart(2,"0")).join("");}
});
const refundExecutionHandler=createRefundExecutionHandler({
 authenticate:authenticateGeneral,
 port:(actor,issue,revision,action,payload)=>{const {service}=config();return call("/rest/v1/rpc/daftra_p0929_refund_port",{token:"Bearer "+service,key:service,body:{p_actor:actor,p_issue:issue,p_revision:revision,p_action:action,p_payload:payload}});},
 transportFor:()=>createPaidServiceTransport({apiKey:()=>env("DAFTRA_API_KEY"),getToken:getAuditToken,readJson:limitedJson}),
 auditOriginal:async(body,token)=>(await auditHandler({action:"audit",issueId:body.issueId,revision:body.revision},token)).data,
 coverage:(actor,issue,revision)=>{const {service}=config();return call("/rest/v1/rpc/daftra_p0915_dispatch_coverage",{token:"Bearer "+service,key:service,body:{p_actor:actor,p_issue:issue,p_revision:revision}});},
 usernameDigest:async()=>{const name=env("DAFTRA_OAUTH_USERNAME");if(!name)return "";return Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(name.trim().toLowerCase()))),b=>b.toString(16).padStart(2,"0")).join("");}
});
const refundPaymentPreviewPorts={
 authenticate:authenticateGeneral,
 readStatus:(actor,issue,revision)=>{const {service}=config();return call("/rest/v1/rpc/daftra_p0929_refund_port",{token:"Bearer "+service,key:service,body:{p_actor:actor,p_issue:issue,p_revision:revision,p_action:"status",p_payload:null}});},
 readLater:(actor,issue,revision)=>{const {service}=config();return call("/rest/v1/rpc/daftra_p0928_later_collection_port",{token:"Bearer "+service,key:service,body:{p_actor:actor,p_issue:issue,p_revision:revision,p_action:"status",p_payload:null}});},
 transportFor:()=>createPaidServiceTransport({apiKey:()=>env("DAFTRA_API_KEY"),getToken:getAuditToken,readJson:limitedJson}),
 auditOriginal:async(body,token)=>(await auditHandler({action:"audit",issueId:body.issueId,revision:body.revision},token)).data,
 coverage:(actor,issue,revision)=>{const {service}=config();return call("/rest/v1/rpc/daftra_p0915_dispatch_coverage",{token:"Bearer "+service,key:service,body:{p_actor:actor,p_issue:issue,p_revision:revision}});},
 usernameDigest:async()=>{const name=env("DAFTRA_OAUTH_USERNAME");if(!name)return "";return Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(name.trim().toLowerCase()))),b=>b.toString(16).padStart(2,"0")).join("");}
};
const refundPaymentPreview=createPaymentReversalPreview(refundPaymentPreviewPorts);
const correctionRefundHandler=createCorrectionRefundHandler({
 authenticate:authenticateGeneral,
 preview:createPaymentReversalPreview({...refundPaymentPreviewPorts,checkCorrection:true,includeEvidence:true}),
 port:(actor,issue,revision,action,payload)=>{const {service}=config();return call("/rest/v1/rpc/daftra_p0929_correction_execution_port",{token:"Bearer "+service,key:service,body:{p_actor:actor,p_issue:issue,p_revision:revision,p_action:action,p_payload:payload}});},
 readScope:(actor,issue,revision)=>{const {service}=config();return call("/rest/v1/rpc/daftra_p0913_execution_port",{token:"Bearer "+service,key:service,body:{p_actor:actor,p_issue:issue,p_action:"audit",p_revision:revision}});},
 transportFor:refundPaymentPreviewPorts.transportFor,coverage:refundPaymentPreviewPorts.coverage,usernameDigest:refundPaymentPreviewPorts.usernameDigest,
 allowDispatch:true
});
const receiptRuntimeRpc=(name,body)=>{const {service}=config();return call('/rest/v1/rpc/'+name,{token:'Bearer '+service,key:service,body});};
const contractCustomerHandler=createContractCustomerHandler({authenticate:authenticateGeneral,scope:(actor,receipt)=>receiptRuntimeRpc('p10_receipt_customer_scope',{p_actor:actor,p_receipt:receipt}),readCustomers:()=>createPaidServiceTransport({apiKey:()=>env('DAFTRA_API_KEY'),getToken:getAuditToken,readJson:limitedJson}).readCustomerCoverage(),commit:args=>receiptRuntimeRpc('p10_receipt_customer_match',args)});
const contractCustomerCreateHandler=(body,token)=>createContractCustomerCreateHandler({authenticate:authenticateGeneral,scope:(actor,receipt)=>receiptRuntimeRpc('p10_receipt_customer_create_scope',{p_actor:actor,p_receipt:receipt}),readCustomers:()=>createPaidServiceTransport({apiKey:()=>env('DAFTRA_API_KEY'),getToken:getAuditToken,readJson:limitedJson}).readCustomerCoverage(),step:args=>receiptRuntimeRpc('p10_receipt_customer_create_step',args),sendOnce:createCustomerPost({getToken:getAuditToken,readJson:limitedJson}),readIndividual:createIndividualTypeReader({getToken:getAuditToken,readJson:limitedJson})})(body,token);
const accountRefundReviewHandler=createAccountRefundReviewHandler({authenticate:authenticateGeneral,scope:(actor,contract)=>receiptRuntimeRpc('p10_account_refund_review_scope',{p_actor:actor,p_contract:contract}),transportFor:()=>createPaidServiceTransport({apiKey:()=>env('DAFTRA_API_KEY'),getToken:getAuditToken,readJson:limitedJson}),build:buildAccountRefundCandidate,recover:observeAccountRefundRecovery,persist:(actor,contract,scope,expense,journal)=>receiptRuntimeRpc('p10_account_refund_observation_save',{p_actor:actor,p_contract:contract,p_scope:scope,p_expense:expense,p_journal:journal})});
const pooledCreditHandler=createPooledCreditHandler({authenticate:authenticateGeneral,scope:(actor,contract)=>receiptRuntimeRpc('p10_pooled_credit_scope',{p_actor:actor,p_contract:contract}),transportFor:()=>createPaidServiceTransport({apiKey:()=>env('DAFTRA_API_KEY'),getToken:getAuditToken,readJson:limitedJson})});
const receiptRuntimeHandler=createReceiptRuntimeHandler({authenticate:authenticateGeneral,context:(actor,receipt)=>receiptRuntimeRpc('p10_receipt_runtime_context',{p_actor:actor,p_receipt:receipt}),serviceDb:{rpc:async(name,args)=>{try{return {data:await receiptRuntimeRpc(name,args)}}catch{return {error:{message:'P10_RECEIPT_RPC_HOLD'}}}}},transportFor:()=>createPaidServiceTransport({apiKey:()=>env('DAFTRA_API_KEY'),getToken:getAuditToken,readJson:limitedJson}),readRoutes:async()=>{const adapter=createReadAdapter({environment:'production',key:env('DAFTRA_API_KEY'),sourceTokenProvider:getAuditToken});return Object.fromEntries(await Promise.all(['treasuries','gateways'].map(async k=>[k,await collectResource(adapter,k,{maxPages:4})])));}});
const handler=(body,token)=>body?.action==='contract_account_refund_audit'?accountRefundReviewHandler(body,token):body?.action==='contract_pooled_credit_audit'?pooledCreditHandler(body,token):body?.action==='contract_receipt_customer_create'?contractCustomerCreateHandler(body,token):body?.action==='contract_receipt_customer_prepare'?contractCustomerHandler(body,token):['contract_receipt_status','contract_receipt_preflight','contract_receipt_audit','contract_receipt_send','contract_receipt_recover'].includes(body?.action)?receiptRuntimeHandler(body,token):["correction_refund_status","correction_refund_prepare","correction_refund_send","correction_refund_recover"].includes(body?.action)?correctionRefundHandler(body,token):body?.action==="refund_payment_preview"?refundPaymentPreview(body,token):["refund_status","refund_prepare","refund_send","refund_recover"].includes(body?.action)?refundExecutionHandler(body,token):body?.action==="refund_review"?refundReviewHandler(body,token):["later_status","later_collect","later_recover"].includes(body?.action)?laterCollectionHandler(body,token):typeof body?.action==="string"&&body.action.startsWith("warehouse_")&&body.action!=="warehouse_detail"?warehouseWorkflowHandler(body,token,warehouseWorkflowPorts):body?.action==="warehouse_detail"?warehouseDetailHandler(body,token,warehousePorts):body?.action==="customer_update_linked"?linkedCustomerUpdate(body,token):body?.action==="customer_create_individual"?individualCustomerHandler(body,token):body?.action==="customer_match_link"?customerMatchLink(body,token):body?.action==="appointment_preflight"?appointmentPreflight(body,token):body?.action==="acceptance_probe"?acceptanceProbe(body,token):body?.action==="expanded_preview"?expandedPreviewHandler(body,token):["issue","resume"].includes(body?.action)?generalHandler(body,token,{authenticate:authenticateGeneral,portsFor:generalPorts}):auditHandler(body,token);
Deno.serve(async req=>{
 if(req.method==="OPTIONS")return new Response(null,{status:204,headers});
 const reply=(data,status)=>Response.json(data,{status,headers});
 const failure={status:"HOLD",reason:"INPUT_HOLD",writeAttempts:0,dispatchAllowed:false,retryAllowed:false,localConfirmationAllowed:false};
 if(req.method!=="POST")return reply(failure,405);
 if(!req.headers.get("content-type")?.toLowerCase().includes("application/json")||Number(req.headers.get("content-length")||0)>32768)return reply(failure,400);
 try{const body=await limitedJson(req,32768);if(body?.action!=="expanded_preview"&&JSON.stringify(body).length>1024)return reply(failure,400);const r=await handler(body,req.headers.get("authorization"));return reply(r.data,r.http);}catch{return reply(failure,400);}
});
