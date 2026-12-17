import {reviewDuplicate} from './duplicate-preflight.mjs';
import {phone} from './customer-preflight.mjs';
const BUILD_TAG='P09_STEP02E_B1_4_BOOLEAN_EMPTY_FIX';
const adapterCodes=new Set(['FORMAT_HOLD','SIZE_HOLD','UPSTREAM_HOLD','TIMEOUT_HOLD','NETWORK_HOLD','SOURCE_OAUTH_REQUIRED']);
const safeCount=v=>count(v)?Number(v):null;
const safeHttp=v=>Number.isInteger(v)&&v>=100&&v<=599?v:null;
const count=v=> (typeof v==='number'||typeof v==='string')&&/^\d+$/.test(String(v))&&Number.isSafeInteger(Number(v));
const pos=v=>count(v)&&Number(v)>0;
const refOK=v=>typeof v==='string'&&/^INS-[0-9]{4}-[0-9]{1,12}$/.test(v);
const dateOK=v=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(v)&&Number.isFinite(Date.parse(v))&&new Date(v).toISOString().slice(0,10)===v;
const textField=v=>v===null||typeof v==='string'||typeof v==='number';
const fields=['no','order_number','po_number','notes','html_notes','date','client_id','client_phone1','client_phone2','branch_id','type','draft','deleted_at'];
const normalize=v=>String(v??'').normalize('NFC').toUpperCase();
export async function reviewRemoteDuplicate(s,adapter,{maxPages=8}={}){
 const local=reviewDuplicate(s);
 const diagnostics={reference:{},date:{}};
 const base={...local,buildTag:BUILD_TAG,searchDiagnostics:diagnostics,code:'P09_REMOTE_DUPLICATE_PREFLIGHT_REVIEW',remoteSearchComplete:false,referenceSearchComplete:false,dateSearchComplete:false,referenceMatchCount:0,identityCandidateCount:0,scannedCount:0,remoteAbsenceVerified:false,remoteDuplicateVerified:false,reservationAllowed:false,retryAllowed:false,writeAttempts:0,dispatchAllowed:false,localConfirmationAllowed:false};
 if(local.reason==='EVIDENCE_INVALID'||!refOK(s.requestNumber)||!dateOK(s.executionDate)||(s.linkedId!==null&&!pos(s.linkedId)))return {...base,status:'HOLD',remoteStatus:'EVIDENCE_INVALID'};
 // Reference match is only evidence for review, never sufficient to link or retry.
 const marker=new RegExp('(^|[^A-Z0-9])'+s.requestNumber+'(?=$|[^A-Z0-9])','i');
 const phones=new Set([phone(s.phone),phone(s.normalizedPhone),phone(s.secondaryPhone)].filter(Boolean));
 const rows=new Map();const refs=new Set(),identity=new Set();let inconsistent=false;
 async function scan(filter){
  const d=filter.requestReference?diagnostics.reference:diagnostics.date;
  Object.assign(d,{requestedPage:null,httpStatus:null,adapterCode:null,page:null,pageCount:null,totalResults:null,dataCount:null, failureReason:null});
  const fail=reason=>{d.failureReason=reason;return false;};
  let total,pages;const seen=new Set();
  try{for(let page=1;page<=maxPages;page++){
   d.requestedPage=page;d.httpStatus=null;d.adapterCode=null;d.page=null;d.pageCount=null;d.totalResults=null;d.dataCount=null;
   const r=await adapter.read('invoice_headers',{page,...filter});const b=r?.data,p=b?.pagination;
   d.httpStatus=safeHttp(r?.httpStatus)??(typeof r?.code==='string'&&/^HTTP_[1-5][0-9]{2}$/.test(r.code)?Number(r.code.slice(5)):null);
   d.adapterCode=adapterCodes.has(r?.code)?r.code:typeof r?.code==='string'&&/^HTTP_[1-5][0-9]{2}$/.test(r.code)?r.code:null;
   d.page=safeCount(p?.page);d.pageCount=safeCount(p?.page_count);d.totalResults=safeCount(p?.total_results);d.dataCount=Array.isArray(b?.data)?b.data.length:null;
   d.envelopeResultPresent=!!b&&Object.hasOwn(b,'result');d.envelopeCodePresent=!!b&&Object.hasOwn(b,'code');
   d.nextPresent=p?.next!=null;d.prevPresent=p?.prev!=null;
   if(!r?.ok)return fail('ADAPTER_REJECTED');
   if(!b||typeof b!=='object')return fail('BODY_INVALID');
   if('result' in b&&b.result!=='successful')return fail('RESULT_NOT_SUCCESSFUL');
   if('code' in b&&Number(b.code)!==200)return fail('ENVELOPE_CODE_NOT_200');
   // Normalize only explicitly empty payloads with independently consistent success metadata.
   const raw=b.data;
   d.dataShape=!Object.hasOwn(b,'data')?'missing':raw===null?'null':Array.isArray(raw)?'array':typeof raw==='object'&&Object.keys(raw).length===0?'empty_object':typeof raw==='object'?'object':typeof raw;
   d.emptyDataNormalized=false;
   d.booleanDataValue=typeof raw==='boolean'?raw:null;
   if(!Array.isArray(raw)){
    const knownEmpty=Object.hasOwn(b,'data')&&(raw===false||raw===null||(raw!==null&&typeof raw==='object'&&Object.getPrototypeOf(raw)===Object.prototype&&Object.keys(raw).length===0));
    if(!knownEmpty||d.httpStatus!==200||b.result!=='successful'||!['200',200].includes(b.code)||b.success===false||page!==1||!p||![p.page,p.page_count,p.total_results].every(count)||Number(p.page)!==0||Number(p.page_count)!==0||Number(p.total_results)!==0||p.next!=null||p.prev!=null)return fail('DATA_NOT_ARRAY');
    d.emptyDataNormalized=true;d.dataCount=0;return true;
   }
   if(!p||![p.page,p.page_count,p.total_results].every(count))return fail('PAGINATION_INVALID');
   const t=Number(p.total_results),pc=Number(p.page_count),returnedPage=Number(p.page);
   // Daftra returns page=0/page_count=0 for a valid empty first-page search.
   // Never accept a zero page after a nonempty page, or contradictory metadata.
   if(returnedPage===0)return page===1&&pc===0&&t===0&&b.data.length===0&&p.next==null&&p.prev==null?true:fail('ZERO_PAGE_CONTRADICTION');
   if(returnedPage!==page)return fail('PAGE_MISMATCH');
   if(t===0&&(b.data.length!==0||pc>1||p.next!=null||p.prev!=null))return fail('EMPTY_PAGE_CONTRADICTION');
   if(t>0&&pc===0)return fail('POSITIVE_TOTAL_ZERO_PAGES');
   if((page>1&&(t!==total||pc!==pages))||page>Math.max(1,pc)||(pc===0&&t!==0))return fail('PAGINATION_DRIFT');
   total=t;pages=pc;
   for(const entry of b.data){const x=entry?.Invoice;
    if(!x||!pos(x.id)||seen.has(String(x.id))||!fields.every(k=>Object.hasOwn(x,k)&&textField(x[k]))||String(x.branch_id)!=='1'||!dateOK(x.date))return fail('ROW_INVALID');
    if(filter.executionDate&&x.date!==filter.executionDate)return fail('DATE_FILTER_MISMATCH');
    const id=String(x.id);seen.add(id);const fingerprint=JSON.stringify(fields.map(k=>x[k]));if(rows.has(id)&&rows.get(id)!==fingerprint){inconsistent=true;return fail('ROW_CHANGED_BETWEEN_SEARCHES');}rows.set(id,fingerprint);
    if(['no','order_number','po_number','notes','html_notes'].some(k=>marker.test(normalize(x[k]))))refs.add(id);
    if(x.date===s.executionDate&&((s.linkedId!==null&&String(x.client_id)===String(s.linkedId))||[phone(x.client_phone1),phone(x.client_phone2)].some(p=>p&&phones.has(p))))identity.add(id);
   }
   if(seen.size>total)return fail('COUNT_EXCEEDS_TOTAL');
   if(page===Math.max(1,pages))return seen.size===total?true:fail('FINAL_COUNT_MISMATCH');
   if(!b.data.length||seen.size>=total||pages>maxPages)return fail('PAGE_LIMIT_OR_COUNT_CONFLICT');
  }}catch{return fail('SCAN_EXCEPTION');}return fail('PAGE_LIMIT_REACHED');
 }
 const referenceSearchComplete=await scan({requestReference:s.requestNumber});
 const dateSearchComplete=await scan({executionDate:s.executionDate});
 const complete=referenceSearchComplete&&dateSearchComplete&&!inconsistent;
 const identityOnly=[...identity].filter(id=>!refs.has(id)).length;
 const remoteStatus=inconsistent?'SEARCH_INCOMPLETE':refs.size?'REFERENCE_MATCH_REVIEW':identityOnly?'IDENTITY_DATE_CANDIDATE_REVIEW':complete?'NO_CANDIDATE_PROVISIONAL':'SEARCH_INCOMPLETE';
 return {...base,status:'REVIEW_REQUIRED',remoteStatus,remoteSearchComplete:complete,referenceSearchComplete,dateSearchComplete,referenceMatchCount:refs.size,identityCandidateCount:identityOnly,scannedCount:rows.size,absenceProvisional:remoteStatus==='NO_CANDIDATE_PROVISIONAL',blockers:[...new Set([...(local.blockers??[]),'REMOTE_ABSENCE_NOT_PROVEN',...(complete?[]:['REMOTE_SEARCH_INCOMPLETE']),...(refs.size||identityOnly?['REMOTE_CANDIDATE_REVIEW_REQUIRED']:[])])]};
}
