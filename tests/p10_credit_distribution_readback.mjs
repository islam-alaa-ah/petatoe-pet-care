import assert from 'node:assert/strict';
import {observeCreditDistribution,matchCreditAllocationDelta} from '../supabase/patches/p10_credit_distribution_readback_draft.mjs';

const eq=(actual,expected,label)=>{assert.equal(actual,expected,label);checks++};
let checks=0;
const clone=x=>JSON.parse(JSON.stringify(x));
const scope={invoiceId:"101",clientId:"501",branchId:"1",currency:"SAR",gross:"690.00",reference:"PETATOE-"+"a".repeat(64)};
const makeInvoice=(paid,unpaid)=>({id:"101",client_id:"501",branch_id:"1",currency_code:"SAR",type:"0",draft:"0",deleted_at:null,e_invoice_status:"Valid",po_number:scope.reference,summary_total:"690.00",summary_paid:paid,summary_unpaid:unpaid,summary_credit_note:"0",summary_refund:"0"});
const pay=(id,amount,treasury="1")=>({id,invoice_id:"101",client_id:null,branch_id:"1",currency_code:"SAR",payment_method:"client_credit",status:"1",amount,treasury_id:treasury,date:"2026-12-29 00:00:00",created:"2026-12-29 02:16:21",modified:"2026-12-29 02:16:21"});
const dist=(id,payment_id,paid,unpaid,amount)=>({id,invoice_payment_id:payment_id,client_credit_invoice_payment_id:null,invoice_id:"101",invoice_amount:"690",paid_amount:paid,unpaid_amount:unpaid,distribution_amount:amount,created:"2026-12-29 02:16:21",modified:"2026-12-29 02:16:21"});
const evidence=(invoice,payments=[],distributions=[])=>({invoice,payments,distributions,coverage:{payments:true,distributions:true,journals:true},journalReads:payments.map(p=>({paymentId:String(p.id),complete:true,journals:[]}))});
const before=evidence(makeInvoice("0","690"));
for(const [amount,remain] of [["0.01","689.99"],["300.00","390.00"],["690.00","0.00"]]){
 const after=evidence(makeInvoice(amount,remain),[pay("201",amount)],[dist("301","201","0","690",amount)]);
 const observed=observeCreditDistribution(scope,after);
 eq(observed.state,"observed");eq(observed.creditTotal,amount);eq(observed.cashReceiptProven,false);eq(observed.availableCredit,null);eq(observed.dispatchAllowed,false);
 const r=matchCreditAllocationDelta(scope,before,after,amount);
 eq(r.state,"observed_delta");eq(r.amount,amount);eq(r.unpaidAfter,remain);eq(r.retryAllowed,false);eq(r.operationOwned,false);eq(r.finalizeAllowed,false);
}
const mid=evidence(makeInvoice("300.00","390.00"),[pay("201","300.00")],[dist("301","201","0","690","300.00")]);
const done=evidence(makeInvoice("690","0"),[...mid.payments,pay("202","390")],[...mid.distributions,dist("302","202","300","390","390")]);
eq(matchCreditAllocationDelta(scope,mid,done,"390.00").state,"observed_delta");
eq(observeCreditDistribution(scope,done).creditTotal,"690.00");
eq(matchCreditAllocationDelta(scope,mid,mid,"390.00").state,"hold");
eq(matchCreditAllocationDelta(scope,mid,done,"389.00").state,"hold");
for(const mutate of [
 x=>x.invoice.client_id="502",x=>x.invoice.currency_code="USD",x=>x.invoice.branch_id="2",x=>x.invoice.po_number="wrong",x=>x.invoice.draft=1,x=>x.invoice.e_invoice_status="Invalid",
 x=>x.invoice.summary_unpaid="0.01",x=>x.invoice.summary_refund="1",x=>x.invoice.summary_credit_note="1",
 x=>x.coverage.payments=false,x=>x.coverage.distributions=false,x=>x.coverage.journals=false,x=>x.journalReads[0].complete=false,x=>x.journalReads[0].journals=[{id:1}],x=>x.journalReads=[],
 x=>x.payments.push(x.payments[0]),x=>x.distributions.push(x.distributions[0]),x=>x.distributions[0].invoice_payment_id="999",x=>x.distributions[0].distribution_amount="1",x=>x.distributions[0].invoice_amount="691",x=>x.distributions[0].unpaid_amount="1",x=>x.distributions[0].invoice_id="102",
 x=>x.payments[0].client_id="999",x=>x.payments[0].payment_method="cash",x=>x.payments[0].status=2,x=>x.payments[0].currency_code="USD",x=>x.payments[0].treasury_id="2",x=>x.payments[0].amount="300.001",x=>x.payments[0].created="2026-12-30 00:00:00",x=>x.distributions[0].client_credit_invoice_payment_id="123"
]){
 const x=clone(done);mutate(x);const r=observeCreditDistribution(scope,x);eq(r.state,"hold");eq(r.dispatchAllowed,false);eq(r.availableCredit,null);
}
const tampered=clone(done);tampered.payments[0].modified="2026-12-30 00:00:00";eq(matchCreditAllocationDelta(scope,mid,tampered,"390.00").state,"hold");
eq(matchCreditAllocationDelta(scope,before,done,"690.00").state,"hold","two allocations cannot prove one operation");
eq(matchCreditAllocationDelta(scope,before,mid,"0.00").state,"hold");
eq(observeCreditDistribution(scope,before).creditTotal,"0.00");
// Historical observed Daftra shape: note offsets (not evidence of contract receipts).
// IDs are replaced with fixtures; amounts and treasury metadata reflect real readback.
for(const [gross,cash,credit] of [["431","366","65"],["1322","1058","264"]]){
 const s={...scope,gross,reference:null};
 const x=evidence({...makeInvoice(gross,"0"),summary_total:gross,summary_credit_note:credit,summary_refund:credit,po_number:"historical"},[pay("201",credit)],[{...dist("301","201",cash,credit,credit),invoice_amount:gross}]);
 eq(observeCreditDistribution(s,x).state,"hold","historical credit note is not a contract session");
 const r=observeCreditDistribution(s,x,{historical:true});eq(r.state,"historical_observation");eq(r.creditTotal,Number(credit).toFixed(2));eq(r.cashReceiptProven,false);eq(r.finalizeAllowed,false);eq(r.availableCredit,null);
}
console.log("P10 credit distribution readback "+checks+" PASS");
