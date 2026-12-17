// Positive link detection only. A list is not a proof of absence or reversal.
const id=x=>(typeof x==='string'||typeof x==='number')&&/^[1-9]\d{0,14}$/.test(String(x));
const obj=x=>x!==null&&typeof x==='object'&&!Array.isArray(x);
export async function reviewLinkedDocuments(invoice,adapter){
 const b={linkedDocumentsVerified:false,linkedSearchComplete:false,linkedCandidateCount:0,linkedReason:'NOT_EVALUATED'};
 const out=(linkedReason,extra={})=>({...b,...extra,linkedReason});
 if(!id(invoice?.id)||!id(invoice?.client_id)||String(invoice.branch_id)!=='1')return out('LINK_SCOPE_HOLD');
 // Only query the existing refund read route. No speculative credit-note URL or filter.
 let response;try{response=await adapter.read('refunds',{page:1});}catch{return out('LINK_READ_HOLD');}
 const x=response?.data;
 if(response?.ok!==true||x?.result!=='successful'||!['200',200].includes(x.code)||!Array.isArray(x.data))return out('LINK_READ_HOLD');
 const seen=new Set();let matches=0,unknown=0;
 for(const entry of x.data){const h=entry?.Invoice??entry?.RefundReceipt;if(!obj(h)||!id(h.id)||seen.has(String(h.id))||!id(h.branch_id)||!id(h.client_id)||!Object.hasOwn(h,'source_id')||!Object.hasOwn(h,'source_type')){unknown++;continue;}seen.add(String(h.id));
  if(String(h.source_id)===String(invoice.id)&&String(h.branch_id)==='1'&&String(h.client_id)===String(invoice.client_id))matches++;
 }
 return out(matches?'LINK_CANDIDATE_REVIEW_REQUIRED':unknown?'LINK_ROW_SHAPE_HOLD':'LINK_COVERAGE_UNPROVEN',{linkedCandidateCount:matches});
}
