import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {normalizeCustomerPhone,reviewCustomerIdentity} from '../supabase/functions/daftra-execution/appointment-preflight.mjs';
import {buildCustomerContactFields} from '../supabase/functions/daftra-execution/customer-create-individual.mjs';

for(const value of ['٥٠١٢٣٤٥٦٧','+٩٦٦ ٥٠ ١٢٣ ٤٥٦٧','\u200e050-123-4567','00966501234567']){
 assert.equal(normalizeCustomerPhone(value),'966501234567');
}
for(const value of ['+971501234567','05012345678','050.123.4567','0501234567 ext 1']){
 assert.equal(normalizeCustomerPhone(value),'');
}
const customer={customer_name:'عميل اختبار',phone:'0501234567'};
const candidate={id:'7',business_name:'عميل اختبار',first_name:null,last_name:null,phone1:null,phone2:'501234567',branch_id:'1',suspend:'0'};
assert.equal(reviewCustomerIdentity(customer,'7',{readComplete:true,total:1,rows:[candidate]}).reason,'LINK_IDENTITY_MATCH');
assert.equal(reviewCustomerIdentity(customer,'7',{readComplete:true,total:2,rows:[candidate,{...candidate,id:'8'}]}).reason,'LINK_IDENTITY_HOLD');
assert.deepEqual(buildCustomerContactFields({appointment_address:'https://maps.example/example',customer_address:'شارع التخصصي، حي ابحر',district:'أبحر',city:'\u200f جدة '}),{address1:'شارع التخصصي، حي ابحر',city:'جدة'});
assert.deepEqual(buildCustomerContactFields({district:'حي الروضة',city:'جدة'}),{address1:'حي الروضة',city:'جدة'});
assert.deepEqual(buildCustomerContactFields({customer_address:'شارع الروضتين',district:'الروضة'}),{address1:'شارع الروضتين — الروضة'});
assert.throws(()=>buildCustomerContactFields({email:'invoice@example'}));

const index=readFileSync(new URL('../supabase/functions/daftra-execution/index.js',import.meta.url),'utf8');
const scoped=index.slice(index.indexOf('async function readAppointmentPreflightScope'),index.indexOf('async function canManageInvoiceCustomer'));
const id=n=>`00000000-0000-4000-8000-${String(n).padStart(12,'0')}`;
const [request,customerId,masterArea,visitArea,cityId]=[1,2,3,4,5].map(id);
async function lookup({visit=null,master=masterArea,canonicalCity=true,denied=false,brokenCity=false,approval=null}={}){
 const calls=[];
 const read=new Function('config','call',`return (${scoped.trim()})`)(()=>({service:'fixture'}),async path=>{
  calls.push(path);
  if(path.includes('/rpc/daftra_p0933d_reviewed_duplicate_customer_read'))return approval;
  if(path.includes('/rpc/'))return denied?{scopeReady:false}:{scopeReady:true,request:{id:request,customer_id:customerId},visit:{id:id(7)},customer};
  if(path.includes('/installation_requests?'))return [{id:request,customer_id:customerId,neighborhood_id:visit}];
  if(path.includes('/customers?'))return [{id:customerId,neighborhood_id:master,address:'عنوان العميل',city:'مدينة البطاقة'}];
  if(path.includes('/installation_neighborhoods?'))return [{id:visit??master,name:visit?'حي الموعد':'حي العميل',city:'الاسم القديم',city_id:canonicalCity?cityId:null}];
  if(path.includes('/installation_cities?'))return brokenCity?[]:[{id:cityId,name:'جدة'}];
  throw Error(path);
 });
 return {read:()=>read('INS-2026-000001',id(6)),calls};
}
for(const [options,expected] of [[{},['جدة','حي العميل']],[{visit:visitArea},['جدة','حي الموعد']],[{canonicalCity:false},['الاسم القديم','حي العميل']],[{master:null},['مدينة البطاقة','']]]){
 const x=await lookup(options);const {customer:c}=await x.read();
 assert.deepEqual([c.city,c.district],expected);
}
const denied=await lookup({denied:true});
assert.equal((await denied.read()).scopeReady,false);
assert.equal(denied.calls.length,1);
await assert.rejects((await lookup({brokenCity:true})).read(),/P0931_ADDRESS_SCOPE_HOLD/);
const reviewed=await lookup({approval:{primaryId:'7',rows:[['7'],['8']]}});
assert.deepEqual((await reviewed.read()).duplicateApproval,{primaryId:'7',rows:[['7'],['8']]});
assert.equal(reviewed.calls.filter(p=>p.includes('reviewed_duplicate_customer_read')).length,1);
assert.equal(Object.hasOwn(await (await lookup()).read(),'duplicateApproval'),false);
console.log('P0933_CUSTOMER_CONTACT_SCOPE_PASS 24');
