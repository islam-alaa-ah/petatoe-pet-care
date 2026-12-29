import {createSourceOAuth} from './oauth.mjs';
import {collectLinkedSnapshot,buildLinkedReadUrl,planLinkedChanges} from '../daftra-read-sync/linked-delta.mjs';
import {parseExactMoney} from './read.mjs';
const base='https://petatoecare.daftra.com/api2/';
const check=(ok,code)=>{if(!ok)throw Error(code)};
const id=v=>{check(/^[1-9]\d{0,14}$/.test(String(v)),'id');return String(v)};
const money=v=>{check(/^-?\d{1,12}(\.\d{1,30})?$/.test(String(v)),'money');return String(v)};
const unique=rows=>check(new Set(rows.map(r=>r.id)).size===rows.length,'duplicate');
const stamp=v=>{check(/^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d$/.test(v)&&new Date(v.replace(' ','T')+'Z').toISOString().slice(0,19).replace('T',' ')===v,'stamp');return v};
const field=x=>{check(typeof x==='string'||typeof x==='number','field');return String(x).slice(0,120)};
export function invoice(x){
 check(String(x?.branch_id)==='1'&&String(x.site_id)==='4481171'&&String(x.type)==='0'&&x.currency_code==='SAR'&&Array.isArray(x.InvoicePayment),'invoice');
 const payments=x.InvoicePayment.map(p=>{
  check(id(p.invoice_id)===id(x.id)&&String(p.branch_id)==='1'&&(p.client_id==null||id(p.client_id)===id(x.client_id)),'payment');
  return {id:id(p.id),method:field(p.payment_method),amount:money(p.amount),treasury:p.treasury_id==null?null:field(p.treasury_id),date:p.date??null,status:p.status??null};
 }).sort((a,b)=>Number(a.id)-Number(b.id));
 unique(payments);
 return {id:id(x.id),client:id(x.client_id),no:field(x.no),modified:stamp(x.modified),gross:money(x.summary_total),
 paid:money(x.summary_paid),unpaid:money(x.summary_unpaid),refund:money(x.summary_refund??0),draft:field(x.draft),deleted:x.deleted_at??null,
 status:x.payment_status??null,cancelled:x.cancelled??x.canceled??null, payments};
}
// A bounded overlap at the prior timestamp also covers rows sharing the same second.
export async function stream(kind,mark,get){
 const sales=kind==='invoices';check(sales||kind==='payments','kind');
 const path=sales?'invoices':'invoice_payments.json',member=sales?'Invoice':'InvoicePayment';
 const all=[];let total;
 for(let page=1;page<=8;page++){
  const url=base+path+'?request_branch_id=1&limit=20&sort=modified&direction=desc&page='+page+(sales?'&recursive=1':'');
  const b=await get(url),p=b?.pagination;
  check(b?.result==='successful'&&b.code===200&&Array.isArray(b.data)&&Number(p?.page)===page,'page');
  total??=Number(p.total_results);
  check(Number.isSafeInteger(total)&&total>0&&Number(p.total_results)===total&&Number(p.page_count)===Math.ceil(total/20)&&b.data.length===Math.min(20,total-20*(page-1)),'count');
  for(const entry of b.data){
   const v=entry[member];check(String(v?.branch_id)==='1','branch');
   const modified=stamp(v.modified);
   check(!all.length||modified<=all.at(-1).modified,'sort');
   all.push({id:id(v.id),modified,parent:sales?id(v.id):id(v.invoice_id),record:sales?v:null});
  }
  unique(all);
  if(!mark||all.at(-1).modified<mark||page===Number(p.page_count))return {mark:mark&&mark>all[0].modified?mark:all[0].modified,rows:all.filter(x=>!mark||x.modified>=mark)};
 }
 throw Error('overflow');
}
export async function reconcile(state,get,lookup){
 const staff=new Map();
 const linked=await collectLinkedSnapshot(async(k,p)=>{
  const b=await get(buildLinkedReadUrl(k,p));
  for(const e of b?.data??[]){const x=e.RefundReceipt??e.CreditNote;const key=id(x.id),s=String(x.staff_id);
   check(!staff.has(key)||staff.get(key)===s,'staff');staff.set(key,s)}
  return b;
 });
 const changes=planLinkedChanges(state.linked,linked);
 const sales=await stream('invoices',state.marks.invoices,get);
 const payments=await stream('payments',state.marks.payments,get);
 const records=new Map(),missing=[];
 for(const row of sales.rows)if(Array.isArray(row.record.InvoicePayment))records.set(row.id,invoice(row.record));
 for(const key of changes.refreshInvoiceIds)records.delete(key);
 const targets=new Set([...state.pending,...changes.refreshInvoiceIds,...payments.rows.map(x=>x.parent),...sales.rows.map(x=>x.id),...state.rotate].map(id));
 const pending=[...targets].filter(k=>!records.has(k));
 // Cap detailed reads; persist the remainder in the same transaction as the cursor.
 const batch=pending.splice(0,48);
 const numbers=lookup&&batch.length?await lookup(batch):null;
 for(let i=0;i<batch.length;i+=3)await Promise.all(batch.slice(i,i+3).map(async key=>{
  if(lookup){
   const no=numbers?.[key];
   if(!no){pending.push(key);return}
   check(/^\d{1,30}$/.test(no),'number');
   const page=await get(base+'invoices?request_branch_id=1&recursive=1&limit=20&page=1&no='+no);
   const n=Number(page?.pagination?.total_results);
   check(page?.code===200&&page.result==='successful'&&Array.isArray(page.data)&&n===page.data.length&&n<=20&&Number(page.pagination.page_count)<=1,'lookup');
   if(n===0){missing.push(key);return}
   const match=page.data.filter(e=>String(e.Invoice?.id)===key&&String(e.Invoice.no)===no);
   check(match.length===1,'mismatch');
   records.set(key,invoice(match[0].Invoice));return;
  }
  const b=await get(base+'invoices/'+key+'.json?request_branch_id=1');
  if(b===null){missing.push(key);return}
  check(b?.data?.Invoice&&(!Object.hasOwn(b,'code')||Number(b.code)===200)&&(!Object.hasOwn(b,'result')||b.result==='successful'),'detail');
  const x=b.data?.Invoice;const row=invoice(x&& !Object.hasOwn(x,'InvoicePayment') && Array.isArray(b.data.InvoicePayment)?{...x,InvoicePayment:b.data.InvoicePayment}:x);check(row.id===key,'parent');records.set(key,row);
 }));
 const reviews=[];
 for(const x of linked.rows){
  const orig=records.get(x.parentId),actor=staff.get(x.id);
  if(!orig||orig.client!==x.clientId||orig.draft!=='0'||orig.deleted||orig.cancelled||x.draft!=='0'||x.sourceId||x.sourceType!==null||!actor||!/^\d+$/.test(actor)||Number(x.gross)<=0||Number(x.gross)>Number(orig.gross))continue;
  reviews.push({document:[x.id,x.clientId,actor,'1',x.type,'0',null,null,x.parentId],gross:x.gross,original:orig.gross});
 }
 return {linked,changes,marks:{invoices:sales.mark,payments:payments.mark},invoices:[...records.values()],reviews,missing,pending};
}
export function reader(key,request,env){
 const token=createSourceOAuth({fetcher:request,getCredentials:()=>Object.fromEntries(['client_id','client_secret','username','password'].map(k=>[k,env('DAFTRA_OAUTH_'+k.toUpperCase())]))});
 return async url=>{
  const u=new URL(url);
  check(u.origin==='https://petatoecare.daftra.com'&&u.searchParams.get('request_branch_id')==='1'&&/^\/api2\/(invoices(\/[1-9]\d*\.json)?|(?:refund_receipts|credit_notes|invoice_payments)\.json)$/.test(u.pathname),'route');
  const fetchRead=headers=>request(url,{method:'GET',headers:{...headers,Accept:'application/json'},redirect:'error',signal:AbortSignal.timeout(8000)});
  const endpoint=u.pathname.includes('refund_receipts')?'refund':u.pathname.includes('credit_notes')?'credit':u.pathname.includes('invoice_payments')?'payment':u.pathname.endsWith('/invoices')?'list':'detail';
  let r=['payment','credit','refund'].includes(endpoint)?null:await fetchRead({apikey:key.trim()});
  if(!r||[401,403,404,405].includes(r.status)){
   if(r)await r.body?.cancel();
   const auth=await token();check(auth.ok,'oauth');
   r=await fetchRead({Authorization:'Bearer '+auth.token});
  }
  if(r.status===404&&u.pathname.startsWith('/api2/invoices/'))return null;
  check(r.ok&&r.headers.get('content-type')?.includes('application/json'),endpoint+'http'+r.status);
  const stream=r.body.getReader(),decoder=new TextDecoder('utf-8',{fatal:true});let raw='',size=0;
  try{while(true){const {value,done}=await stream.read();if(done)break;size+=value.length;if(size>4194304){await stream.cancel();throw Error('size')}raw+=decoder.decode(value,{stream:true})}}finally{stream.releaseLock()}
  return parseExactMoney(raw+decoder.decode());
 };
}