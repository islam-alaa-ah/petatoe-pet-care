import {createRefundReadAdapter} from '../supabase/functions/daftra-execution/p10-account-refund-read-adapter.mjs';
async function fixture(create){
 let checks=0;const eq=(a,b)=>{checks++;if(a!==b)throw Error("check "+checks+" "+a+" != "+b)};
 const op="PETATOE-P10-REFUND:11111111-1111-4111-8111-111111111111",e={id:77,branch_id:1,note:"refund "+op},other={id:78,branch_id:1,note:null},j={id:88,branch_id:1,entity_type:"expense",entity_id:77};
 const calls=[];
 const list=async(path,field,params,oauth,validate,max)=>{calls.push(path);eq(oauth,true);if(field==="Expense"){eq(path,"/api2/expenses");eq(JSON.stringify(params),"{}");eq(max,10);eq(validate(e),true);eq(validate(other),true);eq(validate({...e,branch_id:2}),false);return [e,other]}eq(path,"/api2/journals.json");eq(field,"Journal");eq(params.entity_type,"expense");eq(params.entity_id,"77");eq(max,1);eq(validate(j),true);eq(validate({...j,entity_id:78}),false);return [j]};
 const request=async(path,params,options)=>{calls.push(path);eq(path,"/api2/expenses/77.json");eq(options.oauth,true);eq(JSON.stringify(params),"{}");return {data:{Expense:e}}};
 const r=create({list,request});let x=await r.readExpenseReferences(op,1);eq(x.complete,true);eq(x.rows.length,1);eq(x.rows[0].id,77);
 eq((await r.readExpenseDetail(77,1)).id,77);x=await r.readExpenseJournals("77",1);eq(x.complete,true);eq(x.rows[0].id,88);
 eq(calls.length,3);eq(Object.keys(r).length,3);
 const reject=async(fn,why)=>{try{await fn();throw Error("expected error")}catch(err){eq(err.message,why)}};
 await reject(()=>r.readExpenseReferences(op,2),"P10_REFUND_BRANCH_HOLD");
 await reject(()=>r.readExpenseReferences("bad",1),"P10_REFUND_REFERENCE_HOLD");
 await reject(()=>r.readExpenseDetail("77/other",1),"P10_REFUND_ID_HOLD");
 await reject(()=>r.readExpenseJournals("0",1),"P10_REFUND_ID_HOLD");
 for(const rows of [[e,e],[{...e,branch_id:2}],[{...e,note:undefined}],Array.from({length:1001},(_,i)=>({...e,id:i+1})),null])await reject(()=>create({list:async()=>rows,request}).readExpenseReferences(op,1),"P10_REFUND_EXPENSE_COVERAGE_HOLD");
 await reject(()=>create({list,request:async()=>({data:{Expense:{...e,id:78}}})}).readExpenseDetail(77,1),"P10_REFUND_EXPENSE_DETAIL_HOLD");
 for(const rows of [[j,j],[{...j,entity_id:78}],[{...j,entity_type:"income"}],[{...j,branch_id:2}],null])await reject(()=>create({list:async()=>rows,request}).readExpenseJournals(77,1),"P10_REFUND_JOURNAL_COVERAGE_HOLD");
 x=await create({list:async()=>[other],request}).readExpenseReferences(op,1);eq(x.complete,true);eq(x.rows.length,0);
 await reject(()=>create({list:async()=>{throw Error("HTTP_HOLD")},request}).readExpenseReferences(op,1),"HTTP_HOLD");
 return checks;
}
console.log('P10_REFUND_READ_ADAPTER_FIXTURE_PASS '+await fixture(createRefundReadAdapter));
