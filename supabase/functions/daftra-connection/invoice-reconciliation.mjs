import {reviewRecovery} from './recovery-preflight.mjs';
import {reconcileInvoice} from './invoice-readback.mjs';
const base=()=>({code:'P09_INVOICE_RECONCILIATION_REVIEW',buildTag:'P09_STEP02F_B1_INVOICE_REVIEW',status:'HOLD',writeAttempts:0,dispatchAllowed:false,localConfirmationAllowed:false,retryAllowed:false,reservationAllowed:false,ledgerAdvanceAllowed:false,remoteEvidenceVerified:false,paymentEvidenceVerified:false,financialPostingVerified:false});
// No browser-supplied plan or remote rows. Current authorized scope has no saved plan.
export function reviewInvoiceReconciliation(scope){
 const r=reviewRecovery(scope); const b={...base(),ledgerState:r.ledgerState??null,ledgerOperationCount:r.ledgerOperationCount??null,localInvoiceCount:r.localInvoiceCount??null};
 if(r.reason==='EVIDENCE_INVALID')return {...b,reason:'EVIDENCE_INVALID'};
 if(r.reason==='NO_EXISTING_OPERATION')return {...b,status:'REVIEW_REQUIRED',reason:'NO_EXISTING_OPERATION',nextAction:'RETURN_TO_DUPLICATE_PREFLIGHT'};
 if(['overlap','invalid','reserved'].includes(r.ledgerState))return {...b,reason:r.reason,nextAction:r.nextAction};
 return {...b,reason:'AUTHORITATIVE_INVOICE_PLAN_REQUIRED',nextAction:'MANUAL_REVIEW'};
}
// Pure candidate comparison for future trusted server evidence. Not called by HTTP route.
// Even an exact match cannot establish cancellation/return coverage or authorize a transition.
export function compareInvoiceCandidate(intent,rows,complete){
 const b=base();
 const x=reconcileInvoice(intent,rows,complete);
 return x.state==='remote_verified'?{...b,status:'REVIEW_REQUIRED',reason:'CONTENT_MATCH_PROVISIONAL',contentMatch:true,nextAction:'VERIFY_LEDGER_BINDING_AND_DOCUMENT_LIFECYCLE'}:{...b,reason:'INVOICE_CONTENT_HOLD',contentMatch:false};
}
