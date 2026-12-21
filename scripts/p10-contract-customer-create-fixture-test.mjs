import assert from 'node:assert/strict';
import {createContractCustomerCreateHandler} from '../supabase/functions/daftra-execution/p10-contract-customer-create.mjs';
const actor="11111111-1111-4111-8111-111111111111",receiptId="22222222-2222-4222-8222-222222222222",customerId="33333333-3333-4333-8333-333333333333",operationId="44444444-4444-4444-8444-444444444444";
const customer={id:customerId,customer_name:"Test Customer",phone:"0501234567",normalized_phone:"966501234567",secondary_phone:null,customer_type:null,customer_address:null,district:null,city:null,email:null};
const remote={id:77,branch_id:1,suspend:0,business_name:"Test Customer",first_name:null,last_name:null,phone1:null,phone2:"+966501234567"};
const other={...remote,id:66,business_name:"Other Customer",phone2:"+966502222222"};
const body={action:"contract_receipt_customer_create",receiptId};
const coverage=rows=>({readComplete:true,total:rows.length,rows});
function fixture({state="new",rows=[other],hold=false,postUnknown=false,remoteAfter=true,detailOK=true,recoverHold=false,changeScope=false,auth=actor}={}){
 let writes=0,claims=0,finishes=0,recovers=0,scopeCalls=0,currentState=state,linkedId=state==="linked"?77:null,visible=rows;
 const run=createContractCustomerCreateHandler({authenticate:async()=>auth,scope:async()=>({receiptId,customerId,customer,identityHash:(changeScope&&++scopeCalls>1?"d":"a").repeat(64),contactHash:"b".repeat(64),createState:currentState,operationId:currentState==="create_unknown"?operationId:null,linkedId,revision:6,mode:"manual"}),readCustomers:async()=>coverage(visible),digest:async()=>"c".repeat(64),step:async x=>{
 if(x.p_action==="claim"){claims++;if(hold)return {state:"held",postAllowed:false,reason:"P10_CUSTOMER_INDEPENDENT_REFERENCE_HOLD"};currentState="create_unknown";return {state:"create_unknown",operationId,postAllowed:true,dispatchAllowed:false};}
 if(x.p_action==="finish")finishes++;else if(x.p_action==="recover"){recovers++;if(recoverHold)return {state:"held",postAllowed:false,reason:"P10_CUSTOMER_RECOVERY_REFERENCE_HOLD"};}
 assert.equal(String(x.p_remote.id),"77");currentState="linked";linkedId=77;return {state:"linked",postAllowed:false,dispatchAllowed:false};
 },sendOnce:async payload=>{writes++;assert.equal(payload.Client.phone2,"+966501234567");if(remoteAfter)visible=[other,remote];if(postUnknown)throw Error("timeout");return "77"},readIndividual:async()=>detailOK?{id:77,type:2,bn1:null,bn2:null,branch_id:1,suspend:0}:null});
 return {run,counts:()=>({writes,claims,finishes,recovers})};
}
const cases=[
 [{}, "P10_CUSTOMER_CREATED_LINKED",1,1,1,0],
 [{hold:true},"P10_CUSTOMER_INDEPENDENT_REFERENCE_HOLD",0,1,0,0],
 [{rows:[other,remote]},"P10_CUSTOMER_USE_MATCH_OR_REVIEW",0,0,0,0],
 [{postUnknown:true,recoverHold:true},"P10_CUSTOMER_RECOVERY_REFERENCE_HOLD",1,1,0,1],
 [{postUnknown:true,remoteAfter:false},"P10_CUSTOMER_CREATE_RECOVERY_ONLY",1,1,0,0],
 [{state:"create_unknown",rows:[other,remote]},"P10_CUSTOMER_RECOVERED_LINKED",0,0,0,1],
 [{state:"create_unknown",rows:[other]},"P10_CUSTOMER_CREATE_RECOVERY_ONLY",0,0,0,0],
 [{state:"linked"},"P10_CUSTOMER_ALREADY_LINKED",0,0,0,0],
 [{state:"blocked"},"P10_CUSTOMER_EXISTING_OPERATION_HOLD",0,0,0,0],
 [{detailOK:false},"P10_CUSTOMER_CREATE_RECOVERY_ONLY",1,1,0,0],
 [{changeScope:true},"P10_CUSTOMER_SCOPE_OR_COVERAGE_CHANGED",0,0,0,0],
 [{auth:null},"P10_CUSTOMER_AUTH_HOLD",0,0,0,0]
];
for(const [opts,reason,writes,claims,finishes,recovers] of cases){const f=fixture(opts),r=await f.run(body,"Bearer fake");assert.equal(r.data.reason,reason);assert.equal(r.data.financialWrites,0);assert.equal(r.data.dispatchAllowed,false);const z=f.counts();assert.equal(z.writes,writes);assert.equal(z.claims,claims);assert.equal(z.finishes,finishes);assert.equal(z.recovers,recovers);}
console.log('P10_CONTRACT_CUSTOMER_CREATE_FIXTURE_PASS 12');
