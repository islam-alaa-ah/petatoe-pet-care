// P09.31: linked-customer update planning. Whole Client readback contract,
// confirmed against the account's 63-field GET shape. No partial PUT.
import {buildCustomerContactFields,explicitCustomerDistrict,exactDistrictKey,isJeddahCity} from "./customer-create-individual.mjs";
import {normalizeCustomerPhone,normalizeCustomerContactText} from "./appointment-preflight.mjs";
const fields="CustomModel active_secondary_address address1 address2 birth_date bn1 bn1_label bn2 bn2_label branch_id building_no business_name category category_id city client_number country_code created credit_limit credit_period default_currency_code email extra_details first_name follow_up_status gender group_price_id id identifier_type is_government_entity is_offline language_code last_ip last_login last_name link map_location modified national_id notes original_site_id phone1 phone2 photo postal_code secondary_address1 secondary_address2 secondary_building_no secondary_city secondary_country_code secondary_follow_up_status secondary_name secondary_postal_code secondary_short_address secondary_state short_address site_id staff_id starting_balance state suspend timezone type".split(" ").sort();
const norm=normalizeCustomerContactText;
// A standalone Arabic district prefix is a display-only difference, not a change of address.
const sameContact=(k,a,b,localDistrict)=>{
 const x=norm(a),y=norm(b);
 if(k==="email")return x.toLowerCase()===y.toLowerCase();
 if(k==="address1"){
  const district=v=>v.replace(/^حي\s+/u,"");
  if(x===y||Boolean(x&&y&&district(x)&&district(x)===district(y)))return true;
  // Alif/hamza spelling equivalence is limited to the exact known district.
  // Never apply it to street names, building numbers or the entire address.
  const districtKey=v=>district(norm(v)).replace(/[أإآٱ]/gu,"ا");
  const known=districtKey(localDistrict);
  return Boolean(known&&districtKey(x)===known&&districtKey(y)===known);
 }
 return x===y;
};
const canonical=x=>JSON.stringify(x, function(k,v){if(v&&typeof v==="object"&&!Array.isArray(v))return Object.fromEntries(Object.keys(v).sort().map(a=>[a,v[a]]));return v});
const validClient=(client,id)=>client&&typeof client==="object"&&!Array.isArray(client)&&Object.keys(client).sort().join("|")===fields.join("|")&&String(client.id)===String(id)&&String(client.branch_id)==="1"&&String(client.type)==="2"&&String(client.suspend)==="0"&&client.country_code==="SA"&&client.default_currency_code==="SAR"&&![client.bn1,client.bn2].some(v=>norm(v))&&norm(client.business_name)&&client.CustomModel&&typeof client.CustomModel==="object"&&!Array.isArray(client.CustomModel);
export function planLinkedCustomerUpdate({client,local,linkedId}){
 if(!validClient(client,linkedId))return {status:"HOLD",reason:"CUSTOMER_FULL_READ_OR_TYPE_HOLD"};
 const primary=normalizeCustomerPhone(local?.phone)||normalizeCustomerPhone(local?.normalized_phone);
 if(!primary||![client.phone1,client.phone2].map(x=>normalizeCustomerPhone(x)).includes(primary)||![norm(client.business_name).toLowerCase(),norm([client.first_name,client.last_name].filter(Boolean).join(" ")).toLowerCase()].includes(norm(local?.customer_name).toLowerCase()))return {status:"HOLD",reason:"CUSTOMER_IDENTITY_HOLD"};
 let contact;try{contact=buildCustomerContactFields(local)}catch{return {status:"HOLD",reason:"CUSTOMER_CONTACT_HOLD"}}
 const changes={},district=explicitCustomerDistrict(local,contact.address1);
 const addressHold=()=>({status:"HOLD",reason:"CUSTOMER_NATIONAL_ADDRESS_REVIEW"});
 const postal=norm(client.postal_code).replace(/[٠-٩]/g,c=>String(c.charCodeAt(0)-1632)).replace(/[۰-۹]/g,c=>String(c.charCodeAt(0)-1776));
 const numbered=[client.building_no,client.short_address,client.address2].some(x=>norm(x));
 const badPostal=Boolean(postal&&!/^\d{5}$/.test(postal));
 if(badPostal){
  // Exact, narrow repair: both remote location fields equal the verified
  // district; city name was misplaced in postal_code; no national numbers.
  if(!district||numbered||!isJeddahCity(postal)||contact.city&&!isJeddahCity(contact.city)||exactDistrictKey(client.city)!==district||exactDistrictKey(client.address1)!==district)return addressHold();
  changes.city="جدة";changes.postal_code="";
  if(norm(client.address1)!==norm(contact.address1))changes.address1=contact.address1;
 }
 // A district still in city with a real postal code cannot be silently accepted.
 if(!badPostal&&district&&exactDistrictKey(client.city)===district&&(postal||numbered||!contact.city))return addressHold();
 let preserveDetail=false;
 if(!badPostal&&district&&norm(client.address1)&&exactDistrictKey(client.address1)!==district){
  // A district-only local value must not replace an existing detailed
  // address. Match complete district words, not arbitrary substrings.
  const words=v=>norm(v).replace(/[أإآٱ]/gu,"ا").toLowerCase().replace(/[^\p{L}\p{N}]+/gu," ").trim();
  if(/[\/|]/u.test(norm(client.address1))||!(" "+words(client.address1)+" ").includes(" "+words(district)+" "))return addressHold();
  preserveDetail=true;
 }
 for(const [k,v] of Object.entries(contact)){
  if(badPostal&&(k==="city"||k==="address1"))continue;
  if(k==="city"&&isJeddahCity(client[k])&&isJeddahCity(v))continue;
  if(k==="address1"&&district&&(preserveDetail||exactDistrictKey(client[k])===district))continue;
  if(sameContact(k,client[k],v,local?.district))continue;
  // Never pair a different street/city with an existing national-address number.
  if((k==="address1"||k==="city")&&(numbered||postal||preserveDetail))return addressHold();
  changes[k]=v;
 }
 if(!Object.keys(changes).length)return {status:"UNCHANGED",changedFields:[]};
 const full=JSON.parse(JSON.stringify(client));
 for(const [k,v] of Object.entries(changes))full[k]=v;
 return {status:"READY",changedFields:Object.keys(changes).sort(),body:{Client:full}};
}
export function sameLinkedClient(a,b){return canonical(a)===canonical(b)}
// Daftra's full Client PUT can serialize previously null optional fields as
// empty strings, zero dates or an empty JSON object. Only these measured,
// one-way empty representations are equivalent in the POST-write readback.
// Never use this for pre-write concurrency/identity checks or meaningful data.
const emptyReadback=Object.freeze({
 notes:"",last_login:"0000-00-00 00:00:00",last_ip:"",photo:"",
 birth_date:"0000-00-00",map_location:"",national_id:"",link:"",extra_details:"{}",category:"",secondary_name:"",bn1:""
});
function sameUnchangedField(k,before,after){
 return canonical(before)===canonical(after)||
  (Object.prototype.hasOwnProperty.call(emptyReadback,k)&&before===null&&after===emptyReadback[k]);
}
export function verifyLinkedCustomerUpdate(before,after,plan){
 if(plan?.status!=="READY"||!validClient(before,before?.id)||!validClient(after,before.id))return false;
 const expected=plan.body?.Client,changes=new Set(plan.changedFields);
 if(!expected||!changes.size||[...changes].some(k=>!["address1","city","email","postal_code"].includes(k)))return false;
 if(changes.has("postal_code")){
  const district=exactDistrictKey(expected.address1);
  if(!changes.has("city")||!isJeddahCity(before.postal_code)||norm(expected.postal_code)!==""||!isJeddahCity(expected.city)||!district||exactDistrictKey(before.city)!==district||exactDistrictKey(before.address1)!==district||[before.building_no,before.short_address,before.address2].some(v=>norm(v)))return false;
 }
 // Only the intended contact fields and server modification timestamp may differ.
 for(const k of fields){
  if(k==="modified")continue;
  if(changes.has(k)){if(k==="email"?norm(after[k]).toLowerCase()!==norm(expected[k]).toLowerCase():norm(after[k])!==norm(expected[k]))return false}
  else if(!sameUnchangedField(k,before[k],after[k]))return false;
 }
 return true;
}

