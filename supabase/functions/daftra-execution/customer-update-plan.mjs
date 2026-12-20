// P09.31: linked-customer update planning. Whole Client readback contract,
// confirmed against the account's 63-field GET shape. No partial PUT.
import {buildCustomerContactFields} from "./customer-create-individual.mjs";
import {normalizeCustomerPhone} from "./appointment-preflight.mjs";
const fields="CustomModel active_secondary_address address1 address2 birth_date bn1 bn1_label bn2 bn2_label branch_id building_no business_name category category_id city client_number country_code created credit_limit credit_period default_currency_code email extra_details first_name follow_up_status gender group_price_id id identifier_type is_government_entity is_offline language_code last_ip last_login last_name link map_location modified national_id notes original_site_id phone1 phone2 photo postal_code secondary_address1 secondary_address2 secondary_building_no secondary_city secondary_country_code secondary_follow_up_status secondary_name secondary_postal_code secondary_short_address secondary_state short_address site_id staff_id starting_balance state suspend timezone type".split(" ").sort();
const norm=x=>typeof x==="string"?x.normalize("NFC").trim().replace(/\s+/gu," "):"";
const canonical=x=>JSON.stringify(x, function(k,v){if(v&&typeof v==="object"&&!Array.isArray(v))return Object.fromEntries(Object.keys(v).sort().map(a=>[a,v[a]]));return v});
const validClient=(client,id)=>client&&typeof client==="object"&&!Array.isArray(client)&&Object.keys(client).sort().join("|")===fields.join("|")&&String(client.id)===String(id)&&String(client.branch_id)==="1"&&String(client.type)==="2"&&String(client.suspend)==="0"&&client.country_code==="SA"&&client.default_currency_code==="SAR"&&![client.bn1,client.bn2].some(v=>norm(v))&&norm(client.business_name)&&client.CustomModel&&typeof client.CustomModel==="object"&&!Array.isArray(client.CustomModel);
export function planLinkedCustomerUpdate({client,local,linkedId}){
 if(!validClient(client,linkedId))return {status:"HOLD",reason:"CUSTOMER_FULL_READ_OR_TYPE_HOLD"};
 const primary=normalizeCustomerPhone(local?.phone)||normalizeCustomerPhone(local?.normalized_phone);
 if(!primary||![client.phone1,client.phone2].map(x=>normalizeCustomerPhone(x)).includes(primary)||![norm(client.business_name),norm([client.first_name,client.last_name].filter(Boolean).join(" "))].includes(norm(local?.customer_name)))return {status:"HOLD",reason:"CUSTOMER_IDENTITY_HOLD"};
 let contact;try{contact=buildCustomerContactFields(local)}catch{return {status:"HOLD",reason:"CUSTOMER_CONTACT_HOLD"}}
 const changes={};
 for(const [k,v] of Object.entries(contact)){
  if((k==="email"?norm(client[k]).toLowerCase():norm(client[k]))===(k==="email"?norm(v).toLowerCase():norm(v)))continue;
  // Never pair a different street/city with an existing national-address number.
  if((k==="address1"||k==="city")&&[client.building_no,client.short_address,client.address2,client.postal_code].some(x=>norm(x)))return {status:"HOLD",reason:"CUSTOMER_NATIONAL_ADDRESS_REVIEW"};
  changes[k]=v;
 }
 if(!Object.keys(changes).length)return {status:"UNCHANGED",changedFields:[]};
 const full=JSON.parse(JSON.stringify(client));
 for(const [k,v] of Object.entries(changes))full[k]=v;
 return {status:"READY",changedFields:Object.keys(changes).sort(),body:{Client:full}};
}
export function sameLinkedClient(a,b){return canonical(a)===canonical(b)}
export function verifyLinkedCustomerUpdate(before,after,plan){
 if(plan?.status!=="READY"||!validClient(before,before?.id)||!validClient(after,before.id))return false;
 const expected=plan.body?.Client,changes=new Set(plan.changedFields);
 if(!expected||!changes.size||[...changes].some(k=>!["address1","city","email"].includes(k)))return false;
 // Only the intended contact fields and server modification timestamp may differ.
 for(const k of fields){
  if(k==="modified")continue;
  if(changes.has(k)){if(k==="email"?norm(after[k]).toLowerCase()!==norm(expected[k]).toLowerCase():norm(after[k])!==norm(expected[k]))return false}
  else if(canonical(before[k])!==canonical(after[k]))return false;
 }
 return true;
}
