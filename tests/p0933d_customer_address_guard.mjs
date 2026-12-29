import assert from 'node:assert/strict';
import {planLinkedCustomerUpdate,verifyLinkedCustomerUpdate} from '../supabase/functions/daftra-execution/customer-update-plan.mjs';
import {buildCustomerContactFields} from '../supabase/functions/daftra-execution/customer-create-individual.mjs';
export function runAddressGuardTests(plan,verify,build,assert){
 const keys="CustomModel active_secondary_address address1 address2 birth_date bn1 bn1_label bn2 bn2_label branch_id building_no business_name category category_id city client_number country_code created credit_limit credit_period default_currency_code email extra_details first_name follow_up_status gender group_price_id id identifier_type is_government_entity is_offline language_code last_ip last_login last_name link map_location modified national_id notes original_site_id phone1 phone2 photo postal_code secondary_address1 secondary_address2 secondary_building_no secondary_city secondary_country_code secondary_follow_up_status secondary_name secondary_postal_code secondary_short_address secondary_state short_address site_id staff_id starting_balance state suspend timezone type".split(" ");
 const client={...Object.fromEntries(keys.map(k=>[k,""])),id:"123",branch_id:"1",type:"2",suspend:"0",country_code:"SA",default_currency_code:"SAR",business_name:"Fixture Client",phone2:"0500000000",is_offline:"1",CustomModel:{id:null},city:"Alrawda",address1:"الروضه",postal_code:"Jeddah"};
 const local={customer_name:"Fixture Client",phone:"0500000000",customer_address:"حي الروضة"};
 const p=(c=client,l=local)=>plan({client:c,local:l,linkedId:"123"});
 let count=0;const eq=(a,b)=>{assert.deepEqual(a,b);count++};
 const fix=p();eq(fix.status,"READY");eq(fix.changedFields,["address1","city","postal_code"]);
 eq([fix.body.Client.address1,fix.body.Client.city,fix.body.Client.postal_code],["حي الروضة","جدة",""]);
 eq(verify(client,fix.body.Client,fix),true);
 eq(verify(client,{...fix.body.Client,building_no:"1234"},fix),false);
 eq(p(fix.body.Client).status,"UNCHANGED");
 for(const field of ["building_no","short_address","address2"]){eq(p({...client,[field]:"1234"}).reason,"CUSTOMER_NATIONAL_ADDRESS_REVIEW")}
 eq(p({...client,postal_code:"23456"}).reason,"CUSTOMER_NATIONAL_ADDRESS_REVIEW");
 eq(p({...client,postal_code:"Riyadh"}).reason,"CUSTOMER_NATIONAL_ADDRESS_REVIEW");
 eq(p(client,{...local,city:"الرياض"}).reason,"CUSTOMER_NATIONAL_ADDRESS_REVIEW");
 eq(p({...client,city:"Other district"}).reason,"CUSTOMER_NATIONAL_ADDRESS_REVIEW");
 eq(p({...client,address1:"شارع 123 الروضة"}).reason,"CUSTOMER_NATIONAL_ADDRESS_REVIEW");
 const settled={...client,city:"جدة",postal_code:"",address1:"الروضه"};
 eq(p(settled).status,"UNCHANGED");
 // The full linked-card check must use the same case-normalized name rule
 // as the branch-wide identity scan; never accept a different name/phone.
 eq(p({...settled,business_name:"fixture CLIENT"}).status,"UNCHANGED");
 eq(p({...settled,business_name:"Other display",first_name:"FIXTURE",last_name:"client"}).status,"UNCHANGED");
 eq(p({...settled,business_name:"Fixture Other"}).reason,"CUSTOMER_IDENTITY_HOLD");
 eq(p({...settled,business_name:"fixture CLIENT",phone2:"0500000001"}).reason,"CUSTOMER_IDENTITY_HOLD");
 eq(plan({client:{...settled,business_name:"fixture CLIENT"},local,linkedId:"124"}).reason,"CUSTOMER_FULL_READ_OR_TYPE_HOLD");
 eq(p({...settled,business_name:"fixture CLIENT",branch_id:"2"}).reason,"CUSTOMER_FULL_READ_OR_TYPE_HOLD");
 eq(p({...settled,business_name:"fixture CLIENT",suspend:"1"}).reason,"CUSTOMER_FULL_READ_OR_TYPE_HOLD");
 eq(p({...settled,address1:"الروضة — شارع 20"}).status,"UNCHANGED");
 eq(p({...settled,address1:"الروضة / أبحر الشمالية"}).reason,"CUSTOMER_NATIONAL_ADDRESS_REVIEW");
 eq(p({...settled,address1:"شارع آخر 20"}).reason,"CUSTOMER_NATIONAL_ADDRESS_REVIEW");
 eq(p({...settled,address1:"",building_no:"1234"}).reason,"CUSTOMER_NATIONAL_ADDRESS_REVIEW");
 eq(p({...settled,address1:""}).status,"READY");
 eq(p({...settled,address1:"الروضة",postal_code:"23456",building_no:"1234"}).status,"UNCHANGED");
 assert.throws(()=>build({...local,city:"Alrawda"}),/CUSTOMER_CONTACT_HOLD/);count++;
 eq(build({...local,city:"جدة"}),{address1:"حي الروضة",city:"جدة"});
 eq(build(local),{address1:"حي الروضة"});
 eq(p({...client,phone2:"0500000001"}).reason,"CUSTOMER_IDENTITY_HOLD");
 eq(p({...client,type:"3"}).reason,"CUSTOMER_FULL_READ_OR_TYPE_HOLD");
 return count;
}
console.log('P0933D_CUSTOMER_ADDRESS_GUARD_PASS '+runAddressGuardTests(planLinkedCustomerUpdate,verifyLinkedCustomerUpdate,buildCustomerContactFields,assert));