export function createLinkedCustomerUpdateHandler({authenticate,isAdmin,readScope,readMode,readCustomers,readClient,putClientOnce,reviewIdentity}){
 const out=(status,reason,extra={})=>{
  // Fixed reason codes only; no customer data or upstream payload.
  if(status!=="VERIFIED")console.warn("P0931_LINKED_CUSTOMER_UPDATE",status,reason,extra.remoteWrites===1?"WRITE_ATTEMPTED":"NO_WRITE");
  return {http:200,data:{buildTag:"P0931_LINKED_CUSTOMER_UPDATE",status,reason,dispatchAllowed:false,financialApproved:false,...extra}};
 };
 const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
 const modeOK=(m,b)=>m?.code==="P0931_CONFIRMATION_MODE"&&m.selected_mode==="controlled"&&m.controlled_enabled===true&&m.dispatchAllowed===false&&m.revision===b.revision&&m.controlled_generation===b.generation;
 return async(body,token)=>{
  let attempted=false;
  try{
   if(typeof token!=="string"||!/^Bearer [^\s]+$/.test(token)||!body||Object.keys(body).sort().join(",")!=="action,generation,requestNumber,revision"||body.action!=="customer_update_linked"||!/^INS-\d{4}-\d{6}$/.test(body.requestNumber)||![body.revision,body.generation].every(x=>Number.isSafeInteger(x)&&x>=0))return out("HOLD","INPUT_HOLD",{remoteWrites:0});
   const actor=await authenticate(token);if(!uuid(actor)||await isAdmin(actor)!==true)return out("HOLD","DENIED",{remoteWrites:0});
   const a=await readScope(body.requestNumber,actor);
   if(a?.scopeReady!==true||a.requestNumber!==body.requestNumber||!uuid(a.request?.id)||!uuid(a.request?.customer_id)||!uuid(a.visit?.id)||!/^[1-9]\d{0,14}$/.test(String(a.linkedId)))return out("HOLD","CUSTOMER_SCOPE_HOLD",{remoteWrites:0});
   if(!modeOK(await readMode(token,a.request.id),body))return out("HOLD","MODE_CHANGED",{remoteWrites:0});
   const coverage=await readCustomers(),identity=reviewIdentity(a.customer,a.linkedId,coverage,a.duplicateApproval);
   if(identity?.reason!=="LINK_IDENTITY_MATCH"||identity.searchComplete!==true)return out("HOLD","CUSTOMER_IDENTITY_HOLD",{remoteWrites:0});
   const before=await readClient(a.linkedId),plan=planLinkedCustomerUpdate({client:before,local:a.customer,linkedId:a.linkedId});
   if(plan.status==="HOLD")return out("HOLD",plan.reason,{remoteWrites:0});
   const b=await readScope(body.requestNumber,actor);
   if(!sameLinkedClient(a,b)||await isAdmin(actor)!==true||!modeOK(await readMode(token,a.request.id),body))return out("HOLD","CUSTOMER_SCOPE_CHANGED",{remoteWrites:0});
   if(!sameLinkedClient(before,await readClient(a.linkedId)))return out("HOLD","CUSTOMER_REMOTE_CHANGED",{remoteWrites:0});
   if(plan.status==="UNCHANGED")return out("VERIFIED","CUSTOMER_UNCHANGED",{remoteWrites:0,changedFields:[]});
   // PUT is permitted only after two equal complete reads and a fresh scoped mode check.
   // Never automatically retry a failed or ambiguous PUT; compare the resulting record instead.
   if(await isAdmin(actor)!==true||!sameLinkedClient(a,await readScope(body.requestNumber,actor))||!modeOK(await readMode(token,a.request.id),body))return out("HOLD","CUSTOMER_SCOPE_CHANGED",{remoteWrites:0});
   if(a.duplicateApproval){const fresh=reviewIdentity(a.customer,a.linkedId,await readCustomers(),a.duplicateApproval);if(fresh?.reason!=="LINK_IDENTITY_MATCH"||fresh.searchComplete!==true||!sameLinkedClient(a,await readScope(body.requestNumber,actor))||await isAdmin(actor)!==true||!modeOK(await readMode(token,a.request.id),body))return out("HOLD","CUSTOMER_IDENTITY_HOLD",{remoteWrites:0});}
   attempted=true;try{await putClientOnce(a.linkedId,plan.body)}catch{}
   const after=await readClient(a.linkedId);
   if(!verifyLinkedCustomerUpdate(before,after,plan))return out("RECOVERY_REQUIRED","CUSTOMER_UPDATE_RESULT_UNCONFIRMED",{remoteWrites:1});
   return out("VERIFIED","CUSTOMER_UPDATED",{remoteWrites:1,changedFields:plan.changedFields});
  }catch{return out(attempted?"RECOVERY_REQUIRED":"HOLD",attempted?"CUSTOMER_UPDATE_RESULT_UNCONFIRMED":"CUSTOMER_UPDATE_READ_HOLD",{remoteWrites:attempted?1:0})}
 };
}
export function createLinkedCustomerTransport({getToken,readJson,fetcher=fetch,timeoutSignal=ms=>AbortSignal.timeout(ms)}){
 let used=false;
 async function request(id,body){
  if(!/^[1-9]\d{0,14}$/.test(String(id)))throw Error("CUSTOMER_ID_HOLD");
  const t=await getToken();if(t?.ok!==true||typeof t.token!=="string"||!t.token||/\s/.test(t.token))throw Error("CUSTOMER_OAUTH_HOLD");
  // Offline individual records without an email use Daftra's documented
  // skip_email query flag only when preserving the existing email/phones.
  // Identity and phone matching are already independently checked upstream.
  const offlineNoEmail=body!==undefined&&String(body.Client?.is_offline)==="1"&&!norm(body.Client?.email)&&[body.Client?.phone1,body.Client?.phone2].some(v=>Boolean(normalizeCustomerPhone(v)));
  const r=await fetcher("https://petatoecare.daftra.com/api2/clients/"+id+".json?request_branch_id=1"+(offlineNoEmail?"&skip_email=1":""),{method:body===undefined?"GET":"PUT",headers:{Accept:"application/json",Authorization:"Bearer "+t.token,...(body===undefined?{}:{"Content-Type":"application/json"})},...(body===undefined?{}:{body:JSON.stringify(body)}),redirect:"error",cache:"no-store",signal:timeoutSignal(12000)});
  if(!r.ok||!r.headers.get("content-type")?.toLowerCase().includes("application/json")){await r.body?.cancel();throw Error("CUSTOMER_HTTP_HOLD")}
  return readJson(r,1048576);
 }
 return {readClient:async id=>{
  const r=await request(id);if(r?.result==="failed"||Number(r?.code)>=400||!validClient(r?.data?.Client,id))throw Error("CUSTOMER_FULL_READ_HOLD");return r.data.Client;
 },putClientOnce:async(id,body)=>{
  if(used||!validClient(body?.Client,id))throw Error("CUSTOMER_PUT_HOLD");used=true;return request(id,body);
 }};
}
