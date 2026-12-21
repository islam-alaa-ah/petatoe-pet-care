import {contractReceiptNotes} from './p10-document-notes.mjs';
// Server-side durable receipt orchestration. External calls only through trusted adapter.
const id=x=>Number.isSafeInteger(x)&&x>0;
function minor(s){if(typeof s!=="string"||!/^\d{1,10}\.\d{2}$/.test(s))throw Error("INVALID_AMOUNT");return Number(s.replace(".",""))}
const validDate=v=>typeof v==="string"&&/^\d{4}-\d{2}-\d{2}$/.test(v)&&Number.isFinite(Date.parse(v+"T00:00:00Z"))&&new Date(v+"T00:00:00Z").toISOString().slice(0,10)===v;
export function prepareClientReceipt(e,r){
 if(!e||!r||r.verified!==true||!id(r.client_id)||!id(r.treasury_id)||!id(r.branch_id)||r.currency_code!=="SAR"||e.method!==r.method||!id(r.link_revision)||typeof r.remote_method!=="string"||!r.remote_method.trim())throw Error("UNVERIFIED_ROUTE");
 if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(e.id)||minor(e.amount)<=0||!validDate(e.received_date)||typeof e.reference!=="string"||!e.reference.trim())throw Error("INVALID_EVIDENCE");
 return Object.freeze({branch_id:r.branch_id,client_id:r.client_id,amount:e.amount,currency_code:"SAR",payment_method:r.remote_method,treasury_id:r.treasury_id,status:1,date:e.received_date,transaction_id:e.reference,notes:contractReceiptNotes(e.contract_number,e.id)});
}
// Daftra may return numeric IDs/amounts as strings and a midnight timestamp.
 // A payment attached to an invoice is NOT a verified on-account deposit.
export function normalizeReceiptReadback(plan,observed){
 if(!observed||!Object.hasOwn(observed,"invoice_id")||observed.invoice_id!==null)return null;
 try{
  const remoteId=Number(observed.id);
  if(!/^[1-9]\d{0,14}$/.test(String(observed.id))||!id(remoteId))return null;
  for(const k of ["client_id","branch_id","treasury_id","status"])if(!/^[0-9]+$/.test(String(observed[k]))||String(observed[k])!==String(plan[k]))return null;
  for(const k of ["currency_code","payment_method","transaction_id","notes"])if(typeof observed[k]!=="string"||observed[k]!==plan[k])return null;
  if(observed.date!==plan.date&&observed.date!==plan.date+" 00:00:00")return null;
  const raw=String(observed.amount);
  if(!/^\d{1,10}(?:\.\d{1,2})?$/.test(raw)||minor(Number(raw).toFixed(2))!==minor(plan.amount))return null;
  return {...plan,id:remoteId,invoice_id:null};
 }catch{return null}
}
export function verifyReceiptReadback(plan,observed){return normalizeReceiptReadback(plan,observed)!==null}
// Requires an atomic persistent worker port. Never blindly resend a claimed operation.
export async function runReceiptCandidate({plan,operationId,port,adapter,dispatchApproved=false}){
 if(!dispatchApproved)return {state:"held",writeAttempts:0};
 const state=await port.claim(operationId,plan);
 if(state.kind==="held")return {state:"held",writeAttempts:0};
 if(state.kind==="verified")return {state:"verified",id:state.remoteId,writeAttempts:0};
 if(state.kind!=="fresh"){
  const found=await adapter.findByMarker(plan.notes,plan.branch_id);
  if(found.complete===true&&Array.isArray(found.rows)&&found.rows.length===1&&verifyReceiptReadback(plan,found.rows[0])){
   const proof=normalizeReceiptReadback(plan,found.rows[0]);await port.verify(operationId,proof);return {state:"verified",id:proof.id,writeAttempts:0};
  }return {state:"review",writeAttempts:0};
 }
 try{
  const response=await adapter.recordClientPayment(plan,state);
  if(!id(response?.created_id)){await port.unknown(operationId);return {state:"review",writeAttempts:1}}
  const observed=await adapter.getClientPayment(response.created_id,plan.branch_id);
  const proof=normalizeReceiptReadback(plan,observed);
  if(!proof||proof.id!==response.created_id){await port.unknown(operationId);return {state:"review",writeAttempts:1}}
  await port.verify(operationId,proof);return {state:"verified",id:proof.id,writeAttempts:1};
 }catch{await port.unknown(operationId);return {state:"review",writeAttempts:1}}
}
