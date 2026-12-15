// Fixed account/branch, allowlisted header projection. No external writes or dynamic URLs.
export const PAGE_SIZE=10;
const BASE='https://petatoecare.daftra.com/api2/invoices';
const integer=(v,min=0,max=Number.MAX_SAFE_INTEGER)=>{if(!(typeof v==='number'||typeof v==='string'&&/^\d+$/.test(v)))throw Error('integer');const n=Number(v);if(!Number.isSafeInteger(n)||n<min||n>max)throw Error('integer');return n;};
const str=(v,max)=>{if(v==null)return null;if(typeof v!=='string'&&typeof v!=='number')throw Error('string');const s=String(v);if(s.length>max||/[\u0000-\u001f]/.test(s))throw Error('string');return s;};
const date=v=>{const s=str(v,10);if(s===null||s==='')return null;if(!/^\d{4}-\d{2}-\d{2}$/.test(s)||!Number.isFinite(Date.parse(s))||new Date(s).toISOString().slice(0,10)!==s)throw Error('date');return s;};
const decimal=v=>{if(v==null||v==='')return null;const s=String(v);if(!/^-?\d{1,12}(\.\d{1,6})?$/.test(s))throw Error('decimal');return s;};
export function buildUrl(job){const p=integer(job.page,1,10000);const u=new URL(BASE);u.search=new URLSearchParams({page:String(p),limit:String(PAGE_SIZE),recursive:'0',request_branch_id:'1',sort:'id',direction:'asc'}).toString();if(job.scope==='recent'){const from=date(job.from_date),to=date(job.to_date);if(!from||!to||from>to)throw Error('window');u.searchParams.set('created_from',from);u.searchParams.set('created_to',to);}else if(job.scope!=='full')throw Error('scope');return u.toString();}
export function project(body,job){
 if(body?.code!==200||body.result!=='successful'||!Array.isArray(body.data)||body.data.length>PAGE_SIZE)throw Error('envelope');
 const p=body.pagination;const page=integer(p?.page,1,10000),pages=integer(p?.page_count,0,10000),total=integer(p?.total_results);
 if(page!==job.page||(total===0?pages>1:pages!==Math.ceil(total/PAGE_SIZE))||page>Math.max(1,pages)||body.data.length!==Math.min(PAGE_SIZE,Math.max(0,total-(page-1)*PAGE_SIZE)))throw Error('pagination');
 const rows=body.data.map(({Invoice:i})=>{if(!i||typeof i!=='object'||Array.isArray(i))throw Error('invoice');const id=integer(i.id,1);if(i.branch_id!=null&&i.branch_id!==''&&integer(i.branch_id)!==1)throw Error('branch');const created=str(i.created,40);if(job.scope==='recent'){const d=date(created?.slice(0,10));if(!d||d<job.from_date||d>job.to_date)throw Error('window');}return {external_id:id,document_no:str(i.no,100),document_type:str(i.type,80),document_date:date(i.date),currency:str(i.currency_code,8),gross:decimal(i.summary_total),source_modified:str(i.modified,40)};});
 if(rows.some((r,i)=>i>0&&r.external_id<=rows[i-1].external_id))throw Error('sort or duplicate');
 return {rows,has_more:page<pages,total};
}
async function one(key,job,fetcher,timeoutMs){const controller=new AbortController();let timed=false;const timer=setTimeout(()=>{timed=true;controller.abort();},timeoutMs);try{
 const r=await fetcher(buildUrl(job),{method:'GET',headers:{apikey:key.trim(),Accept:'application/json'},redirect:'error',signal:controller.signal,cache:'no-store'});
 if(r.status===401||r.status===403)return {code:'upstream_auth'};if(r.status===429)return {code:'upstream_rate'};if(r.status>=500)return {code:'upstream_http',retry:true};if(!r.ok)return {code:'upstream_http'};
 if(!r.headers.get('content-type')?.toLowerCase().includes('application/json'))return {code:'upstream_format'};
 const reader=r.body?.getReader();if(!reader)return {code:'upstream_format'};const decoder=new TextDecoder();let raw='',size=0;
 while(true){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>524288){await reader.cancel();return {code:'upstream_format'};}raw+=decoder.decode(value,{stream:true});}raw+=decoder.decode();
 try{return {code:'ok',...project(JSON.parse(raw),job)};}catch{return {code:'upstream_format'};}
 }catch{return {code:timed?'upstream_timeout':'upstream_network',retry:true};}finally{clearTimeout(timer);}}
export async function readPage(key,job,fetcher=fetch,timeoutMs=6000,delay=ms=>new Promise(r=>setTimeout(r,ms))){if(typeof key!=='string'||!key.trim())return {code:'not_configured',attempts:0};try{buildUrl(job);}catch{return {code:'upstream_format',attempts:0};}let r=await one(key,job,fetcher,timeoutMs),attempts=1;if(r.retry){await delay(400);r=await one(key,job,fetcher,timeoutMs);attempts++;}delete r.retry;return {...r,attempts};}
