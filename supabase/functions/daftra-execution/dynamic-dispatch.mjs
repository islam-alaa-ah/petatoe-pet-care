import {multiMarker,isMultiServiceV2,verifyMultiMath,verifyMultiIssueDate,verifyMultiTax,verifyMultiArithmetic,verifyMultiJournals} from './multi-service-v2.mjs';
import {collectionMarker,buildCollectionPayload} from './collection-v4.mjs';
// Internal dynamic paid-service candidate and dispatch orchestration. No HTTP or authority to dispatch.
// Only wire runGatedDispatch after all trusted runtime ports have been verified.
export function buildDynamicPayload(snapshot,issueId){
 if(collectionMarker(snapshot?.plan?.intent))return buildCollectionPayload(snapshot,issueId);
 const bad=()=>{throw Error("PAYLOAD_CONTRACT_HOLD");};
 const uuid=v=>typeof v==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(v);
 const id=v=>{if(typeof v!=="string"||!/^[1-9]\d{0,14}$/.test(v))bad();return Number(v);};
 const date=v=>typeof v==="string"&&/^\d{4}-\d{2}-\d{2}$/.test(v)&&Number.isFinite(Date.parse(v))&&new Date(v).toISOString().slice(0,10)===v;
 const cents=v=>{if(typeof v!=="string"||!/^\d{1,10}(?:\.\d{1,2})?$/.test(v))bad();const [a,b=""]=v.split(".");return BigInt(a)*100n+BigInt(b.padEnd(2,"0"));};
 const num=v=>Number(v)/100;
 const p=snapshot?.plan,i=p?.intent;
 if(!["UNRESERVED_PLAN_PREVIEW","STORED_PLAN_INTEGRITY_PASS"].includes(snapshot?.reason)||!/^[a-f0-9]{64}$/.test(snapshot?.fingerprint??"")||!/^visits:[a-f0-9]{64}$/.test(snapshot?.scopeKey??"")||!uuid(issueId)||p?.issueRequestId!==issueId||![1,2].includes(p?.schemaVersion)||p?.environment!=="production"||!uuid(p?.requestId)||!uuid(p?.anchorVisitId)||! /^[a-f0-9]{64}$/.test(p?.snapshotSha256??"")||!i||i.reference!=="PETATOE-"+snapshot.scopeKey.slice(7)||!date(i.executionDate)||i.branchId!=="1"||i.headerDiscount!=null)bad();
 const store=id(i.storeId),client=id(i.clientId),source=id(i.sourceId),multi=multiMarker(i); if((i.issueDate!=null||i.roundingContract!=null)&&(!multi||!isMultiServiceV2(p)))bad();
 if(p.schemaVersion===2&&(!['1:2','2:3'].includes(i.sourceId+':'+i.storeId)||i.routeName!==({'1':'VAN A - AXB 2558','2':'VAN B - SXB 6066'})[i.sourceId]||i.lines?.length>20))bad();
 const net=cents(i.net),vat=cents(i.vat),gross=cents(i.gross);
 if(multi){const e=p.paymentEvents[0];if(!uuid(e.paymentIntentId)||e.reference!=="PETATOE-PAY-"+e.paymentIntentId)bad();return {url:"https://petatoecare.daftra.com/api2/invoices?request_branch_id=1",body:{Invoice:{client_id:client,store_id:store,branch_id:1,order_source_id:source,currency_code:"SAR",date:i.invoiceDate,issue_date:i.issueDate,po_number:i.reference,notes:i.reference,draft:false,is_offline:true},InvoiceItem:i.lines.map(l=>({product_id:id(l.productId),quantity:Number(l.quantity),unit_price:Number(l.grossUnit),tax1:1,tax2:null,store_id:store})),Payment:[{amount:num(gross),payment_method:e.method,treasury_id:2,date:e.date,transaction_id:e.reference}]},dispatchAllowed:false,remoteEvidenceVerified:false};}
 if(net<=0n||vat<=0n||net+vat!==gross||vat!==(net*15n+50n)/100n||!Array.isArray(i.lines)||i.lines.length<1||i.lines.length>100)bad();
 let total=0n,base=0n;
 const items=i.lines.map(l=>{
  if(l.taxId!=="1"||typeof l.quantity!=="string"||!/^[1-9]\d{0,5}$/.test(l.quantity)||(l.discount!=null&&cents(l.discount)!==0n))bad();
  const unit=cents(l.grossUnit),g=unit*BigInt(l.quantity);if(g<=0n)bad();
  if(p.schemaVersion===2){
   if(typeof l.stock!=="boolean"||!["1","2"].includes(l.expectedType)||l.stock&&l.expectedType!=="1"||!Object.hasOwn(l,"approvedUnitBasis")||cents(l.netUnit)*BigInt(l.quantity)!==(g*100n+57n)/115n||(cents(l.netUnit)*115n+50n)/100n!==unit)bad();
   const b=l.approvedUnitBasis;if(b!==null&&(!["189","270","275"].includes(l.productId)||!l.stock||b.templateId!==1||b.baseFactor!==1||b.retailFactorId!==0||b.buyFactorId!==0||b.priceBasis!=="crm_quantity_one_base_pack_gross_price_from_appointment"))bad();
  }
  total+=g;base+=(g*100n+57n)/115n;
  return {product_id:id(l.productId),quantity:Number(l.quantity),unit_price:num(unit),tax1:1,tax2:null,store_id:store};
 });
 if(total!==gross||base!==net||!Array.isArray(p.paymentEvents)||p.paymentEvents.length!==1)bad();
 const e=p.paymentEvents[0];if(!uuid(e.paymentIntentId)||e.reference!=="PETATOE-PAY-"+e.paymentIntentId||e.date!==i.executionDate||!(e.method==="manual_payment_20"||(p.schemaVersion===2&&e.method==="bank"&&i.lines.every(l=>l.stock===false&&l.expectedType==="2")))||e.treasuryId!=="2"||cents(e.amount)!==gross)bad();
 return {url:"https://petatoecare.daftra.com/api2/invoices?request_branch_id=1",body:{Invoice:{client_id:client,store_id:store,branch_id:1,order_source_id:source,currency_code:"SAR",date:i.executionDate,po_number:i.reference,notes:i.reference,draft:false,is_offline:true},InvoiceItem:items,Payment:[{amount:num(gross),payment_method:e.method,treasury_id:2,date:e.date,transaction_id:e.reference}]},dispatchAllowed:false,remoteEvidenceVerified:false};
}
export async function runGatedDispatch({actor,issueId,revision},ports){
 // Internal composition contract only. No production route calls this function.
 const stop=(reason,writeAttempts=0)=>({status:"HOLD",reason,writeAttempts,retryAllowed:false,dispatchAllowed:false});
 let attempts=0,claimed=false;
 const required=["status","preview","proveRemoteAbsence","reserve","claim","consume","sendOnce","readback","verify","finalize","runtimeReady"];
 const exact=(a,b)=>a?.fingerprint===b?.fingerprint&&a?.scopeKey===b?.scopeKey&&JSON.stringify(a?.plan)===JSON.stringify(b?.plan);
 const op=(s)=>typeof s?.operationId==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(s.operationId);
 const gate=s=>s?.mode==="live"&&s.enabled===true&&s.revision===revision&&s.queueState==="awaiting_issue";
 try{
  if(required.some(k=>typeof ports?.[k]!=="function")||await ports.runtimeReady()!==true)return stop("EXECUTION_ADAPTERS_NOT_VERIFIED");
  const args={actor,issueId,revision};
  let state=await ports.status(args);
  if(state?.ledger?.ledgerState==="complete")return stop("ALREADY_COMPLETE");
  if(!gate(state))return stop("LIVE_NOT_AUTHORIZED");
  if(["sent_unknown","hold","remote_verified"].includes(state.ledger?.ledgerState))return stop("RECOVERY_ONLY");
  if(state.ledger?.reason!=="NO_EXISTING_OPERATION")return stop("EXISTING_RESERVATION_REVIEW");
  const pre=await ports.preview(args),s=pre?.snapshot;
  if(!gate(pre)||pre.reason!=="LOCAL_PLAN_PREVIEW"||s?.reason!=="UNRESERVED_PLAN_PREVIEW")return stop("PLAN_PREVIEW_HOLD");
  const candidate=buildDynamicPayload(s,issueId);
  // Must be an independently implemented full-coverage remote preflight, not a
  // boolean derived from the candidate. Approval is bound to the same fingerprint.
  const proof=await ports.proveRemoteAbsence(args,s);
  if(proof?.fingerprint!==s.fingerprint||proof.remoteAbsenceProven!==true||proof.mappingVerified!==true||proof.postingContractVerified!==true)return stop("REMOTE_PREFLIGHT_HOLD");
  if(!gate(await ports.status(args)))return stop("MODE_CHANGED");
  const r=await ports.reserve(args);
  if(!op(r)||r.state!=="reserved"||r.fingerprint!==s.fingerprint||r.replay!==false)return stop("RESERVATION_HOLD");
  state=await ports.status(args);
  if(!gate(state)||state.ledger?.ledgerState!=="reserved"||state.ledger?.ledgerRevision!==0||state.ledger?.operationId!==r.operationId||!exact(s,state.ledger))return stop("RESERVATION_READBACK_HOLD");
  // Recheck independently after reservation and before irreversible claim.
  const second=await ports.proveRemoteAbsence(args,state.ledger);
  if(second?.fingerprint!==s.fingerprint||second.remoteAbsenceProven!==true||second.mappingVerified!==true||second.postingContractVerified!==true)return stop("REMOTE_PREFLIGHT_CHANGED");
  const c=await ports.claim({...args,operationId:r.operationId,fingerprint:r.fingerprint});
  claimed=true;
  if(c?.operationId!==r.operationId||c.fingerprint!==r.fingerprint||c.state!=="sent_unknown"||typeof c.ticket!=="string")return stop("CLAIM_UNKNOWN");
  const t=await ports.consume({...args,operationId:r.operationId,fingerprint:r.fingerprint,ticket:c.ticket});
  if(t?.consumed!==true||t.operationId!==r.operationId||t.fingerprint!==r.fingerprint||JSON.stringify(t.plan)!==JSON.stringify(s.plan))return stop("CONSUME_UNKNOWN");
  const committed=await ports.status(args);
  if(!gate(committed)||committed.ledger?.ledgerState!=="sent_unknown"||committed.ledger?.ledgerRevision!==1||committed.ledger?.operationId!==r.operationId||!exact(s,committed.ledger))return stop("CLAIMED_MODE_OR_PLAN_CHANGED");
  attempts=1;
  try{await ports.sendOnce(candidate);}catch{return stop("SEND_UNKNOWN_RECOVERY_ONLY",attempts);}
  const evidence=await ports.readback(args,committed.ledger);
  const fields=["remoteReadComplete","contentMatch","paymentEvidenceVerified","financialPostingVerified","linkedDocumentsVerified","stockNotRequired"];
  if(evidence?.operationId!==r.operationId||evidence?.fingerprint!==r.fingerprint||evidence?.ledgerRevision!==1||evidence.electronicStatus!=="Valid"||!fields.every(k=>evidence[k]===true))return stop("REMOTE_EVIDENCE_HOLD",attempts);
  const v=await ports.verify(args,committed.ledger,evidence);
  if(v?.state!=="remote_verified"||v.operationId!==r.operationId||v.fingerprint!==r.fingerprint||v.revision!==2||String(v.remoteId)!==String(evidence.remoteInvoice))return stop("VERIFY_COMMIT_UNKNOWN",attempts);
  const after=await ports.status(args);
  if(after?.ledger?.ledgerState!=="remote_verified"||after.ledger.operationId!==r.operationId||after.ledger.ledgerRevision!==2||!exact(s,after.ledger)||String(after.ledger.remoteId)!==String(v.remoteId))return stop("VERIFIED_READBACK_HOLD",attempts);
  const fresh=await ports.readback(args,after.ledger);
  if(fresh?.operationId!==r.operationId||fresh.fingerprint!==r.fingerprint||fresh.ledgerRevision!==2||String(fresh.remoteInvoice)!==String(v.remoteId)||fresh.electronicStatus!=="Valid"||!fields.every(k=>fresh[k]===true))return stop("FINALIZE_EVIDENCE_HOLD",attempts);
  const done=await ports.finalize(args,after.ledger,fresh);
  if(done?.state!=="complete"||done.operationId!==r.operationId||done.revision!==3||String(done.remoteId)!==String(v.remoteId)||done.localLinkVerified!==true)return stop("LOCAL_COMMIT_UNKNOWN",attempts);
  return {status:"COMPLETE",reason:"LOCAL_COMMIT_VERIFIED",writeAttempts:attempts,dispatchAllowed:false,retryAllowed:false};
 }catch{return stop(claimed||attempts?"RECOVERY_ONLY":"EXECUTION_HOLD",attempts);}
}
