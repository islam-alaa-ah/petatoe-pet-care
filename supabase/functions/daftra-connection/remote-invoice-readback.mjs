import {reviewFinancialRecovery,recoveryDefaults} from './financial-recovery-review.mjs';
import {reviewLinkedCoverage} from './linked-documents-coverage.mjs';
import {reviewLinkedDocuments} from './linked-documents.mjs';
import {reviewInvoiceLifecycle} from './invoice-lifecycle.mjs';
import {reconcileInvoice} from './invoice-readback.mjs';
import {reviewRecovery} from './recovery-preflight.mjs';
const uuid=x=>typeof x==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const id=x=>typeof x==='string'&&/^[1-9]\d{0,14}$/.test(x);
const count=x=>(typeof x==='string'||typeof x==='number')&&/^\d+$/.test(String(x))&&Number.isSafeInteger(Number(x));
const date=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
const obj=x=>x!==null&&typeof x==='object'&&!Array.isArray(x);
const fixed=x=>{if(typeof x!=='string'||!/^\d{1,12}(\.\d{1,6})?$/.test(x))throw Error('DECIMAL');const [a,b='']=x.split('.');return BigInt(a)*1000000n+BigInt(b.padEnd(6,'0'));};
const money=x=>{const n=fixed(x);if(n%10000n!==0n)throw Error('MONEY');return n/10000n;};
const base=()=>({code:'P09_REMOTE_INVOICE_READBACK_REVIEW',buildTag:'P09_STEP02F_B3_REMOTE_READBACK',status:'HOLD',storedPlanIntegrityVerified:false,planFinancialSchemaVerified:false,remoteReadComplete:false,contentMatch:false,candidateCount:0,scannedCount:0,writeAttempts:0,dispatchAllowed:false,localConfirmationAllowed:false,retryAllowed:false,reservationAllowed:false,ledgerAdvanceAllowed:false,remoteEvidenceVerified:false,paymentEvidenceVerified:false,financialPostingVerified:false});
// Proposed production plan v1, not a writer or an authorization. Old sandbox plans lack intent.
// Deliberately limited to no-discount lines, exact cents and VAT 15%; unit conversion/lifecycle remain separate gates.
export function validateStoredIntent(e,requestId,visitId){try{
 const p=e.plan,i=p?.intent;
 if(!obj(p)||p.schemaVersion!==1||p.environment!=='production'||p.requestId!==requestId||p.anchorVisitId!==visitId||!obj(i)||!uuid(e.operationId)||!count(e.ledgerRevision)||!/^visits:[a-f0-9]{64}$/.test(e.scopeKey)||!(/^[a-f0-9]{64}$/).test(e.fingerprint))return null;
 if(i.reference!=='PETATOE-'+e.scopeKey.slice(7)||!date(i.executionDate)||i.branchId!=='1'||![i.clientId,i.storeId,i.sourceId].every(id)||!Array.isArray(i.lines)||i.lines.length<1||i.lines.length>100||i.headerDiscount!=null)return null;
 const gross=money(i.gross),net=money(i.net),vat=money(i.vat);if(gross<=0n||net<=0n||net+vat!==gross||vat!==(net*15n+50n)/100n)return null;
 let sum=0n;for(const l of i.lines){if(!obj(l)||!id(l.productId)||l.taxId!=='1'||fixed(l.quantity)<=0n||fixed(l.grossUnit)<0n||fixed(l.discount??'0')!==0n)return null;const product=fixed(l.quantity)*fixed(l.grossUnit);if(product%10000000000n!==0n)return null;sum+=product/10000000000n;}
 if(sum!==gross)return null;
 // Reconstruct only the validated fields; null headerDiscount must not reach the legacy comparator.
 return {reference:i.reference,executionDate:i.executionDate,branchId:i.branchId,clientId:i.clientId,storeId:i.storeId,sourceId:i.sourceId,gross:i.gross,net:i.net,vat:i.vat,lines:i.lines.map(l=>({productId:l.productId,taxId:l.taxId,quantity:l.quantity,grossUnit:l.grossUnit,discount:'0'}))};
 }catch{return null;}}
