// P09.25D: explicit individual customer creation, one durable claim, never replay a POST.
import {canonicalCustomerCoverage,reviewCustomerIdentity,normalizeCustomerPhone,normalizeCustomerContactText} from './appointment-preflight.mjs';
import {selectExactExistingCustomer,readStableCustomerCoverage} from './customer-match-link.mjs';

// Exact district spellings observed in the approved Jeddah address repair.
// No fuzzy matching or transliteration of unknown names, street names or numbers.
const districtToken=v=>normalizeCustomerContactText(v).replace(/^حي\s+/u,"").replace(/[أإآٱ]/gu,"ا").toLowerCase();
const knownDistrictAliases=[
 ["الروضة","الروضه","alrawda"],["المروة","المروه","almarwa"],["الخالدية","الخالديه","alkhaldia"],
 ["الشرفية","الشرفيه"],["الشاطئ","alshati"],["مشرفة","مشرفه","meshrefa"],
 ["البساتين","albasateen village"],["أبحر الجنوبية"],["أبحر الشمالية"],
 ["الأندلس"],["الأجواد"],["الفيصلية","الفيصليه"],["الفلاح"],["الخمرة"],["الجوهرة"]
];
const aliasKeys=new Map(knownDistrictAliases.flatMap(row=>row.map(v=>[districtToken(v),districtToken(row[0])])));
export const exactDistrictKey=v=>aliasKeys.get(districtToken(v))||districtToken(v);
export function explicitCustomerDistrict(local,address){
 const text=normalizeCustomerContactText(address),declared=normalizeCustomerContactText(local?.district);
 if(!text||!(/^[\p{L} ]+$/u.test(text))||(!declared&&!/^حي\s+/u.test(text)))return "";
 const key=exactDistrictKey(declared||text);
 return key&&key===exactDistrictKey(text)?key:"";
}
export const isJeddahCity=v=>["جدة","جده","jeddah","jiddah"].includes(normalizeCustomerContactText(v).toLowerCase());

export function buildCustomerContactFields(customer={}){
 const clean=(v,max=500)=>{if(v==null)return "";if(typeof v!=="string"||v.length>max)throw Error("CUSTOMER_CONTACT_HOLD");return normalizeCustomerContactText(v)};
 const street=value=>/^(?:https?:\/\/|www\.)/iu.test(value)?"":value;
 const address=street(clean(customer.appointment_address))||street(clean(customer.customer_address));
 const district=clean(customer.district),city=clean(customer.city),email=clean(customer.email,254);
 if(email&&!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))throw Error("CUSTOMER_EMAIL_HOLD");
 const type=clean(customer.customer_type,100);
 if(type&&!["فرد","فردي","أفراد","individual","person","personal"].includes(type.toLowerCase()))throw Error("CUSTOMER_TYPE_HOLD");
 // Saudi address2 is the additional number, not a district. Preserve district in the textual address when it is not already present. Do not invent a building number or short address.
 const districtWords=value=>value.replace(/[^\p{L}\p{N}]+/gu," ").trim().replace(/^حي\s+/u,"").replace(/[أإآٱ]/gu,"ا").toLowerCase();
 const districtKey=districtWords(district);
 const addressIncludesDistrict=Boolean(districtKey&&(" "+districtWords(address)+" ").includes(" "+districtKey+" "));
 const addressText=address&&district&&!addressIncludesDistrict?address+" — "+district:address||district;
 if(addressText.length>500)throw Error("CUSTOMER_ADDRESS_HOLD");
 // A district in the city field is not a verified city; never copy it into a new card.
 const knownDistrict=explicitCustomerDistrict(customer,addressText);
 if(city&&knownDistrict&&exactDistrictKey(city)===knownDistrict)throw Error("CUSTOMER_CONTACT_HOLD");
 const out={};for(const [k,v] of Object.entries({address1:addressText,city,email}))if(v)out[k]=v;
 return out;
}
export function verifyCustomerContactFields(detail,expected){
 const canon=normalizeCustomerContactText;
 return Boolean(detail)&&Object.entries(expected).every(([key,value])=>key==="email"?canon(detail[key]).toLowerCase()===canon(value).toLowerCase():canon(detail[key])===canon(value));
}

