// P10.04: one durable customer POST on actual receipt, never a financial document.
import {canonicalCustomerCoverage,reviewCustomerIdentity,normalizeCustomerPhone} from './appointment-preflight.mjs';
import {selectExactExistingCustomer} from './customer-match-link.mjs';
import {buildCustomerContactFields,verifyCustomerContactFields} from './customer-create-individual.mjs';
const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const digestDefault=async s=>Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",new TextEncoder().encode(s))),x=>x.toString(16).padStart(2,"0")).join("");
export function createContractCustomerCreateHandler({authenticate,scope,readCustomers,step,sendOnce,readIndividual,digest=digestDefault}){
 const out=(reason,state="held",writes=0)=>({http:200,data:{state,reason,customerCreation:true,writeAttempts:writes,customerWrites:writes,financialWrites:0,dispatchAllowed:false,retryAllowed:false,financialPostingVerified:false}});
 return async(body,token)=>{
  if(!body||Object.keys(body).sort().join(",")!=="action,receiptId"||body.action!=="contract_receipt_customer_create"||!uuid(body.receiptId))return out("P10_CUSTOMER_INPUT_HOLD");
  let attempted=false,claimed=false;
  try{
   const actor=await authenticate(token);if(!uuid(actor))return out("P10_CUSTOMER_AUTH_HOLD");
   const a=await scope(actor,body.receiptId);
   if(a?.receiptId!==body.receiptId||!uuid(a.customerId)||a.customer?.id!==a.customerId||!['new','linked','create_unknown','blocked'].includes(a.createState)||!/^[0-9a-f]{64}$/.test(a.identityHash)||!/^[0-9a-f]{64}$/.test(a.contactHash))return out("P10_CUSTOMER_SCOPE_HOLD");
   if(a.createState==="blocked")return out("P10_CUSTOMER_EXISTING_OPERATION_HOLD");
   if(a.createState==="linked")return out("P10_CUSTOMER_ALREADY_LINKED","not_dispatched");
   const primary=normalizeCustomerPhone(a.customer.phone)||normalizeCustomerPhone(a.customer.normalized_phone),secondary=normalizeCustomerPhone(a.customer.secondary_phone),name=String(a.customer.customer_name??"").trim().replace(/\s+/gu," ");
   if(!primary||!name||name.length>200||a.customer.customer_type!==null)return out("P10_CUSTOMER_TYPE_OR_IDENTITY_HOLD");
   const contact=buildCustomerContactFields(a.customer);
   const read=async()=>{const c=await readCustomers(),canon=canonicalCustomerCoverage(c),sha=await digest(JSON.stringify(canon));if(!/^[0-9a-f]{64}$/.test(sha))throw Error("P10_CUSTOMER_COVERAGE_HOLD");return {c,canon,sha}};
   const first=await read(),review=reviewCustomerIdentity(a.customer,null,first.c);
   if(review.searchComplete!==true)return out("P10_CUSTOMER_SEARCH_HOLD");
   const args={p_actor:actor,p_receipt:body.receiptId,p_identity_hash:a.identityHash,p_contact_hash:a.contactHash};
   const request=(r,action,remote=null)=>step({...args,p_coverage_hash:r.sha,p_count:r.canon.total,p_action:action,p_remote:remote});
   let after=first,remoteId=null;
   if(a.createState==="new"){
    if(review.reason!=="CUSTOMER_CREATION_REVIEW_READY"||review.phoneCandidateCount!==0||review.nameCandidateCount!==0||review.verifiedCandidateCount!==0)return out("P10_CUSTOMER_USE_MATCH_OR_REVIEW");
    const second=await read();if(JSON.stringify(first.canon)!==JSON.stringify(second.canon)||JSON.stringify(a)!==JSON.stringify(await scope(actor,body.receiptId)))return out("P10_CUSTOMER_SCOPE_OR_COVERAGE_CHANGED");
    const claim=await request(second,"claim");
    if(claim?.state!=="create_unknown"||claim.postAllowed!==true||claim.dispatchAllowed!==false||!uuid(claim.operationId))return out(claim?.reason==="P10_CUSTOMER_INDEPENDENT_REFERENCE_HOLD"?claim.reason:"P10_CUSTOMER_CREATE_CLAIM_HOLD");
    claimed=true;
    const reserved=await scope(actor,body.receiptId);
    if(reserved?.createState!=="create_unknown"||reserved.operationId!==claim.operationId||reserved.identityHash!==a.identityHash||reserved.contactHash!==a.contactHash)return out("P10_CUSTOMER_CREATE_RECOVERY_ONLY","review");
    attempted=true;
    try{remoteId=await sendOnce({Client:{business_name:name,phone2:"+"+primary,...(secondary&&secondary!==primary?{phone1:"+"+secondary}:{}),country_code:"SA",default_currency_code:"SAR",bn1:"",bn2:"",...contact}})}catch{}
    after=await read();
   }else if(!uuid(a.operationId))return out("P10_CUSTOMER_CREATE_RECOVERY_ONLY","review");
   const verifiedAfter=await read();if(JSON.stringify(after.canon)!==JSON.stringify(verifiedAfter.canon))return out("P10_CUSTOMER_COVERAGE_CHANGED","review",attempted?1:0);after=verifiedAfter;
   const remote=selectExactExistingCustomer(a.customer,after.c);
   if(!remote||(a.createState==="new"&&(first.c.rows.some(r=>String(r.id)===String(remote.id))||(remoteId!==null&&String(remoteId)!==String(remote.id)))))return out("P10_CUSTOMER_CREATE_RECOVERY_ONLY","review",attempted?1:0);
   const detail=await readIndividual(remote.id,Object.keys(contact));
   if(!detail||String(detail.id)!==String(remote.id)||!verifyCustomerContactFields(detail,contact))return out("P10_CUSTOMER_CREATE_RECOVERY_ONLY","review",attempted?1:0);
   // A known positive POST ID may finish against the durable claim; unknown POST
   // results require a new complete live coverage observation, never another POST.
   const action=a.createState==="new"&&remoteId!==null?"finish":"recover";
   const done=await request(after,action,{...remote,...detail});
   if(done?.state!=="linked"||done.postAllowed!==false||done.dispatchAllowed!==false)return out(done?.reason==="P10_CUSTOMER_RECOVERY_REFERENCE_HOLD"?done.reason:"P10_CUSTOMER_CREATE_RECOVERY_ONLY","review",attempted?1:0);
   const final=await scope(actor,body.receiptId);
   if(String(final?.linkedId)!==String(remote.id)||final.customerId!==a.customerId)return out("P10_CUSTOMER_LINK_READBACK_HOLD","review",attempted?1:0);
   return out(action==="finish"?"P10_CUSTOMER_CREATED_LINKED":"P10_CUSTOMER_RECOVERED_LINKED","not_dispatched",attempted?1:0);
  }catch{return out(claimed||attempted?"P10_CUSTOMER_CREATE_RECOVERY_ONLY":"P10_CUSTOMER_CREATE_HOLD",claimed||attempted?"review":"held",attempted?1:0)}
 };
}
