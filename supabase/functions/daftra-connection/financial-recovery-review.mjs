// P09.06: read-only review of candidate documents and embedded payment evidence.
// No ledger transitions, authorization to retry, or claim of complete remote coverage.
const obj=x=>x!==null&&typeof x==='object'&&!Array.isArray(x);
const id=x=>(typeof x==='string'||typeof x==='number')&&/^[1-9]\d{0,14}$/.test(String(x));
const same=(a,b)=>String(a)===String(b);
const dec=x=>{if((typeof x!=='string'&&typeof x!=='number')||!/^[0-9]{1,12}(?:\.\d{1,6})?$/.test(String(x)))throw Error('DECIMAL');const [a,b='']=String(x).split('.');return BigInt(a)*1000000n+BigInt(b.padEnd(6,'0'));};
const money=x=>{const n=dec(x);if(n%10000n)throw Error('CENTS');return n/10000n;};
const date=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
const nonzero=x=>dec(x)>0n;
// The active branch-1 Daftra gateways and historical completed payments use `bank`,
// not `bank_transfer`. Accept the previous internal plan alias without rewriting its fingerprint.
const paymentMethod=x=>x==='bank_transfer'?'bank':typeof x==='string'&&['cash','bank','manual_payment_20'].includes(x)?x:null;

