import assert from 'node:assert/strict';
import {createContractCustomerHandler} from '../supabase/functions/daftra-execution/p10-contract-customer.mjs';
const actor='11111111-1111-4111-8111-111111111111',receiptId='22222222-2222-4222-8222-222222222222',customerId='33333333-3333-4333-8333-333333333333';
const customer={id:customerId,customer_name:'Test Customer',phone:'0501234567',normalized_phone:'966501234567',secondary_phone:null};
const remote={id:77,branch_id:1,suspend:0,business_name:'Test Customer',first_name:null,last_name:null,phone1:null,phone2:'+966501234567'};
const body={action:'contract_receipt_customer_prepare',receiptId};
const coverage=rows=>({readComplete:true,total:rows.length,rows});
function fixture({linkedId=null,reads=[coverage([remote]),coverage([remote])],auth=actor,changeScope=false,commitOK=true}={}){
 let count=0,commits=0,scopes=0,link=linkedId;
 const run=createContractCustomerHandler({authenticate:async()=>auth,scope:async()=>({receiptId,customerId,customer,identityHash:(changeScope&&++scopes>1?'b':'a').repeat(64),linkedId:link}),readCustomers:async()=>reads[Math.min(count++,reads.length-1)],digest:async()=>'c'.repeat(64),commit:async args=>{commits++;assert.equal(args.p_remote.id,77);if(!commitOK)return {};link=77;return {state:'linked',remoteWrites:0,dispatchAllowed:false};}});
 return {run,counts:()=>({count,commits})};
}
for(const [options,reason,writes] of [[{},'P10_CUSTOMER_MATCH_LINKED',1],[{linkedId:77},'P10_CUSTOMER_LINK_VERIFIED',0],[{linkedId:88},'P10_CUSTOMER_LINK_IDENTITY_HOLD',0],[{reads:[coverage([])]},'P10_CUSTOMER_CREATION_REQUIRED',0],[{reads:[coverage([remote,{...remote,id:78}])]},'P10_CUSTOMER_DUPLICATE_REVIEW',0],[{reads:[coverage([remote]),coverage([])]},'P10_CUSTOMER_COVERAGE_CHANGED',0],[{changeScope:true},'P10_CUSTOMER_SCOPE_CHANGED',0],[{auth:null},'P10_CUSTOMER_AUTH_HOLD',0],[{commitOK:false},'P10_CUSTOMER_MATCH_HOLD',1]]){
 const f=fixture(options),r=await f.run(body,'Bearer fake');assert.equal(r.data.reason,reason);assert.equal(f.counts().commits,writes);assert.equal(r.data.remoteWrites,0);assert.equal(r.data.dispatchAllowed,false);
}
const f=fixture();assert.equal((await f.run({...body,amount:1},'Bearer fake')).data.reason,'P10_CUSTOMER_INPUT_HOLD');assert.equal(f.counts().commits,0);
console.log('P10_CONTRACT_CUSTOMER_FIXTURE_PASS 10');
