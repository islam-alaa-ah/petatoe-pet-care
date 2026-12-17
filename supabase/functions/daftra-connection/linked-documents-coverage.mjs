// Bounded, client-scoped GET review. Visible pages never establish permission coverage or reversal.
const obj=x=>x!==null&&typeof x==='object'&&!Array.isArray(x);
const id=x=>(typeof x==='string'||typeof x==='number')&&/^[1-9]\d{0,8}$/.test(String(x));
const count=x=>(typeof x==='string'||typeof x==='number')&&/^\d+$/.test(String(x))&&Number.isSafeInteger(Number(x));
const zero=x=>x===false||x===null||(Array.isArray(x)&&x.length===0)||(obj(x)&&Object.keys(x).length===0);
const link=x=>typeof x==='string'&&x.trim().length>0;
const emptyLink=x=>x===null;
async function scan(adapter,resource,member,invoice,maxPages,onCandidate){
 const seen=new Set(),candidates=new Set();let scanned=0,total=null,pages=null;
 const finish=(reason,complete=false)=>({reason,complete,scanned,candidates:[...candidates]});
 try{for(let page=1;page<=maxPages;page++){
  const r=await adapter.read(resource,{page,clientId:String(invoice.client_id)}),x=r?.data,p=x?.pagination;
  if(r?.ok!==true||r.httpStatus!==200||x?.result!=='successful'||![200,'200'].includes(x.code))return finish('READ_HOLD');
  if(!obj(p)||![p.page,p.page_count,p.total_results].every(count)||!Object.hasOwn(p,'next')||!Object.hasOwn(p,'prev'))return finish('PAGINATION_HOLD');
  const pn=Number(p.page),pc=Number(p.page_count),t=Number(p.total_results);
  if(page===1&&pn===0&&pc===0&&t===0&&emptyLink(p.next)&&emptyLink(p.prev)&&zero(x.data))return finish('VISIBLE_PAGES_COMPLETE',true);
  if(pn!==page||pc<1||page>pc||t<1||!Array.isArray(x.data)||!x.data.length||x.data.length>10||(page>1&&(total!==t||pages!==pc))||(page===1?!emptyLink(p.prev):!link(p.prev))||(page===pc?!emptyLink(p.next):!link(p.next)))return finish('PAGINATION_HOLD');
  pages=pc;total=t;
  for(const row of x.data){const h=row?.[member];if(!obj(h)||!id(h.id)||seen.has(String(h.id))||String(h.client_id)!==String(invoice.client_id)||String(h.branch_id)!=='1'||String(h.id)===String(invoice.id)||!Object.hasOwn(h,'source_id')||!Object.hasOwn(h,'source_type')||!Object.hasOwn(h,'subscription_id'))return finish('ROW_SCOPE_HOLD');
   if([h.source_id,h.subscription_id].some(v=>v!==null&&v!==0&&v!=='0'&&!id(v)))return finish('ROW_LINK_HOLD');
   seen.add(String(h.id));scanned++;
   // Both fields may identify an upstream document. A match is only a candidate, not proof of reversal.
   if([h.source_id,h.subscription_id].some(v=>String(v)===String(invoice.id))){candidates.add(String(h.id));if(onCandidate)onCandidate({member,header:h});}
  }
  if(scanned>total||(page<pages&&scanned>=total)||(page===pages&&scanned!==total))return finish('COUNT_HOLD');
  if(page===pages)return finish('VISIBLE_PAGES_COMPLETE',true);
  if(page===maxPages)return finish('PAGE_LIMIT_HOLD');
 }}catch{return finish('READ_HOLD');}return finish('PAGE_LIMIT_HOLD');
}
export async function reviewLinkedCoverage(invoice,adapter,{maxPages=3,onCandidate}={}){
 const b={linkedDocumentsVerified:false,linkedSearchComplete:false,linkedCoverageVerified:false,visiblePagesComplete:false,refundPagesComplete:false,creditPagesComplete:false,linkedScannedCount:0,linkedCandidateCount:0,refundCoverageReason:'NOT_EVALUATED',creditCoverageReason:'NOT_EVALUATED'};
 if(!id(invoice?.id)||!id(invoice?.client_id)||String(invoice.branch_id)!=='1'||!Number.isInteger(maxPages)||maxPages<1||maxPages>3)return {...b,linkedReason:'LINK_SCOPE_HOLD'};
 const refund=await scan(adapter,'refunds_coverage','RefundReceipt',invoice,maxPages,onCandidate),credit=await scan(adapter,'credit_notes_coverage','CreditNote',invoice,maxPages,onCandidate);
 const n=new Set([...refund.candidates,...credit.candidates]).size,complete=refund.complete&&credit.complete;
 return {...b,refundPagesComplete:refund.complete,creditPagesComplete:credit.complete,visiblePagesComplete:complete,linkedScannedCount:refund.scanned+credit.scanned,linkedCandidateCount:n,refundCoverageReason:refund.reason,creditCoverageReason:credit.reason,linkedReason:n?'LINK_CANDIDATE_REVIEW_REQUIRED':complete?'LINK_COVERAGE_UNPROVEN':'LINK_READ_HOLD'};
}
