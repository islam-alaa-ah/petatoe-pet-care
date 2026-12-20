import assert from 'node:assert/strict';
import {createPaidServiceTransport} from '../supabase/functions/daftra-execution/production-transport.mjs';
const row={id:10,branch_id:1,client_id:2,transaction_id:'FIXTURE',invoice_id:null,amount:'115.00'};
let mode='ok',calls=[];
const fetcher=async(url,init)=>{
 const u=new URL(url);calls.push([u.pathname,init.method,u.searchParams.get('request_branch_id')]);assert.equal(init.method,'GET');assert.equal(u.searchParams.get('request_branch_id'),'1');assert.equal(init.headers.Authorization,'Bearer fixture');
 const r=mode==='wrong'?{...row,branch_id:99}:row;
 const data=u.pathname.includes('/10.json')?{ClientPayment:r}:[{ClientPayment:r}];
 return new Response(JSON.stringify({result:'successful',code:200,data,pagination:{total_results:1,page:1,page_count:1,next:null,prev:null}}),{status:200,headers:{'content-type':'application/json'}});
};
const t=createPaidServiceTransport({apiKey:()=>'',getToken:async()=>({ok:true,token:'fixture'}),readJson:r=>r.json(),fetcher});
assert.deepEqual(await t.readClientPaymentDetail(10),row);assert.deepEqual(await t.readClientPaymentReference(2,'FIXTURE'),[row]);
mode='wrong';await assert.rejects(()=>t.readClientPaymentDetail(10));await assert.rejects(()=>t.readClientPaymentReference(2,'FIXTURE'));
assert.equal(calls.length,4);console.log('P10_CLIENT_PAYMENT_READ_TRANSPORT_FIXTURE_PASS');
