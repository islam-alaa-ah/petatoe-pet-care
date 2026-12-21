// P10.04: match a real receipt's existing customer without a completed appointment.
import {canonicalCustomerCoverage,reviewCustomerIdentity} from './appointment-preflight.mjs';
import {selectExactExistingCustomer} from './customer-match-link.mjs';
const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const digestDefault=async s=>Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(s))),x=>x.toString(16).padStart(2,"0")).join("");
export function createContractCustomerHandler({authenticate,scope,readCustomers,commit,digest=digestDefault}){
 const out=(reason,state="held",extra={})=>({http:200,data:{state,reason,customerPreparation:true,writeAttempts:0,remoteWrites:0,dispatchAllowed:false,retryAllowed:false,financialPostingVerified:false,...extra}});
 return async(body,token)=>{
  if(!body||Object.keys(body).sort().join(",")!=="action,receiptId"||body.action!=="contract_receipt_customer_prepare"||!uuid(body.receiptId))return out("P10_CUSTOMER_INPUT_HOLD");
  try{
   const actor=await authenticate(token);if(!uuid(actor))return out("P10_CUSTOMER_AUTH_HOLD");
   const a=await scope(actor,body.receiptId);
   if(a?.receiptId!==body.receiptId||!uuid(a.customerId)||a.customer?.id!==a.customerId||!/^[0-9a-f]{64}$/.test(a.identityHash)||!(a.linkedId===null||/^[1-9][0-9]{0,14}$/.test(String(a.linkedId))))return out("P10_CUSTOMER_SCOPE_HOLD");
   const coverage=await readCustomers(),canonical=canonicalCustomerCoverage(coverage),review=reviewCustomerIdentity(a.customer,a.linkedId,coverage);
   if(review.searchComplete!==true)return out("P10_CUSTOMER_SEARCH_HOLD");
   if(a.linkedId!==null){
    const b=await scope(actor,body.receiptId);
    if(JSON.stringify(a)!==JSON.stringify(b))return out("P10_CUSTOMER_SCOPE_CHANGED");
    return out(review.reason==="LINK_IDENTITY_MATCH"?"P10_CUSTOMER_LINK_VERIFIED":"P10_CUSTOMER_LINK_IDENTITY_HOLD",review.reason==="LINK_IDENTITY_MATCH"?"not_dispatched":"held");
   }
   const remote=selectExactExistingCustomer(a.customer,coverage);
   if(!remote)return out(review.reason==="CUSTOMER_CREATION_REVIEW_READY"?"P10_CUSTOMER_CREATION_REQUIRED":"P10_CUSTOMER_DUPLICATE_REVIEW");
   // Two independent complete reads must be identical before saving a local link.
   const sha=await digest(JSON.stringify(canonical));
   const second=await readCustomers(),secondCanonical=canonicalCustomerCoverage(second);
   if(!/^[0-9a-f]{64}$/.test(sha)||JSON.stringify(canonical)!==JSON.stringify(secondCanonical))return out("P10_CUSTOMER_COVERAGE_CHANGED");
   const b=await scope(actor,body.receiptId);
   if(JSON.stringify(a)!==JSON.stringify(b))return out("P10_CUSTOMER_SCOPE_CHANGED");
   const linked=await commit({p_actor:actor,p_receipt:body.receiptId,p_identity_hash:a.identityHash,p_coverage_hash:sha,p_count:canonical.total,p_remote:remote});
   if(linked?.state!=="linked"||linked.remoteWrites!==0||linked.dispatchAllowed!==false)return out("P10_CUSTOMER_MATCH_HOLD");
   const after=await scope(actor,body.receiptId);
   if(String(after?.linkedId)!==String(remote.id)||after.customerId!==a.customerId||after.identityHash!==a.identityHash)return out("P10_CUSTOMER_LINK_READBACK_HOLD");
   return out("P10_CUSTOMER_MATCH_LINKED","not_dispatched",{localLinkSaved:true});
  }catch{return out("P10_CUSTOMER_PREPARATION_HOLD");}
 };
}