const headerFields=['id','po_number','notes','client_id','store_id','order_source_id','branch_id','date','currency_code','draft','type','no','deleted_at','summary_total','summary_subtotal','summary_discount','discount','discount_amount','adjustment_value','shipping_amount','retention_value'];
function normalize(entry){const x=entry?.Invoice;if(!obj(x)||!headerFields.every(k=>Object.hasOwn(x,k))||!id(String(x.id))||String(x.branch_id)!=='1'||!date(x.date))return null;const row={...x};for(const k of ['InvoiceItem','InvoiceTax']){if(Object.hasOwn(x,k)&&Object.hasOwn(entry,k))return null;row[k]=Object.hasOwn(x,k)?x[k]:entry[k];if(!Array.isArray(row[k]))return null;}// Optional payment evidence can be nested or a sibling; never choose between conflicting representations.
 if(Object.hasOwn(x,'InvoicePayment')&&Object.hasOwn(entry,'InvoicePayment')){delete row.InvoicePayment;}else if(Object.hasOwn(entry,'InvoicePayment')){row.InvoicePayment=entry.InvoicePayment;}
 if(!row.InvoiceItem.every(l=>obj(l)&&['id','invoice_id','store_id','product_id','tax1','tax2','quantity','unit_price','discount','discount_type'].every(k=>Object.hasOwn(l,k)))||!row.InvoiceTax.every(t=>obj(t)&&['invoice_id','included','tax_id','invoice_value'].every(k=>Object.hasOwn(t,k))))return null;return row;}
