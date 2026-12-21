import {buildAccountRefundCandidate,verifyAccountRefundEvidence} from '../supabase/functions/daftra-execution/p10-account-refund-evidence.mjs';
function fixture(build,verify){
 let n=0;const eq=(a,b)=>{n++;if(a!==b)throw Error("check "+n+": "+a+" != "+b)};
 const i={operationId:"11111111-1111-4111-8111-111111111111",contractNumber:"CTR-FIXTURE",branchId:1,currency:"SAR",clientId:123,treasuryId:2,date:"2026-12-21",amount:"100.00"};
 const g=(entity,entityId,id,cat)=>({reason:"ACCOUNT_NATIVE_MATCH",rows:[{id,entity_type:entity,entity_id:entityId,journal_cat_id:cat,type:1,branch_id:1,is_hidden:0,disabled:0}]});
 const client=g("client",123,901,31),treasury=g("treasury",2,902,36);
 eq(build({...i,contractNumber:"CTR/2026-1"},client,treasury).state,"candidate");eq(build({...i,contractNumber:"a".repeat(65)},client,treasury).state,"hold");
 const c=build(i,client,treasury);eq(c.state,"candidate");eq(c.preview.Expense.unique_id,i.operationId);eq(c.preview.Expense.journal_account_id,901);eq(c.preview.Expense.treasury_id,2);eq(c.dispatchAllowed,false);eq(c.refundAllowed,false);eq(c.availableCredit,null);
 for(const m of [{amount:"0.00"},{amount:"1.001"},{amount:"1e2"},{amount:100},{branchId:2},{currency:"USD"},{date:"2026-02-30"},{operationId:"bad"},{contractNumber:"a\nb"},{treasuryId:0}] )eq(build({...i,...m},client,treasury).state,"hold");
 eq(build(i,{...client,rows:[...client.rows,...client.rows]},treasury).state,"hold");
 eq(build(i,g("client",124,901,31),treasury).state,"hold");
 eq(build(i,client,g("treasury",2,901,36)).state,"hold");
 const e={id:77,branch_id:1,currency_code:"SAR",status:"issued",is_income:0,date:i.date,note:c.plan.note,journal_account_id:901,treasury_id:2,client_id:null,supplier_id:null,source_id:null,source_type:null,recurring_expense_id:0,accounts_data:"[]",amount:"100.00",total:"0",tax1_id:null,tax2_id:null,tax1_amount:null,tax2_amount:null,tax1_value:null,tax2_value:null};
 const row=(id,subkey,journal_account_id,debit,credit)=>({id,subkey,journal_account_id,debit,credit,currency_debit:debit,currency_credit:credit,journal_id:88,currency_code:"SAR",currency_rate:"1",tax_id:null,tax_debit:null,tax_credit:null});
 const j={id:88,entity_type:"expense",entity_id:77,branch_id:1,date:i.date,currency_code:"SAR",draft:0,is_automatic:1,currency_rate:"1",total_debit:"100",total_credit:"100",currency_debit:"100",currency_credit:"100",JournalTransaction:[row(1,"treasury",902,"0","100"),row(2,"account",901,"100","0")]};
 const v=(es=[e],js=[j])=>verify(c,77,es,js);let r=v();eq(r.status,"document_journal_structure_match");eq(r.expenseId,77);eq(r.journalId,88);eq(r.dispatchAllowed,false);eq(r.refundAllowed,false);eq(r.financialPostingVerified,false);eq(r.availableCredit,null);eq(r.writeAttempts,0);
 eq(v([{...e,client_id:123,total:"100"}]).status,"document_journal_structure_match");
 eq(v([]).status,"expense_not_visible");eq(v([e,e]).status,"expense_conflict");eq(v([e],[]).status,"journal_not_visible");eq(v([e],[j,j]).status,"journal_conflict");eq(v(null).status,"read_hold");
 for(const m of [{id:78},{branch_id:2},{currency_code:"USD"},{status:"draft"},{is_income:1},{note:"other"},{date:"2026-12-20"},{journal_account_id:999},{treasury_id:3},{client_id:124},{supplier_id:12},{source_id:3},{recurring_expense_id:1},{accounts_data:"[{}]"},{amount:"100.01"},{total:"99"},{tax1_id:1},{tax2_amount:"1"},{tax1_value:"15"},{unique_id:"other"}])eq(v([{...e,...m}]).status,"expense_conflict");
 for(const m of [{entity_type:"income"},{entity_id:78},{branch_id:2},{draft:1},{is_automatic:0},{date:"2026-12-20"},{currency_rate:"1.01"},{total_debit:"99.99"},{JournalTransaction:[j.JournalTransaction[0],{...j.JournalTransaction[1],journal_account_id:999}]},{JournalTransaction:[j.JournalTransaction[0],{...j.JournalTransaction[1],credit:"100",debit:"0"}]},{JournalTransaction:[j.JournalTransaction[0],{...j.JournalTransaction[1],id:1}]},{JournalTransaction:[...j.JournalTransaction,row(3,"tax",903,"1","0")]},{JournalTransaction:[j.JournalTransaction[0],{...j.JournalTransaction[1],tax_id:1}]},{journal_transaction:j.JournalTransaction}])eq(v([e],[{...j,...m}]).status,"journal_conflict");
 eq(v([{...e,amount:"100.001"}]).status,"evidence_conflict");eq(verify(c,78,[e],[j]).status,"expense_conflict");
 return n;
}
console.log('P10_ACCOUNT_REFUND_EVIDENCE_FIXTURE_PASS '+fixture(buildAccountRefundCandidate,verifyAccountRefundEvidence));
