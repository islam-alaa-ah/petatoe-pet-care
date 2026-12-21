import assert from 'node:assert/strict';
import {observePooledCredit,createPooledCreditHandler} from '../supabase/functions/daftra-execution/p10-pooled-credit.mjs';
import {contractReceiptNotes,collectionInvoiceNotes} from '../supabase/functions/daftra-execution/p10-document-notes.mjs';
const contractId="11111111-1111-4111-8111-111111111111",otherContract="22222222-2222-4222-8222-222222222222",receiptId="33333333-3333-4333-8333-333333333333",actor="44444444-4444-4444-8444-444444444444";
const plan={branch_id:1,client_id:123,amount:"2000.00",currency_code:"SAR",payment_method:"bank",treasury_id:2,status:1,date:"2026-12-20",transaction_id:"FIXTURE",notes:contractReceiptNotes("CTR-FIXTURE",receiptId)};
const p={...plan,id:77,invoice_id:null};
const ref1="PETATOE-"+"a".repeat(64);
const inv={id:8,branch_id:1,client_id:123,currency_code:"SAR",type:0,draft:0,deleted_at:null,summary_total:"500.00",summary_paid:"500.00",summary_unpaid:"0.00",summary_refund:"0",summary_credit_note:"0",e_invoice_status:"Valid",po_number:ref1,notes:collectionInvoiceNotes({reference:ref1,contractSession:{contractNumber:"CTR-FIXTURE",ordinal:1,sessionCount:2}})};
const other={...inv,id:9,summary_total:"300.00",summary_paid:"100.00",summary_unpaid:"200.00",notes:"other",po_number:"other"};
const credit={id:91,invoice_id:8,client_id:123,branch_id:1,currency_code:"SAR",payment_method:"client_credit",status:1,treasury_id:null,amount:"500.00"};
const oc={...credit,id:92,invoice_id:9,amount:"100.00"};
const scope={contractId,clientId:123,contractNumber:"CTR-FIXTURE",ready:true,sessions:[{ordinal:1,amount:"500.00",state:"linked",remoteId:8},{ordinal:2,amount:"1500.00",state:"unissued",remoteId:null}],knownReceipts:[{remoteId:77,plan,contractId}],pendingReceiptCount:0};
let checks=0;const eq=(a,b)=>{checks++;assert.equal(a,b)};const evaluate=(s=scope,i=[inv,other],r=[p],pay=[credit,oc])=>observePooledCredit(s,i,r,pay);
let x=evaluate();eq(x.observed,true);eq(x.sessionCredit,"500.00");eq(x.otherCredit,"100.00");eq(x.otherOutstanding,"200.00");eq(x.sessionOutstanding,"0.00");eq(x.matchedReceipts,"2000.00");eq(x.contractReceiptTotal,"2000.00");
x=evaluate({...scope,knownReceipts:[{remoteId:77,plan,contractId:otherContract}]});eq(x.reason,"P10_POOLED_CONTRACT_RECEIPT_DESCRIPTION_HOLD");
x=evaluate({...scope,knownReceipts:[]},[inv,other],[p],[credit,oc]);eq(x.reason,"P10_POOLED_UNBOUND_CONTRACT_DOCUMENT");
x=evaluate({...scope,pendingReceiptCount:1});eq(x.reason,"P10_POOLED_PENDING_LOCAL_EVIDENCE");
for(const [s,i,r,pa,why] of [
 [scope,[inv,other],[p],[credit,credit],"P10_POOLED_COVERAGE_HOLD"],
 [scope,[inv,other],[p],[{...credit,treasury_id:2},oc],"P10_POOLED_PAYMENT_SCOPE_HOLD"],
 [scope,[inv,other],[p],[{...credit,amount:"501.00"},oc],"P10_POOLED_OVERALLOCATION_HOLD"],
 [scope,[inv,other],[p],[oc],"P10_POOLED_SESSION_PAYMENT_REVIEW"],
 [scope,[{...inv,summary_unpaid:"1.00"},other],[p],[credit,oc],"P10_POOLED_INVOICE_BALANCE_HOLD"],
 [scope,[{...inv,notes:"wrong"},other],[p],[credit,oc],"P10_POOLED_SESSION_INVOICE_HOLD"],
 [scope,[inv,other],[{...p,amount:"1999.00"}],[credit,oc],"P10_POOLED_KNOWN_RECEIPT_MISMATCH"],
 [scope,[inv,other],[p],[{...credit,client_id:999},oc],"P10_POOLED_PAYMENT_SCOPE_HOLD"],
 [{...scope,sessions:[scope.sessions[0],{...scope.sessions[1],ordinal:1}]},[inv,other],[p],[credit,oc],"P10_POOLED_SESSION_SCOPE_HOLD"],
 [scope,[{...inv,summary_credit_note:"1.00"},other],[p],[credit,oc],"P10_POOLED_INVOICE_BALANCE_HOLD"]
]){x=evaluate(s,i,r,pa);eq(x.reason,why);eq(x.availableCredit,null);eq(x.refundDue,null);eq(x.allocationAllowed,false);eq(x.refundAllowed,false);}
let reads=[];const transport={readClientInvoicesForReceipt:async()=>{reads.push("invoice");return [inv,other]},readClientPaymentsForReceipt:async()=>{reads.push("receipt");return [p]},readClientCreditPayments:async()=>{reads.push("credit");return [credit,oc]}};
let h=createPooledCreditHandler({authenticate:async()=>actor,scope:async()=>scope,transportFor:()=>transport});x=(await h({action:"contract_pooled_credit_audit",contractId},"Bearer test")).data;eq(x.observed,true);eq(reads.join(","),"invoice,receipt,credit");eq(x.writeAttempts,0);eq(x.financialPostingVerified,false);
let n=0;h=createPooledCreditHandler({authenticate:async()=>actor,scope:async()=>++n===1?scope:{...scope,pendingReceiptCount:1},transportFor:()=>transport});eq((await h({action:"contract_pooled_credit_audit",contractId},"Bearer test")).data.reason,"P10_POOLED_SCOPE_CHANGED");eq((await h({action:"contract_pooled_credit_audit",contractId,amount:1},"Bearer test")).data.reason,"P10_POOLED_INPUT_HOLD");console.log("P10_POOLED_CREDIT_FIXTURE_PASS "+checks);
