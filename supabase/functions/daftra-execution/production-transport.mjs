import {readExactInvoiceEnvelope} from './remote-audit-runtime.mjs';
import {normalizeContractLedger} from './p10-contract-balance.mjs';
import {createRefundReadAdapter} from './p10-account-refund-read-adapter.mjs';
import {collectionReferenceMatches} from './p10-document-notes.mjs';
import {normalizeAdvanceReport} from './p10-advance-report.mjs';
import {validateCorrectionClaim} from './correction-refund.mjs';
import {parseCustomerCoveragePage} from './appointment-preflight.mjs';
import {verifyStockReadback} from './stock-readback.mjs';
import {parseWarehouseAvailability} from './warehouse-availability.mjs';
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
// The stock_transactions.json endpoint can ignore store_id. Scan the explicit branch and partition only after complete validated pagination.
export function partitionBranchStockMovements(rows){
 const validId=x=>["string","number"].includes(typeof x)&&/^[1-9]\d{0,14}$/.test(String(x));
 const fields=["id","added_by","branch_id","store_id","product_id","order_id","ref_id","source_type","transaction_type","status","ignored","quantity","quantity2","unit_factor","unit_factor_id","cost","currency_code","currency_rate","received_date"];
 if(!Array.isArray(rows)||rows.length>3000)throw Error("STOCK_BRANCH_ROWS_HOLD");
 const stores={"1":[],"2":[],"3":[]},seen=new Set();
 for(const r of rows){
  if(!r||typeof r!=="object"||Array.isArray(r)||!fields.every(k=>Object.hasOwn(r,k))||!validId(r.id)||!validId(r.product_id)||String(r.branch_id)!=="1"||!Object.hasOwn(stores,String(r.store_id))||seen.has(String(r.id)))throw Error("STOCK_BRANCH_SCOPE_HOLD");
  seen.add(String(r.id));stores[String(r.store_id)].push(r);
 }
 if(Object.values(stores).reduce((n,a)=>n+a.length,0)!==rows.length)throw Error("STOCK_BRANCH_COUNT_HOLD");
 return {stores,total:rows.length};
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
 async function request(path,params,{oauth=false,postBody,expected=200,receiptDiagnostic=false}={}){
  const u=makeURL(path,origin);if(u.origin!==origin)throw Error("ROUTE_HOLD");u.searchParams.set("request_branch_id","1");
  for(const [k,v] of Object.entries(params))u.searchParams.set(k,String(v));
  const response=await fetcher(u.href,{method:postBody===undefined?"GET":"POST",headers:{...await headers(oauth),...(postBody===undefined?{}:{"Content-Type":"application/json"})},redirect:"error",cache:"no-store",signal:timeoutSignal(timeoutMs),...(postBody===undefined?{}:{body:JSON.stringify(postBody)})});
  if(response.status!==expected||!response.headers.get("content-type")?.toLowerCase().includes("application/json")){if(receiptDiagnostic)console.warn("P10_RECEIPT_POST_HTTP_OR_FORMAT",Number(response.status));await response.body?.cancel();throw Error("HTTP_OR_FORMAT_HOLD");}
  const x=await readJson(response,4194304);
  if(!x||typeof x!=="object"||Array.isArray(x)||x.result!=="successful"||Number(x.code)!==expected){if(receiptDiagnostic)console.warn("P10_RECEIPT_POST_RESPONSE_HOLD");throw Error("RESPONSE_HOLD");}
  return x;
 }
 async function list(path,field,params,oauth,validate,maxPages=1){
  const seen=new Set(),rows=[];
  let total,pages;
  for(let page=1;page<=maxPages;page++){
   const x=await request(path,{...params,...(maxPages>1?{sort:"id",direction:"asc"}:{}),page,limit:100},{oauth}),p=x.pagination;
   if(!p||!Object.hasOwn(p,"next")||!Object.hasOwn(p,"prev"))throw Error("PAGINATION_HOLD");
   const observedTotal=count(p.total_results),observedPage=count(p.page),observedPages=count(p.page_count);
   if(page===1&&observedTotal===0&&[0,1].includes(observedPage)&&[0,1].includes(observedPages)&&p.next===null&&p.prev===null&&(x.data===false||x.data===null||Array.isArray(x.data)&&x.data.length===0))return [];
   total??=observedTotal;
   pages??=observedPages;
   if(total<1||total>maxPages*100||pages!==Math.ceil(total/100)||observedTotal!==total||observedPages!==pages||observedPage!==page
     ||(p.prev===null)!==(page===1)||(p.next===null)!==(page===pages)||!Array.isArray(x.data)||x.data.length!==Math.min(100,total-rows.length))throw Error("PAGINATION_HOLD");
   for(const entry of x.data){
    const r=entry?.[field];if(!r||typeof r!=="object"||Array.isArray(r)||!same(r.branch_id,1)||seen.has(id(r.id))||!validate(r))throw Error("ROW_SCOPE_HOLD");seen.add(id(r.id));
    if(field!=="Invoice"){rows.push(r);continue;}
    const out={...r};for(const k of ["InvoiceItem","InvoiceTax","InvoicePayment","InvoiceDocument"]){if(Object.hasOwn(entry,k)&&Object.hasOwn(r,k))throw Error("AMBIGUOUS_ASSOCIATION");if(Object.hasOwn(entry,k))out[k]=entry[k];}rows.push(out);
   }
   if(page===pages)return rows;
  }
  throw Error("PAGINATION_HOLD");
 }
 async function readDocuments(intent,events){
  if(intent?.roundingContract==='EXPANDED_COLLECTION_V4'){
   const {client}=validScope(intent),invoiceDay=day(intent.invoiceDate);
   const [invoices,payments]=await Promise.all([
    list("/api2/invoices","Invoice",{client_id:client,date_from:invoiceDay,date_to:invoiceDay,recursive:1},false,r=>same(r.client_id,client)&&r.date===invoiceDay),
    list("/api2/invoice_payments.json","InvoicePayment",{client_id:client,include_starting_balance:1},true,r=>Boolean(id(r.invoice_id))&&(r.client_id===null||same(r.client_id,client)),10)
   ]);
   return {invoices,payments};
  }
  const {client,date}=validScope(intent),invoiceDay=["MULTI_SERVICE_EXACT_4DP","EXPANDED_PAID_EXACT_4DP"].includes(intent.roundingContract)?day(intent.invoiceDate):date,filter={client_id:client,date_from:date,date_to:date},invoiceFilter={client_id:client,date_from:invoiceDay,date_to:invoiceDay};
  const [invoices,payments]=await Promise.all([
   list("/api2/invoices","Invoice",{...invoiceFilter,recursive:1},false,r=>same(r.client_id,client)&&r.date===invoiceDay),
   list("/api2/invoice_payments.json","InvoicePayment",filter,true,r=>Boolean(id(r.invoice_id))&&(r.client_id===null||same(r.client_id,client))&&(r.date===date||r.date===date+" 00:00:00"))
  ]);
  return {invoices,payments};
 }
 async function readPaymentReference(reference){
  if(!/^PETATOE-PAY-[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(reference??''))throw Error("REFERENCE_HOLD");
  return list("/api2/invoice_payments.json","InvoicePayment",{transaction_id:reference,include_starting_balance:1},true,r=>r.transaction_id===reference&&Boolean(id(r.invoice_id)));
 }
 async function sendLaterPaymentOnce(claim,committed,remoteInvoice){
  if(sent||claim?.claimed!==true||claim.state!=='sent_unknown'||committed?.state!=='sent_unknown'||claim.remoteInvoice!==id(remoteInvoice)||!['id','state','amount','date','method','treasuryId','reference'].every(k=>claim[k]===committed[k])||claim.reference!=='PETATOE-PAY-'+claim.id||!/^PETATOE-PAY-[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(claim.reference)||!/^[0-9]{1,8}\.[0-9]{2}$/.test(claim.amount)||Number(claim.amount)<=0||Number(claim.amount)>10000000||!((claim.method==='cash'&&claim.treasuryId==='1')||(['bank','manual_payment_20'].includes(claim.method)&&claim.treasuryId==='2')))throw Error("LATER_CLAIM_HOLD");
  const when=day(claim.date);
  if(when!==new Date(Date.now()+10800000).toISOString().slice(0,10))throw Error("LATER_DATE_HOLD");
  sent=true;
  const x=await request("/api2/invoice_payments.json",{},{oauth:true,postBody:{InvoicePayment:{invoice_id:Number(remoteInvoice),amount:Number(claim.amount),payment_method:claim.method,date:when,transaction_id:claim.reference}},expected:202});
  return id(x.id);
 }
 // Documented Daftra client-payment endpoints. Read only; auto-allocation and treasury selection
 // must be verified independently before enabling a POST.
 async function readAdvanceReport(clientId,type){
  const client=id(clientId);if(!["advance_payment","credit_note"].includes(type))throw Error("P10_ADVANCE_REPORT_TYPE");
  const x=await request("/api2/reports/advance_payments",{group_by:"client",is_summary:0,currency:"SAR",invoice_type:type,client_id:client,branch_id:1},{oauth:true});
  return normalizeAdvanceReport(x.data,client,type);
 }
 async function readClientPaymentDetail(value){
  const n=id(value),x=await request("/api2/client_payments/"+n+".json",{},{oauth:true}),r=x.data?.ClientPayment;
  if(!r||!same(r.id,n)||!same(r.branch_id,1)||!id(r.client_id))throw Error("CLIENT_PAYMENT_DETAIL_SCOPE_HOLD");
  return r;
 }
 // Complete bounded client-scoped scans. Never treat a filtered/missing page as absence.
 async function readClientPaymentsForReceipt(clientId){
  const client=id(clientId);
  return list("/api2/client_payments.json","ClientPayment",{client_id:client,include_starting_balance:1},true,r=>same(r.client_id,client)&&Object.hasOwn(r,"invoice_id")&&Object.hasOwn(r,"notes")&&Object.hasOwn(r,"transaction_id"),10);
 }
 // Explicit client_credit filter: Daftra can exclude this method in general payment lists.
 async function readClientCreditPayments(clientId){
  const client=id(clientId);
  return list("/api2/invoice_payments.json","InvoicePayment",{client_id:client,payment_method:"client_credit"},true,r=>r.payment_method==="client_credit"&&Boolean(id(r.invoice_id))&&(r.client_id===null||same(r.client_id,client)),10);
 }
 async function readClientInvoicesForReceipt(clientId){
  const client=id(clientId);
  return list("/api2/invoices","Invoice",{client_id:client,recursive:-1},false,r=>same(r.client_id,client)&&Object.hasOwn(r,"summary_unpaid")&&Object.hasOwn(r,"draft")&&Object.hasOwn(r,"type")&&Object.hasOwn(r,"deleted_at"),10);
 }
 let clientReceiptSent=false;
 async function recordClientPaymentOnce(plan,claim,committed){
  const keys=["amount","branch_id","client_id","currency_code","date","notes","payment_method","status","transaction_id","treasury_id"].sort();
  if(clientReceiptSent||claim?.kind!=="fresh"||!claim.claimToken||committed?.state!=="sent_unknown"||committed.ready!==true||claim.claimToken!==committed.claimToken||Object.keys(plan??{}).sort().join()!==keys.join()||Object.keys(committed.plan??{}).sort().join()!==keys.join()||!keys.every(k=>plan[k]===committed.plan[k]))throw Error("P10_RECEIPT_CLAIM_HOLD");
  if(plan.branch_id!==1||plan.status!==1||plan.currency_code!=="SAR"||!["cash","bank","manual_payment_20"].includes(plan.payment_method)||plan.treasury_id!==(plan.payment_method==="cash"?1:2)||typeof plan.amount!=="string"||!/^\d{1,10}\.\d{2}$/.test(plan.amount)||Number(plan.amount)<=0||!/^دفعة على حساب العقد رقم [A-Za-z0-9/_-]{1,64} \| PETATOE-P10:[a-f0-9-]{36}$/.test(plan.notes)||typeof plan.transaction_id!=="string"||!plan.transaction_id.trim()||plan.transaction_id.length>160)throw Error("P10_RECEIPT_PAYLOAD_HOLD");
  id(plan.client_id);day(plan.date);clientReceiptSent=true;
  // Treasury is chosen by Daftra. Verify configuration before sending and actual treasury after.
  const {branch_id:branch,...body}=plan; // branch is already pinned in request URL; preserve the immutable ledger plan.
  body.amount=Number(plan.amount);
  if(body.amount.toFixed(2)!==plan.amount)throw Error("P10_RECEIPT_AMOUNT_WIRE_HOLD");
  const x=await request("/api2/client_payments.json",{},{oauth:true,postBody:{ClientPayment:body},expected:202,receiptDiagnostic:true});
  if(!/^[1-9]\d{0,14}$/.test(String(x.id)))console.warn("P10_RECEIPT_POST_MISSING_ID");
  return {created_id:Number(id(x.id))};
 }
 async function readClientPaymentReference(clientId,reference){
  const client=id(clientId);
  if(typeof reference!=="string"||!reference.trim()||reference.length>160)throw Error("CLIENT_PAYMENT_REFERENCE_HOLD");
  return list("/api2/client_payments.json","ClientPayment",{client_id:client,transaction_id:reference,include_starting_balance:1},true,r=>same(r.client_id,client)&&r.transaction_id===reference,10);
 }
 async function readInvoicePaymentDetail(value){
  const n=id(value),x=await request("/api2/invoice_payments/"+n+".json",{},{oauth:true}),r=x.data?.InvoicePayment;
  if(!r||!same(r.id,n)||!same(r.branch_id,1)||!id(r.invoice_id))throw Error("PAYMENT_DETAIL_SCOPE_HOLD");
  return r;
 }
 // P10 accounting candidate: do not reuse an invoice_payment ID for a client payment.
 // A missing or unsupported entity is a hold, never evidence of no accounting entry.
 async function readClientReceiptJournalCandidate(remoteId){
  const n=id(remoteId);
  return list("/api2/journals.json","Journal",{entity_type:"client_payment",entity_id:n},true,r=>r.entity_type==="client_payment"&&same(r.entity_id,n));
 }
 async function readJournalHeaders(type,remoteId){
  if(!["invoice","invoice_payment","requisition","refund_receipt"].includes(type))throw Error("JOURNAL_TYPE_HOLD");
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
  if(i.roundingContract==='EXPANDED_COLLECTION_V4'){
   if(!Array.isArray(plan.paymentEvents)||plan.paymentEvents.length>20||new Set(plan.paymentEvents.map(e=>e.reference)).size!==plan.paymentEvents.length||plan.paymentEvents.some(e=>!/^PETATOE-PAY-[a-f0-9-]{36}$/.test(e.reference??'')))throw Error("REFERENCE_HOLD");
   const invoices=await list("/api2/invoices","Invoice",{client_id:client,recursive:-1},false,r=>same(r.client_id,client)&&Object.hasOwn(r,"po_number")&&Object.hasOwn(r,"notes"),10);
   const payments=[];for(let n=0;n<plan.paymentEvents.length;n+=4){const rows=await Promise.all(plan.paymentEvents.slice(n,n+4).map(e=>list("/api2/invoice_payments.json","InvoicePayment",{transaction_id:e.reference},true,r=>r.transaction_id===e.reference&&Boolean(id(r.invoice_id))&&(r.client_id===null||same(r.client_id,client)))));payments.push(...rows.flat());}
   return {invoices:invoices.filter(r=>collectionReferenceMatches(r,i.reference)),payments};
  }
  if(!/^PETATOE-PAY-[a-f0-9-]{36}$/.test(p?.reference??""))throw Error("REFERENCE_HOLD");
  const [invoices,payments]=await Promise.all([
   // Daftra ignored po_number on a production read. Do not use that filter as absence evidence.
   list("/api2/invoices","Invoice",{client_id:client,recursive:-1},false,r=>same(r.client_id,client)&&Object.hasOwn(r,"po_number")&&Object.hasOwn(r,"notes")),
   list("/api2/invoice_payments.json","InvoicePayment",{transaction_id:p.reference},true,r=>r.transaction_id===p.reference&&Boolean(id(r.invoice_id))&&(r.client_id===null||same(r.client_id,client)))
  ]);
  return {invoices:invoices.filter(r=>r.po_number===i.reference||r.notes===i.reference),payments};
 }
 async function readBranchLinkedDocuments(){
  const valid=r=>Object.hasOwn(r,"source_id")&&Object.hasOwn(r,"source_type")&&Object.hasOwn(r,"subscription_id")&&/^[1-9]\d{0,14}$/.test(String(r.client_id))&&(/^[1-9]\d{0,14}$/.test(String(r.staff_id))||String(r.staff_id)==="-3");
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
  if(!["sales","income_tax","treasury","client","sales_cost","store","returns"].includes(entity)||!/^\d{1,15}$/.test(String(entityId))||(String(entityId)==="0")!==["sales","sales_cost","returns"].includes(entity))throw Error("ACCOUNT_ENTITY_SCOPE_HOLD");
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
 async function readCustomerCoverage(){
  const fields=["id","business_name","first_name","last_name","phone1","phone2","branch_id","suspend"];
  const page=async n=>{
   const u=makeURL("/v2/api/entity/client/list/1",origin);if(u.origin!==origin)throw Error("CUSTOMER_ROUTE_HOLD");
   for(const [k,v] of Object.entries({request_branch_id:"1",mode:"api",version:"2",page:String(n),per_page:"100"}))u.searchParams.set(k,v);
   for(const k of fields)u.searchParams.append("fields[]","clients."+k);
   const r=await fetcher(u.href,{method:"GET",headers:await headers(true),redirect:"error",cache:"no-store",signal:timeoutSignal(timeoutMs)});
   if(r.status!==200||!r.headers.get("content-type")?.toLowerCase().includes("application/json")){await r.body?.cancel();throw Error("CUSTOMER_HTTP_HOLD");}
   return parseCustomerCoveragePage(await readJson(r,1048576),n,100);
  };
  const first=await page(1),rows=[...first.rows];
  for(let n=2;n<=first.pages;n++){
   const r=await page(n);if(r.total!==first.total||r.pages!==first.pages)throw Error("CUSTOMER_PAGE_CHANGED");rows.push(...r.rows);
  }
  if(rows.length!==first.total||new Set(rows.map(r=>String(r.id))).size!==rows.length)throw Error("CUSTOMER_COUNT_HOLD");
  return {readComplete:true,total:first.total,rows};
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
 // Read-only stock ports. No create-requisition route, even on absence.
 async function readStockPages(path,field,params,limit,valid){
  const maxPages=30;
  async function get(page){
   const x=await request(path,{...params,page,limit},{oauth:true}),p=x.pagination;
   if(!p||!Object.hasOwn(p,"prev")||!Object.hasOwn(p,"next"))throw Error("STOCK_PAGES_HOLD");
   const total=count(p.total_results),pages=count(p.page_count),n=count(p.page);
   if(total===0&&page===1&&[0,1].includes(n)&&[0,1].includes(pages)&&p.next===null&&p.prev===null&&(!x.data||Array.isArray(x.data)&&x.data.length===0))return {total,pages:1,rows:[]};
   // Requisition list may ignore requested limit. Require complete declared pages,
   // exact total and unique IDs across the scan, not an assumed page size.
   if(n!==page||pages<1||pages>maxPages||page>pages||!Array.isArray(x.data)||!x.data.length||x.data.length>100||(page===1?p.prev!==null:typeof p.prev!=="string")||(page===pages?p.next!==null:typeof p.next!=="string"))throw Error("STOCK_PAGES_HOLD");
   return {total,pages,rows:x.data.map(z=>{const r=z?.[field];if(!r||!same(r.branch_id,1)||!id(r.id)||!valid(r))throw Error("STOCK_ROW_HOLD");return r;})};
  }
  const first=await get(1),rows=[...first.rows];
  for(let page=2;page<=first.pages;page++){
   const x=await get(page);if(x.total!==first.total||x.pages!==first.pages)throw Error("STOCK_PAGE_CHANGED");rows.push(...x.rows);
  }
  if(rows.length!==first.total||new Set(rows.map(x=>id(x.id))).size!==rows.length)throw Error("STOCK_COUNT_HOLD");
  return rows;
 }
 // Share only the in-flight branch scan across concurrent store reads. Never reuse a completed pre-dispatch scan for finalization.
 let stockBranchInFlight=null;
 function readBranchStockMovements(){
  if(stockBranchInFlight)return stockBranchInFlight;
  stockBranchInFlight=readStockPages("/api2/stock_transactions.json","StockTransaction",{},20,r=>["1","2","3"].includes(String(r.store_id)))
   .then(partitionBranchStockMovements).finally(()=>{stockBranchInFlight=null;});
  return stockBranchInFlight;
 }
 async function readStockCoverage(storeId){
  const store=id(storeId);
  if(!["1","2","3"].includes(store))throw Error("STOCK_BRANCH_SCOPE_HOLD");
  const [headers,branch]=await Promise.all([
   readStockPages("/api2/requisitions","Requisition",{store_id:store,summary:1},20,r=>String(r.store_id)===store||(String(r.type)==="3"&&String(r.to_store_id)===store)),
   readBranchStockMovements()
  ]);
  return {requisitions:{complete:true,storeId:store,rows:headers},movements:{complete:true,storeId:store,rows:branch.stores[store]},branchMovementCount:branch.total};
 }
 async function readWarehouseInvoice(invoiceId,refundIntent){
  // Refund paths use the proven client/date-scoped recursive invoice list.
  // No fallback from a failed detail request, and no change to warehouse callers.
  if(refundIntent!==undefined){
   const n=id(invoiceId),{client,date}=validScope(refundIntent),invoiceDay=day(refundIntent.invoiceDate??date);
   const rows=await list("/api2/invoices","Invoice",{client_id:client,date_from:invoiceDay,date_to:invoiceDay,recursive:1},false,r=>same(r.client_id,client)&&r.date===invoiceDay);
   const referenced=rows.filter(r=>r.po_number===refundIntent.reference||r.notes===refundIntent.reference);
   if(referenced.length!==1||!same(referenced[0].id,n))throw Error("WAREHOUSE_INVOICE_SCOPE");
   const r=referenced[0];
   if(!Array.isArray(r.InvoiceItem)||!r.InvoiceItem.length||!Array.isArray(r.InvoicePayment)||!Array.isArray(r.InvoiceTax))throw Error("WAREHOUSE_ASSOCIATION");
   return r;
  }
  const n=id(invoiceId),detail=await readExactInvoiceEnvelope(n,{apiKey,getToken,readJson,fetcher,timeoutSignal,timeoutMs}),r={...detail.data?.Invoice};
  if(!r||!same(r.id,n)||!same(r.branch_id,1))throw Error("WAREHOUSE_INVOICE_SCOPE");
  for(const k of ["InvoiceItem","InvoicePayment","InvoiceTax"]){if(Object.hasOwn(detail.data,k)){if(Object.hasOwn(r,k))throw Error("WAREHOUSE_ASSOCIATION");r[k]=detail.data[k];}}
  return r;
 }
 async function readRefundReceiptDetail(value,correctionRecovery=false){
  // The exact native entity GET is separate from the legacy API2 route.
  // Only the correction handler opts in; neither path can write or resend.
  if(correctionRecovery===true){
   const n=id(value),u=makeURL("/v2/api/entity/refund_receipt/"+n+"/2",origin);
   if(u.origin!==origin)throw Error("ROUTE_HOLD");
   u.searchParams.set("request_branch_id","1");
   u.searchParams.set("mode","api");u.searchParams.set("version","2");
   const response=await fetcher(u.href,{method:"GET",headers:await headers(true),redirect:"error",cache:"no-store",signal:timeoutSignal(timeoutMs)});
   if(response.status!==200){await response.body?.cancel();throw Error("REFUND_NATIVE_HTTP_"+([400,401,403,404,405,422,429,500,502,503,504].includes(response.status)?response.status:"OTHER"));}
   if(!response.headers.get("content-type")?.toLowerCase().includes("application/json")){await response.body?.cancel();throw Error("REFUND_NATIVE_FORMAT_HOLD");}
   const x=await readJson(response,4194304);
   if(!x||typeof x!=="object"||Array.isArray(x)||x.success===false||(Object.hasOwn(x,"result")&&x.result!=="successful")||(Object.hasOwn(x,"code")&&Number(x.code)!==200))throw Error("REFUND_NATIVE_ENVELOPE_HOLD");
   const r=x.data??x;
   if(!r||typeof r!=="object"||Array.isArray(r)||!same(r.id,n)||!same(r.branch_id,1)||String(r.type)!=="6")throw Error("REFUND_NATIVE_SCOPE_HOLD");
   if(!Array.isArray(r.invoice_item)||!r.invoice_item.length||!Array.isArray(r.payment))throw Error("REFUND_NATIVE_ASSOCIATION_HOLD");
   return r;
  }
  const n=id(value),u=makeURL("/api2/refund_receipts/"+n+".json",origin);
  if(u.origin!==origin)throw Error("ROUTE_HOLD");u.searchParams.set("request_branch_id","1");
  const response=await fetcher(u.href,{method:"GET",headers:await headers(true),redirect:"error",cache:"no-store",signal:timeoutSignal(timeoutMs)});
  if(response.status!==200||!response.headers.get("content-type")?.toLowerCase().includes("application/json")){await response.body?.cancel();throw Error("HTTP_OR_FORMAT_HOLD");}
  const x=await readJson(response,4194304);
  if(!x||typeof x!=="object"||Array.isArray(x)||x.success===false||(Object.hasOwn(x,"result")&&x.result!=="successful")||(Object.hasOwn(x,"code")&&Number(x.code)!==200))throw Error("REFUND_DETAIL_HOLD");
  const d=x.data,r=d?.RefundReceipt??d;
  if(!r||typeof r!=="object"||Array.isArray(r)||!same(r.id,n)||!same(r.branch_id,1)||String(r.type)!=="6")throw Error("REFUND_DETAIL_HOLD");
  const out={...r};if(r!==d)for(const k of ["InvoiceItem","InvoiceTax","InvoicePayment"]){if(Object.hasOwn(d,k)&&Object.hasOwn(r,k))throw Error("REFUND_DETAIL_HOLD");if(Object.hasOwn(d,k))out[k]=d[k];}
  return out;
 }
 // Only a freshly committed return claim may reach the documented refund endpoint.
 async function sendRefundOnce(claim,committed,body){
  if(sent||claim?.claimed!==true||claim.state!=='sent_unknown'||committed?.state!=='sent_unknown'||claim.id!==committed.id||claim.reference!==committed.reference||claim.reference!=='PETATOE-RET-'+claim.id||claim.date!==new Date(Date.now()+10800000).toISOString().slice(0,10)||body?.Invoice?.po_number!==claim.reference||body?.Invoice?.notes!==claim.reference+' | '+claim.reason||body?.Invoice?.date!==claim.date||body?.Invoice?.issue_date!==claim.date||Object.hasOwn(body,'Payment')||!Array.isArray(body.InvoiceItem)||!body.InvoiceItem.length||!same(body.Invoice.subscription_id,committed.plan?.remoteInvoice))throw Error("REFUND_CLAIM_HOLD");
  sent=true;const x=await request("/api2/refund_receipts.json",{},{oauth:true,postBody:body,expected:202});return id(x.id);
 }
 // New correction-only transport. No legacy route or browser payload can call it.
 async function sendCorrectionRefundOnce(claim,committed){
  if(sent)throw Error("NO_REPLAY");
  const body=validateCorrectionClaim(claim,committed);
  sent=true;const x=await request("/api2/refund_receipts.json",{},{oauth:true,postBody:body,expected:202});return id(x.id);
 }
 async function readInvoiceRequisitions(invoiceId,storeId){
  const inv=id(invoiceId),store=id(storeId);
  if(!["2","3"].includes(store))throw Error("WAREHOUSE_STORE_SCOPE");
  const scanned=await Promise.all(["1","2","3"].map(s=>readStockPages("/api2/requisitions","Requisition",{store_id:s,summary:1},20,r=>String(r.store_id)===s||String(r.type)==="3"&&String(r.to_store_id)===s)));
  const rows=scanned[Number(store)-1];
  const candidates=scanned.flatMap(a=>a.filter(r=>String(r.order_id)===inv&&String(r.order_type)==="3"));
  if(candidates.some(r=>String(r.store_id)!==store)||candidates.length>1)throw Error("WAREHOUSE_CROSS_STORE_CONFLICT");
  if(candidates.length===1){
   const n=id(candidates[0].id),detail=await request("/api2/requisitions/"+n+".json",{},{oauth:true}),r=detail.data?.Requisition;
   if(!r||!same(r.id,n)||!same(r.order_id,inv)||!same(r.store_id,store)||!same(r.branch_id,1)||String(r.order_type)!=="3"||String(r.status)!==String(candidates[0].status)||String(r.type)!==String(candidates[0].type))throw Error("WAREHOUSE_REQUISITION_CHANGED");
   if(Object.hasOwn(detail.data,"RequisitionItem")){if(Object.hasOwn(r,"RequisitionItem"))throw Error("WAREHOUSE_ASSOCIATION");r.RequisitionItem=detail.data.RequisitionItem;}
   rows[rows.findIndex(x=>same(x.id,n))]=r;
  }
  return {complete:true,storeId:store,rows};
 }
 async function readWarehouseTransfer(reference,sourceId,destinationId){
  const source=id(sourceId),destination=id(destinationId);
  if(source===destination||!["1","2","3"].includes(source)||!["2","3"].includes(destination)||!/^PETATOE-TRANSFER-[a-f0-9-]{36}$/.test(reference))throw Error("TRANSFER_SCOPE");
  const cover=await Promise.all(["1","2","3"].map(s=>readStockCoverage(s)));
  const byId=new Map();for(const c of cover)for(const r of c.requisitions.rows){if(String(r.notes??"").trim()!==reference)continue;const key=id(r.id);if(byId.has(key)){const old=byId.get(key);if(["id","branch_id","store_id","to_store_id","type","order_type","status","date","notes"].some(k=>String(old[k])!==String(r[k])))throw Error("TRANSFER_READ_CHANGED");}else byId.set(key,r);}
  if(byId.size!==1)return {complete:true,count:byId.size};
  const header=[...byId.values()][0],n=id(header.id);
  const detail=await request("/api2/requisitions/"+n+".json",{},{oauth:true}),r=detail.data?.Requisition;
  if(!r||["id","branch_id","store_id","to_store_id","type","order_type","status","date","notes"].some(k=>String(r[k])!==String(header[k])))throw Error("TRANSFER_READ_CHANGED");
  if(Object.hasOwn(detail.data,"RequisitionItem")){if(Object.hasOwn(r,"RequisitionItem"))throw Error("TRANSFER_ASSOCIATION");r.RequisitionItem=detail.data.RequisitionItem;}
  const [journals,sa,da]=await Promise.all([readJournalHeaders("requisition",n),readAccountsByEntity("store",source),readAccountsByEntity("store",destination)]);
  return {complete:true,count:1,requisition:r,movements:cover.flatMap(c=>c.movements.rows),journals,accounts:{source:sa.rows?.length===1?sa.rows[0]:null,destination:da.rows?.length===1?da.rows[0]:null}};
 }
 async function readStockChain(invoiceId,storeId){
  const inv=id(invoiceId),store=id(storeId),coverage=await readStockCoverage(store);
  const headers=[...coverage.requisitions.rows],moves=coverage.movements.rows;
  const candidates=headers.filter(r=>String(r.order_id)===inv&&String(r.order_type)==="3");
  let journals=null,accounts=null;
  if(candidates.length===1){
   const n=id(candidates[0].id);
   const [detail,j,ac,st]=await Promise.all([request("/api2/requisitions/"+n+".json",{},{oauth:true}),readJournalHeaders("requisition",n),readAccountsByEntity("sales_cost","0"),readAccountsByEntity("store",store)]);
   const r=detail.data?.Requisition;
   if(!r||!same(r.id,n)||!same(r.order_id,inv)||!same(r.store_id,store)||!same(r.branch_id,1)||String(r.order_type)!=="3"||String(r.status)!==String(candidates[0].status)||String(r.type)!==String(candidates[0].type)||r.date!==candidates[0].date)throw Error("STOCK_REQUISITION_CHANGED");
   if(Object.hasOwn(detail.data,"RequisitionItem")){if(Object.hasOwn(r,"RequisitionItem"))throw Error("STOCK_ASSOCIATION_HOLD");r.RequisitionItem=detail.data.RequisitionItem;}
   headers[headers.findIndex(x=>same(x.id,n))]=r;
   journals={complete:true,rows:j};accounts={cost:ac.rows?.length===1?ac.rows[0]:null,store:st.rows?.length===1?st.rows[0]:null};
  }
  return {requisitions:{complete:true,storeId:store,rows:headers},movements:{complete:true,storeId:store,rows:moves},journals,accounts,coverage};
 }
 async function readCurrentStockBalances(storeId,productIds){
  const store=id(storeId);if(!Array.isArray(productIds)||productIds.length<1||productIds.length>100)throw Error("BALANCE_SCOPE_HOLD");
  const ids=new Set(productIds.map(id)),fields=["id","product_id","store_id","balance"];
  const readPage=async page=>{
   const u=makeURL("/v2/api/entity/store_stock_balance/list/1",origin);if(u.origin!==origin)throw Error("BALANCE_ROUTE_HOLD");
   for(const [k,v] of Object.entries({request_branch_id:"1",mode:"api",version:"2",page:String(page),per_page:"200","filter[store_id][equal]":store}))u.searchParams.set(k,v);
   for(const k of fields)u.searchParams.append("fields[]","store_stock_balance."+k);
   const r=await fetcher(u.href,{method:"GET",headers:await headers(true),redirect:"error",cache:"no-store",signal:timeoutSignal(timeoutMs)});
   if(r.status!==200||!r.headers.get("content-type")?.toLowerCase().includes("application/json")){await r.body?.cancel();throw Error("BALANCE_HTTP_HOLD");}
   const x=await readJson(r,2097152),p=x?.pagination??x;
   if(!x||x.success===false||x.result==="failed"||Number(x.code)>=400||!Array.isArray(x.data)||count(p.current_page)!==page||count(p.per_page)!==200)throw Error("BALANCE_SCHEMA_HOLD");
   const total=count(p.total),pages=count(p.last_page);
   if(pages!==Math.max(1,Math.ceil(total/200))||pages>30||page>pages||x.data.length!==Math.min(200,total-(page-1)*200)||(total===0?(p.from!==null||p.to!==null):(count(p.from)!==(page-1)*200+1||count(p.to)!==(page-1)*200+x.data.length)))throw Error("BALANCE_PAGE_HOLD");
   return {total,pages,rows:x.data.map(z=>{if(!z||!same(z.store_id,store)||!id(z.id)||!id(z.product_id)||!["string","number"].includes(typeof z.balance)||!/^[-]?\d{1,12}(?:\.\d{1,12})?$/.test(String(z.balance)))throw Error("BALANCE_ROW_HOLD");return {id:id(z.id),productId:id(z.product_id),storeId:store,balance:String(z.balance)};})};
  };
  const first=await readPage(1),rows=[...first.rows];
  for(let page=2;page<=first.pages;page++){const x=await readPage(page);if(x.total!==first.total||x.pages!==first.pages)throw Error("BALANCE_PAGE_CHANGED");rows.push(...x.rows);}
  if(rows.length!==first.total||new Set(rows.map(r=>r.id)).size!==rows.length||new Set(rows.map(r=>r.productId)).size!==rows.length)throw Error("BALANCE_COUNT_HOLD");
  return {rows:rows.filter(r=>ids.has(r.productId)),storeId:store,readComplete:true,dispatchAllowed:false};
 }
 async function readWarehouseAvailability(storeId,productId){
  const store=id(storeId),product=id(productId);if(!["1","2","3"].includes(store))throw Error("AVAILABILITY_SCOPE");
  const b=await request("/api2/reports/warehouse_stock_balance",{product_id:product,warehouse_id:store,status:1},{oauth:true});
  return parseWarehouseAvailability(b,store,product);
 }
 // No confirmation endpoint is guessed. This is the documented create-only
 // route for an approved transfer, never a second sales requisition.
 let transferSent=false;
 async function createTransferOnce(action,claim,body){
  if(transferSent||claim?.code!=="P0927_TRANSFER_CLAIM"||claim.consumed!==true||claim.actionId!==action?.id||claim.issueId!==action?.issueId||claim.reference!==action.reference||JSON.stringify(claim.plan)!==JSON.stringify(action.plan)||body?.Requisition?.notes!==claim.reference)throw Error("TRANSFER_CLAIM_HOLD");
  const p=claim.plan,header=body?.Requisition;
  if(!p||!header||!Array.isArray(p.lines)||!Array.isArray(body.RequisitionItem)||Object.keys(body).sort().join(",")!=="Requisition,RequisitionItem"||Object.keys(header).sort().join(",")!=="currency_code,date,notes,order_type,store_id,to_store_id,type"||header.currency_code!=="SAR"||header.type!==3||header.order_type!==8||String(header.store_id)!==p.sourceStore||String(header.to_store_id)!==p.destinationStore||header.store_id===header.to_store_id||!["1","2","3"].includes(p.sourceStore)||!["2","3"].includes(p.destinationStore)||day(header.date)!==header.date||body.RequisitionItem.length!==p.lines.length||!p.lines.length||p.lines.length>20||!body.RequisitionItem.every((x,n)=>Object.keys(x).sort().join(",")==="product_id,quantity"&&String(x.product_id)===p.lines[n].productId&&x.quantity===p.lines[n].quantity&&Number.isSafeInteger(x.quantity)&&x.quantity>0))throw Error("TRANSFER_BODY_HOLD");
  const u=makeURL("/api2/requisitions",origin);
  if(u.origin!==origin)throw Error("TRANSFER_ROUTE_HOLD");u.searchParams.set("request_branch_id","1");
  transferSent=true;
  const response=await fetcher(u.href,{method:"POST",headers:{...await headers(true),"Content-Type":"application/json"},redirect:"error",cache:"no-store",signal:timeoutSignal(timeoutMs),body:JSON.stringify(body)});
  if(response.status!==200||!response.headers.get("content-type")?.toLowerCase().includes("application/json")){await response.body?.cancel();throw Error("TRANSFER_RESPONSE_HOLD");}
  const v=await readJson(response,262144);
  if(v?.status!==true)throw Error("TRANSFER_RESPONSE_UNCONFIRMED");
  return id(v.id);
 }
 async function readProductUnitIdentity(productId){
  const n=id(productId),fields=["id","branch_id","type","status","deactivate","track_stock","tax1","tax2","tracking_type","unit_template_id","default_retail_factor_id","default_buy_factor_id"];
  const u=makeURL("/v2/api/entity/product/list/1",origin);if(u.origin!==origin)throw Error("PRODUCT_UNIT_ROUTE_HOLD");
  for(const [k,v] of Object.entries({request_branch_id:"1",mode:"api",version:"2",page:"1",per_page:"1","filter[id][equal]":n}))u.searchParams.set(k,v);
  for(const k of fields)u.searchParams.append("fields[]","products."+k);
  const response=await fetcher(u.href,{method:"GET",headers:await headers(true),redirect:"error",cache:"no-store",signal:timeoutSignal(timeoutMs)});
  if(response.status!==200||!response.headers.get("content-type")?.toLowerCase().includes("application/json")){await response.body?.cancel();throw Error("PRODUCT_UNIT_HTTP_HOLD");}
  const x=await readJson(response,262144),p=x?.pagination??x,r=x?.data?.[0];
  if(!x||x.success===false||x.result==="failed"||Number(x.code)>=400||!Array.isArray(x.data)||x.data.length!==1||count(p.current_page)!==1||count(p.last_page)!==1||count(p.per_page)!==1||count(p.total)!==1||count(p.from)!==1||count(p.to)!==1||!r||!same(r.id,n)||!same(r.branch_id,1)||!fields.every(k=>Object.hasOwn(r,k)))throw Error("PRODUCT_UNIT_SCHEMA_HOLD");
  const identity=Object.fromEntries(fields.map(k=>[k,r[k]]));
  if(["189","270","275"].includes(n)&&String(r.unit_template_id)==="1"){
   // Re-read detail, including all factors, not just the default template ID.
   const detail=await request("/api2/products/"+n+".json",{},{oauth:true}),d=detail.data?.Product;
   if(!d||!same(d.id,n)||!same(d.branch_id,1)||String(d.type)!==String(r.type)||String(d.track_stock)!==String(r.track_stock)||!Array.isArray(d.unit_factors)||!d.factor)throw Error("PRODUCT_UNIT_DETAIL_HOLD");
   identity.unitDetail={unit_factors:d.unit_factors,factor:d.factor};
  }
  return identity;
 }
 async function reviewStockChain(expected,invoice){
  try{return verifyStockReadback({expected,invoice,...await readStockChain(expected.invoiceId,expected.storeId)});}
  catch{return {reason:"STOCK_READ_HOLD",stockEvidenceMatched:false,inventoryPostingVerified:false,dispatchAllowed:false,stockWriteAllowed:false,writeAttempts:0};}
 }
 async function readContractLedger(clientId,from,to){
  const group=await readAccountsByEntity("client",id(clientId)),a=group?.rows?.[0];
  if(group?.reason!=="ACCOUNT_NATIVE_MATCH"||group.rows.length!==1||a.entity_type!=="client"||String(a.entity_id)!==id(clientId)||String(a.branch_id)!=="1"||String(a.journal_cat_id)!=="31"||String(a.type)!=="1"||String(a.is_hidden)!=="0"||(a.disabled!=null&&String(a.disabled)!=="0"))throw Error("P10_LEDGER_ACCOUNT_HOLD");
  const x=await request("/api2/reports/ledger",{date_from:day(from),date_to:day(to),journal_account_id:id(a.id),display_all_accounts:"1",fy_id:"0",currency:"SAR",journals_branch_id:"1"},{oauth:true});
  return normalizeContractLedger(x.data,a.id,from,to);
 }
 return Object.freeze({...createRefundReadAdapter({list,request}),readContractLedger,readDocuments,readRefundReceiptDetail,sendRefundOnce,sendCorrectionRefundOnce,readPaymentReference,sendLaterPaymentOnce,readAdvanceReport,readClientPaymentDetail,readClientPaymentsForReceipt,readClientCreditPayments,readClientInvoicesForReceipt,recordClientPaymentOnce,readClientPaymentReference,readInvoicePaymentDetail,readReferenceDocuments,readLinkedDocuments,readBranchLinkedDocuments,readJournalHeaders,readClientReceiptJournalCandidate,readAccountCategory,readAccountIdentity,readAccountsByEntity,readClientIdentity,readCustomerCoverage,readStockCoverage,readStockChain,readWarehouseInvoice,readInvoiceRequisitions,readWarehouseTransfer,readCurrentStockBalances,readWarehouseAvailability,createTransferOnce,readProductUnitIdentity,reviewStockChain,sendOnce});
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