export async function reviewRemoteInvoice(scope,loadPlan,makeAdapter,{maxPages=8,lifecycle=false,linked=false,coverage=false,consolidated=false}={}){
 const r=reviewRecovery({...scope,code:'P09_DUPLICATE_SCOPE'}), b={...base(),ledgerState:r.ledgerState??null,ledgerOperationCount:r.ledgerOperationCount??null};
 if(lifecycle)Object.assign(b,{code:'P09_INVOICE_LIFECYCLE_REVIEW',buildTag:'P09_STEP02F_B4_LIFECYCLE_SCREEN',lifecycleHeaderVerified:false,linkedDocumentsVerified:false,zatcaVerified:false,lifecycleVerified:false,unlockAllowed:false,replacementAllowed:false,lifecycleReason:'NOT_EVALUATED'});
 if(linked)Object.assign(b,{code:"P09_LINKED_DOCUMENTS_REVIEW",buildTag:"P09_STEP02F_B4_2_LINKED_SCREEN",linkedSearchComplete:false,linkedCandidateCount:0,linkedReason:"NOT_EVALUATED"});
 if(coverage)Object.assign(b,{code:'P09_LINKED_COVERAGE_REVIEW',buildTag:'P09_STEP02F_B4_3_LINKED_COVERAGE',refundPagesComplete:false,creditPagesComplete:false,visiblePagesComplete:false,linkedCoverageVerified:false,linkedScannedCount:0,refundCoverageReason:'NOT_EVALUATED',creditCoverageReason:'NOT_EVALUATED'});
 if(consolidated)Object.assign(b,{...recoveryDefaults(),code:'P09_FINANCIAL_RECOVERY_REVIEW',buildTag:'P09_06R_PAYMENT_EVIDENCE_REVIEW'});
 const hold=(reason,extra={})=>({...b,...extra,reason,nextAction:'MANUAL_REVIEW'});
 if(r.reason==='EVIDENCE_INVALID')return hold('EVIDENCE_INVALID');
 if(r.reason==='NO_EXISTING_OPERATION'&&scope.planReason==='NO_EXISTING_OPERATION'&&scope.storedPlanIntegrityVerified===false)return {...b,status:'REVIEW_REQUIRED',reason:'NO_EXISTING_OPERATION',nextAction:'RETURN_TO_DUPLICATE_PREFLIGHT'};
 if(scope.storedPlanIntegrityVerified!==true||scope.planReason!=='STORED_PLAN_INTEGRITY_PASS'||r.ledgerOperationCount!==1)return hold('AUTHORITATIVE_PLAN_HOLD');
 b.storedPlanIntegrityVerified=true;
 if(!['sent_unknown','hold','remote_verified','complete'].includes(r.ledgerState))return hold('LEDGER_STATE_HOLD');
 let e;try{e=await loadPlan();}catch{return hold('PRIVATE_PLAN_READ_HOLD');}
 if(e?.reason!=='STORED_PLAN_INTEGRITY_PASS'||e.ledgerState!==r.ledgerState)return hold('PRIVATE_PLAN_SCOPE_HOLD');
 const intent=validateStoredIntent(e,scope.requestId,scope.visitId);if(!intent)return hold('FINANCIAL_PLAN_SCHEMA_HOLD');
 if(['remote_verified','complete'].includes(r.ledgerState)?!id(String(e.remoteId)):e.remoteId!==null)return hold('REMOTE_ID_BINDING_HOLD');
 b.planFinancialSchemaVerified=true;
 const rows=[],seen=new Set();let pages,total;
 try{const adapter=makeAdapter();for(let page=1;page<=maxPages;page++){
  const response=await adapter.read('invoice_readback',{page,executionDate:intent.executionDate});const x=response?.data,p=x?.pagination;
  if(response?.ok!==true||response.httpStatus!==200||x?.result!=='successful'||!['200',200].includes(x.code)||!p||![p.page,p.page_count,p.total_results].every(count))return hold('REMOTE_READ_INCOMPLETE');
  const t=Number(p.total_results),pc=Number(p.page_count),rp=Number(p.page);
  if(page===1&&t===0&&pc===0&&rp===0&&p.next==null&&p.prev==null&&(x.data===false||x.data===null||(Array.isArray(x.data)&&!x.data.length)||(obj(x.data)&&Object.keys(x.data).length===0)))return hold('NO_CANDIDATE_PROVISIONAL',{remoteReadComplete:true});
  if(!Array.isArray(x.data)||rp!==page||pc<1||pc>maxPages||page>pc||t===0||!x.data.length||(page>1&&(pc!==pages||t!==total)))return hold('REMOTE_READ_INCOMPLETE');
  pages=pc;total=t;
  for(const entry of x.data){const row=normalize(entry);if(!row||row.date!==intent.executionDate||seen.has(String(row.id)))return hold('REMOTE_ROW_HOLD');seen.add(String(row.id));rows.push(row);}
  if(rows.length>total||page<pages&&rows.length>=total||page===pages&&rows.length!==total)return hold('REMOTE_COUNT_HOLD');
  if(page===pages)break;
 }
 if(!pages||rows.length!==total)return hold('REMOTE_READ_INCOMPLETE');
 }catch{return hold('REMOTE_READ_HOLD');}
 const candidates=rows.filter(x=>x.po_number===intent.reference||x.notes===intent.reference);const extra={remoteReadComplete:true,candidateCount:candidates.length,scannedCount:rows.length};
 if(candidates.length!==1)return hold(candidates.length?'MULTIPLE_CANDIDATES':'NO_CANDIDATE_PROVISIONAL',extra);
 if(e.remoteId!==null&&String(e.remoteId)!==String(candidates[0].id))return hold('REMOTE_ID_BINDING_HOLD',extra);
 const life=lifecycle?reviewInvoiceLifecycle(candidates[0]):{};
 if(lifecycle)Object.assign(extra,life);
 const result=reconcileInvoice(intent,candidates,true);if(result.state!=='remote_verified')return hold('INVOICE_CONTENT_HOLD',extra);
 if(linked&&(life.lifecycleHeaderVerified===true||(coverage&&['REFUND_REVIEW_REQUIRED','CREDIT_NOTE_REVIEW_REQUIRED'].includes(life.lifecycleReason)))){let links;const documents=[];try{links=await (coverage?reviewLinkedCoverage:reviewLinkedDocuments)(candidates[0],makeAdapter(),consolidated?{onCandidate:x=>documents.push(x)}:undefined);}catch{links={linkedReason:'LINK_READ_HOLD'};}const recovery=consolidated?reviewFinancialRecovery(candidates[0],e.plan,links,documents,r.ledgerState):{};return hold(links.linkedReason,{...extra,...links,...recovery,contentMatch:true,nextAction:consolidated?'MANUAL_FINANCIAL_RECOVERY_REVIEW':'MANUAL_LINKED_DOCUMENT_REVIEW'});}
 if(lifecycle)return hold(life.lifecycleReason,{...extra,contentMatch:true,nextAction:'MANUAL_LIFECYCLE_REVIEW'});
 return {...b,...extra,status:'REVIEW_REQUIRED',reason:'CONTENT_MATCH_PROVISIONAL',contentMatch:true,nextAction:'VERIFY_DOCUMENT_LIFECYCLE_AND_UNITS'};
}
