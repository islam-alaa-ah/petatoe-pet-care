import assert from 'node:assert/strict';
import {collectionContract,buildCollectionPayload,verifyCollectionDocuments,verifyCollectionJournals} from '../supabase/functions/daftra-execution/collection-v4.mjs';
const issue='00000000-0000-4000-8000-000000000027',hash='a'.repeat(64),executionDate='2026-12-18',issueDate='2026-12-20';
const lines=[{productId:'900001',stock:true,expectedType:'1',approvedUnitBasis:null,taxId:'1',quantity:'2',netUnit:'100.00',grossUnit:'115.0000'},{productId:'900002',stock:false,expectedType:'2',approvedUnitBasis:null,taxId:'1',quantity:'1',netUnit:'50.00',grossUnit:'57.5000'}];
const fmt=n=>Number(n).toFixed(2),clone=x=>JSON.parse(JSON.stringify(x));let count=0;const eq=(a,b,label)=>{assert.equal(a,b,label);count++;};const throws=f=>{let bad=false;try{f();}catch{bad=true;}eq(bad,true);};
const accounts={sales:'100',vat:'101',client:'103',treasuries:{'1':'104','2':'102'}};
function fixture(amounts,discount=0,cash=false){
 const gross=287.5-discount,net=gross/1.15,vat=gross-net,paid=amounts.reduce((a,b)=>a+b,0);
 const events=amounts.map((amount,k)=>{const id='00000000-0000-4000-8000-0000000000'+String(28+k);return {eventId:String(900001+k),paymentIntentId:id,reference:'PETATOE-PAY-'+id,date:k?issueDate:executionDate,treasuryId:cash&&!k?'1':'2',method:cash&&!k?'cash':k?'bank':'manual_payment_20',amount:fmt(amount)};});
 const plan={schemaVersion:2,environment:'production',requestId:issue,anchorVisitId:issue,issueRequestId:issue,snapshotSha256:hash,intent:{branchId:'1',clientId:'901',storeId:'2',sourceId:'1',routeName:'VAN A - AXB 2558',executionDate,issueDate,invoiceDate:issueDate,roundingContract:'EXPANDED_COLLECTION_V4',reference:'PETATOE-'+hash,net:fmt(net),vat:fmt(vat),gross:fmt(gross),netBeforeDiscount:'250.00',vatBeforeDiscount:'37.50',grossBeforeDiscount:'287.50',headerDiscount:fmt(discount),discountKind:'fixed_gross_amount',collected:fmt(paid),outstanding:fmt(gross-paid),lines},paymentEvents:events};
 const snap={reason:'STORED_PLAN_INTEGRITY_PASS',scopeKey:'visits:'+hash,fingerprint:hash,plan,operationId:issue,ledgerRevision:1,ledgerState:'sent_unknown',remoteId:'401'};
 const payments=events.map((e,k)=>({id:String(402+k),invoice_id:'401',client_id:'901',branch_id:1,treasury_id:Number(e.treasuryId),payment_method:e.method,transaction_id:e.reference,date:e.date,currency_code:'SAR',status:1,amount:e.amount}));
 const inv={id:'401',client_id:'901',branch_id:1,store_id:'2',order_source_id:1,po_number:plan.intent.reference,notes:plan.intent.reference,no:'900001',date:issueDate,issue_date:issueDate,submission_date:issueDate+' 12:00:00',currency_code:'SAR',draft:0,type:0,deleted_at:null,summary_total:fmt(gross),summary_subtotal:fmt(net+discount),summary_paid:fmt(paid),summary_unpaid:fmt(gross-paid),summary_refund:0,summary_credit_note:0,summary_discount:fmt(discount),discount:0,discount_amount:fmt(discount),adjustment_value:0,retention_value:0,e_invoice_status:'Valid',requisition_delivery_status:3,InvoiceItem:lines.map((l,k)=>{const original=Number(l.grossUnit)*Number(l.quantity),d=discount*(k===0?.8:.2),after=original-d;return {id:String(601+k),invoice_id:'401',store_id:2,product_id:l.productId,tax1:1,tax2:null,quantity:l.quantity,unit_price:l.grossUnit,subtotal:fmt(after),summary_tax1:fmt(after-after/1.15),discount:0,calculated_discount:fmt(d),unit_factor:null,unit_factor_id:null};}),InvoiceTax:[{invoice_id:'401',tax_id:1,included:1,value:15,invoice_value:fmt(vat)}],InvoicePayment:payments};
 const jline=(id,journal_id,subkey,journal_account_id,debit,credit)=>({id,journal_id,subkey,journal_account_id,debit:fmt(debit),credit:fmt(credit),currency_debit:fmt(debit),currency_credit:fmt(credit),currency_code:'SAR',currency_rate:1});
 const jhead=(id,entity_type,entity_id,date,total,journal_transaction)=>({id,entity_type,entity_id,date,branch_id:1,is_automatic:1,draft:0,currency_code:'SAR',currency_rate:1,total_debit:fmt(total),total_credit:fmt(total),currency_debit:fmt(total),currency_credit:fmt(total),journal_transaction});
 const ij=jhead('501','invoice','401',issueDate,gross,[jline('701','501','client','103',gross,0),jline('702','501','sales','100',0,net),jline('703','501','1-VAT','101',0,vat)]);
 const pjs=events.map((e,k)=>{const j=String(502+k),n=Number(e.amount);return jhead(j,'invoice_payment',payments[k].id,e.date,n,[jline(String(704+2*k),j,'treasury',accounts.treasuries[e.treasuryId],n,0),jline(String(705+2*k),j,'client','103',0,n)]);});
 return {plan,snap,inv,payments,ij,pjs};
}

export function runRolloverTests(){
 for(const [executed,issued,ok] of [
 ['2026-12-31','2027-01-01',true],['2027-01-31','2027-02-01',true],['2028-02-29','2028-03-01',true],['2027-02-28','2027-03-01',true],['2026-12-01','2026-12-31',true],
 ['2026-12-30','2027-01-01',false],['2026-12-31','2027-01-02',false],['2026-11-30','2027-01-01',false],['2027-01-02','2027-01-01',false],['2027-02-29','2027-03-01',false]]) {
  const f=fixture([287.50]);
  Object.assign(f.plan.intent,{executionDate:executed,issueDate:issued,invoiceDate:issued});
  f.plan.paymentEvents[0].date=executed;
  f.payments[0].date=executed;
  Object.assign(f.inv,{date:issued,issue_date:issued,submission_date:issued+' 12:00:00'});
  f.ij.date=issued;f.pjs[0].date=executed;
  if(!ok){throws(()=>collectionContract(f.plan));continue}
  eq(collectionContract(f.plan).events.length,1,'valid date '+executed+'/'+issued);
  const body=buildCollectionPayload(f.snap,issue).body;
  eq(body.Invoice.date,issued);eq(body.Invoice.issue_date,issued);eq(body.Payment[0].date,executed);
  const docs=verifyCollectionDocuments(f.snap,f.inv,f.payments);
  eq(docs?.payments.length,1);eq(verifyCollectionJournals(f.plan,docs,accounts,f.ij,f.pjs)?.payments.length,1);
  eq(verifyCollectionDocuments(f.snap,{...f.inv,date:executed===issued?'2026-01-01':executed},f.payments),null);
  eq(verifyCollectionJournals(f.plan,docs,accounts,f.ij,[{...f.pjs[0],date:'2026-01-01'}]),null);
 }
 return count;
}
console.log('ROLLOVER_PASS',runRolloverTests());
