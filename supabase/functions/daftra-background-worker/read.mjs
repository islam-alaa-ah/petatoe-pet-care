// Fixed account/branch, allowlisted header projection. No external writes or dynamic URLs.
export const PAGE_SIZE=50;
const BASE='https://petatoecare.daftra.com/api2/invoices';
const integer=(v,min=0,max=Number.MAX_SAFE_INTEGER)=>{if(!(typeof v==='number'||typeof v==='string'&&/^\d+$/.test(v)))throw Error('integer');const n=Number(v);if(!Number.isSafeInteger(n)||n<min||n>max)throw Error('integer');return n;};
const str=(v,max)=>{if(v==null)return null;if(typeof v!=='string'&&typeof v!=='number')throw Error('string');const s=String(v);if(s.length>max||/[\u0000-\u001f]/.test(s))throw Error('string');return s;};
const date=v=>{const s=str(v,10);if(s===null||s==='')return null;if(!/^\d{4}-\d{2}-\d{2}$/.test(s)||!Number.isFinite(Date.parse(s))||new Date(s).toISOString().slice(0,10)!==s)throw Error('date');return s;};
// Preserve exact plain decimal text. JSON numeric money tokens are captured before IEEE-754 conversion.
const decimal=v=>{if(v==null||v==='')return null;if(typeof v!=='string'&&!(typeof v==='number'&&Number.isSafeInteger(v)))throw Error('decimal');const s=String(v);if(!/^-?\d{1,12}(\.\d{1,30})?$/.test(s))throw Error('decimal');return s;};
export function parseExactMoney(raw){
 // Validate the original JSON first; then quote numeric summary_total tokens only.
 JSON.parse(raw);
 return JSON.parse(raw.replace(/("(?:[^"\\]|\\.)*")(?:(\s*:\s*)(-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?)(?=\s*[,}]))?/g,(match,k,sep,num)=>num!==undefined&&JSON.parse(k)==='summary_total'?k+sep+JSON.stringify(num):match));
}
class FormatError extends Error {constructor(field,id=null){super('upstream_format');this.field=field;this.external_id=id;}}
const checked=(field,id,fn)=>{try{return fn();}catch{throw new FormatError(field,id);}};
const safeFields=new Set(['envelope','pagination','invoice','id','branch_id','created','window','no','type','date','currency_code','summary_total','modified','sort','content_type','body','body_size','json','request']);
const format=(field,id=null)=>({code:'upstream_format',diagnostic:{field:safeFields.has(field)?field:'json',external_id:Number.isSafeInteger(id)&&id>0?id:null}});
export function buildUrl(job){const p=integer(job.page,1,10000);const u=new URL(BASE);u.search=new URLSearchParams({page:String(p),limit:String(PAGE_SIZE),recursive:'-1',request_branch_id:'1',sort:'id',direction:'asc'}).toString();if(!['full','recent'].includes(job.scope))throw Error('scope');const to=date(job.to_date),from=date(job.from_date);if(!to||(job.scope==='recent'&&!from)||(from&&from>to))throw Error('window');if(from)u.searchParams.set('created_from',from);u.searchParams.set('created_to',to);return u.toString();}
export function project(body,job){
 if(body?.code!==200||body.result!=='successful'||!Array.isArray(body.data)||body.data.length>PAGE_SIZE)throw new FormatError('envelope');
 const p=body.pagination;const page=checked('pagination',null,()=>integer(p?.page,0,10000)),pages=checked('pagination',null,()=>integer(p?.page_count,0,10000)),total=checked('pagination',null,()=>integer(p?.total_results));
 if((page!==job.page&&!(total===0&&pages===0&&page===0&&job.page===1))||(total===0?pages>1:pages!==Math.ceil(total/PAGE_SIZE))||page>Math.max(1,pages)||body.data.length!==Math.min(PAGE_SIZE,Math.max(0,total-(job.page-1)*PAGE_SIZE)))throw new FormatError('pagination');
 const rows=body.data.map(entry=>{const i=entry?.Invoice;if(!i||typeof i!=='object'||Array.isArray(i))throw new FormatError('invoice');const id=checked('id',null,()=>integer(i.id,1));if(i.branch_id!=null&&i.branch_id!==''&&checked('branch_id',id,()=>integer(i.branch_id))!==1)throw new FormatError('branch_id',id);const created=checked('created',id,()=>str(i.created,40));{const d=checked('created',id,()=>date(created?.slice(0,10)));if(!d||(job.from_date&&d<job.from_date)||d>job.to_date)throw new FormatError('window',id);}return {external_id:id,document_no:checked('no',id,()=>str(i.no,100)),document_type:checked('type',id,()=>str(i.type,80)),document_date:checked('date',id,()=>date(i.date)),currency:checked('currency_code',id,()=>str(i.currency_code,8)),gross:checked('summary_total',id,()=>decimal(i.summary_total)),source_modified:checked('modified',id,()=>str(i.modified,40))};});
 const invalid=rows.find((r,i)=>i>0&&r.external_id<=rows[i-1].external_id);if(invalid)throw new FormatError('sort',invalid.external_id);
 return {rows,has_more:page<pages,total};
}
async function one(key,job,fetcher,timeoutMs){const controller=new AbortController();let timed=false;const timer=setTimeout(()=>{timed=true;controller.abort();},timeoutMs);try{
 const r=await fetcher(buildUrl(job),{method:'GET',headers:{apikey:key.trim(),Accept:'application/json'},redirect:'error',signal:controller.signal,cache:'no-store'});
 if(r.status===401||r.status===403)return {code:'upstream_auth'};if(r.status===429)return {code:'upstream_rate'};if(r.status>=500)return {code:'upstream_http',retry:true};if(!r.ok)return {code:'upstream_http'};
 if(!r.headers.get('content-type')?.toLowerCase().includes('application/json'))return format('content_type');
 const reader=r.body?.getReader();if(!reader)return format('body');const decoder=new TextDecoder();let raw='',size=0;
 while(true){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>524288){await reader.cancel();return format('body_size');}raw+=decoder.decode(value,{stream:true});}raw+=decoder.decode();
 try{return {code:'ok',...project(parseExactMoney(raw),job)};}catch(e){return e instanceof FormatError?format(e.field,e.external_id):format('json');}
 }catch{return {code:timed?'upstream_timeout':'upstream_network',retry:true};}finally{clearTimeout(timer);}}
export async function readPage(key,job,fetcher=fetch,timeoutMs=6000,delay=ms=>new Promise(r=>setTimeout(r,ms))){if(typeof key!=='string'||!key.trim())return {code:'not_configured',attempts:0};try{buildUrl(job);}catch{return {...format('request'),attempts:0};}let r=await one(key,job,fetcher,timeoutMs),attempts=1;if(r.retry){await delay(400);r=await one(key,job,fetcher,timeoutMs);attempts++;}delete r.retry;return {...r,attempts};}
