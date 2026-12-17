// Production read-only recovery routing. Never treats ledger state as remote evidence.
import {reviewDuplicate} from './duplicate-preflight.mjs';
const routes={
 reserved:['RESERVATION_REVIEW','REVIEW_RESERVED_PLAN'],
 sent_unknown:['REMOTE_RECONCILIATION_REQUIRED','READ_REMOTE_EVIDENCE_ONLY'],
 hold:['REMOTE_RECONCILIATION_REQUIRED','READ_REMOTE_EVIDENCE_ONLY'],
 remote_verified:['LOCAL_LINK_REVIEW_REQUIRED','RECHECK_REMOTE_AND_LOCAL_EVIDENCE'],
 complete:['COMPLETED_READBACK_REQUIRED','RECHECK_REMOTE_AND_LOCAL_EVIDENCE'],
 overlap:['LEDGER_SCOPE_CONFLICT','MANUAL_REVIEW'],
 invalid:['LEDGER_STATE_INVALID','MANUAL_REVIEW']
};
export function reviewRecovery(scope){
 const base={code:'P09_RECOVERY_PREFLIGHT_REVIEW',buildTag:'P09_STEP02F_A_RECOVERY_ROUTING',status:'HOLD',writeAttempts:0,dispatchAllowed:false,localConfirmationAllowed:false,retryAllowed:false,reservationAllowed:false,ledgerAdvanceAllowed:false,remoteEvidenceVerified:false,paymentEvidenceVerified:false,financialPostingVerified:false};
 const d=reviewDuplicate(scope);
 if(scope?.code!=='P09_DUPLICATE_SCOPE'||scope.mode!=='manual'||scope.revision!==4||scope.dispatchAllowed!==false||d.reason==='EVIDENCE_INVALID')return {...base,reason:'EVIDENCE_INVALID',nextAction:'MANUAL_REVIEW'};
 const {ledgerState,ledgerOperationCount,localInvoiceCount,collectionReferencePresent,groupVisitCount}=d;
 const summary={ledgerState,ledgerOperationCount,localInvoiceCount,collectionReferencePresent,groupVisitCount};
 if(ledgerState==='none'){
  if(localInvoiceCount>0||collectionReferencePresent)return {...base,...summary,reason:'EXISTING_LOCAL_INVOICE_OR_REFERENCE',nextAction:'REVIEW_EXISTING_DOCUMENTS'};
  return {...base,...summary,status:'REVIEW_REQUIRED',reason:'NO_EXISTING_OPERATION',nextAction:'RETURN_TO_DUPLICATE_PREFLIGHT'};
 }
 const [reason,nextAction]=routes[ledgerState];
 return {...base,...summary,status:'REVIEW_REQUIRED',reason,nextAction};
}
