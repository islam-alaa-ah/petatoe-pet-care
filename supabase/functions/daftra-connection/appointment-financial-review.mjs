// Read-only review of authoritative CRM scope. Never builds or sends a financial document.
const amount=v=>typeof v==='string'&&/^\d{1,12}(?:\.\d{1,6})?$/.test(v)?BigInt(v.split('.')[0])*1000000n+BigInt((v.split('.')[1]??'').padEnd(6,'0')):null;
const decimal=v=>`${v/1000000n}.${String(v%1000000n).padStart(6,'0')}`;
export function reviewAppointmentFinancials(s,e){
 const blockers=[];
 if(!e.complete)blockers.push('RESOURCE_READ_INCOMPLETE');
 if(e.itemMatches!==s.lines.length)blockers.push('ITEM_MAPPING_HOLD');
 for(const [key,code] of [['sourceMatched','SOURCE_MAPPING_HOLD'],['storeMatched','STORE_MAPPING_HOLD'],['taxMatched','TAX_MAPPING_HOLD'],['routesMatched','PAYMENT_ROUTE_HOLD']])if(e[key]!==true)blockers.push(code);
 if(s.existingInvoice)blockers.push('LOCAL_INVOICE_EXISTS');
 blockers.push(s.customerLinkCount===1?'CUSTOMER_REMOTE_UNVERIFIED':s.customerLinkCount===0?'CUSTOMER_LINK_MISSING':'CUSTOMER_LINK_CONFLICT');
 let totals=null;
 if(s.quantityState==='pending_confirmation')blockers.push('QUANTITIES_PENDING_CONFIRMATION');
 else {
  const gross=amount(s.gross),net=amount(s.net);
  if(gross===null||net===null||gross<net)blockers.push('AUTHORITATIVE_TOTALS_INVALID');
  else totals={gross:s.gross,net:s.net,taxDifference:decimal(gross-net),authority:'crm_group_financials',taxRateVerified:e.taxMatched===true};
 }
 blockers.push('LINE_FINANCIALS_UNVERIFIED','ACTUAL_COLLECTION_UNVERIFIED','MAPPING_APPROVAL_REQUIRED','REMOTE_DUPLICATE_CHECK_REQUIRED','POSTING_NOT_VERIFIED');
 return {code:'P09_FINANCIAL_PREFLIGHT_REVIEW',requestId:s.requestId,visitId:s.visitId,mode:s.mode,revision:s.revision,executionDate:s.executionDate,quantityState:s.quantityState??'executed_recorded',financialPreviewReady:false,authoritativeTotalsAvailable:totals!==null,totals,items:{matched:e.itemMatches,total:s.lines.length},sourceMatched:e.sourceMatched,storeMatched:e.storeMatched,taxMatched:e.taxMatched,routesMatched:e.routesMatched,customerRemoteVerified:false,mappingApproved:false,financialPostingVerified:false,existingInvoice:s.existingInvoice,blockers,writeAttempts:0,dispatchAllowed:false,localConfirmationAllowed:false};
}
