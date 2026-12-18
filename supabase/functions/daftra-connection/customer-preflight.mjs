const name=v=>typeof v==='string'?v.normalize('NFC').trim().replace(/\s+/gu,' ').toLowerCase():'';
export function phone(v){if(typeof v!=='string')return '';let x=v.trim().replace(/[٠-٩]/g,c=>String(c.charCodeAt(0)-1632)).replace(/[۰-۹]/g,c=>String(c.charCodeAt(0)-1776)).replace(/[\s()-]/g,'');if(/^\+?9665\d{8}$/.test(x))return x.replace(/^\+/,'');if(/^009665\d{8}$/.test(x))return x.slice(2);if(/^05\d{8}$/.test(x))return '966'+x.slice(1);return '';}
const pos=v=>/^[1-9]\d*$/.test(String(v))&&Number.isSafeInteger(Number(v));
const count=v=>/^\d+$/.test(String(v))&&Number.isSafeInteger(Number(v));
const actions={IDENTITY_CONFLICT:'MANUAL_IDENTITY_REVIEW',MULTIPLE_MATCHES:'MANUAL_DUPLICATE_REVIEW',SEARCH_INCOMPLETE:'COMPLETE_CUSTOMER_SEARCH',LINK_VERIFIED:'REVIEW_FINANCIAL_PREFLIGHT',MATCH_FOUND:'REVIEW_EXISTING_CUSTOMER_LINK',CUSTOMER_NOT_FOUND:'REVIEW_CUSTOMER_CREATION_PLAN'};
const base=(status,extra={})=>({code:'P09_CUSTOMER_PREFLIGHT_REVIEW',buildTag:'P09_07B_CUSTOMER_LIFECYCLE_REVIEW',status,...extra,nextAction:actions[status],creationPlanReviewReady:status==='CUSTOMER_NOT_FOUND',creationPlanSchemaVerified:false,atomicCustomerReservationVerified:false,customerAbsenceProven:false,executionEvidenceVerified:false,writeAttempts:0,dispatchAllowed:false,localConfirmationAllowed:false,creationAllowed:false,linkAllowed:false});
const supplied=v=>v!==null&&v!==undefined&&(typeof v!=='string'||v.trim()!=='');
export async function reviewCustomer(s,adapter,{maxPages=12}={}){
 const p=phone(s.phone),n=phone(s.normalizedPhone),primary=p||n;
 if(!primary||!name(s.name)||(p&&n&&p!==n)||s.linkedId!==null&&!pos(s.linkedId)||[[s.phone,p],[s.normalizedPhone,n],[s.secondaryPhone,phone(s.secondaryPhone)]].some(([raw,normalized])=>supplied(raw)&&!normalized))return base('IDENTITY_CONFLICT',{reason:'LOCAL_IDENTITY_INVALID'});
 const phones=new Set([primary,phone(s.secondaryPhone)].filter(Boolean));
 let total,pages;const seen=new Set(),matches=[];let linked=null,unverifiable=false;
 try{for(let page=1;page<=maxPages;page++){
 const r=await adapter.read('clients',{page});const b=r.data,pg=b?.pagination;
 if(!r.ok||b?.result!=='successful'||Number(b.code)!==200||!Array.isArray(b.data)||!pg||![pg.page,pg.page_count,pg.total_results].every(count)||Number(pg.page)!==page)return base('SEARCH_INCOMPLETE');
 const t=Number(pg.total_results),pc=Number(pg.page_count);if(pc>maxPages||page>Math.max(1,pc)||(page>1&&(t!==total||pc!==pages)))return base('SEARCH_INCOMPLETE');total=t;pages=pc;
 for(const entry of b.data){const x=entry?.Client;if(!x||!pos(x.id)||seen.has(String(x.id)))return base('SEARCH_INCOMPLETE');const id=String(x.id);seen.add(id);
 if(!Object.hasOwn(x,'phone1')||!Object.hasOwn(x,'phone2')||[x.phone1,x.phone2].some(v=>supplied(v)&&typeof v!=='string'))unverifiable=true;
 const remotePhones=[phone(x.phone1),phone(x.phone2)];const hit=remotePhones.some(v=>v&&phones.has(v));
 const names=[name(x.business_name),name([x.first_name,x.last_name].filter(v=>typeof v==='string').join(' '))];
 const identity=remotePhones.includes(primary)&&names.includes(name(s.name));
 const verified=identity&&String(x.branch_id)==='1'&&String(x.suspend)==='0';
 const candidate={id,verified};if(hit)matches.push(candidate);if(id===String(s.linkedId))linked=candidate;
 }
 if(page===Math.max(1,pages)){if(seen.size!==total||unverifiable)return base('SEARCH_INCOMPLETE');break;}
 if(!b.data.length||seen.size>=total)return base('SEARCH_INCOMPLETE');
 }
 if(seen.size!==total)return base('SEARCH_INCOMPLETE');
 const evidence={searchComplete:true,scannedCount:seen.size,matchCount:matches.length};
 if(matches.length>1)return base('MULTIPLE_MATCHES',{...evidence,reason:'MULTIPLE_PHONE_CANDIDATES'});
 if(s.linkedId!==null)return linked?.verified&&matches.length===1&&matches[0].id===linked.id?base('LINK_VERIFIED',{...evidence,customerRemoteVerified:true}):base('IDENTITY_CONFLICT',{...evidence,reason:'LINK_IDENTITY_MISMATCH'});
 if(matches.length===1)return base(matches[0].verified?'MATCH_FOUND':'IDENTITY_CONFLICT',{...evidence,reason:matches[0].verified?'EXISTING_CUSTOMER_CANDIDATE':'CANDIDATE_IDENTITY_OR_BRANCH_MISMATCH'});
 return base('CUSTOMER_NOT_FOUND',{...evidence,absenceProvisional:true,reason:'NO_VISIBLE_CUSTOMER_CANDIDATE',creationPlan:{simulationOnly:true,requiredIdentityFieldsPresent:true,normalizedPrimaryPhonePresent:true,remoteWriteSchemaVerified:false,blockers:['EXECUTION_EVIDENCE_REQUIRED','REMOTE_ABSENCE_NOT_PROVEN','CUSTOMER_WRITE_SCHEMA_NOT_VERIFIED','ATOMIC_CUSTOMER_RESERVATION_NOT_VERIFIED','MANUAL_MODE']}});
 }catch{return base('SEARCH_INCOMPLETE');}
}
