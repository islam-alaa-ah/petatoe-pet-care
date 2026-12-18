import test from 'node:test';
import assert from 'node:assert/strict';
import {buildPaidServiceCandidate as build} from '../supabase/functions/daftra-connection/p0913-paid-service-contract.mjs';

function fixture({client='701',store='2',source='1',product='81',quantity='2',unit='115.00',net='200.00',vat='30.00',gross='230.00'}={}){
 const operationId='11111111-1111-4111-8111-111111111111';
 const paymentIntentId='22222222-2222-4222-8222-222222222222';
 const day='2026-12-18',scopeKey='visits:'+'a'.repeat(64);
 const s={reason:'STORED_PLAN_INTEGRITY_PASS',operationId,scopeKey,fingerprint:'b'.repeat(64),
 plan:{schemaVersion:1,environment:'production',requestId:'33333333-3333-4333-8333-333333333333',anchorVisitId:'44444444-4444-4444-8444-444444444444',
 intent:{reference:'PETATOE-'+scopeKey.slice(7),executionDate:day,branchId:'1',clientId:client,storeId:store,sourceId:source,net,vat,gross,lines:[{productId:product,quantity,grossUnit:unit,taxId:'1',discount:'0'}]},
 paymentEvents:[{paymentIntentId,reference:'PETATOE-PAY-'+paymentIntentId,method:'manual_payment_20',treasuryId:'2',date:day,amount:gross}]}};
 const f={executionDate:day,customerVerified:true,sourceVerified:true,storeVerified:true,collectionVerified:true,taxVerified:true,paymentRouteVerified:true,clientId:client,sourceId:source,storeId:store,services:[{productId:product,verified:true,nonStock:true,grossUnit:unit}]};
 return [s,f];
}
test('dynamic paid service candidate, no authorization',()=>{
 const [s,f]=fixture();const r=build(s,f);
 assert.equal(r.dispatchAllowed,false);assert.equal(r.body.Invoice.client_id,701);
 assert.equal(r.body.Invoice.store_id,2);assert.equal(r.body.Invoice.order_source_id,1);
 assert.equal(r.body.InvoiceItem[0].product_id,81);assert.equal(r.body.InvoiceItem[0].quantity,2);
 assert.equal(r.body.Payment[0].amount,230);assert.equal(r.body.Payment[0].transaction_id,s.plan.paymentEvents[0].reference);
});
test('different client, product, store, source and value',()=>{
 const [s,f]=fixture({client:'812',product:'95',store:'3',source:'2',quantity:'3',unit:'57.50',net:'150.00',vat:'22.50',gross:'172.50'});
 const r=build(s,f);assert.equal(r.body.Invoice.client_id,812);assert.equal(r.body.InvoiceItem[0].product_id,95);
 assert.equal(r.body.InvoiceItem[0].unit_price,57.5);assert.equal(r.body.Payment[0].amount,172.5);
});
test('multiple service lines reconcile exactly',()=>{
 const [s,f]=fixture();s.plan.intent.lines=[{productId:'81',quantity:'1',grossUnit:'115.00',taxId:'1'},{productId:'82',quantity:'2',grossUnit:'57.50',taxId:'1'}];f.services.push({productId:'82',verified:true,nonStock:true,grossUnit:'57.50'});
 const r=build(s,f);assert.equal(r.body.InvoiceItem.length,2);assert.equal(r.body.Payment[0].amount,230);
});
const rejects=[
 ['client mismatch',(s,f)=>f.clientId='999','EVIDENCE'],
 ['unverified collection',(s,f)=>f.collectionVerified=false,'EVIDENCE'],
 ['unverified route',(s,f)=>f.paymentRouteVerified=false,'PAYMENT'],
 ['incorrect VAT',s=>s.plan.intent.vat='31.00','TOTAL'],
 ['incorrect line totals',s=>s.plan.intent.lines[0].quantity='3','LINE_TOTAL'],
 ['stock item',(s,f)=>f.services[0].nonStock=false,'SERVICE'],
 ['duplicate mappings',(s,f)=>f.services.push({...f.services[0]}),'SERVICE'],
 ['discount',s=>s.plan.intent.lines[0].discount='1','SERVICE'],
 ['fractional quantity',s=>s.plan.intent.lines[0].quantity='1.5','SERVICE'],
 ['partial payment',s=>s.plan.paymentEvents[0].amount='100','PAYMENT'],
 ['duplicate payment',s=>s.plan.paymentEvents.push({...s.plan.paymentEvents[0]}),'PAYMENT_COUNT'],
 ['wrong treasury',s=>s.plan.paymentEvents[0].treasuryId='1','PAYMENT'],
 ['cash unsupported',s=>s.plan.paymentEvents[0].method='cash','PAYMENT'],
 ['invalid date',s=>s.plan.intent.executionDate='2026-02-30','SCOPE'],
 ['reference mismatch',s=>s.plan.intent.reference='other','PLAN'],
 ['bad fingerprint',s=>s.fingerprint='bad','PLAN'],
 ['wrong branch',s=>s.plan.intent.branchId='2','SCOPE'],
 ['unverified tax',(s,f)=>f.taxVerified=false,'EVIDENCE'],
 ['no payment',s=>s.plan.paymentEvents=[],'PAYMENT_COUNT']
];
for(const [name,mutate,reason] of rejects)test('reject '+name,()=>{const [s,f]=fixture();mutate(s,f);assert.throws(()=>build(s,f),{name:'Error',message:reason});});
