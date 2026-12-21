import {createAccountRefundReviewHandler} from '../supabase/functions/daftra-execution/p10-account-refund-review.mjs';
async function fixture(make){
 let checks=0;const eq=(a,b)=>{checks++;if(a!==b)throw Error("check "+checks+" "+a+" != "+b)};
 const contractId="11111111-1111-4111-8111-111111111111",actor="22222222-2222-4222-8222-222222222222",op="33333333-3333-4333-8333-333333333333",body={action:"contract_account_refund_audit",contractId};
 const snapshot={contractId,state:"review_hold",operationId:op,clientId:1,treasuryId:2};
 let remote=0;const transport={readAccountsByEntity:async()=>{remote++;return {}}},candidate={state:"candidate",dispatchAllowed:false};
 const evidence={status:"observed_twice",expenseId:77,journalId:88,dispatchAllowed:false,retryAllowed:false,refundAllowed:false,financialPostingVerified:false,writeAttempts:0};
 const deps={authenticate:async()=>actor,scope:async()=>snapshot,transportFor:()=>transport,build:()=>candidate,recover:async()=>evidence,persist:async(a,c,s,x,j)=>({state:"observed",operationId:s.operationId,expenseId:x,journalId:j,dispatchAllowed:false,refundAllowed:false,financialPostingVerified:false})};
 const run=async(o={},b=body)=>{const x=(await make({...deps,...o})(b,"token")).data;for(const k of ["dispatchAllowed","retryAllowed","refundAllowed","financialPostingVerified"])eq(x[k],false);eq(x.writeAttempts,0);eq(x.availableCredit,null);eq(x.refundDue,null);return x};
 const positive=await run();eq(positive.status,"document_observed");eq(positive.saved,true);eq(remote,2);remote=0;
 eq((await run({scope:async()=>({contractId,state:"not_registered"})})).status,"not_registered");eq(remote,0);
 eq((await run({authenticate:async()=>null})).status,"auth_hold");eq(remote,0);
 eq((await run({}, {...body,amount:1})).status,"input_hold");
 eq((await run({scope:async()=>({...snapshot,contractId:actor})})).status,"scope_hold");
 eq((await run({scope:async()=>({...snapshot,clientId:null})})).status,"scope_hold");
 eq((await run({build:()=>({state:"hold"})})).status,"candidate_hold");
 eq((await run({recover:async()=>({...evidence,dispatchAllowed:true})})).status,"evidence_hold");
 eq((await run({recover:async()=>({...evidence,status:"reference_conflict"})})).status,"reference_conflict");
 let n=0;eq((await run({scope:async()=>++n===1?snapshot:{...snapshot,amount:"1.00"}})).status,"scope_changed");
 eq((await run({recover:async()=>{throw Error("timeout")}})).status,"read_hold");
 const failed=await run({persist:async()=>{throw Error("DB")}});eq(failed.status,"observation_save_hold");eq(failed.saved,false);eq(failed.observed,true);
 eq((await run({persist:async()=>({state:"observed"})})).status,"observation_save_hold");
 eq((await run({recover:async()=>({...evidence,expenseId:null})})).status,"evidence_hold");
 eq((await run({scope:async()=>({...snapshot,observedExpenseId:79})})).status,"evidence_hold");
 let writes=0;const x=await run({recover:async()=>({...evidence,status:"not_visible"}),persist:async()=>{writes++}});eq(x.status,"not_visible");eq(writes,0);
 return checks;
}
console.log('P10_REFUND_REVIEW_FIXTURE_PASS '+await fixture(createAccountRefundReviewHandler));
