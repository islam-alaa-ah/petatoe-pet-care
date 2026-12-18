// INTERNAL ONLY. No HTTP route, credentials, SQL grants or production adapter.
// Ports must be implemented on the server, not from browser data. Each mutation
// must atomically check live-mode authorization and CAS (id, revision, fingerprint).
// A claim must commit BEFORE any external write; an ambiguous claim never sends.
// No retry of a sent_unknown/hold operation, even if no remote candidate is found.
import {validateStoredIntent} from './remote-invoice-readback.mjs';
const uuid=x=>typeof x==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
// PostgreSQL jsonb_build_object returns bigint IDs and revisions as JSON numbers.
// Canonicalize strictly, without rounding, coercing objects, or accepting exponent/leading zeros.
const canonicalId=x=>{if(typeof x==='number'&&!Number.isSafeInteger(x))return null;if(typeof x!=='number'&&typeof x!=='string')return null;const v=String(x);return /^[1-9]\d{0,14}$/.test(v)?v:null;};
const id=x=>typeof x==='string'&&canonicalId(x)===x;
const canonicalRevision=x=>{if(typeof x!=='string'&&typeof x!=='number')return null;if(typeof x==='string'&&!/^(0|[1-9]\d*)$/.test(x))return null;const n=Number(x);return Number.isSafeInteger(n)&&n>=0?n:null;};
function normalizeSnapshot(s){if(!s||typeof s!=='object'||Array.isArray(s))return s;const r=canonicalRevision(s.ledgerRevision),remote=s.remoteId===null?null:canonicalId(s.remoteId);if(r===null||(s.remoteId!==null&&remote===null))return null;return {...s,ledgerRevision:r,remoteId:remote};}
function normalizeEvidence(e){if(!e||typeof e!=='object'||Array.isArray(e))return null;const r=canonicalRevision(e.ledgerRevision),remote=canonicalId(e.remoteId);return r===null||remote===null?null:{...e,ledgerRevision:r,remoteId:remote};}
function normalizeGate(g){if(!g||typeof g!=='object'||Array.isArray(g))return null;const revision=canonicalRevision(g.revision);return revision===null?null:{...g,revision};}

