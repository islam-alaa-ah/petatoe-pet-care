// Diagnostic only: no approval, reservation, or mutation. No customer or monetary data returned.
export function reviewIntegrationReadiness(s,e,invoice){
 const flags=[];const hold=x=>flags.push(x);
 const mappingIdentityReady=e.complete===true&&e.itemMatches===s.lines.length&&e.sourceMatched===true&&e.storeMatched===true&&e.taxMatched===true;
 if(!mappingIdentityReady)hold('MAPPING_IDENTITY_INCOMPLETE');
 hold('AUTHORITATIVE_TYPE_UNIT_PRICE_APPROVAL_REQUIRED');
 const invoiceCandidateReady=!!invoice.invoiceDraft;
 const paymentCandidateReady=!!invoice.paymentDraft;
 if(!invoiceCandidateReady)hold('INVOICE_CANDIDATE_MISSING');
 if(!paymentCandidateReady)hold('PAYMENT_CANDIDATE_MISSING');
 if(e.routesMatched!==true)hold('PAYMENT_ROUTE_HOLD');
 if(invoice.vatRoundingReview?.status!=='MATCHED_CANDIDATE')hold('VAT_REVIEW_REQUIRED');
 hold('COLLECTION_EVENT_HISTORY_UNVERIFIED');hold('ATOMIC_RESERVATION_NOT_VERIFIED');hold('REMOTE_ABSENCE_NOT_PROVEN');hold('POSTING_NOT_VERIFIED');
 return {buildTag:'P09_07CF_READONLY_READINESS',mappingIdentityReady,itemCount:s.lines.length,itemMatches:e.itemMatches,sourceMatched:e.sourceMatched===true,storeMatched:e.storeMatched===true,taxMatched:e.taxMatched===true,paymentRoutesMatched:e.routesMatched===true,invoiceCandidateReady,paymentCandidateReady,vatCandidateStatus:invoice.vatRoundingReview?.status??'HOLD',blockers:[...new Set([...flags,...invoice.blockers])],mappingApproved:false,collectionEventsVerified:false,atomicReservationVerified:false,simulationCandidateReady:mappingIdentityReady&&invoiceCandidateReady&&paymentCandidateReady&&e.routesMatched===true&&invoice.vatRoundingReview?.status==='MATCHED_CANDIDATE',financialActivationApproved:false,reservationAllowed:false,dispatchAllowed:false,localConfirmationAllowed:false,writeAttempts:0};
}
