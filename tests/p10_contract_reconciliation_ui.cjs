const fs=require('node:fs');const assert=require('node:assert/strict');
function verify(source){
 const start=source.indexOf("function contractReconciliationRows("),end=source.indexOf("\nfunction init(core)",start);
 if(start<0||end<0)return {pass:0,total:16};
 const {contractReconciliationRows,filterContractRows}=new Function(source.slice(start,end)+";return {contractReconciliationRows,filterContractRows};")();
 const b={state:"calculated",source:"petatoe_contract",dispatch_allowed:false,contract_value:"1035.00",received:"1035.00",receipt_matched:"1035.00",receipt_pending:"0.00",billed:"207.00",applied:"207.00",remaining_credit:"828.00",invoice_due:"0.00",remaining_contract_payments:"0.00",unbilled:"828.00",invoice_count:1,pending_issue_count:0};
 const r={state:"review",observed:true,reason:"P10_POOLED_DOCUMENTS_OBSERVED",writeAttempts:0,availableCredit:null,refundDue:null,allocationAllowed:false,refundAllowed:false,financialPostingVerified:false,dispatchAllowed:false,retryAllowed:false,contractReceiptTotal:"1035.00",sessionGross:"207.00",sessionCredit:"207.00",sessionOutstanding:"0.00",otherCredit:"0.00",otherOutstanding:"0.00",pendingReceiptCount:0,reviewCount:0,linkedCount:1,unissuedCount:4,customerLedger:{credit:"828.00",debit:"0.00"},asOf:"2027-01-01T12:00:00.000Z"};
 const full=contractReconciliationRows(b,r),part=contractReconciliationRows(b,{...r,sessionCredit:"100.00",sessionOutstanding:"107.00"}),empty=contractReconciliationRows(b,null),hold=contractReconciliationRows({...b,received:"999.00"},r),pending=contractReconciliationRows(b,{...r,pendingReceiptCount:1}),other=contractReconciliationRows(b,{...r,otherCredit:"50.00"}),bad=contractReconciliationRows(b,{...r,writeAttempts:1}),badTotal=contractReconciliationRows(b,{...r,sessionCredit:"208.00"}),unknownLedger=contractReconciliationRows(b,{...r,customerLedger:null});
 const items=[{contract_number:"CTR-2027-1000001",contract_type:"Alice",status:"نشط"},{contract_number:"CTR-2027-1000002",contract_type:"Bob",status:"ملغى"}];
 const checks=[full.state==="observed"&&full.rows[3][2]===82800&&full.rows[4][2]===0,part.state==="difference"&&part.rows[2][2]===10000&&part.rows[4][2]===10700,empty.state==="local_only"&&empty.rows.every(x=>x[0]==="contract_value"?x[2]===103500:x[2]===null),hold.state==="hold",pending.state==="review",other.state==="review",bad.state==="local_only",badTotal.state==="local_only",unknownLedger.state==="review",filterContractRows(items,"ALICE","").length===1,filterContractRows(items,"","ملغى")[0]===items[1],contractReconciliationRows(b,{...r,customerLedger:{credit:"800.00",debit:"0.00"}}).state==="review"&&contractReconciliationRows(b,{...r,customerLedger:{credit:"800.00",debit:"0.00"}}).ledgerDelta===-2800,
 full.rows.some(x=>x[0]==="contract_value"&&x[1]===103500&&x[2]===103500),
 full.rows.some(x=>x[0]==="unbilled"&&x[1]===82800&&x[2]===82800),
 empty.rows.some(x=>x[0]==="contract_value"&&x[1]===103500&&x[2]===103500)&&empty.rows.some(x=>x[0]==="unbilled"&&x[2]===null),
 contractReconciliationRows(b,{...r,sessionGross:"1200.00",sessionCredit:"1000.00",sessionOutstanding:"200.00"}).state==="review"];
 return {pass:checks.filter(Boolean).length,total:checks.length,checks};
}
const r=verify(fs.readFileSync('assets/js/contracts-workspace.mjs','utf8'));assert.equal(r.pass,r.total);console.log('P10_RECON_UI_PASS '+r.pass+'/'+r.total);
