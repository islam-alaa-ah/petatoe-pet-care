// Header screening only. Never treats aggregate zero as proof of absence of linked documents.
const own=(x,k)=>Object.hasOwn(x,k);
const code=(x,v)=>x===v||x===String(v);
const amount=x=>{
 if(typeof x==='number'&&!Number.isSafeInteger(x))return null;
 if(typeof x!=='number'&&typeof x!=='string')return null;
 const s=String(x);if(!/^\d{1,12}(?:\.\d{1,6})?$/.test(s))return null;
 return /[1-9]/.test(s)?'positive':'zero';
};
export function reviewInvoiceLifecycle(x){
 const b={lifecycleHeaderVerified:false,linkedDocumentsVerified:false,zatcaVerified:false,lifecycleVerified:false,unlockAllowed:false,replacementAllowed:false};
 const hold=(lifecycleReason,extra={})=>({...b,...extra,lifecycleReason});
 if(!x||typeof x!=='object'||Array.isArray(x)||!['type','draft','deleted_at'].every(k=>own(x,k)))return hold('LIFECYCLE_HEADER_MISSING');
 if(x.deleted_at!==null)return hold('DELETED_OR_DELETION_UNKNOWN');
 if(code(x.draft,1))return hold('DRAFT_INVOICE');
 if(!code(x.draft,0)||!code(x.type,0))return hold('DOCUMENT_TYPE_OR_DRAFT_HOLD');
 const refund=amount(x.summary_refund),credit=amount(x.summary_credit_note);
 if(refund==='positive')return hold('REFUND_REVIEW_REQUIRED');
 if(credit==='positive')return hold('CREDIT_NOTE_REVIEW_REQUIRED');
 if(refund!=='zero'||credit!=='zero')return hold('RELATED_TOTALS_UNKNOWN');
 // A reported Valid status is not independent ZATCA verification.
 if(x.e_invoice_status!=='Valid')return hold('EINVOICE_STATUS_HOLD');
 if(!own(x,'source_id')||!own(x,'source_type')||x.source_id!==null||x.source_type!==null)return hold('SOURCE_CHAIN_REVIEW_REQUIRED');
 return hold('LINKED_DOCUMENT_SEARCH_REQUIRED',{lifecycleHeaderVerified:true});
}