export function createIndividualCustomerHandler({authenticate,isAdmin,readScope,readCustomers,digest,step,sendOnce,readIndividual,recoveryOnly=false}){
 const out=(reason,http=200,extra={})=>({http,data:{buildTag:"P0925D_INDIVIDUAL_CUSTOMER_CREATE",status:"HOLD",reason,dispatchAllowed:false,retryPostAllowed:false,...extra}});
 const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
 return async(body,token)=>{
  let claimed=false,attempted=false;
  if(typeof token!=="string"||!/^Bearer [^\s]+$/.test(token))return out("AUTH_REQUIRED",401);
  if(!body||Object.keys(body).sort().join(",")!=="action,requestNumber"||body.action!=="customer_create_individual"||typeof body.requestNumber!=="string"||!/^INS-\d{4}-\d{6}$/.test(body.requestNumber))return out("INPUT_HOLD",400);
  try{
   const actor=await authenticate(token);if(!uuid(actor)||await isAdmin(actor)!==true)return out("DENIED",403);
   const a=await readScope(body.requestNumber,actor);
   if(a?.scopeReady!==true||a.requestNumber!==body.requestNumber||![a.request?.id,a.request?.customer_id,a.visit?.id].every(uuid))return out("CUSTOMER_SCOPE_HOLD");
   if(a.linkedId!==null)return out("CUSTOMER_ALREADY_LINKED",200,{status:"LINKED",remoteWrites:0});
   const ref=await readStableCustomerCoverage(readCustomers,digest),coverage=ref.coverage,review=reviewCustomerIdentity(a.customer,null,coverage);
   if(review.searchComplete!==true||await isAdmin(actor)!==true)return out("CUSTOMER_REFERENCE_HOLD");
   const b=await readScope(body.requestNumber,actor);if(JSON.stringify(a)!==JSON.stringify(b))return out("CUSTOMER_SCOPE_CHANGED");
   const args={p_actor:actor,p_request_number:body.requestNumber,p_request:a.request.id,p_visit:a.visit.id,p_crm:a.request.customer_id,p_coverage_sha256:ref.sha,p_count:ref.count};
   if(review.reason==="EXISTING_LINK_REVIEW_READY"){
    const remote=selectExactExistingCustomer(a.customer,coverage);if(!remote)return out("CUSTOMER_DUPLICATE_HOLD");
    const contact=buildCustomerContactFields(a.customer),detail=await readIndividual(remote.id,Object.keys(contact));if(!detail||String(detail.id)!==String(remote.id)||!verifyCustomerContactFields(detail,contact))return out("CUSTOMER_TYPE_HOLD");
    const recovered=await step({...args,p_action:"recover",p_remote:{...remote,...detail}});
    if(recovered?.state!=="linked"||recovered.postAllowed!==false||recovered.dispatchAllowed!==false)return out("CUSTOMER_EXISTING_MATCH_REVIEW");
   const saved=await readScope(body.requestNumber,actor);if(String(saved?.linkedId)!==String(remote.id)||saved?.request?.customer_id!==a.request.customer_id)return out("CUSTOMER_LINK_READBACK_HOLD",200,{status:"RECOVERY_REQUIRED",remoteWrites:0});
    return out("CUSTOMER_RECOVERED_LINKED",200,{status:"LINKED",remoteWrites:0});
   }
   if(recoveryOnly)return out("CUSTOMER_RECOVERY_MATCH_REQUIRED");
   if(review.reason!=="CUSTOMER_CREATION_REVIEW_READY"||review.verifiedCandidateCount!==0||review.phoneCandidateCount!==0||review.nameCandidateCount!==0)return out("CUSTOMER_DUPLICATE_HOLD");
   const primary=normalizeCustomerPhone(a.customer.phone)||normalizeCustomerPhone(a.customer.normalized_phone),secondary=normalizeCustomerPhone(a.customer.secondary_phone);
   const name=String(a.customer.customer_name??"").trim().replace(/\s+/gu," ");
   if(!primary||!name||name.length>200)return out("CUSTOMER_IDENTITY_HOLD");
   let contact;try{contact=buildCustomerContactFields(a.customer)}catch{return out("CUSTOMER_CONTACT_OR_TYPE_HOLD")}
   const claim=await step({...args,p_action:"claim",p_remote:null});
   if(claim?.state!=="create_unknown"||claim.replay!==false||claim.postAllowed!==true||claim.dispatchAllowed!==false||!uuid(claim.operationId))return out("CUSTOMER_CLAIM_HOLD");
   claimed=true;
   if(await isAdmin(actor)!==true||JSON.stringify(a)!==JSON.stringify(await readScope(body.requestNumber,actor)))return out("CUSTOMER_CREATE_UNKNOWN_RECOVERY_ONLY",200,{status:"RECOVERY_REQUIRED",remoteWrites:0});
   // Once this durable claim exists, there is no repeat POST even on timeout or HTTP error.
   let remoteId=null;attempted=true;
   try{remoteId=await sendOnce({Client:{business_name:name,phone2:"+"+primary,...(secondary&&secondary!==primary?{phone1:"+"+secondary}:{}),country_code:"SA",default_currency_code:"SAR",bn1:"",bn2:"",...contact}});}catch{}
   const afterRef=await readStableCustomerCoverage(readCustomers,digest),after=afterRef.coverage;
   const remote=selectExactExistingCustomer(a.customer,after);
   if(!remote||coverage.rows.some(x=>String(x.id)===String(remote.id))||(remoteId!==null&&String(remoteId)!==String(remote.id)))return out("CUSTOMER_CREATE_UNKNOWN_RECOVERY_ONLY",200,{status:"RECOVERY_REQUIRED",remoteWrites:1});
   if(await isAdmin(actor)!==true)return out("CUSTOMER_CREATE_UNKNOWN_RECOVERY_ONLY",200,{status:"RECOVERY_REQUIRED",remoteWrites:1});
   const detail=await readIndividual(remote.id,Object.keys(contact));if(!detail||String(detail.id)!==String(remote.id)||!verifyCustomerContactFields(detail,contact))return out("CUSTOMER_CREATED_DETAIL_REVIEW",200,{status:"RECOVERY_REQUIRED",remoteWrites:1});
   const final=await step({...args,p_coverage_sha256:afterRef.sha,p_count:afterRef.count,p_action:remoteId===null?"recover":"finish",p_remote:{...remote,...detail}});
   if(final?.state!=="linked"||final.postAllowed!==false||final.dispatchAllowed!==false)return out("CUSTOMER_CREATE_UNKNOWN_RECOVERY_ONLY",200,{status:"RECOVERY_REQUIRED",remoteWrites:1});
   const saved=await readScope(body.requestNumber,actor);if(String(saved?.linkedId)!==String(remote.id)||saved?.request?.customer_id!==a.request.customer_id)return out("CUSTOMER_LINK_READBACK_HOLD",200,{status:"RECOVERY_REQUIRED",remoteWrites:1});
   return out("CUSTOMER_CREATED_LINKED",200,{status:"LINKED",remoteWrites:1});
  }catch{return out(claimed||attempted?"CUSTOMER_CREATE_UNKNOWN_RECOVERY_ONLY":"CUSTOMER_REFERENCE_OR_CREATE_HOLD",200,{status:claimed||attempted?"RECOVERY_REQUIRED":"HOLD",remoteWrites:attempted?1:0});}
 };
}
export function createCustomerPost({getToken,readJson,fetcher=fetch,timeoutSignal=ms=>AbortSignal.timeout(ms)}){
 let used=false;
 return async body=>{
  if(used)throw Error("CUSTOMER_POST_REPLAY_HOLD");used=true;
  const t=await getToken();if(t?.ok!==true||typeof t.token!=="string"||!t.token||/\s/.test(t.token))throw Error("CUSTOMER_OAUTH_HOLD");
  const r=await fetcher("https://petatoecare.daftra.com/api2/clients.json?request_branch_id=1&verify_phone2=1",{method:"POST",headers:{Accept:"application/json","Content-Type":"application/json",Authorization:"Bearer "+t.token},body:JSON.stringify(body),redirect:"error",cache:"no-store",signal:timeoutSignal(12000)});
  if(r.status!==202||!r.headers.get("content-type")?.toLowerCase().includes("application/json")){await r.body?.cancel();throw Error("CUSTOMER_POST_UNKNOWN");}
  const x=await readJson(r,262144);
  if(x?.result!=="successful"||Number(x.code)!==202||!/^[1-9]\d{0,14}$/.test(String(x.id)))throw Error("CUSTOMER_POST_UNKNOWN");
  return String(x.id);
 };
}

