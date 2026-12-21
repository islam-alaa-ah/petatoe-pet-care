import assert from 'node:assert/strict';
import {createReceiptRuntimeHandler} from '../supabase/functions/daftra-execution/p10-receipt-runtime.mjs';
import {createPaidServiceTransport} from '../supabase/functions/daftra-execution/production-transport.mjs';
const actor='10000000-0000-4000-8000-000000000001',receiptId='70000000-0000-4000-8000-000000000001',claimToken='70000000-0000-4000-8000-000000000002';
const plan={branch_id:1,client_id:123,amount:'100.00',currency_code:'SAR',payment_method:'bank',treasury_id:2,status:1,date:'2026-11-30',transaction_id:'FIXTURE',notes:'دفعة على حساب العقد رقم CTR-FIXTURE | PETATOE-P10:'+receiptId};
function flow({ready=true,open=false,extra=false,fail=false,wrong=false,route=true,duplicate=false,known=[],creditPolicy='customer_pooled'}={}){
 let state='not_dispatched',posts=0,claims=0,rows=[],remoteId=null;
 const context=async()=>({receiptId,state,ready,plan,creditPolicy,claimToken:state==='not_dispatched'?null:claimToken,remoteId,known,reason:'P10_RECEIPT_PREFLIGHT_REQUIRED'});
 const db={rpc:async(name,args)=>{if(name.endsWith('_claim')){claims++;assert.deepEqual(args.p_plan,plan);if(state==='verified')return {data:{kind:'verified',claimToken,remoteId}};if(state==='sent_unknown')return {data:{kind:'unknown',claimToken}};state='sent_unknown';return {data:{kind:'fresh',claimToken}}}assert.equal(name,'p10_receipt_dispatch_verify');assert.equal(args.p_token,claimToken);assert.deepEqual(args.p_observed,{...plan,id:77,invoice_id:null});state='verified';remoteId=77;return {data:{state,remoteId}}}};
 const transport=createPaidServiceTransport({apiKey:()=>'key',getToken:async()=>({ok:true,token:'token'}),readJson:r=>r.json(),fetcher:async(url,init)=>{
 const u=new URL(url),path=u.pathname;let data,code=200,pagination;
 const list=(arr,field)=>{data=arr.map(x=>({[field]:x}));pagination={total_results:arr.length,page:1,page_count:arr.length?1:0,next:null,prev:null}};
 if(path==='/api2/client_payments.json'&&init.method==='POST'){posts++;assert.equal(init.headers.Authorization,'Bearer token');assert.deepEqual(JSON.parse(init.body),{ClientPayment:plan});rows=[{...plan,id:77,invoice_id:wrong?888:null}];if(fail)throw Error('timeout');code=202;return new Response(JSON.stringify({result:'successful',code,id:77}),{status:202,headers:{'content-type':'application/json'}})}
 if(path==='/api2/client_payments.json')list(duplicate?[...rows,{...plan,id:99,invoice_id:null}]:extra?[...rows,{...plan,id:99,notes:'other',transaction_id:'other',invoice_id:null}]:rows,'ClientPayment');
 else if(path==='/api2/client_payments/77.json')data={ClientPayment:rows[0]};
 else if(path==='/api2/invoices')list(open?[{id:5,branch_id:1,client_id:123,summary_unpaid:'100.00',draft:0,type:0,deleted_at:null}]:[],'Invoice');
 else throw Error(path);
 return new Response(JSON.stringify({result:'successful',code,data,pagination}),{headers:{'content-type':'application/json'}});
 }});
 const readRoutes=async()=>({gateways:{state:'read_complete',rows:[{id:3,branch_id:1,active:1,payment_gateway:'bank',treasury_id:route?2:1}]},treasuries:{state:'read_complete',rows:[{id:2,branch_id:1,active:1}]}});
 // Fresh transport per request is guaranteed by the production handler.
 const handler=createReceiptRuntimeHandler({authenticate:async()=>actor,context,serviceDb:db,transportFor:()=>transport,readRoutes});
 return {run:async(action='contract_receipt_send')=>(await handler({action,receiptId},'Bearer token')).data,counts:()=>[posts,claims],state:()=>state,replaceRows:x=>{rows=x},setOpen:x=>{open=x},setExtra:x=>{extra=x}};
}
let f=flow();assert.equal((await f.run('contract_receipt_status')).state,'not_dispatched');assert.deepEqual(f.counts(),[0,0]);assert.equal((await f.run()).state,'verified');assert.deepEqual(f.counts(),[1,1]);assert.equal((await f.run()).state,'verified');assert.deepEqual(f.counts(),[1,1]);
for(const [options,reason] of [[{ready:false},'P10_RECEIPT_PREFLIGHT_REQUIRED'],[{duplicate:true},'P10_RECEIPT_REMOTE_REFERENCE_REVIEW'],[{known:[{remoteId:99,plan}]},'P10_RECEIPT_KNOWN_DOCUMENT_REVIEW'],[{creditPolicy:'unknown'},'P10_RECEIPT_RELEASE_HOLD'],[{route:false},'P10_RECEIPT_TREASURY_HOLD']]){f=flow(options);assert.equal((await f.run()).reason,reason);assert.deepEqual(f.counts(),[0,0])}
for(const options of [{open:true},{extra:true},{open:true,extra:true}]){f=flow(options);assert.equal((await f.run()).state,'verified');assert.deepEqual(f.counts(),[1,1]);}
// Automatic invoice attachment remains uncertain until real journal/source evidence is proven.
f=flow({open:true,wrong:true});assert.equal((await f.run()).state,'review');assert.equal(f.state(),'sent_unknown');assert.deepEqual(f.counts(),[1,1]);
f=flow({fail:true});assert.equal((await f.run()).state,'review');assert.equal(f.state(),'sent_unknown');assert.equal((await f.run('contract_receipt_recover')).state,'verified');assert.deepEqual(f.counts(),[1,2]);
f=flow({wrong:true});assert.equal((await f.run()).state,'review');assert.equal((await f.run('contract_receipt_recover')).state,'review');assert.deepEqual(f.counts(),[1,2]);
f=flow();assert.equal((await f.run('contract_receipt_recover')).state,'held');assert.deepEqual(f.counts(),[0,0]);
// Diagnostic must not touch the durable claim port, POST or release switch.
for(const [options,reason,passed] of [
 [{ready:false},'P10_RECEIPT_PREFLIGHT_PASS',true],
 [{open:true},'P10_RECEIPT_PREFLIGHT_PASS',true],
 [{extra:true},'P10_RECEIPT_PREFLIGHT_PASS',true],
 [{duplicate:true},'P10_RECEIPT_REMOTE_REFERENCE_REVIEW',false],
 [{route:false},'P10_RECEIPT_TREASURY_HOLD',false]
]){
 f=flow(options);const d=await f.run('contract_receipt_preflight');
 assert.equal(d.reason,reason);assert.equal(d.diagnostic,true);assert.equal(d.remoteChecksPassed,passed);
 assert.equal(d.ready,false);assert.equal(d.dispatchAllowed,false);assert.equal(d.financialPostingVerified,false);assert.equal(d.writeAttempts,0);
 assert.deepEqual(f.counts(),[0,0]);assert.equal(f.state(),'not_dispatched');
}
f=flow({fail:true});await f.run();const before=f.counts();const held=await f.run('contract_receipt_preflight');assert.equal(held.remoteChecksPassed,false);assert.deepEqual(f.counts(),before);
// A current receipt match does not prove refundable credit or posting.
// Check verified and uncertain receipts, without using claim or verify.
f=flow();await f.run();let audit=await f.run('contract_receipt_audit');
assert.equal(audit.receiptMatch,'matched');assert.equal(audit.openSalesInvoices,0);assert.equal(audit.outsideKnownReceipts,0);
assert.equal(audit.financialPostingVerified,false);assert.equal(audit.availableCredit,null);assert.equal(audit.allocationAllowed,false);assert.equal(audit.refundAllowed,false);assert.equal(audit.writeAttempts,0);assert.deepEqual(f.counts(),[1,1]);
f.setOpen(true);f.setExtra(true);audit=await f.run('contract_receipt_audit');assert.equal(audit.receiptMatch,'matched');assert.equal(audit.openSalesInvoices,1);assert.equal(audit.outsideKnownReceipts,1);assert.deepEqual(f.counts(),[1,1]);
f.setExtra(false);f.replaceRows([{...plan,id:77,invoice_id:44}]);audit=await f.run('contract_receipt_audit');assert.equal(audit.receiptMatch,'conflict');assert.equal(audit.outsideKnownReceipts,1);assert.deepEqual(f.counts(),[1,1]);
f.replaceRows([]);audit=await f.run('contract_receipt_audit');assert.equal(audit.receiptMatch,'absent');assert.deepEqual(f.counts(),[1,1]);
f=flow({fail:true});await f.run();audit=await f.run('contract_receipt_audit');assert.equal(audit.receiptMatch,'matched');assert.equal(f.state(),'sent_unknown');assert.deepEqual(f.counts(),[1,1]);
f=flow();audit=await f.run('contract_receipt_audit');assert.equal(audit.receiptMatch,'unknown');assert.deepEqual(f.counts(),[0,0]);
console.log('P10_RECEIPT_RUNTIME_FIXTURE_PASS');
