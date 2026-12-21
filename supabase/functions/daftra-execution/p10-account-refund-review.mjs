// Review-only bridge. The server derives all financial fields from the private ledger.
export function createAccountRefundReviewHandler({authenticate,scope,transportFor,build,recover}){
 const uuid=x=>typeof x==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
 const id=x=>["number","string"].includes(typeof x)&&/^[1-9]\d{0,14}$/.test(String(x));
 const response=(status,observed=false)=>({http:200,data:{state:"review",status,observed,availableCredit:null,refundDue:null,dispatchAllowed:false,retryAllowed:false,refundAllowed:false,financialPostingVerified:false,writeAttempts:0}});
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
   const observed=await recover(candidate,null,t);
   if(JSON.stringify(a)!==JSON.stringify(await scope(actor,body.contractId)))return response("scope_changed");
   if(observed?.dispatchAllowed!==false||observed.retryAllowed!==false||observed.refundAllowed!==false||observed.financialPostingVerified!==false||observed.writeAttempts!==0)return response("evidence_hold");
   const allowed=["not_visible","coverage_hold","reference_conflict","detail_hold","journal_coverage_hold","evidence_hold","changed_or_incomplete","read_hold","scope_hold"];
   return observed.status==="observed_twice"?response("document_observed",true):response(allowed.includes(observed.status)?observed.status:"evidence_hold");
  }catch{return response("read_hold")}
 };
}
