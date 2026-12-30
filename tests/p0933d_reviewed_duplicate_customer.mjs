import assert from 'node:assert/strict';
import {reviewCustomerIdentity,canonicalCustomerCoverage} from '../supabase/functions/daftra-execution/appointment-preflight.mjs';
import {selectExactExistingCustomer} from '../supabase/functions/daftra-execution/customer-match-link.mjs';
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
 return count;
}
console.log("REVIEWED_DUPLICATE_PASS",runDuplicateTests(reviewCustomerIdentity,canonicalCustomerCoverage,selectExactExistingCustomer,assert));
