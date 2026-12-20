import assert from 'node:assert/strict';
import {auditContractCredit as audit} from '../supabase/functions/daftra-execution/p10-contract-credit-audit.mjs';
const a='aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',b='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',clientId='12';
const c={clientId,branchId:'1',currency:'SAR'};
const fixture={contractId:a,clientId,local:{complete:true,receipts:[{contractId:a,clientId,remoteId:'1',amount:'2400.00'},{contractId:b,clientId,remoteId:'2',amount:'600.00'}],invoices:[{contractId:a,clientId,remoteId:'11',amount:'400.00'},{contractId:b,clientId,remoteId:'12',amount:'300.00'}]},remote:{...c,complete:true,payments:[{...c,id:'1',status:'1',invoiceId:null,amount:'2400.00'},{...c,id:'2',status:'1',invoiceId:null,amount:'600.00'}],distributions:[{id:'21',sourcePaymentId:'1',invoiceId:'11',invoicePaymentId:'31',amount:'400.00'},{id:'22',sourcePaymentId:'2',invoiceId:'12',invoicePaymentId:'32',amount:'100.00'}],invoiceBalances:[{...c,id:'11',valid:true,gross:'400.00',paid:'400.00',outstanding:'0.00'},{...c,id:'12',valid:true,gross:'300.00',paid:'100.00',outstanding:'200.00'}]}};
const ok=audit(fixture);assert.equal(ok.state,'observed_match');assert.equal(ok.observedUnallocated,'2000.00');assert.equal(ok.observedOutstanding,'0.00');assert.equal(ok.availableCredit,null);assert.equal(ok.refundAllowed,false);assert.equal(ok.allocationAllowed,false);
for(const [modify,reason] of [
 [x=>x.remote.complete=false,'COVERAGE_INCOMPLETE'],
 [x=>x.remote.distributions[0].sourcePaymentId='2','CROSS_CONTRACT_OR_UNBOUND_DISTRIBUTION'],
 [x=>x.remote.distributions[0].invoiceId='99','CROSS_CONTRACT_OR_UNBOUND_DISTRIBUTION'],
 [x=>x.remote.payments.push({...x.remote.payments[0],id:'3'}),'UNBOUND_CLIENT_CREDIT'],
 [x=>x.remote.payments[0].invoiceId='11','REMOTE_PAYMENT_SCOPE'],
 [x=>x.remote.distributions[0].amount='401.00','OVERALLOCATION'],
 [x=>x.remote.distributions[1].invoicePaymentId='31','DISTRIBUTION_IDENTITY'],
 [x=>x.remote.invoiceBalances[1].paid='101.00','INVOICE_BALANCE_MISMATCH'],
 [x=>x.remote.invoiceBalances.pop(),'INVOICE_COVERAGE']
]){const x=structuredClone(fixture);modify(x);const r=audit(x);assert.equal(r.reason,reason);assert.equal(r.availableCredit,null);assert.equal(r.allocationAllowed,false);assert.equal(r.refundAllowed,false)}
console.log('P10_CONTRACT_CREDIT_ISOLATION_AUDIT_FIXTURE_PASS');
