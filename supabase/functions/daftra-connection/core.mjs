import {PILOT,runPilotCustomerLink} from './pilot-customer-link.mjs';
import {reviewAdvancedFinancials} from './advanced-financial-review.mjs';
import {collectionEvidenceSummary} from './collection-evidence-review.mjs';
import {reviewIntegrationReadiness} from './integration-readiness.mjs';
import {reviewRemoteInvoice} from './remote-invoice-readback.mjs';
import {reviewInvoiceReconciliation} from './invoice-reconciliation.mjs';
import {reviewRecovery} from './recovery-preflight.mjs';
import {reviewRemoteDuplicate} from './remote-duplicate-preflight.mjs';
import {reviewDuplicate} from './duplicate-preflight.mjs';
import {buildInvoiceReview} from './invoice-payment-builder.mjs';
import {reviewCustomer} from './customer-preflight.mjs';
import {reviewAppointmentFinancials} from './appointment-financial-review.mjs';
import {createReadAdapter} from './daftra-read.mjs';
import {collectResource} from './catalog-snapshot.mjs';
import {reviewPaymentRoutes} from './mapping-preflight.mjs';
const uuid=v=>typeof v==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(v);
const id=v=>typeof v==='string'&&/^[1-9]\d{0,14}$/.test(v);
const dec=v=>typeof v==='string'&&/^\d{1,12}(?:\.\d{1,6})?$/.test(v);
const norm=v=>typeof v==='string'?v.normalize('NFC').trim().replace(/\s+/gu,' '):'';
const headers={'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization, x-client-info, apikey, content-type','Access-Control-Allow-Methods':'POST, OPTIONS','Content-Type':'application/json','Cache-Control':'no-store'};
const reply=(data,status=200)=>new Response(JSON.stringify({...data,dispatchAllowed:false,localConfirmationAllowed:false}),{status,headers});
const resources=['catalog','taxes','stores','sources','treasuries','gateways'];
const unique=(rows,x)=>{const m=rows.filter(r=>String(r.id)===x);return m.length===1?m[0]:null;};
function validScope(s,b){const pending=s?.quantityState==='pending_confirmation';return s?.code==='P09_CONNECTION_SCOPE'&&s.requestId===b.requestId&&s.visitId===b.visitId&&s.mode==='manual'&&s.revision===4&&s.dispatchAllowed===false&&typeof s.existingInvoice==='boolean'&&Number.isSafeInteger(s.customerLinkCount)&&s.customerLinkCount>=0&&(pending?s.gross===null&&s.net===null:(s.quantityState===undefined||s.quantityState==='executed_recorded')&&dec(s.gross)&&dec(s.net))&&/^\d{4}-\d{2}-\d{2}$/.test(s.executionDate)&&Array.isArray(s.lines)&&s.lines.length>=1&&s.lines.length<=100&&s.lines.every(l=>l&&typeof l.active==='boolean'&&(pending?l.quantity===null:dec(l.quantity)&&Number(l.quantity)>0)&&(l.candidateId===null||id(l.candidateId))&&(l.candidateName===null||typeof l.candidateName==='string'))&&(s.sourceId===null||id(s.sourceId))&&(s.storeId===null||id(s.storeId));}
export function createConnectionHandler({authenticate,readScope,readConnectionScope,readCustomerScope,readInvoiceScope,readDuplicateScope,readRemoteDuplicateScope,readLedgerPlanScope,readPrivateInvoicePlan,readCollectionEvidenceScope,readPilotLinkScope,savePilotLink,getKey,getSourceToken=()=>undefined,fetcher=fetch,timeoutMs=5000}={}){
 if([authenticate,readScope,getKey,fetcher].some(x=>typeof x!=='function'))throw Error('CONFIG_HOLD');
 return async req=>{
  if(req.method==='OPTIONS')return new Response(null,{status:204,headers});
  if(req.method!=='POST')return reply({code:'METHOD_NOT_ALLOWED'},405);
  const token=req.headers.get('authorization');if(!token||!/^Bearer [^\s]+$/.test(token))return reply({code:'UNAUTHORIZED'},401);
  try{
   const caller=await authenticate(token);if(!caller)return reply({code:'UNAUTHORIZED'},401);
   if(!req.headers.get('content-type')?.toLowerCase().startsWith('application/json'))return reply({code:'INPUT_HOLD'},415);
   const reader=req.body?.getReader();if(!reader)return reply({code:'INPUT_HOLD'},400);
   let n=0;const chunks=[];while(true){const {done,value}=await reader.read();if(done)break;n+=value.byteLength;if(n>1024){await reader.cancel();return reply({code:'INPUT_HOLD'},413);}chunks.push(value);}
   let body;try{const bytes=new Uint8Array(n);let offset=0;for(const chunk of chunks){bytes.set(chunk,offset);offset+=chunk.byteLength;}body=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes));}catch{return reply({code:'INPUT_HOLD'},400);}
   const readCollectionEvidence=async()=>{
    try {if(typeof readCollectionEvidenceScope!=='function')return collectionEvidenceSummary(null,body);
     const {data,error}=await readCollectionEvidenceScope(caller,{p_request:body.requestId,p_visit:body.visitId});
     if(error)return collectionEvidenceSummary(null,body);
     return collectionEvidenceSummary(data,body);
    }catch{return collectionEvidenceSummary(null,body);}
   };
   if(body?.action==='pilot_customer_link_review'||body?.action==='pilot_customer_link_save'){
    if(Array.isArray(body)||Object.keys(body).length!==2||body.issueRequestId!==PILOT.issueRequestId)return reply({code:'INPUT_HOLD'},400);
    if([readConnectionScope,readPilotLinkScope,savePilotLink].some(f=>typeof f!=='function'))return reply({code:'CONFIG_HOLD'},503);
    const gate=await readConnectionScope(caller);
    if(gate.error||gate.data?.code!=='P09_CONNECTION_CHECK_SCOPE'||gate.data.mode!=='manual'||gate.data.revision!==4||gate.data.dispatchAllowed!==false)return reply({code:'FORBIDDEN'},403);
    const key=getKey();if(typeof key!=='string'||!key.trim())return reply({code:'DAFTRA_NOT_CONFIGURED'},503);
    const adapter=createReadAdapter({environment:'production',key,fetcher,timeoutMs});
    return reply(await runPilotCustomerLink({commit:body.action==='pilot_customer_link_save'},{adapter,
      readScope:()=>readPilotLinkScope(caller,token),saveLink:(hash,count)=>savePilotLink(caller,token,hash,count)}));
   }
   if(body?.action==='collection_evidence_preflight'){
    if(Array.isArray(body)||Object.keys(body).length!==3||!uuid(body.requestId)||!uuid(body.visitId))return reply({code:'INPUT_HOLD'},400);
    const evidence=await readCollectionEvidence();
    if(evidence.reason==='EVIDENCE_UNAVAILABLE')return reply({code:'COLLECTION_EVIDENCE_HOLD'},503);
    return reply({code:'P09_COLLECTION_EVIDENCE_REVIEW',requestId:body.requestId,visitId:body.visitId,mode:'manual',revision:4,...evidence});
   }
   if(body && !Array.isArray(body) && body.action==='connection_check'){
    if(Object.keys(body).length!==1)return reply({code:'INPUT_HOLD'},400);
    if(typeof readConnectionScope!=='function')return reply({code:'CONFIG_HOLD'},503);
    const {data:gate,error}=await readConnectionScope(caller);
    if(error)return reply({code:error.code==='42501'?'FORBIDDEN':error.code==='22023'?'MODE_HOLD':'CRM_UNAVAILABLE'},error.code==='42501'?403:error.code==='22023'?400:503);
    if(gate?.code!=='P09_CONNECTION_CHECK_SCOPE'||gate.mode!=='manual'||gate.revision!==4||gate.dispatchAllowed!==false)return reply({code:'CRM_SCOPE_HOLD'},503);
    const key=getKey();if(typeof key!=='string'||!key.trim())return reply({code:'DAFTRA_NOT_CONFIGURED',crm:'connected'},503);
    const adapter=createReadAdapter({environment:'production',key,sourceTokenProvider:getSourceToken,fetcher,timeoutMs});
    const results=Object.fromEntries(await Promise.all(resources.map(async r=>[r,await collectResource(adapter,r,{maxPages:3})])));
    // Probe client endpoint without returning any customer information.
    const client=await adapter.read('clients',{page:1});
    const b=client.data;const clientOK=client.ok&&b?.result==='successful'&&Number(b.code)===200&&Array.isArray(b.data)&&b.data.every(x=>x?.Client&&/^[1-9]\d*$/.test(String(x.Client.id)))&&Number(b.pagination?.page)===1&&Number.isSafeInteger(Number(b.pagination?.total_results))&&Number(b.pagination.total_results)>=b.data.length;
    const summary=Object.fromEntries(resources.map(r=>[r,{state:results[r].state,count:results[r].rows.length,...(results[r].state==='hold'?{code:results[r].code}:{})}]));
    summary.clients={state:clientOK?'sample_read_complete':'hold',...(clientOK?{sampleCount:b.data.length}:{code:client.ok?'CLIENT_ENVELOPE_HOLD':client.code})};
    const complete=clientOK&&resources.every(r=>results[r].state==='read_complete');
    return reply({code:complete?'P09_CONNECTION_CHECK_COMPLETE':'P09_CONNECTION_CHECK_PARTIAL',crm:'connected',daftra:complete?'read_complete':'review_required',mode:gate.mode,revision:gate.revision,appointmentScopeVerified:false,resources:summary,mappingApproved:false,financialPostingVerified:false,writeAttempts:0});
   }
   if(body?.action==='remote_duplicate_preflight'){
    if(Array.isArray(body)||Object.keys(body).length!==3||!uuid(body.requestId)||!uuid(body.visitId))return reply({code:'INPUT_HOLD'},400);
    if(typeof readRemoteDuplicateScope!=='function')return reply({code:'CONFIG_HOLD'},503);
    const {data:s,error}=await readRemoteDuplicateScope(caller,{p_request:body.requestId,p_visit:body.visitId});
    if(error)return reply({code:error.code==='42501'?'FORBIDDEN':error.code==='22023'?'SCOPE_HOLD':'CRM_UNAVAILABLE'},error.code==='42501'?403:error.code==='22023'?400:503);
    if(s?.code!=='P09_REMOTE_DUPLICATE_SCOPE'||s.requestId!==body.requestId||s.visitId!==body.visitId||s.mode!=='manual'||s.revision!==4||s.dispatchAllowed!==false)return reply({code:'CRM_SCOPE_HOLD'},503);
    const key=getKey();if(typeof key!=='string'||!key.trim())return reply({code:'DAFTRA_NOT_CONFIGURED'},503);
    const adapter=createReadAdapter({environment:'production',key,fetcher,timeoutMs});
    return reply({...await reviewRemoteDuplicate(s,adapter),requestId:body.requestId,visitId:body.visitId,mode:s.mode,revision:s.revision});
   }
   if(body?.action==='remote_invoice_readback_preflight'||body?.action==='invoice_lifecycle_preflight'||body?.action==='linked_documents_preflight'||body?.action==='linked_documents_coverage_preflight'||body?.action==='financial_recovery_preflight'){
    if(Array.isArray(body)||Object.keys(body).length!==3||!uuid(body.requestId)||!uuid(body.visitId))return reply({code:'INPUT_HOLD'},400);
    if(typeof readLedgerPlanScope!=='function'||typeof readPrivateInvoicePlan!=='function')return reply({code:'CONFIG_HOLD'},503);
    const args={p_request:body.requestId,p_visit:body.visitId};
    const {data:s,error}=await readLedgerPlanScope(caller,args);
    if(error)return reply({code:error.code==='42501'?'FORBIDDEN':error.code==='22023'?'SCOPE_HOLD':'CRM_UNAVAILABLE'},error.code==='42501'?403:error.code==='22023'?400:503);
    if(s?.code!=='P09_LEDGER_PLAN_SCOPE'||s.requestId!==body.requestId||s.visitId!==body.visitId||s.mode!=='manual'||s.revision!==4||s.dispatchAllowed!==false)return reply({code:'CRM_SCOPE_HOLD'},503);
    const result=await reviewRemoteInvoice(s,async()=>{const x=await readPrivateInvoicePlan(caller,args);if(x.error)throw Error('PRIVATE_PLAN_HOLD');return x.data;},()=>createReadAdapter({environment:'production',key:getKey(),fetcher,timeoutMs}),{lifecycle:body.action!=='remote_invoice_readback_preflight',linked:['linked_documents_preflight','linked_documents_coverage_preflight','financial_recovery_preflight'].includes(body.action),coverage:['linked_documents_coverage_preflight','financial_recovery_preflight'].includes(body.action),consolidated:body.action==='financial_recovery_preflight'});
    // No raw plan, remote rows, remote IDs or secrets cross this API boundary.
    return reply({...result,requestId:body.requestId,visitId:body.visitId,mode:s.mode,revision:s.revision});
   }
   if(body?.action==='ledger_plan_preflight'){
    if(Array.isArray(body)||Object.keys(body).length!==3||!uuid(body.requestId)||!uuid(body.visitId))return reply({code:'INPUT_HOLD'},400);
    if(typeof readLedgerPlanScope!=='function')return reply({code:'CONFIG_HOLD'},503);
    const {data:s,error}=await readLedgerPlanScope(caller,{p_request:body.requestId,p_visit:body.visitId});
    if(error)return reply({code:error.code==='42501'?'FORBIDDEN':error.code==='22023'?'SCOPE_HOLD':'CRM_UNAVAILABLE'},error.code==='42501'?403:error.code==='22023'?400:503);
    if(s?.code!=='P09_LEDGER_PLAN_SCOPE'||s.requestId!==body.requestId||s.visitId!==body.visitId||s.mode!=='manual'||s.revision!==4||s.dispatchAllowed!==false)return reply({code:'CRM_SCOPE_HOLD'},503);
    const r=reviewRecovery({...s,code:'P09_DUPLICATE_SCOPE'});
    const reasons=['NO_EXISTING_OPERATION','INVALID_VISITS','LEDGER_SCOPE_CONFLICT','LEDGER_STATE_INVALID','FINGERPRINT_MISMATCH','AUDIT_MISMATCH','STORED_PLAN_INTEGRITY_PASS'];
    const pass=s.planReason==='STORED_PLAN_INTEGRITY_PASS'&&s.storedPlanIntegrityVerified===true&&r.ledgerOperationCount===1&&['reserved','sent_unknown','hold','remote_verified','complete'].includes(r.ledgerState);
    const none=s.planReason==='NO_EXISTING_OPERATION'&&s.storedPlanIntegrityVerified===false&&r.reason==='NO_EXISTING_OPERATION';
    const reason=pass||none?s.planReason:reasons.includes(s.planReason)&&!['STORED_PLAN_INTEGRITY_PASS','NO_EXISTING_OPERATION'].includes(s.planReason)?s.planReason:'EVIDENCE_INVALID';
    return reply({code:'P09_LEDGER_PLAN_REVIEW',buildTag:'P09_STEP02F_B2_LEDGER_PLAN',status:pass||none?'REVIEW_REQUIRED':'HOLD',reason,nextAction:pass?'VALIDATE_FINANCIAL_PLAN_SCHEMA':none?'RETURN_TO_DUPLICATE_PREFLIGHT':'MANUAL_REVIEW',storedPlanIntegrityVerified:pass,planFinancialSchemaVerified:false,ledgerState:r.ledgerState??null,ledgerOperationCount:r.ledgerOperationCount??null,writeAttempts:0,dispatchAllowed:false,localConfirmationAllowed:false,retryAllowed:false,reservationAllowed:false,ledgerAdvanceAllowed:false,remoteEvidenceVerified:false,paymentEvidenceVerified:false,financialPostingVerified:false,requestId:body.requestId,visitId:body.visitId,mode:s.mode,revision:s.revision});
   }
   if(body?.action==='duplicate_preflight'||body?.action==='recovery_preflight'||body?.action==='invoice_reconciliation_preflight'){
    if(Array.isArray(body)||Object.keys(body).length!==3||!uuid(body.requestId)||!uuid(body.visitId))return reply({code:'INPUT_HOLD'},400);
    if(typeof readDuplicateScope!=='function')return reply({code:'CONFIG_HOLD'},503);
    const {data:s,error}=await readDuplicateScope(caller,{p_request:body.requestId,p_visit:body.visitId});
    if(error)return reply({code:error.code==='42501'?'FORBIDDEN':error.code==='22023'?'SCOPE_HOLD':'CRM_UNAVAILABLE'},error.code==='42501'?403:error.code==='22023'?400:503);
    if(s?.code!=='P09_DUPLICATE_SCOPE'||s.requestId!==body.requestId||s.visitId!==body.visitId||s.mode!=='manual'||s.revision!==4||s.dispatchAllowed!==false)return reply({code:'CRM_SCOPE_HOLD'},503);
    return reply({... (body.action==='invoice_reconciliation_preflight'?reviewInvoiceReconciliation(s):body.action==='recovery_preflight'?reviewRecovery(s):reviewDuplicate(s)),requestId:body.requestId,visitId:body.visitId,mode:s.mode,revision:s.revision});
   }
   if(body?.action==='customer_preflight'){
    if(Array.isArray(body)||Object.keys(body).length!==3||!uuid(body.requestId)||!uuid(body.visitId))return reply({code:'INPUT_HOLD'},400);
    if(typeof readCustomerScope!=='function')return reply({code:'CONFIG_HOLD'},503);
    const {data:s,error}=await readCustomerScope(caller,{p_request:body.requestId,p_visit:body.visitId});
    if(error)return reply({code:error.code==='42501'?'FORBIDDEN':error.code==='22023'?'SCOPE_HOLD':'CRM_UNAVAILABLE'},error.code==='42501'?403:error.code==='22023'?400:503);
    if(s?.code!=='P09_CUSTOMER_SCOPE'||s.requestId!==body.requestId||s.visitId!==body.visitId||s.mode!=='manual'||s.revision!==4||s.dispatchAllowed!==false)return reply({code:'CRM_SCOPE_HOLD'},503);
    const key=getKey();if(typeof key!=='string'||!key.trim())return reply({code:'DAFTRA_NOT_CONFIGURED'},503);
    const adapter=createReadAdapter({environment:'production',key,fetcher,timeoutMs});
    return reply({...await reviewCustomer(s,adapter),requestId:body.requestId,visitId:body.visitId,mode:s.mode,revision:s.revision});
   }
   const financialReview=body?.action==='financial_preflight';
   const invoiceReview=body?.action==='invoice_preflight';
   if(invoiceReview&&typeof readInvoiceScope!=='function')return reply({code:'CONFIG_HOLD'},503);
   if(!body||Array.isArray(body)||Object.keys(body).length!==((financialReview||invoiceReview)?3:2)||!uuid(body.requestId)||!uuid(body.visitId))return reply({code:'INPUT_HOLD'},400);
   const {data:s,error}=await (invoiceReview?readInvoiceScope:readScope)(caller,{p_request:body.requestId,p_visit:body.visitId});
   if(error)return reply({code:error.code==='42501'?'FORBIDDEN':error.code==='22023'?'SCOPE_HOLD':'CRM_UNAVAILABLE'},error.code==='42501'?403:error.code==='22023'?400:503);
   if(!validScope(s,body)||(invoiceReview&&s.invoiceScopeCode!=='P09_INVOICE_SCOPE'))return reply({code:'CRM_SCOPE_HOLD'},503);
   const key=getKey();if(typeof key!=='string'||!key.trim())return reply({code:'DAFTRA_NOT_CONFIGURED',crm:'connected'},503);
   const adapter=createReadAdapter({environment:'production',key,sourceTokenProvider:getSourceToken,fetcher,timeoutMs});
   // Existing bounded, read-only transport. At most three pages per resource; no retry or dispatch.
   const results=Object.fromEntries(await Promise.all(resources.map(async r=>[r,await collectResource(adapter,r,{maxPages:3})])));
   const rows=r=>results[r].state==='read_complete'?results[r].rows:[];
   const itemMatches=s.lines.filter(l=>{const x=unique(rows('catalog'),l.candidateId);return l.active&&x&&norm(l.candidateName)&&norm(x.name)===norm(l.candidateName)&&String(x.branch_id)==='1'&&String(x.deactivate)==='0'&&String(x.tax1)==='1'&&(x.tax2===null||String(x.tax2)==='0');}).length;
   const source=unique(rows('sources'),s.sourceId);const store=unique(rows('stores'),s.storeId);
   const sourceMatched=!!source&&String(source.status)==='1'&&String(source.branch_id)==='1'&&!!norm(s.sourceName)&&norm(source.name)===norm(s.sourceName);
   const storeRoutes={'1':{id:'2',name:'VAN A - AXB 2558'},'2':{id:'3',name:'VAN B - SXB 6066'}};
   const storeRoute=Object.hasOwn(storeRoutes,s.sourceId)?storeRoutes[s.sourceId]:null;
   const storeMatched=sourceMatched&&!!store&&!!storeRoute&&s.storeId===storeRoute.id&&String(store.branch_id)==='1'&&String(store.active)==='1'&&norm(store.name)===storeRoute.name;
   const tax=unique(rows('taxes'),'1');const taxMatched=!!tax&&Number(tax.value)===15&&String(tax.included)==='1'&&String(tax.is_active)==='1'&&Number(s.taxRate)===15;
   const payment=reviewPaymentRoutes(rows('gateways'),rows('treasuries'));
   const routesMatched=payment.state==='review_ready'&&payment.mapped.cash.methodId===1&&payment.mapped.bank.methodId===3&&payment.mapped.pos.methodId===20&&payment.mapped.cash.treasuryId===1&&payment.mapped.bank.treasuryId===2&&payment.mapped.pos.treasuryId===2;
   const summary=Object.fromEntries(resources.map(r=>[r,{state:results[r].state,count:results[r].rows.length,...(results[r].state==='hold'?{code:results[r].code}:{})}]));
   const complete=resources.every(r=>results[r].state==='read_complete');
   if(invoiceReview){const evidence={complete,itemMatches,sourceMatched,storeMatched,taxMatched,routesMatched};const invoice=buildInvoiceReview(s,evidence);const collectionEvidence=await readCollectionEvidence();return reply({...invoice,integrationReadiness:reviewIntegrationReadiness(s,evidence,invoice),collectionEvidence,advancedFinancialReview:reviewAdvancedFinancials(s,invoice,collectionEvidence)});}
   if(financialReview)return reply(reviewAppointmentFinancials(s,{complete,itemMatches,sourceMatched,storeMatched,taxMatched,routesMatched}));
   return reply({code:complete?'P09_CONNECTION_READ_COMPLETE':'P09_CONNECTION_READ_PARTIAL',crm:'connected',daftra:complete?'read_complete':'review_required',requestId:body.requestId,visitId:body.visitId,mode:'manual',revision:4,executionDate:s.executionDate,quantityState:s.quantityState??'executed_recorded',financialPreviewReady:s.quantityState!=='pending_confirmation',gross:s.gross,net:s.net,existingInvoice:s.existingInvoice,customerLink:s.customerLinkCount===1?'local_link_present':s.customerLinkCount===0?'missing':'conflict',customerRemoteVerified:false,items:{matched:itemMatches,total:s.lines.length},sourceMatched,storeMatched,taxMatched,routesMatched,resources:summary,mappingApproved:false,financialPostingVerified:false,writeAttempts:0});
  }catch{return reply({code:'CONNECTION_HOLD'},503);}
 };
}
