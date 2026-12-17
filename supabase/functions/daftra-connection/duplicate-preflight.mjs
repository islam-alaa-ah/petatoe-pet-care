// Local evidence only. No reservation, remote write, retry, or permission to dispatch.
const count=v=>Number.isSafeInteger(v)&&v>=0;
const states=new Set(['none','overlap','invalid','reserved','sent_unknown','hold','remote_verified','complete']);
export function reviewDuplicate(s){
 const base={code:'P09_DUPLICATE_PREFLIGHT_REVIEW',status:'HOLD',remoteDuplicateVerified:false,remoteAbsenceVerified:false,reservationAllowed:false,retryAllowed:false,writeAttempts:0,dispatchAllowed:false,localConfirmationAllowed:false};
 if(!s||!count(s.groupVisitCount)||s.groupVisitCount<1||s.groupVisitCount>100||!count(s.localInvoiceCount)||!count(s.ledgerOperationCount)||typeof s.collectionReferencePresent!=='boolean'||!states.has(s.ledgerState))return {...base,reason:'EVIDENCE_INVALID'};
 const {ledgerState:t,ledgerOperationCount:n}=s;
 if((n===0&&t!=='none')||(n>0&&t==='none')||(n>1&&t!=='overlap'))return {...base,reason:'EVIDENCE_INVALID'};
 const blockers=['REMOTE_DUPLICATE_CHECK_REQUIRED','ATOMIC_RESERVATION_NOT_VERIFIED'];
 if(s.localInvoiceCount>0)blockers.push('LOCAL_INVOICE_EXISTS');
 if(s.collectionReferencePresent)blockers.push('COLLECTION_INVOICE_REFERENCE_EXISTS');
 const reasons={none:'REMOTE_CHECK_REQUIRED',overlap:'LEDGER_SCOPE_CONFLICT',invalid:'LEDGER_STATE_INVALID',reserved:'RESERVED_REVIEW',sent_unknown:'RECONCILE_REMOTE_ONLY',hold:'RECONCILE_REMOTE_ONLY',remote_verified:'LOCAL_LINK_REVIEW',complete:'COMPLETED_READBACK'};
 if(t!=='none')blockers.push(reasons[t]);
 return {...base,status:'REVIEW_REQUIRED',reason:t!=='none'?reasons[t]:s.localInvoiceCount>0?'LOCAL_INVOICE_EXISTS':s.collectionReferencePresent?'COLLECTION_INVOICE_REFERENCE_EXISTS':'REMOTE_CHECK_REQUIRED',groupVisitCount:s.groupVisitCount,localInvoiceCount:s.localInvoiceCount,collectionReferencePresent:s.collectionReferencePresent,ledgerOperationCount:n,ledgerState:t,blockers};
}
