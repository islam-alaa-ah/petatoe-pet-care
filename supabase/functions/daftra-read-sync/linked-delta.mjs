// Read-only reconciliation candidate. No database writes, payment allocation,
// authorization refresh, invoice issue or automatic deletion. The worker must
// persist a complete successful snapshot atomically before advancing a cursor.
const PAGE_SIZE=10,MAX_PAGES=10;
const KINDS={refunds:{type:'6',member:'RefundReceipt',path:'refund_receipts'},credits:{type:'5',member:'CreditNote',path:'credit_notes'}};
const fail=reason=>{throw Error('LINKED_SYNC_'+reason)};
const id=v=>typeof v==='string'||Number.isSafeInteger(v)?(/^[1-9]\d{0,14}$/.test(String(v))?String(v):null):null;
const link=v=>v===null||v===0||v==='0'?null:id(v)||fail('ROW');
const order=(a,b)=>a.length-b.length||(a<b?-1:a>b?1:0);
const timestamp=v=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/.test(v)&&Number.isFinite(Date.parse(v.replace(' ','T')+'Z'))&&new Date(v.replace(' ','T')+'Z').toISOString().slice(0,19).replace('T',' ')===v;
const amount=v=>(typeof v==='string'||Number.isSafeInteger(v))&&/^-?\d{1,12}(?:\.\d{1,30})?$/.test(String(v))?String(v):null;
function project(kind,r){
 const k=KINDS[kind];
 if(!k||!r||!id(r.id)||!id(r.client_id)||String(r.branch_id)!=='1'||String(r.type)!==k.type||!['0','1'].includes(String(r.draft))||!timestamp(r.modified)||amount(r.summary_total)===null||!Object.hasOwn(r,'subscription_id')||!Object.hasOwn(r,'source_id')||!Object.hasOwn(r,'source_type')||!(r.source_type===null||typeof r.source_type==='string'&&r.source_type.length<=80))fail('ROW');
 return {id:id(r.id),kind,type:k.type,branchId:'1',clientId:id(r.client_id),draft:String(r.draft),parentId:link(r.subscription_id),sourceId:link(r.source_id),sourceType:r.source_type,modified:r.modified,gross:amount(r.summary_total)};
}
function pageInteger(v){if(!(Number.isSafeInteger(v)||typeof v==='string'&&/^\d+$/.test(v)))fail('PAGINATION');const n=Number(v);if(!Number.isSafeInteger(n)||n<0)fail('PAGINATION');return n}
function validateSnapshot(s){
 if(!s||s.complete!==true||s.branchId!=='1'||!Array.isArray(s.rows)||s.rows.length>2*MAX_PAGES*PAGE_SIZE)fail('SNAPSHOT');
 const seen=new Set();
 const rows=s.rows.map(r=>{
  if(!r||!KINDS[r.kind])fail('ROW');
  const row=project(r.kind,{id:r.id,client_id:r.clientId,branch_id:r.branchId,type:r.type,draft:r.draft,subscription_id:r.parentId,source_id:r.sourceId,source_type:r.sourceType,modified:r.modified,summary_total:r.gross});
  if(seen.has(row.id))fail('DUPLICATE');seen.add(row.id);return row;
 });
 for(const kind of Object.keys(KINDS))if(rows.filter(r=>r.kind===kind).length>MAX_PAGES*PAGE_SIZE)fail('SNAPSHOT');
 return rows.sort((a,b)=>order(a.id,b.id));
}
// Fixed server-selected routes. No client-selected host or path.
export function buildLinkedReadUrl(kind,page){
 if(!Object.hasOwn(KINDS,kind)||!Number.isSafeInteger(page)||page<1||page>MAX_PAGES)fail('REQUEST');
 const url=new URL('https://petatoecare.daftra.com/api2/'+KINDS[kind].path+'.json');
 url.search=new URLSearchParams({request_branch_id:'1',page:String(page),limit:String(PAGE_SIZE)}).toString();
 return url.toString();
}
async function scan(readPage){
 const rows=[];
 for(const kind of Object.keys(KINDS)){
  let total=null;
  for(let page=1;page<=MAX_PAGES;page++){
   const body=await readPage(kind,page);
   if(!body||body.code!==200||body.result!=='successful'||!Array.isArray(body.data))fail('ENVELOPE');
   const p=body.pagination,observed=pageInteger(p?.total_results),pages=pageInteger(p?.page_count);
   if(pageInteger(p?.page)!==page||observed>MAX_PAGES*PAGE_SIZE||pages!==(observed===0?Math.max(0,Math.min(1,pages)):Math.ceil(observed/PAGE_SIZE))||page>Math.max(1,pages)||body.data.length!==Math.min(PAGE_SIZE,Math.max(0,observed-(page-1)*PAGE_SIZE))||total!==null&&observed!==total)fail('PAGINATION');
   total=observed;
   for(const entry of body.data)rows.push(project(kind,entry?.[KINDS[kind].member]));
   if(page>=pages)break;
  }
 }
 return validateSnapshot({complete:true,branchId:'1',rows});
}
// A repeated bounded scan rejects obvious page drift. It is not a provider
// transaction snapshot; callers must not infer deletion or grant permissions.
export async function collectLinkedSnapshot(readPage){
 if(typeof readPage!=='function')fail('REQUEST');
 const first=await scan(readPage),second=await scan(readPage);
 if(JSON.stringify(first)!==JSON.stringify(second))fail('CHANGED');
 return {complete:true,branchId:'1',rows:second};
}
export function planLinkedChanges(previous,current){
 const before=previous===null?[]:validateSnapshot(previous),after=validateSnapshot(current);
 const old=new Map(before.map(r=>[r.id,r])),now=new Map(after.map(r=>[r.id,r]));
 const added=[],changed=[],missing=[],refresh=new Set(),review=new Set();
 const touch=r=>{if(r.parentId)refresh.add(r.parentId);else review.add(r.id);};
 for(const row of after){
  const prior=old.get(row.id);
  if(!prior){added.push(row);touch(row);}
  else if(JSON.stringify(prior)!==JSON.stringify(row)){changed.push(row);touch(prior);touch(row);}
 }
 for(const row of before)if(!now.has(row.id)){missing.push(row);touch(row);review.add(row.id);}
 return {added,changed,missing,refreshInvoiceIds:[...refresh].sort(order),reviewDocumentIds:[...review].sort(order),deletionConfirmed:false};
}
