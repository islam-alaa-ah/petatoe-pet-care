// One explicitly approved pilot only. No customer creation or financial transport.
import {reviewCustomer} from './customer-preflight.mjs';
export const PILOT=Object.freeze({issueRequestId:'536a223a-101a-4d69-8880-1a60835125fc',actorId:'49d86d35-3cb9-49dd-9c59-ed6edcc8a3aa',crmId:'a14e7f81-bcb7-4f0a-b9cd-b37ddd6aaa5b',remoteId:'557',name:'Becky Williams',phone:'0557744623',snapshotHash:'dce650f5747ac3de83358618b3fca7cd63b82701f384a0bfa98cde19aa572ae9'});
const fp=x=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const result=(status,reason,extra={})=>({code:'P090607D_PILOT_CUSTOMER_LINK',status,reason,...extra,dispatchAllowed:false,financialActivationApproved:false,localConfirmationAllowed:false,daftraWrites:0,invoiceWrites:0,paymentWrites:0,retryAllowed:false});
export function validPilotScope(s){return s?.code==='P090607D_PILOT_LINK_SCOPE'&&s.issueRequestId===PILOT.issueRequestId&&s.actorId===PILOT.actorId&&s.crmId===PILOT.crmId&&s.name===PILOT.name&&s.phone===PILOT.phone&&s.normalizedPhone===PILOT.phone&&(s.secondaryPhone===null||s.secondaryPhone==='')&&s.snapshotHash===PILOT.snapshotHash&&s.mode==='manual'&&s.revision===4&&[null,PILOT.remoteId].includes(s.linkedId)&&fp(s.reviewHash)&&s.dispatchAllowed===false;}
export async function runPilotCustomerLink({commit=false}={},ports={}){
 if(typeof commit!=='boolean'||typeof ports.readScope!=='function'||typeof ports.saveLink!=='function'||typeof ports.adapter?.read!=='function')return result('HOLD','CONFIG_HOLD',{localWriteAttempts:0});
 let localWriteAttempts=0;
 try{
  const s=await ports.readScope();if(!validPilotScope(s))return result('HOLD','SCOPE_HOLD',{localWriteAttempts});
  // Verify the exact remote ID, not merely an unidentified candidate. This does
  // not assert a local link: linkedId is deliberately supplied as a hypothesis.
  // Also flag short/format-corrupted versions of the exact pilot number on
  // another remote record. The legacy matcher accepts only valid phone forms.
  let remoteConflict=false,remoteExact=false;
  const digits=v=>typeof v==='string'?v.replace(/[٠-٩]/g,c=>String(c.charCodeAt(0)-1632)).replace(/[۰-۹]/g,c=>String(c.charCodeAt(0)-1776)).replace(/[^0-9]/g,''):'';
  const pilotDigits=new Set(['0557744623','557744623','966557744623','00966557744623']);
  const adapter={read:async(...args)=>{const response=await ports.adapter.read(...args);for(const row of Array.isArray(response?.data?.data)?response.data.data:[]){const c=row?.Client;if(c&&String(c.id)!==PILOT.remoteId&&[c.phone1,c.phone2].some(v=>pilotDigits.has(digits(v))))remoteConflict=true;if(c&&String(c.id)===PILOT.remoteId&&c.business_name===PILOT.name&&c.phone2===PILOT.phone&&String(c.branch_id)==='1'&&String(c.suspend)==='0')remoteExact=true;}return response;}};
  const proof=await reviewCustomer({...s,linkedId:PILOT.remoteId},adapter);
  if(remoteConflict)return result('HOLD','REMOTE_PHONE_CONFLICT',{localWriteAttempts});
  if(proof.status==='LINK_VERIFIED'&&!remoteExact)return result('HOLD','REMOTE_EXACT_RECORD_HOLD',{localWriteAttempts});
  if(proof.status!=='LINK_VERIFIED'||proof.customerRemoteVerified!==true||proof.searchComplete!==true||proof.matchCount!==1||!Number.isSafeInteger(proof.scannedCount)||proof.scannedCount<1||proof.scannedCount>1200)return result('HOLD',proof.status||'REMOTE_REVIEW_HOLD',{localWriteAttempts,remoteSearchComplete:proof.searchComplete===true});
  const current=await ports.readScope();if(!validPilotScope(current)||current.reviewHash!==s.reviewHash||current.linkedId!==s.linkedId)return result('HOLD','SCOPE_CHANGED',{localWriteAttempts});
  const evidence={customerRemoteVerified:true,scannedCount:proof.scannedCount,matchCount:1};
  if(s.linkedId===PILOT.remoteId)return result('VERIFIED','ALREADY_LINKED',{...evidence,localWriteAttempts,linkSaved:true});
  if(!commit)return result('REVIEW_READY','EXACT_IDENTITY_MATCH',{...evidence,localWriteAttempts,linkSaved:false});
  localWriteAttempts++;
  const saved=await ports.saveLink(s.reviewHash,proof.scannedCount);
  if(saved?.code!=='P090607D_PILOT_LINK_SAVED'||saved?.linkSaved!==true||saved.daftraWrites!==0||saved.invoiceWrites!==0||saved.dispatchAllowed!==false)return result('HOLD','SAVE_RESULT_UNKNOWN',{...evidence,localWriteAttempts});
  const final=await ports.readScope();if(!validPilotScope(final)||final.linkedId!==PILOT.remoteId)return result('HOLD','SAVE_READBACK_REQUIRED',{...evidence,localWriteAttempts});
  return result('VERIFIED','LINK_SAVED',{...evidence,localWriteAttempts,linkSaved:true,inserted:saved.inserted,totalLinks:saved.totalLinks});
 }catch{return result('HOLD',localWriteAttempts?'SAVE_RESULT_UNKNOWN':'REVIEW_UNAVAILABLE',{localWriteAttempts});}
}
