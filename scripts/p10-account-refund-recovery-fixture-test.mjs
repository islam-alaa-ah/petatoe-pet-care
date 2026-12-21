import {recoverAccountRefund} from '../supabase/functions/daftra-execution/p10-account-refund-recovery.mjs';
async function fixture(recover){
 let checks=0;const eq=(a,b)=>{checks++;if(a!==b)throw Error("assertion "+checks+": "+a+" != "+b)};
 const op="11111111-1111-4111-8111-111111111111",note="رد رصيد حساب العميل — العقد رقم CTR-FIXTURE | PETATOE-P10-REFUND:"+op;
 const c={state:"candidate",dispatchAllowed:false,plan:{operationId:op,note,branchId:1,currency:"SAR"}};
 const e={id:77,note,branch_id:1,amount:"100.00"},j={id:88,entity_id:77};
 const reference={complete:true,rows:[e]},journal={complete:true,rows:[j]};
 let calls=[];const reader={readExpenseReferences:async(m,b)=>{calls.push("list");eq(m,"PETATOE-P10-REFUND:"+op);eq(b,1);return reference},readExpenseDetail:async(i,b)=>{calls.push("detail");eq(i,77);eq(b,1);return e},readExpenseJournals:async(i,b)=>{calls.push("journal");eq(i,77);eq(b,1);return journal}};
 const verify=(candidate,id,es,js)=>candidate===c&&id===77&&es[0].amount==="100.00"&&js.length===1&&js[0].id===88?{status:"document_journal_structure_match",expenseId:77,journalId:88,dispatchAllowed:false,financialPostingVerified:false}:{status:"conflict"};
 const run=async(r=reader,i=null,x=c)=>recover(x,i,r,verify);
 const safe=x=>{eq(x.dispatchAllowed,false);eq(x.retryAllowed,false);eq(x.refundAllowed,false);eq(x.financialPostingVerified,false);eq(x.writeAttempts,0)};
 let x=await run();eq(x.status,"observed_twice");eq(x.expenseId,77);eq(x.journalId,88);eq(calls.join(","),"list,detail,journal,list,detail,journal");safe(x);
 for(const [list,why] of [[{complete:false,rows:[e]},"coverage_hold"],[{complete:true,rows:[]},"not_visible"],[{complete:true,rows:[e,e]},"coverage_hold"],[{complete:true,rows:[{...e,note:"extra "+note}]},"reference_conflict"],[{complete:true,rows:[{...e,branch_id:2}]},"coverage_hold"],[{complete:true,rows:[e,{...e,id:78}]},"reference_conflict"]]){x=await run({...reader,readExpenseReferences:async()=>list});eq(x.status,why);safe(x)}
 x=await run(reader,78);eq(x.status,"reference_conflict");safe(x);
 x=await run({...reader,readExpenseDetail:async()=>({...e,note:"other"})});eq(x.status,"detail_hold");safe(x);
 x=await run({...reader,readExpenseJournals:async()=>({complete:false,rows:[j]})});eq(x.status,"journal_coverage_hold");safe(x);
 x=await run({...reader,readExpenseDetail:async()=>({...e,amount:"101"})});eq(x.status,"evidence_hold");safe(x);
 x=await run({...reader,readExpenseReferences:async()=>{throw Error("timeout")}});eq(x.status,"read_hold");safe(x);
 let n=0;x=await run({...reader,readExpenseDetail:async()=>({...e,modified:++n})});eq(x.status,"changed_or_incomplete");safe(x);
 x=await run(reader,null,{...c,dispatchAllowed:true});eq(x.status,"scope_hold");safe(x);
 return checks;
}
console.log('P10_REFUND_RECOVERY_FIXTURE_PASS '+await fixture(recoverAccountRefund));
