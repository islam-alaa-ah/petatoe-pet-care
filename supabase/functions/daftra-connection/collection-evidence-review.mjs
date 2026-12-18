// Local evidence only; never an authorization to post or recover.
export function collectionEvidenceSummary(s,b){
 const hold={buildTag:'P09_06F_COLLECTION_EVIDENCE',status:'HOLD',reason:'EVIDENCE_UNAVAILABLE',localHistoryMatched:false,collectionEventsVerified:false,financialActivationApproved:false,writeAttempts:0,dispatchAllowed:false,localConfirmationAllowed:false};
 const reasons=['NO_OBSERVED_EVENTS','NO_RECEIPT_EVIDENCE','SCOPE_ALLOCATION_UNVERIFIED','HISTORY_GAP_OR_ADMIN_CHANGE','EVIDENCE_MISMATCH','CURRENT_TOTAL_MISMATCH','LOCAL_HISTORY_MATCHED','CAPTURE_BASELINE_HOLD','HISTORY_LIMIT'];
 if(s?.code!=='P09_COLLECTION_EVIDENCE_SCOPE'||s.requestId!==b.requestId||s.visitId!==b.visitId||s.mode!=='manual'||s.revision!==4||s.dispatchAllowed!==false||!reasons.includes(s.reason)||!Number.isSafeInteger(s.eventCount)||s.eventCount<0||!Number.isSafeInteger(s.receiptCount)||s.receiptCount<0||s.receiptCount>s.eventCount)return hold;
 const matched=s.reason==='LOCAL_HISTORY_MATCHED'&&s.eventCount>0&&s.eventCount===s.receiptCount;
 if(s.reason==='LOCAL_HISTORY_MATCHED'&&!matched)return hold;
 return {...hold,status:matched?'REVIEW_REQUIRED':'HOLD',reason:s.reason,eventCount:s.eventCount,receiptCount:s.receiptCount,localHistoryMatched:matched};
}
