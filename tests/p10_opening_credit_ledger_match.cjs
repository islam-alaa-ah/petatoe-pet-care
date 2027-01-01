const fs=require('node:fs');const assert=require('node:assert/strict');
async function verifyLedger(edge,ui){
 const H=new Function("verifyReceiptReadback","calculateContractRefundEstimate","collectionInvoiceNotes","contractReceiptNotes",edge.replace(/^import .*;\r?$/gm,"").replace(/\bexport (?=(?:async )?function)/g,"")+"\nreturn createPooledCreditHandler;")(()=>{throw Error("not needed")},()=>{throw Error("not needed")},()=>{throw Error("not needed")},()=>{throw Error("not needed")});
 const cid="00000000-0000-4000-8000-000000000001",base={ready:false,ledgerReportReady:true,contractId:cid,clientId:429,singleActiveContract:true,reason:"P10_OPENING_CREDIT_LEDGER_REVIEW_REQUIRED"},request={action:"contract_pooled_credit_audit",contractId:cid,reportOnly:true};
 const results=[];let reads=0;
 const handler=(s=()=>base,l=()=>({customerCredit:"1164.00",customerDebit:"0.00",rows:[]}),auth=()=>cid)=>H({authenticate:async()=>auth(),scope:async()=>s(),transportFor:()=>({readContractLedger:async()=>{reads++;return l()}})});
 const out=(await handler()(request,"fixture")).data;
 results.push(["historical credit live ledger read",out.observed===true&&out.ledgerOnly===true&&out.customerLedger?.credit==="1164.00"&&out.writeAttempts===0&&out.allocationAllowed===false&&reads===2]);
 results.push(["legacy audit remains blocked",(await handler()({action:request.action,contractId:cid},"fixture")).data.observed!==true]);
 results.push(["wrong contract denied",(await handler(()=>({...base,contractId:"wrong"}))(request,"fixture")).data.observed!==true]);
 results.push(["unauthorized denied",(await handler(()=>base,undefined,()=>null)(request,"fixture")).data.observed!==true]);
 let n=0;results.push(["scope changed denied",(await handler(()=>({...base,singleActiveContract:++n===1}))(request,"fixture")).data.observed!==true]);
 n=0;results.push(["ledger changed denied",(await handler(()=>base,()=>({customerCredit:++n===1?"1164.00":"1100.00",customerDebit:"0.00"}))(request,"fixture")).data.observed!==true]);
 results.push(["invalid ledger denied",(await handler(()=>base,()=>({customerCredit:"1164.00",customerDebit:"1.00"}))(request,"fixture")).data.observed!==true]);
 const start=ui.indexOf("function contractReconciliationRows("),end=ui.indexOf("\nfunction init(core)",start);
 const model=new Function(ui.slice(start,end)+";return contractReconciliationRows;")();
 const b={state:"calculated",source:"petatoe_contract",dispatch_allowed:false,contract_value:1164,received:1164,receipt_matched:1164,receipt_pending:0,billed:0,applied:0,remaining_credit:1164,invoice_due:0,remaining_contract_payments:0,unbilled:1164,invoice_count:0,pending_issue_count:0};
 const fixture={state:"review",observed:true,ledgerOnly:true,singleActiveContract:true,reason:"P10_OPENING_CREDIT_LEDGER_OBSERVED",writeAttempts:0,availableCredit:null,refundDue:null,allocationAllowed:false,refundAllowed:false,financialPostingVerified:false,dispatchAllowed:false,retryAllowed:false,customerLedger:{credit:"1164.00",debit:"0.00"},asOf:"2027-01-01T12:00:00Z"};
 const m=model(b,fixture),diff=model(b,{...fixture,customerLedger:{credit:"1100.00",debit:"0.00"}}),multi=model(b,{...fixture,singleActiveContract:false}),debit=model(b,{...fixture,customerLedger:{credit:"0.00",debit:"100.00"}}),pending=model({...b,pending_issue_count:1},fixture);
 results.push(["balance row actual amount",m.state==="ledger_match"&&m.rows.find(x=>x[0]==="remaining")[2]===116400&&m.ledgerDelta===0]);
 results.push(["unverified document values not fabricated",m.rows.filter(x=>!["remaining","contract_value"].includes(x[0])).every(x=>x[2]===null)]);
 results.push(["difference shown",diff.state==="ledger_difference"&&diff.ledgerDelta===-6400]);
 results.push(["multiple contracts not attributed",multi.state==="ledger_review"&&multi.rows.find(x=>x[0]==="remaining")[2]===null&&multi.ledgerDelta===null]);
 results.push(["debit not hidden",debit.state==="ledger_difference"&&debit.ledgerDelta===-126400]);
 results.push(["pending local issue flagged",pending.state==="ledger_review"]);
 results.push(["unsafe response rejected",model(b,{...fixture,allocationAllowed:true}).state==="local_only"]);
 return results;
}
verifyLedger(fs.readFileSync('supabase/functions/daftra-execution/p10-pooled-credit.mjs','utf8'),fs.readFileSync('assets/js/contracts-workspace.mjs','utf8')).then(r=>{assert.deepEqual(r.filter(x=>!x[1]),[]);console.log('P10_LEDGER_MATCH_PASS '+r.length)}).catch(e=>{console.error(e);process.exitCode=1});
