import {buildAccountRefundCandidate} from '../supabase/functions/daftra-execution/p10-account-refund-evidence.mjs';
import {observeAccountRefundRecovery} from '../supabase/functions/daftra-execution/p10-account-refund-recovery.mjs';
import {createAccountRefundReviewHandler} from '../supabase/functions/daftra-execution/p10-account-refund-review.mjs';
import {createPaidServiceTransport} from '../supabase/functions/daftra-execution/production-transport.mjs';
async function integration({buildAccountRefundCandidate:build,observeAccountRefundRecovery:recover,createAccountRefundReviewHandler:handler,createPaidServiceTransport:transport}){
 let assertions=0;const eq=(x,y)=>{assertions++;if(x!==y)throw Error("check "+assertions+": "+x+" !== "+y)};
 const contractId="11111111-1111-4111-8111-111111111111",actor="22222222-2222-4222-8222-222222222222",operationId="33333333-3333-4333-8333-333333333333";
 const scope={contractId,state:"review_hold",operationId,contractNumber:"CTR/FIXTURE",clientId:123,treasuryId:2,branchId:1,currency:"SAR",date:"2026-12-21",amount:"100.00"};
 const account=(entity,id,accountId,category)=>({id:accountId,entity_type:entity,entity_id:id,type:1,branch_id:1,is_hidden:0,journal_cat_id:category});
 const ac=account("client",123,901,31),at=account("treasury",2,902,36),group=x=>({reason:"ACCOUNT_NATIVE_MATCH",rows:[x]});
 const c=build(scope,group(ac),group(at));eq(c.state,"candidate");
 const e={id:77,branch_id:1,currency_code:"SAR",status:"issued",is_income:0,date:scope.date,note:c.plan.note,journal_account_id:901,treasury_id:2,client_id:null,supplier_id:null,source_id:null,source_type:null,recurring_expense_id:0,accounts_data:"[]",amount:"100.00",total:"0",tax1_id:null,tax2_id:null,tax1_amount:null,tax2_amount:null,tax1_value:null,tax2_value:null};
 const row=(id,subkey,journal_account_id,debit,credit)=>({id,subkey,journal_account_id,debit,credit,currency_debit:debit,currency_credit:credit,journal_id:88,currency_code:"SAR",currency_rate:"1",tax_id:null,tax_debit:null,tax_credit:null});
 const j={id:88,entity_type:"expense",entity_id:77,branch_id:1,date:scope.date,currency_code:"SAR",draft:0,is_automatic:1,currency_rate:"1",total_debit:"100",total_credit:"100",currency_debit:"100",currency_credit:"100",JournalTransaction:[row(1,"treasury",902,"0","100"),row(2,"account",901,"100","0")]};
 function url(path,origin){const q=new Map();return {origin,searchParams:{set:(k,v)=>q.set(k,String(v)),append:(k,v)=>q.set(k,String(v))},get href(){return {path,params:Object.fromEntries(q),origin}}}}
 const wrap=(data,pagination)=>({result:"successful",code:200,data,...(pagination?{pagination}:{})});
 const page=(list,key,n)=>{const size=100,total=list.length,pages=Math.ceil(total/size)||1;return wrap(list.slice((n-1)*size,n*size).map(x=>({[key]:x})),{total_results:total,page:n,page_count:pages,prev:n===1?null:"prev",next:n===pages?null:"next"})};
 const fillers=Array.from({length:100},(_,i)=>({id:1000+i,branch_id:1,note:i%2?null:"ordinary expense"}));
 const request={action:"contract_account_refund_audit",contractId};
 async function run(mode="ok",s=scope){
  const calls=[];let scans=0,scopeReads=0,saves=0;
  const fetcher=async(u,opts)=>{
   calls.push(u.path);eq(opts.method,"GET");eq(u.params.request_branch_id,"1");eq(opts.headers.Authorization,"Bearer fixture");
   let payload;
   if(u.path.startsWith("/v2/api/entity/journal_account")){const x=u.params["filter[entity_type][equal]"]==="client"?ac:at;payload={data:[x],pagination:{current_page:1,last_page:1,per_page:20,total:1,from:1,to:1}}}
   else if(u.path==="/api2/expenses"){const n=Number(u.params.page);eq(u.params.sort,"id");eq(u.params.direction,"asc");if(n===1)scans++;
    let list=mode==="missing"?fillers:mode==="duplicate"?[...fillers,e,{...e,id:79}]:[...fillers,e];if(mode==="wrong_branch")list=[...fillers,{...e,branch_id:2}];if(mode==="changed"&&scans===2)list=[...fillers,{...e,note:"changed"}];
    payload=page(list,"Expense",n);if(mode==="bad_pagination"&&n===2)payload.pagination.total_results+=1;
   }else if(u.path==="/api2/expenses/77.json"){payload=wrap({Expense:mode==="wrong_amount"?{...e,amount:"99.00"}:e})}
   else if(u.path==="/api2/journals.json"){eq(u.params.entity_type,"expense");eq(u.params.entity_id,"77");payload=page([mode==="wrong_journal"?{...j,entity_id:79}:j],"Journal",1)}
   else throw Error("unexpected route");
   return {status:200,headers:{get:()=>"application/json"},payload};
  };
  const t=()=>transport({apiKey:()=>{throw Error("unexpected key")},getToken:async()=>({ok:true,token:"fixture"}),readJson:async r=>r.payload,fetcher,makeURL:url,timeoutSignal:()=>null});
  const h=handler({authenticate:async()=>actor,scope:async()=>{scopeReads++;return mode==="scope_changed"&&scopeReads>1?{...s,amount:"101.00"}:s},transportFor:t,build,recover,persist:async(a,c,s,x,j)=>{saves++;eq(a,actor);eq(c,contractId);eq(s.operationId,operationId);eq(x,77);eq(j,88);if(mode==="save_failed")throw Error("DB");return {state:"observed",operationId,expenseId:x,journalId:j,dispatchAllowed:false,refundAllowed:false,financialPostingVerified:false}}});
  const r=(await h(request,"token")).data;
  for(const k of ["dispatchAllowed","retryAllowed","refundAllowed","financialPostingVerified"])eq(r[k],false);
  eq(r.writeAttempts,0);eq(r.availableCredit,null);eq(r.refundDue,null);
  return {r,calls,scans,scopeReads,saves};
 }
 let x=await run();eq(x.r.status,"document_observed");eq(x.r.observed,true);eq(x.scans,2);eq(x.scopeReads,2);eq(x.calls.length,10);eq(x.r.saved,true);eq(x.saves,1);
 for(const [mode,status] of [["missing","not_visible"],["duplicate","reference_conflict"],["wrong_branch","read_hold"],["bad_pagination","read_hold"],["wrong_amount","evidence_hold"],["wrong_journal","read_hold"],["changed","changed_or_incomplete"],["scope_changed","scope_changed"]]){x=await run(mode);eq(x.r.status,status);eq(x.r.observed,false);eq(x.saves,0)}
 x=await run("save_failed");eq(x.r.status,"observation_save_hold");eq(x.r.saved,false);eq(x.r.observed,true);eq(x.saves,1);
 x=await run("ok",{contractId,state:"not_registered"});eq(x.r.status,"not_registered");eq(x.calls.length,0);
 return assertions;
}
console.log('P10_ACCOUNT_REFUND_INTEGRATION_FIXTURE_PASS '+await integration({buildAccountRefundCandidate,observeAccountRefundRecovery,createAccountRefundReviewHandler,createPaidServiceTransport}));
