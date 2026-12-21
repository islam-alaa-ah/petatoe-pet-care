// Review-only bridge. The server derives all financial fields from the private ledger.
export function createAccountRefundReviewHandler({authenticate,scope,transportFor,build,recover,persist}){
 const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
 const id=x=>["number","string"].includes(typeof x)&&/^[1-9]\d{0,14}$/.test(String(x));
 const response=(status,observed=false,saved=false)=>({http:200,data:{state:"review",status,observed,saved,availableCredit:null,refundDue:null,dispatchAllowed:false,retryAllowed:false,refundAllowed:false,financialPostingVerified:false,writeAttempts:0}});
 return async(body,token)=>{
  if(!body||Object.keys(body).sort().join(",")!=="action,contractId"||body.action!=="contract_account_refund_audit"||!uuid(body.contractId))return response("input_hold");
  try{
   const actor=await authenticate(token);if(!uuid(actor))return response("auth_hold");
   const a=await scope(actor,body.contractId);
   if(a?.contractId!==body.contractId)return response("scope_hold");
   if(a.state==="not_registered")return response("not_registered");
   if(a.state!=="review_hold"||!uuid(a.operationId)||!id(a.clientId)||!id(a.treasuryId))return response("scope_hold");
   const t=transportFor();
   const client=await t.readAccountsByEntity("client",String(a.clientId)),treasury=await t.readAccountsByEntity("treasury",String(a.treasuryId));
   const candidate=build(a,client,treasury);
   if(candidate?.state!=="candidate"||candidate.dispatchAllowed!==false)return response("candidate_hold");
   const expected=a.observedExpenseId??null;
   if(expected!==null&&!id(expected))return response("scope_hold");
   const observed=await recover(candidate,expected,t);
   if(JSON.stringify(a)!==JSON.stringify(await scope(actor,body.contractId)))return response("scope_changed");
   if(observed?.dispatchAllowed!==false||observed.retryAllowed!==false||observed.refundAllowed!==false||observed.financialPostingVerified!==false||observed.writeAttempts!==0)return response("evidence_hold");
   const allowed=["not_visible","coverage_hold","reference_conflict","detail_hold","journal_coverage_hold","evidence_hold","changed_or_incomplete","read_hold","scope_hold"];
   if(observed.status!=="observed_twice")return response(allowed.includes(observed.status)?observed.status:"evidence_hold");
   if(!id(observed.expenseId)||!id(observed.journalId)||(expected!==null&&String(expected)!==String(observed.expenseId)))return response("evidence_hold");
   if(typeof persist!=="function")return response("observation_save_hold",true);
   try{
    const s=await persist(actor,body.contractId,a,observed.expenseId,observed.journalId);
    if(s?.state!=="observed"||s.operationId!==a.operationId||String(s.expenseId)!==String(observed.expenseId)||String(s.journalId)!==String(observed.journalId)||s.dispatchAllowed!==false||s.refundAllowed!==false||s.financialPostingVerified!==false)return response("observation_save_hold",true);
    return response("document_observed",true,true);
   }catch{return response("observation_save_hold",true)}
  }catch{return response("read_hold")}
 };
}
