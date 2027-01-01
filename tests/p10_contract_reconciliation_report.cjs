const fs=require('node:fs');const assert=require('node:assert/strict');
async function verify(src,notesSrc,receiptSrc,balanceSrc){
 const build=(s,names,args=[])=>new Function(...names,s.replace(/^import .*;\r?$/gm,"").replace(/\bexport (?=(?:async )?function)/g,"")+"\nreturn "+(s===notesSrc?"{contractReceiptNotes,collectionInvoiceNotes}":s===receiptSrc?"verifyReceiptReadback":s===balanceSrc?"calculateContractRefundEstimate":"{observePooledCredit,createPooledCreditHandler}")+";")(...args);
 const notes=build(notesSrc,[]),receipt=build(receiptSrc,["contractReceiptNotes"],[notes.contractReceiptNotes]),balance=build(balanceSrc,[]);
 const {observePooledCredit,createPooledCreditHandler}=build(src,["verifyReceiptReadback","calculateContractRefundEstimate","collectionInvoiceNotes","contractReceiptNotes"],[receipt,balance,notes.collectionInvoiceNotes,notes.contractReceiptNotes]);
 const cid="00000000-0000-4000-8000-000000000001",rid="00000000-0000-4000-8000-000000000002",number="CTR-2027-1000001",ref="PETATOE-"+"a".repeat(64),plan={branch_id:1,client_id:17,amount:"1035.00",currency_code:"SAR",payment_method:"manual_payment_20",treasury_id:2,status:1,date:"2027-01-01",transaction_id:"fixture",notes:notes.contractReceiptNotes(number,rid)};
 const scope={ready:true,contractId:cid,contractNumber:number,clientId:17,contractValue:"1035.00",pendingReceiptCount:0,knownReceipts:[{remoteId:100,contractId:cid,plan}],sessions:[{ordinal:1,state:"linked",remoteId:200,amount:"207.00",protected:true},...[2,3,4,5].map(ordinal=>({ordinal,state:"unissued",remoteId:null,amount:"207.00",protected:false}))],refundEvidence:[]};
 const receiptRow={...plan,id:100,invoice_id:null};
 const invoice=(paid)=>({id:200,client_id:17,branch_id:1,currency_code:"SAR",type:0,draft:0,deleted_at:null,summary_total:207,summary_paid:paid,summary_unpaid:207-paid,summary_refund:0,summary_credit_note:0,e_invoice_status:"Valid",po_number:ref,notes:notes.collectionInvoiceNotes({reference:ref,contractSession:{contractNumber:number,ordinal:1,sessionCount:5}})});
 const pay=(amount,over={})=>({id:300,invoice_id:200,client_id:null,branch_id:1,currency_code:"SAR",payment_method:"client_credit",status:1,treasury_id:1,amount,...over});
 const rows=[];
 for(const [name,inv,pays,expected] of [["full",invoice(207),[pay(207)],true],["partial",invoice(100),[pay(100)],true],["unpaid",invoice(0),[],true],["wrong_method",invoice(207),[pay(207,{payment_method:"cash"})],false],["wrong_branch",invoice(207),[pay(207,{branch_id:2})],false],["wrong_treasury",invoice(207),[pay(207,{treasury_id:2})],false],["duplicate",invoice(207),[pay(100),pay(107)],false],["over",invoice(207),[pay(208)],false],["missing",invoice(207),[],false]]){
  const r=observePooledCredit(scope,[inv],[receiptRow],pays,{reportOnly:true});
  rows.push({name,pass:expected?r.observed===true&&r.sessionCredit===Number(inv.summary_paid).toFixed(2)&&r.writeAttempts===0&&r.availableCredit===null&&r.allocationAllowed===false:r.observed!==true});
 }
 const legacy=observePooledCredit(scope,[invoice(207)],[receiptRow],[pay(207)]);rows.push({name:"legacy_guard_preserved",pass:legacy.observed!==true});
 const t={readClientInvoicesForReceipt:async()=>[invoice(207)],readClientPaymentsForReceipt:async()=>[receiptRow],readClientCreditPayments:async()=>[pay(207)],readContractLedger:async()=>({customerCredit:"828.00",customerDebit:"0.00",rows:[]})};
 const handler=createPooledCreditHandler({authenticate:async()=>cid,scope:async()=>scope,transportFor:()=>t});
 const out=(await handler({action:"contract_pooled_credit_audit",contractId:cid,reportOnly:true},"fixture")).data;
 rows.push({name:"report_action",pass:out.observed===true&&out.customerLedger?.credit==="828.00"&&out.balance===undefined&&out.availableCredit===null&&out.writeAttempts===0});
 const denied=(await handler({action:"contract_pooled_credit_audit",contractId:cid,reportOnly:false},"fixture")).data;rows.push({name:"invalid_mode",pass:denied.observed!==true});
 const unauthorized=createPooledCreditHandler({authenticate:async()=>null,scope:async()=>{throw Error("unexpected")},transportFor:()=>{throw Error("unexpected")}});
 rows.push({name:"unauthorized",pass:(await unauthorized({action:"contract_pooled_credit_audit",contractId:cid,reportOnly:true},"fixture")).data.observed!==true});
 return rows;
}
const dir='supabase/functions/daftra-execution/';verify(...['p10-pooled-credit.mjs','p10-document-notes.mjs','p10-receipt-candidate.mjs','p10-contract-balance.mjs'].map(n=>fs.readFileSync(dir+n,'utf8'))).then(r=>{assert.deepEqual(r.filter(x=>!x.pass),[]);console.log('P10_RECON_REPORT_PASS '+r.length)}).catch(e=>{console.error(e);process.exitCode=1});
