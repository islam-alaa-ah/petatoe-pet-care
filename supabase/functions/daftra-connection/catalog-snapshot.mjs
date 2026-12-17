// Read-only evidence collection. Never grants approval. Strict legacy pagination.
import {createReadAdapter} from './daftra-read.mjs';
const int=v=>{if(!/^\d+$/.test(String(v))||!Number.isSafeInteger(Number(v)))throw Error('FORMAT_HOLD');return Number(v)};
const fields={catalog:['id','name','branch_id','type','track_stock','tracking_type','tax1','tax2','deactivate','status','unit_template_id','default_retail_factor_id','product_code','unit_price'],taxes:['id','name','value','included','is_active','active','status','branch_id'],stores:['id','name','branch_id','status','active'],sources:['id','name','branch_id','status'],treasuries:['id','name','branch_id','type','account_id','journal_account_id','active','status'],gateways:['id','payment_gateway','label','active','treasury_id','branch_id']};
const wrappers={catalog:'Product',taxes:'Tax',stores:'Store',sources:'OrderSource',treasuries:'Treasury',gateways:'SitePaymentGateway'};
export async function collectResource(adapter,resource,{maxPages=20}={}){
 const hold=code=>({state:'hold',code,rows:[]});const rows=[],seen=new Set();let total,pages;
 if(!Object.hasOwn(fields,resource)||!Number.isInteger(maxPages)||maxPages<1||maxPages>100)return hold('INPUT_HOLD');
 try{for(let page=1;page<=maxPages;page++){
 const r=await adapter.read(resource,{page});if(!r.ok)return hold(r.code);
 const b=r.data;
 if(resource==='taxes'){
 if((b.result!=null&&b.result!=='successful')||(b.code!=null&&Number(b.code)!==200)||!Array.isArray(b.data)||!b.pagination)return hold('TAX_ENVELOPE_HOLD');
 // GET /api2/taxes.json is explicitly unpaginated. Zero or absent counters are legacy placeholders.
 const p=b.pagination;const absent=v=>v==null||v===false||v===0||v==='0'||v==='';
 if(typeof p!=='object'||Array.isArray(p))return hold('TAX_PAGINATION_FORMAT_HOLD');
 if(!absent(p.next)||!absent(p.prev))return hold('TAX_CONTINUATION_HOLD');
 for(const k of ['page','page_count'])if(!absent(p[k])&&int(p[k])!==1)return hold('TAX_PAGE_RANGE_HOLD');
 if(!absent(p.total_results)&&int(p.total_results)!==b.data.length)return hold('TAX_COUNT_HOLD');
 for(const entry of b.data){const row=entry?.Tax;if(!row||typeof row!=='object'||Array.isArray(row))return hold('ROW_HOLD');const id=int(row.id);if(!id||seen.has(id))return hold('DUPLICATE_HOLD');seen.add(id);if(row.branch_id!=null&&int(row.branch_id)!==1)return hold('BRANCH_HOLD');const safe={};for(const k of fields.taxes)if(Object.hasOwn(row,k)){const v=row[k];if(v!==null&&!['number','boolean','string'].includes(typeof v))return hold('ROW_HOLD');safe[k]=v;}rows.push(safe);}
 const t=rows.find(x=>Number(x.id)===1);if(!t||t.value==null||Number(t.value)!==15||String(t.is_active)!=='1'||String(t.included)!=='1')return hold('TAX_DEFINITION_HOLD');return {state:'read_complete',rows};}
 if(['gateways','sources'].includes(resource)&&Array.isArray(b.data)&&(Object.hasOwn(b,'current_page')||Object.hasOwn(b.pagination??{},'current_page'))){
 const pg=Object.hasOwn(b,'current_page')?b:b.pagination;const t=int(pg.total),n=int(pg.last_page),per=int(pg.per_page);if(!per||int(pg.current_page)!==page||n>maxPages||page>Math.max(1,n)||(page>1&&(t!==total||n!==pages))||n!==Math.max(1,Math.ceil(t/per))&&!(t===0&&n===0))return hold('PAGINATION_HOLD');total=t;pages=n;
 if(b.data.length!==Math.min(per,Math.max(0,t-(page-1)*per)))return hold('COUNT_HOLD');
 for(const row of b.data){if(!row||typeof row!=='object'||Array.isArray(row))return hold('ROW_HOLD');const id=int(row.id);if(!id||seen.has(id))return hold('DUPLICATE_HOLD');seen.add(id);if(row.branch_id!=null&&int(row.branch_id)!==1)return hold('BRANCH_HOLD');const safe={};for(const k of fields[resource])if(Object.hasOwn(row,k)){const v=row[k];if(v!==null&&!['number','boolean','string'].includes(typeof v))return hold('ROW_HOLD');safe[k]=v;}rows.push(safe);}
 if(page===Math.max(1,n))return rows.length===t?{state:'read_complete',rows}:hold('COUNT_HOLD');continue;
 }
 const p=b.pagination;if(b.result!=='successful'||Number(b.code)!==200||!Array.isArray(b.data)||!p)return hold('ENVELOPE_HOLD');
 const t=int(p.total_results),n=int(p.page_count);if(int(p.page)!==page||n>maxPages||page>Math.max(1,n)|| (page>1&&(t!==total||n!==pages)))return hold('PAGINATION_HOLD');total=t;pages=n;
 for(const entry of b.data){const row=entry?.[wrappers[resource]];if(!row||typeof row!=='object'||Array.isArray(row))return hold('ROW_HOLD');const id=int(row.id);if(!id||seen.has(id))return hold('DUPLICATE_HOLD');seen.add(id);if(row.branch_id!=null&&int(row.branch_id)!==1)return hold('BRANCH_HOLD');const safe={};for(const k of fields[resource])if(Object.hasOwn(row,k)){const v=row[k];if(v!==null&&!['number','boolean','string'].includes(typeof v))return hold('ROW_HOLD');safe[k]=v;}rows.push(safe);}
 if(page===Math.max(1,pages)){if(rows.length!==total)return hold('COUNT_HOLD');return {state:'read_complete',rows};}
 if(!b.data.length||rows.length>=total)return hold('PAGINATION_HOLD');
 }return hold('PAGE_LIMIT_HOLD');}catch{return hold('FORMAT_HOLD');}
}
export async function collectSnapshot({environment,key,sourceToken,fetcher}){const adapter=createReadAdapter({environment,key,sourceToken,fetcher});const results={};for(const r of Object.keys(fields))results[r]=await collectResource(adapter,r);return {environment,observedAt:new Date().toISOString(),results,approvalGranted:false,dispatchAllowed:false,writeAttempts:0};}