const locked=()=>({returnClassification:'NOT_EVALUATED',paymentReviewReason:'NOT_EVALUATED',paymentContentMatch:false,paymentCandidateCount:0,unitEvidenceVerified:false,localRecoveryReason:'NOT_EVALUATED',recoveryReady:false});
export const recoveryDefaults=locked;
// Matching physical units needs explicit factor AND name; never infer conversion from amount.
function lines(row){let gross=0n;if(!Array.isArray(row.InvoiceItem)||!row.InvoiceItem.length||row.InvoiceItem.length>100)throw Error('LINES');const m=new Map(),ids=new Set();for(const l of row.InvoiceItem){if(!obj(l)||!id(l.id)||ids.has(String(l.id))||!same(l.invoice_id,row.id)||!id(l.product_id)||!id(l.tax1)||!same(l.store_id,row.store_id)||!(l.tax2===null||same(l.tax2,0))||!(l.discount===null||dec(l.discount)===0n)||typeof l.unit_name!=='string'||!l.unit_name.trim()||!nonzero(l.unit_factor)||!nonzero(l.quantity))throw Error('LINE');ids.add(String(l.id));const amount=dec(l.quantity)*dec(l.unit_price);if(amount%10000000000n)throw Error('LINE_AMOUNT');gross+=amount/10000000000n;const k=JSON.stringify([String(l.product_id),String(l.tax1),String(l.store_id),l.unit_name,dec(l.unit_factor).toString(),dec(l.unit_price).toString()]);m.set(k,(m.get(k)||0n)+dec(l.quantity));}if(gross!==money(row.summary_total))throw Error('LINE_TOTAL');return m;}
function financials(row){const gross=money(row.summary_total),net=money(row.summary_subtotal),vat=money(row.summary_tax1);if(gross<=0n||net<=0n||net+vat!==gross||vat!==(net*15n+50n)/100n||money(row.summary_discount)!==0n||!(row.summary_tax2===null||money(row.summary_tax2)===0n))throw Error('TOTAL');for(const k of ['discount','discount_amount','shipping_amount','adjustment_value','retention_value'])if(!Object.hasOwn(row,k)||!(row[k]===null||dec(row[k])===0n))throw Error('ADJUSTMENT');return {gross,net,vat};}
export function classifyReturns(invoice,coverage,documents){
 if(!coverage?.visiblePagesComplete)return 'LINK_COVERAGE_UNPROVEN';
 if(!Array.isArray(documents)||documents.length!==coverage.linkedCandidateCount)return 'MULTIPLE_DOCUMENTS_REVIEW';
 if(documents.length===0)return 'NO_LINK_CANDIDATE_PROVISIONAL';
 if(documents.length!==1)return 'MULTIPLE_DOCUMENTS_REVIEW';
 const {member,header:r}=documents[0];
 if(!obj(r)||!id(r.id)||same(r.id,invoice.id)||!same(r.client_id,invoice.client_id)||!same(r.branch_id,invoice.branch_id)||r.deleted_at!==null||!same(r.draft,0)||r.e_invoice_status!=='Valid'||r.currency_code!=='SAR')return 'RETURN_MISMATCH_HOLD';
 // A source_id alone, or a credit note even with identical total, does not prove reversal.
 if(member==='CreditNote')return 'CREDIT_NOTE_PURPOSE_UNVERIFIED';
 if(member!=='RefundReceipt'||!same(r.subscription_id,invoice.id)||!same(r.store_id,invoice.store_id)||!date(r.date)||r.date<invoice.date)return 'RETURN_MISMATCH_HOLD';
 try{const a=financials(invoice),b=financials(r),original=lines(invoice),returned=lines(r);if(b.gross>a.gross||b.net>a.net||b.vat>a.vat||money(invoice.summary_refund)!==b.gross)return 'RETURN_MISMATCH_HOLD';
 for(const [k,q] of returned)if(!original.has(k)||q>original.get(k))return 'RETURN_MISMATCH_HOLD';
 const all=original.size===returned.size&&[...original].every(([k,q])=>returned.get(k)===q);
 if(all&&b.gross===a.gross&&b.net===a.net&&b.vat===a.vat)return 'FULL_RETURN_CONTENT_CANDIDATE';
 if(!all&&b.gross<a.gross&&b.net<a.net&&b.vat<=a.vat)return 'PARTIAL_RETURN_CANDIDATE';
 return 'RETURN_MISMATCH_HOLD';}catch{return 'RETURN_DETAILS_OR_UNITS_HOLD';}
}
// Stored plan paymentEvents is a proposed immutable event contract, not existing collection history.
// Embedded invoice payment rows may be incomplete. Even an exact match is provisional.
export function reviewPayments(invoice,plan){const b={paymentContentMatch:false,paymentCandidateCount:0};const hold=paymentReviewReason=>({...b,paymentReviewReason});
 try{const events=plan?.paymentEvents,rows=invoice.InvoicePayment;if(!Array.isArray(events)||events.length>100)return hold('COLLECTION_EVENT_HISTORY_UNVERIFIED');if(!Array.isArray(rows)||rows.length>100)return hold('PAYMENT_READBACK_HOLD');
 const expected=new Map(),seen=new Set();let expectedTotal=0n,actualTotal=0n;
 for(const e of events){if(!obj(e)||typeof e.reference!=='string'||!/^PETATOE-PAY-[A-Za-z0-9_-]{1,80}$/.test(e.reference)||expected.has(e.reference)||!date(e.date)||!id(e.treasuryId)||!paymentMethod(e.method)||!((e.method==='cash'&&same(e.treasuryId,1))||(e.method!=='cash'&&same(e.treasuryId,2)))||money(e.amount)<=0n)return hold('PAYMENT_PLAN_HOLD');expected.set(e.reference,e);expectedTotal+=money(e.amount);}
 for(const r of rows){if(!obj(r)||!id(r.id)||seen.has(String(r.id))||!same(r.invoice_id,invoice.id)||!same(r.client_id,invoice.client_id)||!same(r.branch_id,invoice.branch_id)||r.currency_code!=='SAR'||!same(r.status,1)||money(r.amount)<=0n)return hold('PAYMENT_ROW_HOLD');seen.add(String(r.id));const e=expected.get(r.transaction_id);if(!e||!same(r.treasury_id,e.treasuryId)||r.payment_method!==paymentMethod(e.method)||r.date!==e.date||money(r.amount)!==money(e.amount))return hold('PAYMENT_MISMATCH_HOLD');expected.delete(r.transaction_id);actualTotal+=money(r.amount);}
 const gross=money(invoice.summary_total);if(expected.size||actualTotal!==expectedTotal||actualTotal>gross||money(invoice.summary_paid)!==actualTotal||money(invoice.summary_unpaid)!==gross-actualTotal)return hold('PAYMENT_TOTAL_HOLD');
 return {paymentContentMatch:true,paymentCandidateCount:rows.length,paymentReviewReason:'EMBEDDED_PAYMENT_MATCH_PROVISIONAL'};
 }catch{return hold('PAYMENT_DETAILS_HOLD');}}
export function reviewFinancialRecovery(invoice,plan,coverage,documents,ledgerState){const p=reviewPayments(invoice,plan);const returnClassification=classifyReturns(invoice,coverage,documents);return {...locked(),...p,returnClassification,localRecoveryReason:ledgerState==='complete'?'RECHECK_COMPLETED_LOCAL_LINK':ledgerState==='remote_verified'?'LOCAL_CONFIRMATION_EVIDENCE_REQUIRED':'PERSISTENT_VERIFICATION_REQUIRED'};}
