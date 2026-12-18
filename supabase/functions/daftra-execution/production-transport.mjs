// P09.15 production network transport. No external write route; single POST only after consumed DB claim.
export function parseAccountIdentityPage(body,entity,entityId){
 const bad=()=>{throw Error("ACCOUNT_NATIVE_SHAPE_HOLD");};
 if(!body||typeof body!=="object"||Array.isArray(body)||body.success===false||body.result==="failed"||Number(body.code)>=400)bad();
 const p=body.pagination??body, n=v=>typeof v==="number"&&Number.isSafeInteger(v)&&v>=0?v:typeof v==="string"&&/^\d{1,8}$/.test(v)?Number(v):NaN;
 if(!Array.isArray(body.data)||n(p.current_page)!==1||n(p.last_page)!==1||n(p.per_page)!==20||n(p.total)!==body.data.length||body.data.length>20)bad();
 if(body.data.length?(n(p.from)!==1||n(p.to)!==body.data.length):!(p.from===null&&p.to===null))bad();
 const ids=new Set();
 for(const r of body.data){
  if(!r||typeof r!=="object"||Array.isArray(r)||!/^[1-9]\d{0,14}$/.test(String(r.id))||ids.has(String(r.id))||String(r.branch_id)!=="1"||r.entity_type!==entity||String(r.entity_id)!==String(entityId)||!["0","1"].includes(String(r.type))||!/^[1-9]\d{0,14}$/.test(String(r.journal_cat_id))||!["0","1"].includes(String(r.is_hidden)))bad();
  ids.add(String(r.id));
 }
 return body.data;
}
export function createPaidServiceTransport({apiKey,getToken,readJson,fetcher=fetch,timeoutMs=12000,makeURL=(path,base)=>new URL(path,base),timeoutSignal=ms=>AbortSignal.timeout(ms)}){
 const origin="https://petatoecare.daftra.com";
 const id=x=>{if(!["number","string"].includes(typeof x)||!/^[1-9]\d{0,14}$/.test(String(x)))throw Error("ID_HOLD");return String(x);};
 const day=x=>{if(typeof x!=="string"||!/^\d{4}-\d{2}-\d{2}$/.test(x)||!Number.isFinite(Date.parse(x))||new Date(x).toISOString().slice(0,10)!==x)throw Error("DATE_HOLD");return x;};
 const count=x=>{if(!["string","number"].includes(typeof x)||!/^\d{1,8}$/.test(String(x)))throw Error("PAGINATION_HOLD");return Number(x);};
 const same=(a,b)=>id(a)===id(b);
 const validScope=s=>{if(s?.branchId!=="1"||!/^PETATOE-[a-f0-9]{64}$/.test(s.reference??""))throw Error("SCOPE_HOLD");return {client:id(s.clientId),date:day(s.executionDate)};};
 let sent=false;
 async function headers(oauth){if(oauth){const a=await getToken();if(a?.ok!==true||typeof a.token!=="string"||!a.token||/\s/.test(a.token))throw Error("OAUTH_HOLD");return {Accept:"application/json",Authorization:"Bearer "+a.token};}const k=apiKey();if(typeof k!=="string"||!k||/\s/.test(k))throw Error("KEY_HOLD");return {Accept:"application/json",apikey:k,"Content-Type":"application/json"};}
 async function request(path,params,{oauth=false,postBody,expected=200}={}){
  const u=makeURL(path,origin);if(u.origin!==origin)throw Error("ROUTE_HOLD");u.searchParams.set("request_branch_id","1");
  for(const [k,v] of Object.entries(params))u.searchParams.set(k,String(v));
  const response=await fetcher(u.href,{method:postBody===undefined?"GET":"POST",headers:await headers(oauth),redirect:"error",cache:"no-store",signal:timeoutSignal(timeoutMs),...(postBody===undefined?{}:{body:JSON.stringify(postBody)})});
  if(response.status!==expected||!response.headers.get("content-type")?.toLowerCase().includes("application/json")){await response.body?.cancel();throw Error("HTTP_OR_FORMAT_HOLD");}
  const x=await readJson(response,4194304);
  if(!x||typeof x!=="object"||Array.isArray(x)||x.result!=="successful"||Number(x.code)!==expected)throw Error("RESPONSE_HOLD");
  return x;
 }
 async function list(path,field,params,oauth,validate){
  const x=await request(path,{...params,page:1,limit:100},{oauth}),p=x.pagination;
  if(!p||!Object.hasOwn(p,"next")||!Object.hasOwn(p,"prev")||p.next!==null||p.prev!==null)throw Error("PAGINATION_HOLD");
  const total=count(p.total_results),page=count(p.page),pages=count(p.page_count);
  if(total===0&&(page===0||page===1)&&(pages===0||pages===1)&&(x.data===false||x.data===null||Array.isArray(x.data)&&x.data.length===0))return [];
  if(page!==1||pages!==1||!Array.isArray(x.data)||x.data.length!==total||total<1||total>100)throw Error("PAGINATION_HOLD");
  const seen=new Set();return x.data.map(entry=>{
   const r=entry?.[field];if(!r||typeof r!=="object"||Array.isArray(r)||!same(r.branch_id,1)||seen.has(id(r.id))||!validate(r))throw Error("ROW_SCOPE_HOLD");seen.add(id(r.id));
   if(field==="Invoice"){const out={...r};for(const k of ["InvoiceItem","InvoiceTax","InvoicePayment","InvoiceDocument"]){if(Object.hasOwn(entry,k)&&Object.hasOwn(r,k))throw Error("AMBIGUOUS_ASSOCIATION");if(Object.hasOwn(entry,k))out[k]=entry[k];}return out;}
   return r;
  });
 }
 async function readDocuments(intent){
  const {client,date}=validScope(intent),filter={client_id:client,date_from:date,date_to:date};
  const [invoices,payments]=await Promise.all([
   list("/api2/invoices","Invoice",{...filter,recursive:1},false,r=>same(r.client_id,client)&&r.date===date),
   list("/api2/invoice_payments.json","InvoicePayment",filter,true,r=>Boolean(id(r.invoice_id))&&(r.client_id===null||same(r.client_id,client))&&(r.date===date||r.date===date+" 00:00:00"))
  ]);
  return {invoices,payments};
 }
 async function readJournalHeaders(type,remoteId){
  if(!["invoice","invoice_payment"].includes(type))throw Error("JOURNAL_TYPE_HOLD");
  const n=id(remoteId);
  return list("/api2/journals.json","Journal",{entity_type:type,entity_id:n},true,r=>r.entity_type===type&&same(r.entity_id,n));
 }
 // Instance must be request-local. Only internal trusted code may call this method
 // after database consumption and committed-state verification; never from browser data.
 async function sendOnce(candidate,claim,committed,issueId,rebuild){
  if(sent)throw Error("NO_REPLAY");
  if(claim?.consumed!==true||committed?.ledgerState!=="sent_unknown"||committed.ledgerRevision!==1||claim.operationId!==committed.operationId||claim.fingerprint!==committed.fingerprint||JSON.stringify(claim.plan)!==JSON.stringify(committed.plan)||committed.plan?.issueRequestId!==issueId)throw Error("CLAIM_HOLD");
  const exact=rebuild(committed,issueId);
  if(candidate?.url!==origin+"/api2/invoices?request_branch_id=1"||candidate.dispatchAllowed!==false||JSON.stringify(candidate)!==JSON.stringify(exact))throw Error("PAYLOAD_HOLD");
  sent=true;
  const response=await request("/api2/invoices",{},{postBody:exact.body,expected:202});
  return id(response.id);
 }
 async function readReferenceDocuments(plan){
  const i=plan?.intent,{client}=validScope(i),p=plan.paymentEvents?.[0];
  if(!/^PETATOE-PAY-[a-f0-9-]{36}$/.test(p?.reference??""))throw Error("REFERENCE_HOLD");
  const [invoices,payments]=await Promise.all([
   // Daftra ignored po_number on a production read. Do not use that filter as absence evidence.
   list("/api2/invoices","Invoice",{client_id:client,recursive:-1},false,r=>same(r.client_id,client)&&Object.hasOwn(r,"po_number")&&Object.hasOwn(r,"notes")),
   list("/api2/invoice_payments.json","InvoicePayment",{transaction_id:p.reference},true,r=>r.transaction_id===p.reference&&Boolean(id(r.invoice_id))&&(r.client_id===null||same(r.client_id,client)))
  ]);
  return {invoices:invoices.filter(r=>r.po_number===i.reference||r.notes===i.reference),payments};
 }
 async function readBranchLinkedDocuments(){
  const valid=r=>Object.hasOwn(r,"source_id")&&Object.hasOwn(r,"source_type")&&Object.hasOwn(r,"subscription_id")&&/^[1-9]\d{0,14}$/.test(String(r.client_id))&&/^[1-9]\d{0,14}$/.test(String(r.staff_id));
  const [refunds,credits]=await Promise.all([
   list("/api2/refund_receipts.json","RefundReceipt",{},true,r=>String(r.type)==="6"&&valid(r)),
   list("/api2/credit_notes.json","CreditNote",{},true,r=>String(r.type)==="5"&&valid(r))
  ]);
  return {refunds,credits};
 }
 async function readLinkedDocuments(intent){
  const {client}=validScope(intent);
  const valid=r=>same(r.client_id,client)&&Object.hasOwn(r,"source_id")&&Object.hasOwn(r,"source_type")&&Object.hasOwn(r,"subscription_id");
  const [refunds,credits]=await Promise.all([
   list("/api2/refund_receipts.json","RefundReceipt",{client_id:client},true,valid),
   list("/api2/credit_notes.json","CreditNote",{client_id:client},true,valid)
  ]);
  return {refunds,credits};
 }
 async function readAccountCategory(category){
  const cat=id(category),limit=100,max=10;
  async function readPage(page){
   const x=await request("/api2/journal_accounts.json",{journal_cat_id:cat,page,limit},{oauth:true}),p=x.pagination;
   if(!p||!Object.hasOwn(p,"next")||!Object.hasOwn(p,"prev"))throw Error("ACCOUNT_PAGE_HOLD");
   const total=count(p.total_results),pages=count(p.page_count),n=count(p.page);
   if(total===0&&page===1&&[0,1].includes(pages)&&[0,1].includes(n)&&p.next===null&&p.prev===null&&(!x.data||Array.isArray(x.data)&&x.data.length===0))return {total,pages:1,rows:[]};
   if(n!==page||pages!==Math.ceil(total/limit)||pages<1||pages>max||page>pages||!Array.isArray(x.data)||x.data.length!==Math.min(limit,total-(page-1)*limit)||(page===1?p.prev!==null:typeof p.prev!=="string")||(page===pages?p.next!==null:typeof p.next!=="string"))throw Error("ACCOUNT_PAGE_HOLD");
   const rows=x.data.map(x=>{const r=x?.JournalAccount;if(!r||!same(r.journal_cat_id,cat)||!same(r.branch_id,1)||!id(r.id))throw Error("ACCOUNT_SCOPE_HOLD");return r;});
   return {total,pages,rows};
  }
  const first=await readPage(1),all=[...first.rows];
  for(let start=2;start<=first.pages;start+=3){
   const next=await Promise.all(Array.from({length:Math.min(3,first.pages-start+1)},(_,j)=>readPage(start+j)));
   for(const x of next){if(x.pages!==first.pages||x.total!==first.total)throw Error("ACCOUNT_PAGE_CHANGED");all.push(...x.rows);}
  }
  if(all.length!==first.total||new Set(all.map(x=>id(x.id))).size!==all.length)throw Error("ACCOUNT_COUNT_HOLD");
  return all;
 }
 async function readAccountIdentity(value){
  const n=id(value);
  const routes=[["/v2/api/entity/journal_account/"+n+"/1",true],["/api2/journal_accounts/"+n+".json",true]];
  for(const [path,oauth] of routes){
   try{
    const x=await request(path,{},{oauth});
    const r=x.data?.JournalAccount??x.data?.JournalCat??x.data;
    if(r&&typeof r==="object"&&!Array.isArray(r)&&same(r.id,n)&&same(r.branch_id,1)&&Object.hasOwn(r,"entity_type")&&Object.hasOwn(r,"entity_id")&&Object.hasOwn(r,"journal_cat_id")&&Object.hasOwn(r,"is_hidden"))return r;
   }catch{}
  }
  throw Error("ACCOUNT_DETAIL_HOLD");
 }
 async function readAccountsByEntity(entity,entityId){
  if(!["sales","income_tax","treasury","client"].includes(entity)||!/^\d{1,15}$/.test(String(entityId))||(String(entityId)==="0")!==(entity==="sales"))throw Error("ACCOUNT_ENTITY_SCOPE_HOLD");
  const fields=["id","entity_type","entity_id","type","branch_id","is_hidden","journal_cat_id"];
  // Native entity list contract: direct rows and Laravel pagination. Entity keys
  // are server-owned candidates, never supplied by the browser.
  const errors=[];
  for(const key of ["journal_accounts","journal_account"]){
   try{
    const u=makeURL("/v2/api/entity/"+key+"/list/1",origin);
    if(u.origin!==origin)throw Error("ACCOUNT_ROUTE_HOLD");
    for(const [k,v] of Object.entries({request_branch_id:"1",mode:"api",version:"2",page:"1",per_page:"20","filter[entity_type][equal]":entity,"filter[entity_id][equal]":String(entityId)}))u.searchParams.set(k,v);
    for(const name of fields)u.searchParams.append("fields[]","journal_accounts."+name);
    const r=await fetcher(u.href,{method:"GET",headers:await headers(true),redirect:"error",cache:"no-store",signal:timeoutSignal(timeoutMs)});
    if(r.status!==200){await r.body?.cancel();errors.push([401,403,404,405,422,429].includes(r.status)?"HTTP_"+r.status:"HTTP_OTHER");continue;}
    if(!r.headers.get("content-type")?.toLowerCase().includes("application/json")){await r.body?.cancel();errors.push("FORMAT");continue;}
    const result=parseAccountIdentityPage(await readJson(r,2097152),entity,entityId);
    if(result.length===0){errors.push("EMPTY");continue;}
    return {rows:result,reason:"ACCOUNT_NATIVE_MATCH"};
   }catch{errors.push("SCHEMA_OR_NETWORK");}
  }
  return {rows:null,reason:errors.includes("HTTP_403")||errors.includes("HTTP_401")?"ACCOUNT_NATIVE_PERMISSION_HOLD":errors.includes("HTTP_429")?"ACCOUNT_NATIVE_RATE_LIMIT_HOLD":errors.includes("SCHEMA_OR_NETWORK")?"ACCOUNT_NATIVE_SCHEMA_HOLD":errors.includes("EMPTY")?"ACCOUNT_NATIVE_EMPTY_HOLD":"ACCOUNT_NATIVE_ROUTE_HOLD"};
 }
 async function readClientIdentity(value){
  const n=id(value);
  for(const key of ["clients","client"]){
   try{
    const u=makeURL("/v2/api/entity/"+key+"/list/1",origin);
    if(u.origin!==origin)throw Error("CLIENT_ROUTE");
    for(const [k,v] of Object.entries({request_branch_id:"1",mode:"api",version:"2",page:"1",per_page:"20","filter[id][equal]":n}))u.searchParams.set(k,v);
    for(const name of ["id","branch_id"])u.searchParams.append("fields[]","clients."+name);
    const r=await fetcher(u.href,{method:"GET",headers:await headers(true),redirect:"error",cache:"no-store",signal:timeoutSignal(timeoutMs)});
    if(r.status!==200||!r.headers.get("content-type")?.toLowerCase().includes("application/json")){await r.body?.cancel();continue;}
    const b=await readJson(r,262144),p=b?.pagination??b;
    if(b?.success===false||b?.result==="failed"||Number(b?.code)>=400||!Array.isArray(b?.data)||b.data.length!==1||Number(p.current_page)!==1||Number(p.last_page)!==1||Number(p.total)!==1||Number(p.from)!==1||Number(p.to)!==1||!same(b.data[0].id,n)||!same(b.data[0].branch_id,1))continue;
    return {id:String(b.data[0].id),branch_id:"1"};
   }catch{}
  }
  try{const x=await request("/api2/clients/"+n+".json",{},{}),r=x.data?.Client;if(r&&same(r.id,n)&&same(r.branch_id,1))return {id:String(r.id),branch_id:"1"};}catch{}
  return null;
 }
 return Object.freeze({readDocuments,readReferenceDocuments,readLinkedDocuments,readBranchLinkedDocuments,readJournalHeaders,readAccountCategory,readAccountIdentity,readAccountsByEntity,readClientIdentity,sendOnce});
}
export async function reviewTransportEvidence(scope,transport){
 const result=(reason,fields={})=>({reason,writeAttempts:0,dispatchAllowed:false,retryAllowed:false,remoteAbsenceProven:false,financialPostingVerified:false,...fields});
 try{
  const s=scope?.snapshot,i=s?.plan?.intent,f=scope?.finalization;
  if(scope?.reason!=="AUDIT_SCOPE_READY"||scope.dispatchAllowed!==false||s?.ledgerState!=="complete"||s.reason!=="STORED_PLAN_INTEGRITY_PASS"||!f||String(f.remoteInvoice)!==String(s.remoteId))return result("TRANSPORT_SCOPE_HOLD");
  const {invoices,payments}=await transport.readDocuments(i);
  const same=(a,b)=>String(a)===String(b);
  const refs=invoices.filter(x=>x.po_number===i.reference||x.notes===i.reference),pay=payments.filter(x=>x.transaction_id===s.plan.paymentEvents[0].reference);
  const embedded=refs[0]?.InvoicePayment;
  if(refs.length!==1||pay.length!==1||!same(refs[0].id,s.remoteId)||!same(pay[0].invoice_id,s.remoteId)||!same(pay[0].id,f.remotePayment)||!Array.isArray(embedded)||embedded.length!==1||!same(embedded[0].id,pay[0].id))return result("TRANSPORT_DOCUMENT_SCOPE_HOLD");
  const [ij,pj]=await Promise.all([transport.readJournalHeaders("invoice",s.remoteId),transport.readJournalHeaders("invoice_payment",f.remotePayment)]);
  const journalHeaderMatch=ij.length===1&&pj.length===1&&same(ij[0].id,f.invoiceJournal)&&same(pj[0].id,f.paymentJournal)&&same(ij[0].draft,0)&&same(pj[0].draft,0);
  return result(journalHeaderMatch?"TRANSPORT_READBACK_MATCH":"TRANSPORT_JOURNAL_SCOPE_HOLD",{invoiceListMatch:true,paymentListMatch:true,journalHeaderMatch});
 }catch{return result("TRANSPORT_READ_HOLD");}
}