// Exact individual readback: full Client detail, as used for linked-customer updates.
export function createIndividualTypeReader({getToken,readJson,fetcher=fetch,timeoutSignal=ms=>AbortSignal.timeout(ms),makeURL=path=>new URL(path)}){
 return async (value,contactFields=[])=>{
  if(!Array.isArray(contactFields)||contactFields.some(k=>!["address1","city","email"].includes(k))||new Set(contactFields).size!==contactFields.length)return null;
  const id=String(value);if(!/^[1-9]\d{0,14}$/.test(id))return null;
  const t=await getToken();if(t?.ok!==true||typeof t.token!=="string"||!t.token||/\s/.test(t.token))return null;
  const u=makeURL("https://petatoecare.daftra.com/api2/clients/"+id+".json");
  u.searchParams.set("request_branch_id","1");
  const r=await fetcher(u.href,{method:"GET",headers:{Accept:"application/json",Authorization:"Bearer "+t.token},redirect:"error",cache:"no-store",signal:timeoutSignal(12000)});
  if(r.status!==200||!r.headers.get("content-type")?.toLowerCase().includes("application/json")){await r.body?.cancel();return null;}
  const b=await readJson(r,1048576),x=b?.data?.Client;
  const fields=["id","branch_id","suspend","type","bn1","bn2",...contactFields];
  if(!b||b.success===false||b.result==="failed"||Number(b.code)>=400||!x||typeof x!=="object"||Array.isArray(x)||!fields.every(k=>Object.hasOwn(x,k))||String(x.id)!==id||String(x.branch_id)!=="1"||String(x.suspend)!=="0"||String(x.type)!=="2"||![null,""].includes(x.bn1)||![null,""].includes(x.bn2)||contactFields.some(k=>x[k]!==null&&typeof x[k]!=="string"))return null;
  return Object.fromEntries(fields.map(k=>[k,x[k]]));
 };
}
