import assert from "node:assert/strict";
import { reconcile, invoice, stream } from "../supabase/functions/daftra-background-worker/reconcile.mjs";
const make=(id,paid='5',method='bank')=>({id:String(id),site_id:4481171,client_id:'22',type:'0',branch_id:'1',currency_code:'SAR',no:String(1000+id),modified:'2026-12-28 01:00:00',draft:'0',summary_total:'10',summary_paid:paid,summary_unpaid:String(10-Number(paid)),InvoicePayment:paid==='0'?[]:[{id:'32',branch_id:1,invoice_id:id,payment_method:method,amount:paid,treasury_id:'1'}]});
const wrap=(rows,member='Invoice')=>({code:200,result:'successful',data:rows.map(r=>({[member]:r})),pagination:{page:1,page_count:1,total_results:rows.length}});
const parent=make(4),refund={...make(10),type:'6',source_id:null,source_type:null,staff_id:'2',subscription_id:4,summary_total:'4'};
for(const method of ['cash','bank','network'])for(const paid of ['0','5','10']){
 const r=invoice(make(4,paid,method));assert.equal(r.paid,paid);assert.equal(r.payments.length,paid==='0'?0:1);
 if(paid!=='0')assert.equal(r.payments[0].method,method);
}
assert.throws(()=>invoice({...parent,branch_id:2}));
assert.throws(()=>invoice({...parent,InvoicePayment:[...parent.InvoicePayment,...parent.InvoicePayment]}));
assert.throws(()=>invoice({...parent,InvoicePayment:undefined}));
assert.notDeepEqual(invoice(parent),invoice(make(4,'5','cash')));
assert.notDeepEqual(invoice(parent),invoice(make(4,'0')));
const state={generation:0,linked:null,marks:{},rotate:['4'],pending:[]};
const fetchPage=async url=>{
 const u=new URL(url);assert.equal(u.hostname,'petatoecare.daftra.com');assert.equal(u.searchParams.get('request_branch_id'),'1');
 if(u.pathname.endsWith('/refund_receipts.json'))return wrap([refund],'RefundReceipt');
 if(u.pathname.endsWith('/credit_notes.json'))return wrap([{...refund,type:'5',id:'11'}],'CreditNote');
 if(u.pathname.endsWith('/invoice_payments.json'))return wrap([{id:5,modified:parent.modified,invoice_id:4,branch_id:1}],'InvoicePayment');
 if(u.pathname.endsWith('/invoices'))return wrap([parent]);
 if(u.pathname.endsWith('/invoices/4.json'))return {code:200,result:'successful',data:{Invoice:parent}};
 throw Error('route');
};
const r=await reconcile(state,fetchPage);
assert.equal(r.invoices.length,1);assert.equal(r.linked.rows.length,2);assert.equal(r.reviews.length,2);
assert.equal(r.marks.invoices,parent.modified);
const again=await reconcile({...state,marks:r.marks,linked:r.linked},fetchPage);
assert.deepEqual(again.linked,r.linked);assert.equal(again.changes.added.length,0);
await assert.rejects(reconcile(state,async url=>url.includes('credit_notes')?Promise.reject(Error('offline')):fetchPage(url)));
assert.equal(state.linked,null);
await assert.rejects(stream('invoices',null,async()=>wrap([parent,parent])));
await assert.rejects(stream('invoices',null,async()=>wrap([parent,{...make(6),modified:'2026-12-29 01:00:00'}])));
const missing=await reconcile(state,async url=>url.includes('/4.json')?null:fetchPage(url));
assert.deepEqual(missing.missing,['4']);assert.equal(missing.reviews.length,0);
console.log('reconciliation checks passed');
const searched=await reconcile(state,async url=>{
 const q=new URL(url);
 if(q.searchParams.has('no')){assert.equal(q.searchParams.get('no'),'1004');return wrap([parent])}
 if(url.includes('/4.json'))throw Error('unexpected detail access');
 return fetchPage(url)
},async keys=>{assert.deepEqual(keys,['4']);return {'4':'1004'}});
assert.deepEqual(searched.invoices,r.invoices);
await assert.rejects(reconcile(state,async url=>url.includes('&no=')?wrap([make(7)]):fetchPage(url),async()=>({'4':'1004'})));
