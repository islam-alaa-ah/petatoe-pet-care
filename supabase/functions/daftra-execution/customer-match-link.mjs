// P09.25B: existing-customer match only; no remote create or invoice send.
import {canonicalCustomerCoverage,reviewCustomerIdentity,normalizeCustomerPhone} from './appointment-preflight.mjs';
export function selectExactExistingCustomer(local,coverage,duplicateApproval=null){
 const result=reviewCustomerIdentity(local,null,coverage,duplicateApproval);
 if(result.reason!=="EXISTING_LINK_REVIEW_READY")return null;
 if(!result.reviewedDuplicate&&(result.verifiedCandidateCount!==1||result.phoneCandidateCount!==1||result.nameCandidateCount!==1))return null;
 const name=v=>typeof v==="string"?v.normalize("NFC").trim().replace(/\s+/gu," ").toLowerCase():"";
 const primary=normalizeCustomerPhone(local.phone)||normalizeCustomerPhone(local.normalized_phone),secondary=normalizeCustomerPhone(local.secondary_phone);
 const matches=coverage.rows.filter(r=>name(r.business_name)===name(local.customer_name)&&String(r.suspend)==="0"&&String(r.branch_id)==="1"&&[primary,secondary].filter(Boolean).every(ph=>[r.phone1,r.phone2].map(x=>normalizeCustomerPhone(x)).includes(ph)));
 if(result.reviewedDuplicate){const selected=matches.filter(r=>String(r.id)===String(duplicateApproval.primaryId));return selected.length===1?selected[0]:null;}
 return matches.length===1?matches[0]:null;
}
// The full branch must be visible in two consecutive reads; no cached coverage.
export async function readStableCustomerCoverage(readCustomers,digest){
 const first=await readCustomers(),a=canonicalCustomerCoverage(first);
 const second=await readCustomers(),b=canonicalCustomerCoverage(second);
 if(JSON.stringify(a)!==JSON.stringify(b))throw Error("CUSTOMER_COVERAGE_CHANGED");
 const sha=await digest(JSON.stringify(b));
 if(!/^[0-9a-f]{64}$/.test(sha))throw Error("CUSTOMER_COVERAGE_HOLD");
 return {coverage:second,canonical:b,sha,count:b.total};
}
export function createExistingCustomerLink({authenticate,isAdmin,readScope,readCustomers,digest,commit,recoverOnly}){
 const out=(reason,http=200,extra={})=>({http,data:{buildTag:"P0925B_EXISTING_CUSTOMER_MATCH",status:"HOLD",reason,remoteWrites:0,dispatchAllowed:false,...extra}});
 const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
 return async(body,token)=>{
  if(typeof token!=="string"||!/^Bearer [^\s]+$/.test(token))return out("AUTH_REQUIRED",401);
  if(!body||Object.keys(body).sort().join(",")!=="action,requestNumber"||body.action!=="customer_match_link"||typeof body.requestNumber!=="string"||!/^INS-\d{4}-\d{6}$/.test(body.requestNumber))return out("INPUT_HOLD",400);
  try{
   const actor=await authenticate(token);if(!uuid(actor)||await isAdmin(actor)!==true)return out("DENIED",403);
   const a=await readScope(body.requestNumber,actor);
   if(a?.scopeReady!==true||a.requestNumber!==body.requestNumber||![a.request?.id,a.request?.customer_id,a.visit?.id].every(uuid))return out("CUSTOMER_SCOPE_HOLD");
   if(a.linkedId!==null)return out("CUSTOMER_ALREADY_LINKED",200,{status:"LINKED"});
   const {coverage,canonical,sha}=await readStableCustomerCoverage(readCustomers,digest),remote=selectExactExistingCustomer(a.customer,coverage,a.duplicateApproval);
   if(!remote)return out("CUSTOMER_MATCH_OR_CREATE_REVIEW_HOLD");
   if(await isAdmin(actor)!==true)return out("DENIED",403);
   const b=await readScope(body.requestNumber,actor);
   if(JSON.stringify(a)!==JSON.stringify(b))return out("CUSTOMER_SCOPE_CHANGED");
   let result=null;
   try{result=await commit({p_actor:actor,p_request_number:body.requestNumber,p_request:a.request.id,p_visit:a.visit.id,p_crm:a.request.customer_id,p_coverage_sha256:sha,p_count:canonical.total,p_remote:remote,...(a.duplicateApproval?{p_duplicate_approval:a.duplicateApproval}:{})});}catch{}
   if(result?.state!=="linked"||result.remoteWrites!==0||result.dispatchAllowed!==false){
    // An earlier POST may already have created this exact customer. Recovery must
    // never reserve or issue another POST, even if coverage changes meanwhile.
    if(a.duplicateApproval||typeof recoverOnly!=="function")return out("CUSTOMER_LINK_HOLD");
    const recovery=await recoverOnly({action:"customer_create_individual",requestNumber:body.requestNumber},token);
    if(recovery?.data?.status!=="LINKED"||recovery.data.remoteWrites!==0||recovery.data.dispatchAllowed!==false)return out("CUSTOMER_LINK_RECOVERY_HOLD");
   }
   const saved=await readScope(body.requestNumber,actor);if(String(saved?.linkedId)!==String(remote.id)||saved?.request?.customer_id!==a.request.customer_id)return out("CUSTOMER_LINK_READBACK_HOLD");
   return out("CUSTOMER_LINKED",200,{status:"LINKED",localLinkSaved:true});
  }catch{return out("CUSTOMER_REFERENCE_OR_LINK_HOLD");}
 };
}
