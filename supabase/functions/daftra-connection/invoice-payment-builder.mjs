import {reviewVatRounding} from './vat-rounding-review.mjs';
// Internal read-only draft, never a Daftra API payload. Exact integer arithmetic.
const scale=1000000n;
function decimal(v){if(typeof v!=='string'||!/^\d{1,12}(?:\.\d{1,6})?$/.test(v))return null;const [a,b='']=v.split('.');return BigInt(a)*scale+BigInt(b.padEnd(6,'0'));}
function cents(v){const d=decimal(v);return d===null||d%10000n!==0n?null:d/10000n;}
const rounded=(n,d)=>(n+d/2n)/d;
const money=n=>`${n/100n}.${String(n%100n).padStart(2,'0')}`;
const routes={'نقدي':[1,1],'تحويل':[3,2],'تحويل بنكي':[3,2],'بطاقة':[20,2],'شبكة':[20,2],'بطاقة / شبكة':[20,2],'بطاقة/شبكة':[20,2]};
export function buildInvoiceReview(s,e){
 const blockers=new Set();const hold=x=>blockers.add(x);
 let invoice=null,payment=null;
 if(!e.complete)hold('RESOURCE_READ_INCOMPLETE');
 if(e.itemMatches!==s.lines.length)hold('ITEM_MAPPING_HOLD');
 if(!e.sourceMatched||!e.storeMatched||!e.taxMatched)hold('RESOURCE_MAPPING_HOLD');
 if(!e.routesMatched)hold('PAYMENT_ROUTE_HOLD');
 if(s.existingInvoice||s.priorRequestInvoice!==false)hold('LOCAL_INVOICE_EXISTS_OR_UNVERIFIED');
 if(s.customerLinkCount!==1)hold('CUSTOMER_LINK_MISSING_OR_CONFLICT');
 if(s.quantityState==='pending_confirmation')hold('QUANTITIES_PENDING_CONFIRMATION');
 else {
  const gross=cents(s.gross),net=cents(s.net),discount=decimal(s.requestDiscount);let sum=0n;const lines=[];const seen=new Set();let valid=Array.isArray(s.lineDetails)&&s.lineDetails.length===s.lines.length;
  if(valid)for(let i=0;i<s.lines.length;i++){
   const l=s.lines[i],d=s.lineDetails[i],q=decimal(d?.quantity),p=decimal(d?.unitNet),cap=decimal(d?.requestedQuantity);
   if(typeof d?.lineId!=='string'||seen.has(d.lineId)||q===null||q<=0n||cap===null||q>cap||p===null||q!==decimal(l.quantity)||!l.active||!l.candidateId||d.candidateId!==l.candidateId){valid=false;break;}
   seen.add(d.lineId);const n=rounded(q*p,scale*scale/100n);const tax=rounded(n*15n,100n);sum+=n;lines.push({lineId:d.lineId,productId:l.candidateId,quantity:d.quantity,unitNet:d.unitNet,lineNet:money(n),lineTax:money(tax),lineGross:money(n+tax)});
  }
  if(!valid||gross===null||net===null||gross<net)hold('LINE_FINANCIALS_UNVERIFIED');
  else if(discount!==0n)hold('DISCOUNT_ALLOCATION_REVIEW_REQUIRED');
  else if(!e.taxMatched||sum!==net||lines.reduce((a,l)=>a+cents(l.lineGross),0n)!==gross)hold('LINE_TOTAL_RECONCILIATION_REQUIRED');
  else if(e.complete&&e.itemMatches===s.lines.length&&e.sourceMatched&&e.storeMatched&&e.taxMatched&&!s.existingInvoice&&s.priorRequestInvoice===false)invoice={authority:'crm_group_financials',currency:'SAR',executionDate:s.executionDate,sourceId:s.sourceId,storeId:s.storeId,net:money(net),gross:money(gross),tax:money(gross-net),lines};
 }
 const c=s.collection,a=cents(c?.amount),gross=cents(s.gross);
 if(s.singleVisit!==true)hold('COLLECTION_ALLOCATION_UNVERIFIED');
 else if(!c||a===null||c.timestampMatches!==true||c.invoiceReferencePresent!==false||!/^\d{4}-\d{2}-\d{2}$/.test(c.date??'')||s.priorRequestInvoice!==false)hold('ACTUAL_COLLECTION_UNVERIFIED');
 else if(gross===null)hold('COLLECTION_INVOICE_TOTAL_PENDING');
 else if(a>gross)hold('COLLECTION_EXCEEDS_INVOICE_REVIEW');
 else if(c.status!==(a===0n&&gross>0n?'غير محصل':a>=gross-1n?'محصل بالكامل':'محصل جزئيًا'))hold('COLLECTION_STATUS_CONFLICT');
 else if(a===0n)payment={amount:'0.00',payments:[],authority:'single_visit_collection_snapshot',provisional:true};
 else if(!Object.hasOwn(routes,c.method)||!e.routesMatched)hold('PAYMENT_METHOD_UNVERIFIED');
 else {const [methodId,treasuryId]=routes[c.method];payment={amount:money(a),payments:[{amount:money(a),date:c.date,methodId,treasuryId}],authority:'single_visit_collection_snapshot',provisional:true};}
 // A cumulative snapshot cannot prove immutable individual collection events.
 hold('COLLECTION_EVENT_HISTORY_UNVERIFIED');hold('CUSTOMER_REMOTE_VERIFICATION_REQUIRED');hold('MAPPING_APPROVAL_REQUIRED');hold('REMOTE_DUPLICATE_CHECK_REQUIRED');hold('POSTING_NOT_VERIFIED');
 return {code:'P09_INVOICE_PAYMENT_PREFLIGHT_REVIEW',requestId:s.requestId,visitId:s.visitId,mode:s.mode,revision:s.revision,quantityState:s.quantityState,invoiceDraft:invoice,paymentDraft:payment,vatRoundingReview:reviewVatRounding(s,e),blockers:[...blockers],writeAttempts:0,dispatchAllowed:false,localConfirmationAllowed:false,financialPostingVerified:false,mappingApproved:false};
}
