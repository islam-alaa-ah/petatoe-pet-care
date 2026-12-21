import {verifyAccountRefundEvidence} from './p10-account-refund-evidence.mjs';
// Read-only candidate. No POST, retry or local financial finalization.
export async function recoverAccountRefund(candidate,expectedId,reader,verify){
 const id=x=>["number","string"].includes(typeof x)&&/^[1-9]\d{0,14}$/.test(String(x));
 const stop=(status,expenseId=null,journalId=null)=>({status,expenseId,journalId,dispatchAllowed:false,retryAllowed:false,refundAllowed:false,financialPostingVerified:false,writeAttempts:0});
 const p=candidate?.plan;
 if(candidate?.state!=="candidate"||candidate.dispatchAllowed!==false||!p||p.branchId!==1||p.currency!=="SAR"||typeof p.operationId!=="string"||!/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(p.operationId)||typeof p.note!=="string"||!p.note.endsWith("PETATOE-P10-REFUND:"+p.operationId)||(expectedId!==null&&!id(expectedId)))return stop("scope_hold");
 const marker="PETATOE-P10-REFUND:"+p.operationId;
 const scan=async()=>{
  // The adapter must prove pagination coverage; a search alone does not prove absence.
  const s=await reader.readExpenseReferences(marker,1);
  if(s?.complete!==true||!Array.isArray(s.rows)||s.rows.length>1000||s.rows.some(r=>!id(r?.id)||typeof r.note!=="string"||String(r.branch_id)!=="1")||new Set(s.rows.map(r=>String(r.id))).size!==s.rows.length)return {status:"coverage_hold"};
  const hits=s.rows.filter(r=>r.note.includes(marker));
  if(!hits.length)return {status:"not_visible"};
  if(hits.length!==1||hits[0].note!==p.note||(expectedId!==null&&String(hits[0].id)!==String(expectedId)))return {status:"reference_conflict"};
  const remoteId=Number(hits[0].id);
  const e=await reader.readExpenseDetail(remoteId,1);
  if(!e||String(e.id)!==String(remoteId)||e.note!==p.note)return {status:"detail_hold"};
  const j=await reader.readExpenseJournals(remoteId,1);
  if(j?.complete!==true||!Array.isArray(j.rows))return {status:"journal_coverage_hold"};
  const v=verify(candidate,remoteId,[e],j.rows);
  if(v?.status!=="document_journal_structure_match"||String(v.expenseId)!==String(remoteId)||!id(v.journalId)||v.dispatchAllowed!==false||v.financialPostingVerified!==false)return {status:"evidence_hold"};
  return {status:"match",remoteId,journalId:Number(v.journalId),detail:e,journals:j.rows,reference:hits[0]};
 };
 try{
  const first=await scan();
  if(first.status!=="match")return stop(first.status);
  const second=await scan();
  if(second.status!=="match"||JSON.stringify(first)!==JSON.stringify(second))return stop("changed_or_incomplete");
  return stop("observed_twice",first.remoteId,first.journalId);
 }catch{return stop("read_hold")}
}
export const observeAccountRefundRecovery=(candidate,expectedId,reader)=>recoverAccountRefund(candidate,expectedId,reader,verifyAccountRefundEvidence);
