import assert from 'node:assert/strict';
import {isMultiServiceV2,verifyMultiIssueDate} from '../supabase/functions/daftra-execution/multi-service-v2.mjs';
const make=(executionDate,issueDate)=>({schemaVersion:2,intent:{branchId:"1",executionDate,issueDate,invoiceDate:issueDate,roundingContract:"MULTI_SERVICE_EXACT_4DP",net:"200",gross:"230",vat:"30",lines:["11","12"].map(productId=>({productId,netUnit:"100",grossUnit:"115",quantity:"1",taxId:"1",stock:false,expectedType:"2",approvedUnitBasis:null}))},paymentEvents:[{amount:"230",method:"bank",treasuryId:"2",date:executionDate}]});
for(const [date,ok] of [["2026-12-20",true],["2026-12-19",true],["2026-12-01",true],["2026-12-21",false],["2026-11-30",false],["2026-02-30",false]]){
 const p=make(date,"2026-12-20");
 assert.equal(isMultiServiceV2(p),ok);
 assert.equal(verifyMultiIssueDate(p,{date:"2026-12-20",issue_date:"2026-12-20",submission_date:"2026-12-20 16:00:00"}),ok);
}
for(const change of [p=>p.intent.invoiceDate=p.intent.executionDate,p=>p.paymentEvents[0].date=p.intent.issueDate,p=>p.paymentEvents[0].amount="229",p=>p.intent.lines[0].stock=true,p=>p.intent.lines[0].productId="12",p=>p.intent.vat="31"]){
 const p=make("2026-12-10","2026-12-20");change(p);assert.equal(isMultiServiceV2(p),false);
}
console.log("18 assertions PASS");
