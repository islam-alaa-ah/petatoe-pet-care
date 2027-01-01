const fs=require('node:fs');const assert=require('node:assert/strict');
function verify(src){
 const start=src.indexOf("function openingCreditDisplayModel("),end=src.indexOf("\nfunction init(core)",start);
 if(start<0||end<0)return {passed:0,total:6};
 const model=new Function(src.slice(start,end)+";return openingCreditDisplayModel;")();
 const a={opening_credit_total:"6210.00",opening_credit_evidence:[{source_kind:"income",source_number:"000025",source_date:"2026-12-10",journal_number:"004611",amount:"3450.00",approved_at:"2027-01-01T17:00:00Z"},{source_kind:"refund_receipt",source_number:"00014",source_date:"2026-12-29",journal_number:"004610",amount:"2760.00",approved_at:"2027-01-01T17:00:00Z"}]};
 const good=model(a), checks=[good?.amount===621000&&good.rows.length===2&&good.rows[1].kind==="refund_receipt",model({...a,opening_credit_total:"6209.00"})===null,model({...a,opening_credit_evidence:[a.opening_credit_evidence[0],a.opening_credit_evidence[0]]})===null,model({opening_credit_total:"0",opening_credit_evidence:[]})?.amount===0,model({...a,opening_credit_evidence:[{...a.opening_credit_evidence[0],source_kind:"cash"},a.opening_credit_evidence[1]]})===null,model({})?.amount===0];
 return {passed:checks.filter(Boolean).length,total:checks.length};
}
const r=verify(fs.readFileSync('assets/js/contracts-workspace.mjs','utf8'));assert.equal(r.passed,r.total);console.log('P10_OPENING_CREDIT_UI_PASS '+r.passed+'/'+r.total);
