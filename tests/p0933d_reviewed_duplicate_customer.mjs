import assert from 'node:assert/strict';
import {reviewCustomerIdentity,canonicalCustomerCoverage} from '../supabase/functions/daftra-execution/appointment-preflight.mjs';
import {selectExactExistingCustomer,createExistingCustomerLink} from '../supabase/functions/daftra-execution/customer-match-link.mjs';
export function runDuplicateTests(review,canonical,select,assert){
 const local={customer_name:"Fixture Client",phone:"0500000000",normalized_phone:"966500000000",secondary_phone:null};
 const row=(id,extra={})=>({id:String(id),business_name:"Fixture Client",first_name:null,last_name:null,phone1:null,phone2:"0500000000",branch_id:"1",suspend:"0",...extra});
 const rows=[row(101),row(102),row(103,{business_name:"Other",phone2:"0500000001"})];
 const cov=rows=>({rows,total:rows.length,readComplete:true});
 const coverage=cov(rows);
 const approval={primaryId:"101",rows:canonical(cov(rows.slice(0,2))).rows};
 let count=0;const eq=(a,b)=>{assert.deepEqual(a,b);count++};
 eq(review(local,null,coverage).reason,"IDENTITY_OR_DUPLICATE_REVIEW");
 eq(review(local,null,coverage,approval).reason,"EXISTING_LINK_REVIEW_READY");
 eq(select(local,coverage,approval)?.id,"101");
 eq(review(local,"101",coverage,approval).reason,"LINK_IDENTITY_MATCH");
 eq(review(local,"102",coverage,approval).reason,"LINK_IDENTITY_HOLD");
 eq(select(local,coverage),null);
 for(const changed of [rows.concat(row(104)),[row(101),row(102,{suspend:"1"}),rows[2]],[row(101),row(102,{phone2:"0500000002"}),rows[2]],[row(101),row(102,{business_name:"Different"}),rows[2]],[row(101),row(102,{phone1:"0500000003"}),rows[2]],[row(101),row(102),row(103,{business_name:"Fixture Client",phone2:"0500000001"})]]){
  eq(review(local,null,cov(changed),approval).reason,"IDENTITY_OR_DUPLICATE_REVIEW");
  eq(select(local,cov(changed),approval),null);
 }
 eq(review(local,null,{...coverage,readComplete:false},approval).reason,"CUSTOMER_SEARCH_INCOMPLETE");
 eq(select(local,coverage,{...approval,primaryId:"103"}),null);
 eq(select(local,coverage,{...approval,rows:[]}),null);
 eq(review(local,null,coverage,{...approval,rows:[]}).reason,"IDENTITY_OR_DUPLICATE_REVIEW");
 eq(review(local,null,coverage,{...approval,rows:[...approval.rows].reverse()}).reason,"IDENTITY_OR_DUPLICATE_REVIEW");
 const single=cov([row(101),rows[2]]);
 eq(review(local,null,single).reason,"EXISTING_LINK_REVIEW_READY");
 eq(select(local,single)?.id,"101");
 eq(review(local,"101",single).reason,"LINK_IDENTITY_MATCH");
 eq(review(local,null,cov([rows[2]])).reason,"CUSTOMER_CREATION_REVIEW_READY");
 // Same display name is not a duplicate identity when the phone is unique.
 const sameName=cov([row(101),row(102,{phone2:"0500000002"})]);
 eq(review(local,null,sameName).reason,"EXISTING_LINK_REVIEW_READY");
 eq(select(local,sameName)?.id,"101");
 eq(review(local,"101",sameName).reason,"LINK_IDENTITY_MATCH");
 eq(select(local,cov([row(101),row(102,{business_name:"Different"} )])),null);
 eq(select(local,cov([row(101,{suspend:"1"}),row(102,{phone2:"0500000002"})])),null);
 eq(select(local,cov([row(101,{branch_id:"2"}),row(102,{phone2:"0500000002"})])),null);
 eq(select(local,{...sameName,readComplete:false}),null);
 eq(select({...local,secondary_phone:"0500000003"},sameName),null);
 eq(select(local,sameName,approval),null);

 return count;
}

export async function runDuplicateHandlerTests(createLink,canonical,assert){
 const id=n=> "00000000-0000-4000-8000-"+String(n).padStart(12,"0");
 const local={customer_name:"Fixture Client",phone:"0500000000"};
 const row=n=>({id:String(n),business_name:"Fixture Client",first_name:null,last_name:null,phone1:null,phone2:"0500000000",branch_id:"1",suspend:"0"});
 const rows=[row(101),row(102)];
 const coverage={readComplete:true,total:2,rows};
 const approval={primaryId:"101",rows:canonical(coverage).rows};
 let count=0;const eq=(a,b)=>{assert.deepEqual(a,b);count++};
 const run=async({approved=approval,allowed=true,failCommit=false,changed=false,extra=false}={})=>{
  let linked=null,calls=[],reads=0,recovered=0;
  const handler=createLink({
   authenticate:async()=>id(1),isAdmin:async()=>allowed,
   readScope:async()=>({scopeReady:true,requestNumber:"INS-2026-000001",request:{id:id(2),customer_id:id(3)},visit:{id:id(4)},customer:local,linkedId:linked,duplicateApproval:changed&&++reads>1?{status:"STALE"}:approved}),
   readCustomers:async()=>extra?{readComplete:true,total:3,rows:[...rows,row(103)]}:coverage,
   digest:async()=>"a".repeat(64),
   commit:async args=>{calls.push(args);if(failCommit)return {state:"hold"};linked=args.p_remote.id;return {state:"linked",remoteWrites:0,dispatchAllowed:false};},
   recoverOnly:async()=>{recovered++;return {data:{status:"HOLD"}}}
  });
  const result=await handler({action:"customer_match_link",requestNumber:"INS-2026-000001"},"Bearer fixture");
  return {result:result.data,calls,recovered};
 };
 let r=await run();eq(r.result.status,"LINKED");eq(r.result.remoteWrites,0);eq(r.calls.length,1);eq(r.calls[0].p_remote.id,"101");eq(r.calls[0].p_duplicate_approval,approval);
 r=await run({approved:null});eq(r.result.status,"HOLD");eq(r.calls.length,0);
 r=await run({allowed:false});eq(r.calls.length,0);eq(r.result.reason,"DENIED");
 r=await run({changed:true});eq(r.calls.length,0);eq(r.result.reason,"CUSTOMER_SCOPE_CHANGED");
 r=await run({extra:true});eq(r.calls.length,0);eq(r.result.status,"HOLD");
 r=await run({failCommit:true});eq(r.calls.length,1);eq(r.recovered,0);eq(r.result.status,"HOLD");
 return count;
}
console.log("REVIEWED_DUPLICATE_PASS",runDuplicateTests(reviewCustomerIdentity,canonicalCustomerCoverage,selectExactExistingCustomer,assert)+await runDuplicateHandlerTests(createExistingCustomerLink,canonicalCustomerCoverage,assert));
