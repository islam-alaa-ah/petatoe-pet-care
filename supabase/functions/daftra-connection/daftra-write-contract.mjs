// INTERNAL DEVELOPMENT COMPONENT. Not imported by any deployed HTTP handler.
// No network default. An actual trusted DB composition root must atomically issue
// and consume a fresh, committed claim and prove the account write contract.
// API documentation describes candidate request fields, not proof of this account's
// posting, payment defaults, source persistence or electronic-invoice acceptance.
import {validateStoredIntent} from './remote-invoice-readback.mjs';
const origin='https://petatoecare.daftra.com';
const uuid=v=>typeof v==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(v);
const fp=v=>typeof v==='string'&&/^[a-f0-9]{64}$/.test(v);
const id=v=>{if(typeof v!=='string'&&typeof v!=='number')throw Error('ID');if(typeof v==='number'&&!Number.isSafeInteger(v))throw Error('ID');const s=String(v);if(!/^[1-9]\d{0,14}$/.test(s))throw Error('ID');return Number(s);};
const rev=v=>{if(typeof v!=='number'&&typeof v!=='string')throw Error('REV');if(typeof v==='string'&&!/^(0|[1-9]\d*)$/.test(v))throw Error('REV');const n=Number(v);if(!Number.isSafeInteger(n)||n<0)throw Error('REV');return n;};
const date=v=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(v)&&Number.isFinite(Date.parse(v))&&new Date(v).toISOString().slice(0,10)===v;
function fixed(v){if(typeof v!=='string'||!/^\d{1,12}(?:\.\d{1,6})?$/.test(v))throw Error('DECIMAL');const [a,b='']=v.split('.');return BigInt(a)*1000000n+BigInt(b.padEnd(6,'0'));}
function cents(v){const n=fixed(v);if(n%10000n)throw Error('CENTS');return n/10000n;}
function jsonDecimal(v){const n=Number(v);if(!Number.isFinite(n)||fixed(String(n))!==fixed(v))throw Error('PRECISION');return n;}
const route=Object.freeze({cash:1,bank:2,manual_payment_20:2});
const same=(a,b)=>String(a)===String(b);
const isTrue=x=>x===true;
function assertTax(t){if(id(t?.id)!==1||fixed(String(t.value))!==15000000n||!same(t.included,1)||!same(t.is_active,1)||!same(t.branch_id,1))throw Error('VAT_CONTRACT_HOLD');}
function assertBase(s,kind){if(s?.reason!=='STORED_PLAN_INTEGRITY_PASS'||!uuid(s.operationId)||!fp(s.fingerprint)||s.ledgerState!=='sent_unknown'||s.remoteId!==null||rev(s.ledgerRevision)<1||s.plan?.environment!=='production'||s.plan?.schemaVersion!==1)throw Error('CLAIM_SNAPSHOT_HOLD');if(kind==='invoice'&&!/^visits:[a-f0-9]{64}$/.test(s.scopeKey))throw Error('CLAIM_SCOPE_HOLD');}
function validatePaymentEvent(e){if(!uuid(e?.paymentIntentId)||e.reference!=='PETATOE-PAY-'+e.paymentIntentId||!date(e.date)||!Object.hasOwn(route,e.method)||id(e.treasuryId)!==route[e.method]||cents(e.amount)<=0n)throw Error('PAYMENT_EVENT_HOLD');return e;}
function assertRoute(c,method,treasury){const r=c?.routes?.[method];if(!r||r.payment_gateway!==method||!same(r.active,1)||!same(r.branch_id,1)||id(r.treasury_id)!==treasury)throw Error('PAYMENT_ROUTE_HOLD');}
// Only the existing, no-discount v1 intent is supported. Explicitly reject unsupported
// line-level tax rounding, unit conversion and discount contracts, not silently round them.
export function buildClaimedInvoiceRequest(s,c){
 assertBase(s,'invoice');const p=s.plan,i=validateStoredIntent(s,p.requestId,p.anchorVisitId);
 if(!i||!uuid(p.requestId)||!uuid(p.anchorVisitId))throw Error('INVOICE_PLAN_HOLD');
 assertTax(c?.tax);
 if(c?.version!=='P0906_DAFTRA_WRITE_V1'||![c.invoiceWriteVerified,c.explicitUnpaidContractVerified,c.orderSourceWriteVerified,c.baseUnitsVerified,c.pricePolicyVerified,c.executionDatePolicyVerified].every(isTrue)||c.pricePolicy!=='VAT_INCLUDED'||c.paymentPolicy!=='SEPARATE_LEDGER_PAYMENTS'||c.unpaidPayloadPolicy!=='PAYMENT_IS_PAID_0')throw Error('INVOICE_WRITE_CONTRACT_HOLD');
 let net=0n,vat=0n;
 for(const l of i.lines){const total=fixed(l.quantity)*fixed(l.grossUnit);if(total%10000000000n)throw Error('LINE_PRECISION');const gross=total/10000000000n;const n=(gross*100n+57n)/115n;net+=n;vat+=gross-n;}
 if(net!==cents(i.net)||vat!==cents(i.vat))throw Error('LINE_VAT_ROUNDING_HOLD');
 if(!Array.isArray(p.paymentEvents)||p.paymentEvents.length>100)throw Error('PAYMENT_HISTORY_HOLD');const used=new Set();let paid=0n;
 for(const e of p.paymentEvents){validatePaymentEvent(e);if(used.has(e.paymentIntentId))throw Error('PAYMENT_EVENT_DUPLICATE');used.add(e.paymentIntentId);assertRoute(c,e.method,id(e.treasuryId));paid+=cents(e.amount);}
 if(paid>cents(i.gross))throw Error('PAYMENT_TOTAL_HOLD');
 const store=id(i.storeId);
 const body={Invoice:{client_id:id(i.clientId),store_id:store,branch_id:1,currency_code:'SAR',date:i.executionDate,po_number:i.reference,notes:i.reference,order_source_id:id(i.sourceId),is_offline:true,draft:false,discount:0,discount_amount:0},InvoiceItem:i.lines.map(l=>({product_id:id(l.productId),quantity:jsonDecimal(l.quantity),unit_price:jsonDecimal(l.grossUnit),tax1:1,tax2:null,discount:0,discount_type:2,store_id:store})),Payment:{is_paid:0}};
 return {url:origin+'/api2/invoices?request_branch_id=1',body};
}
// Individual payment uses the existing ledger's invoice:<id>:payment:<uuid> scope.
// The DB claim consumer must additionally prove the payment event belongs to the
// parent invoice's immutable stored plan, the invoice has been read back, and that
// payment has not already been observed. No blind retry or invoice-level replay.
export function buildClaimedPaymentRequest(s,c){
 assertBase(s,'payment');const p=s.plan,invoice=id(p.invoiceId),e=validatePaymentEvent(p);
 if(s.scopeKey!==`invoice:${invoice}:payment:${e.paymentIntentId}`||!uuid(p.parentInvoiceOperationId)||!fp(p.parentInvoiceFingerprint)||p.currency!=='SAR'||id(p.branchId)!==1)throw Error('PAYMENT_PARENT_HOLD');
 if(c?.version!=='P0906_DAFTRA_WRITE_V1'||c.paymentWriteVerified!==true||c.paymentReferenceWriteVerified!==true||c.paymentTreasuryWriteVerified!==true||c.paymentDatePolicyVerified!==true)throw Error('PAYMENT_WRITE_CONTRACT_HOLD');assertRoute(c,e.method,id(e.treasuryId));
 return {url:origin+'/api2/invoice_payments.json?request_branch_id=1',body:{InvoicePayment:{invoice_id:invoice,amount:jsonDecimal(e.amount),payment_method:e.method,date:e.date,transaction_id:e.reference,treasury_id:id(e.treasuryId)}}};
}
async function ack(r){if(r.status!==202||!r.headers.get('content-type')?.toLowerCase().includes('application/json'))throw Error('SEND_RESULT_UNKNOWN');const reader=r.body?.getReader();if(!reader)throw Error('SEND_RESULT_UNKNOWN');const d=new TextDecoder();let n=0,raw='';try{while(true){const {done,value}=await reader.read();if(done)break;n+=value.byteLength;if(n>65536){await reader.cancel();throw Error('SEND_RESULT_UNKNOWN');}raw+=d.decode(value,{stream:true});}raw+=d.decode();}finally{reader.releaseLock();}let x;try{x=JSON.parse(raw);}catch{throw Error('SEND_RESULT_UNKNOWN');}if(x?.result!=='successful'||!same(x.code,202))throw Error('SEND_RESULT_UNKNOWN');return {status:'ACKNOWLEDGED_UNVERIFIED',remoteCandidateId:String(id(x.id)),retryAllowed:false,financialPostingVerified:false,localConfirmationAllowed:false};}
// No default fetch or credential access. The server-side claim consumer is a future
// adapter, not a browser flag. It must atomically consume a durable one-shot claim,
// match current mode/actor/revision, and check current authoritative contract facts.
// A lost claim response, timeout, error or 202 with unknown schema never permits retry.
export function createClaimBoundWriteTransport({fetcher,readCredentials,consumeFreshClaim,recheckDispatch,timeoutMs=10000}={}){
 if([fetcher,readCredentials,consumeFreshClaim,recheckDispatch].some(f=>typeof f!=='function')||!Number.isInteger(timeoutMs)||timeoutMs<1||timeoutMs>60000)throw Error('WRITE_ADAPTERS_MISSING');
 const used=new Set();
 return Object.freeze({async send(kind,s,k){
  if(!['invoice','payment'].includes(kind))throw Error('WRITE_ROUTE_DENIED');assertBase(s,kind);
  if(!k||k.operationId!==s.operationId||k.scopeKey!==s.scopeKey||k.fingerprint!==s.fingerprint||rev(k.ledgerRevision)!==rev(s.ledgerRevision)||!uuid(k.actorId))throw Error('CLAIM_BINDING_HOLD');const setting=rev(k.settingsRevision);
  const token=`${s.operationId}:${rev(s.ledgerRevision)}`;if(used.has(token))throw Error('CLAIM_ALREADY_USED');used.add(token);
  const binding={kind,operationId:s.operationId,scopeKey:s.scopeKey,fingerprint:s.fingerprint,ledgerRevision:rev(s.ledgerRevision),actorId:k.actorId,settingsRevision:setting};
  const matches=a=>a?.mode==='live'&&a.actorAuthorized===true&&a.financialActivationApproved===true&&a.kind===kind&&a.operationId===s.operationId&&a.scopeKey===s.scopeKey&&a.fingerprint===s.fingerprint&&rev(a.ledgerRevision)===rev(s.ledgerRevision)&&a.actorId===k.actorId&&rev(a.settingsRevision)===setting&&a.ledgerState==='sent_unknown';
  const a=await consumeFreshClaim(binding);
  if(!matches(a)||a.freshClaimConsumed!==true||!uuid(a.dispatchTicketId))throw Error('WRITE_AUTHORIZATION_HOLD');
  // The DB adapter must compare the supplied plan with the persisted plan while
  // consuming the claim. Build from the committed plan returned by that adapter.
  const authoritative=a.snapshot;if(authoritative?.operationId!==s.operationId||authoritative?.fingerprint!==s.fingerprint||authoritative?.scopeKey!==s.scopeKey||rev(authoritative?.ledgerRevision)!==rev(s.ledgerRevision))throw Error('AUTHORITATIVE_CLAIM_HOLD');
  const {url,body}=(kind==='invoice'?buildClaimedInvoiceRequest:buildClaimedPaymentRequest)(authoritative,a.contract);
  const credentials=await readCredentials();if(typeof credentials?.key!=='string'||!credentials.key.trim()||/\s/.test(credentials.key.trim()))throw Error('WRITE_CREDENTIAL_HOLD');
  const headers={apikey:credentials.key.trim(),Accept:'application/json','Content-Type':'application/json'};
  if(a.contract.authMode==='APIKEY_AND_BEARER'){if(typeof credentials.token!=='string'||!credentials.token.trim()||/\s/.test(credentials.token.trim()))throw Error('WRITE_CREDENTIAL_HOLD');headers.Authorization='Bearer '+credentials.token.trim();}else if(a.contract.authMode!=='APIKEY')throw Error('AUTH_CONTRACT_HOLD');
  // Recheck current mode and the consumed ticket immediately before dispatch. This
  // cannot recall a request after it has started; turning off live must not imply
  // remote rollback. A failed recheck leaves the operation for readback, not retry.
  const latest=await recheckDispatch({...binding,dispatchTicketId:a.dispatchTicketId});
  if(!matches(latest)||latest.dispatchTicketId!==a.dispatchTicketId||latest.dispatchTicketValid!==true)throw Error('WRITE_AUTHORIZATION_HOLD');
  const controller=new AbortController();const timer=setTimeout(()=>controller.abort(),timeoutMs);
  try{return await ack(await fetcher(url,{method:'POST',headers,body:JSON.stringify(body),redirect:'error',cache:'no-store',signal:controller.signal}));}catch{throw Error('SEND_RESULT_UNKNOWN');}finally{clearTimeout(timer);}
 }});
}
