// Server-side candidate interface only. No live adapter or credentials.
const id=x=>Number.isSafeInteger(x)&&x>0;
function minor(s){if(typeof s!=="string"||!/^\d{1,10}\.\d{2}$/.test(s))throw Error("INVALID_AMOUNT");return Number(s.replace(".",""))}
export function prepareClientReceipt(e,r){
 if(!e||!r||r.verified!==true||!id(r.client_id)||!id(r.treasury_id)||!id(r.branch_id)||r.currency_code!=="SAR"||e.method!==r.method||!id(r.link_revision)||typeof r.remote_method!=="string"||!r.remote_method.trim())throw Error("UNVERIFIED_ROUTE");
 if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(e.id)||minor(e.amount)<=0||!/^\d{4}-\d{2}-\d{2}$/.test(e.received_date)||typeof e.reference!=="string"||!e.reference.trim())throw Error("INVALID_EVIDENCE");
 return Object.freeze({branch_id:r.branch_id,client_id:r.client_id,amount:e.amount,currency_code:"SAR",payment_method:r.remote_method,treasury_id:r.treasury_id,status:1,date:e.received_date,transaction_id:e.reference,notes:"PETATOE-P10:"+e.id});
}
export function verifyReceiptReadback(plan,observed){
 if(!observed||!id(observed.id))return false;
 try{return ["client_id","branch_id","currency_code","payment_method","treasury_id","status","date","transaction_id","notes"].every(k=>observed[k]===plan[k])&&minor(observed.amount)===minor(plan.amount)}catch{return false}
}
// Requires an atomic persistent worker port. Never blindly resend a claimed operation.
export async function runReceiptCandidate({plan,operationId,port,adapter,dispatchApproved=false}){
 if(!dispatchApproved)return {state:"held",writeAttempts:0};
 const state=await port.claim(operationId,plan);
 if(state.kind==="held")return {state:"held",writeAttempts:0};
 if(state.kind==="verified")return {state:"verified",id:state.remoteId,writeAttempts:0};
 if(state.kind!=="fresh"){
  const found=await adapter.findByMarker(plan.notes,plan.branch_id);
  if(found.complete===true&&Array.isArray(found.rows)&&found.rows.length===1&&verifyReceiptReadback(plan,found.rows[0])){
   await port.verify(operationId,found.rows[0]);return {state:"verified",id:found.rows[0].id,writeAttempts:0};
  }return {state:"review",writeAttempts:0};
 }
 try{
  const response=await adapter.recordClientPayment(plan);
  if(!id(response?.created_id)){await port.unknown(operationId);return {state:"review",writeAttempts:1}}
  const observed=await adapter.getClientPayment(response.created_id,plan.branch_id);
  if(observed?.id!==response.created_id||!verifyReceiptReadback(plan,observed)){await port.unknown(operationId);return {state:"review",writeAttempts:1}}
  await port.verify(operationId,observed);return {state:"verified",id:observed.id,writeAttempts:1};
 }catch{await port.unknown(operationId);return {state:"review",writeAttempts:1}}
}