const fp=x=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const validRevision=x=>Number.isSafeInteger(x)&&x>=0;
const same=(a,b)=>a?.operationId===b?.operationId&&a?.fingerprint===b?.fingerprint&&a?.ledgerRevision===b?.ledgerRevision&&a?.ledgerState===b?.ledgerState&&a?.remoteId===b?.remoteId&&a?.scopeKey===b?.scopeKey;
const lock=(reason,extra={})=>({status:'HOLD',reason,...extra,retryAllowed:false});
const gates=['mappingApproved','customerRemoteVerified','quantitiesFinal','financialPlanVerified','collectionEvidenceVerified','remoteAbsenceProven','postingContractVerified','atomicReservationVerified'];
const proofs=['remoteReadComplete','contentMatch','remoteEvidenceVerified','paymentEvidenceVerified','financialPostingVerified','lifecycleVerified','zatcaVerified','linkedDocumentsVerified','unitEvidenceVerified','compoundDiscountVerified'];
const trueAll=(x,keys)=>keys.every(k=>x?.[k]===true);
const gateOK=g=>g?.mode==='live'&&g.financialActivationApproved===true&&g.actorAuthorized===true&&uuid(g.actorId)&&validRevision(g.revision);
const sameGate=(a,b)=>{b=normalizeGate(b);return gateOK(b)&&a.actorId===b.actorId&&a.revision===b.revision;};
const key=(s,g)=>({operationId:s.operationId,ledgerRevision:s.ledgerRevision,fingerprint:s.fingerprint,scopeKey:s.scopeKey,actorId:g.actorId,settingsRevision:g.revision});
function validSnapshot(s,scope){
 return s?.reason==='STORED_PLAN_INTEGRITY_PASS'&&s.plan?.requestId===scope.requestId&&s.plan?.anchorVisitId===scope.visitId&&uuid(s.operationId)&&fp(s.fingerprint)&&validRevision(s.ledgerRevision)&&/^visits:[a-f0-9]{64}$/.test(s.scopeKey)&&['reserved','sent_unknown','hold','remote_verified','complete'].includes(s.ledgerState)&&(['remote_verified','complete'].includes(s.ledgerState)?id(s.remoteId):s.remoteId===null)&&!!validateStoredIntent(s,scope.requestId,scope.visitId);
}
// All callbacks are injected only by a trusted server composition root. No request
// body can supply approvals, plan, remote ID, evidence, actor or ledger revision.
// reserveOrReadCommitted derives the canonical group and plan in a DB transaction;
// a replay may resume readback but cannot re-send an already claimed operation.
// claimCommitted must use existing ledger CAS and return the committed snapshot.
// verifyCommitted must revalidate/persist evidence with CAS in one DB transaction.
// completeLocalCommitted must lock and validate the same evidence and plan, update
// the local invoice/appointment link, and advance ledger to complete atomically.
export async function runInvoiceExecution(scope,ports){
 if(!uuid(scope?.requestId)||!uuid(scope?.visitId)||Object.keys(scope).length!==2)return lock('INVALID_SCOPE');
 const required=['readAuthorization','readCommitted','reserveOrReadCommitted','claimCommitted','sendOnce','readRemoteEvidence','verifyCommitted','completeLocalCommitted'];
 if(required.some(k=>typeof ports?.[k]!=='function'))return lock('EXECUTION_ADAPTERS_MISSING');
 let writeAttempts=0;
 const stop=(reason,extra={})=>lock(reason,{writeAttempts,...extra});
 try{
  const g=normalizeGate(await ports.readAuthorization(scope));if(!gateOK(g))return stop('LIVE_NOT_AUTHORIZED');
  const first=await ports.readCommitted(scope,g);
  let s=normalizeSnapshot(first);
  if(first===null){
   // Reservation readiness is checked by the trusted transaction, not by callers.
   if(!sameGate(g,await ports.readAuthorization(scope)))return stop('MODE_CHANGED');
   s=normalizeSnapshot(await ports.reserveOrReadCommitted(scope,g));
  }
  if(!validSnapshot(s,scope))return stop('STORED_PLAN_HOLD');
  if(s.ledgerState==='complete')return {status:'COMPLETE_RECHECK_REQUIRED',reason:'ALREADY_COMPLETE',writeAttempts,retryAllowed:false};
  if(s.ledgerState==='reserved'){
   if(!trueAll(s.readiness,gates))return stop('RESERVATION_EVIDENCE_HOLD');
   if(!sameGate(g,await ports.readAuthorization(scope)))return stop('MODE_CHANGED');
   const claim=await ports.claimCommitted(key(s,g));
   const c=normalizeSnapshot(claim?.snapshot);
   if(claim?.freshClaim!==true||!validSnapshot(c,scope)||c.operationId!==s.operationId||c.scopeKey!==s.scopeKey||c.fingerprint!==s.fingerprint||c.ledgerRevision!==s.ledgerRevision+1||c.ledgerState!=='sent_unknown')return stop('CLAIM_NOT_PROVEN');
   s=c;
   if(!sameGate(g,await ports.readAuthorization(scope)))return stop('CLAIMED_MODE_CHANGED');
   // The writer must independently check the mode and committed claim immediately
   // before POST; no implicit transport retries, not even on timeout or HTTP 5xx.
   writeAttempts++;
   try{await ports.sendOnce(s, key(s,g));}catch{return stop('SEND_RESULT_UNKNOWN');}
  }
  // For both new claims and recovery, remote response alone is never proof.
  // Read fresh committed snapshot before acquiring evidence; reject changed states.
  const current=normalizeSnapshot(await ports.readCommitted(scope,g));
  if(!validSnapshot(current,scope)||!same(s,current))return stop('LEDGER_CHANGED');
  s=current;
  if(!sameGate(g,await ports.readAuthorization(scope)))return stop('MODE_CHANGED');
  const evidenceMatches=(e,s)=>trueAll(e,proofs)&&e.operationId===s.operationId&&e.fingerprint===s.fingerprint&&e.scopeKey===s.scopeKey&&e.ledgerRevision===s.ledgerRevision&&id(e.remoteId)&&(s.remoteId===null||e.remoteId===s.remoteId);
  let e=normalizeEvidence(await ports.readRemoteEvidence(s,g));
  if(!evidenceMatches(e,s))return stop('REMOTE_EVIDENCE_HOLD');
  if(!sameGate(g,await ports.readAuthorization(scope)))return stop('MODE_CHANGED');
  if(s.ledgerState!=='remote_verified'){
   const v=normalizeSnapshot(await ports.verifyCommitted(key(s,g),e));
   if(!validSnapshot(v,scope)||v.operationId!==s.operationId||v.scopeKey!==s.scopeKey||v.fingerprint!==s.fingerprint||v.ledgerRevision!==s.ledgerRevision+1||v.ledgerState!=='remote_verified'||v.remoteId!==e.remoteId)return stop('VERIFY_NOT_PROVEN');
   s=v;
   // A verification advances the ledger revision. Evidence used for local completion
   // must bind to the new committed revision, not the previous sent_unknown revision.
   if(!sameGate(g,await ports.readAuthorization(scope)))return stop('MODE_CHANGED');
   const verified=normalizeSnapshot(await ports.readCommitted(scope,g));
   if(!validSnapshot(verified,scope)||!same(s,verified))return stop('VERIFIED_LEDGER_CHANGED');
   s=verified;
   e=normalizeEvidence(await ports.readRemoteEvidence(s,g));
   if(!evidenceMatches(e,s))return stop('VERIFIED_EVIDENCE_HOLD');
  }
  if(!sameGate(g,await ports.readAuthorization(scope)))return stop('MODE_CHANGED');
  // A successful local transaction must return its committed snapshot and proof.
  // If transport fails after COMMIT, next call reads the ledger, never resends.
  const done=await ports.completeLocalCommitted(key(s,g),{remoteId:s.remoteId,observedEvidence:e});
  const finished=normalizeSnapshot(done?.snapshot);
  if(done?.localLinkVerified!==true||!validSnapshot(finished,scope)||finished.operationId!==s.operationId||finished.scopeKey!==s.scopeKey||finished.fingerprint!==s.fingerprint||finished.ledgerRevision!==s.ledgerRevision+1||finished.ledgerState!=='complete'||finished.remoteId!==s.remoteId)return stop('LOCAL_COMMIT_NOT_PROVEN');
  return {status:'COMPLETE',reason:'LOCAL_COMMIT_PROVEN',writeAttempts,retryAllowed:false};
 }catch{return stop('EXECUTION_OR_COMMIT_UNKNOWN');}
}
