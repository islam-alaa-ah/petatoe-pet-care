// Pure review of a server-read frozen issue snapshot. Never authorizes dispatch.
// Restrict to integer quantities, zero discount, 15% VAT, net local price basis.
// All amounts calculated in halalas. A matching candidate is NOT a posting approval.
const money=x=>{if(typeof x!=='number'&&typeof x!=='string')throw Error('MONEY');const s=String(x);if(!/^\d{1,12}(?:\.\d{1,2})?$/.test(s))throw Error('MONEY');const [a,b='']=s.split('.');return BigInt(a)*100n+BigInt(b.padEnd(2,'0'));};
const fmt=x=>`${x/100n}.${String(x%100n).padStart(2,'0')}`;
const uid=x=>typeof x==='string'&&/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(x);
const integer=x=>Number.isSafeInteger(x)&&x>0;
const hold=reason=>({code:'P090607D_FROZEN_FINANCIAL_REVIEW',status:'HOLD',reason,candidate:null,financialApproved:false,dispatchAllowed:false,writeAttempts:0});
export function reviewFrozenIssue(e){try{
 if(e?.snapshot_valid!==true||e.status!=='awaiting_issue'||e.requested_mode!=='manual'||e.revision!==4||e.local_invoice_count!==0||e.membership_exact!==true)return hold('QUEUE_SCOPE_HOLD');
 const s=e.frozen_snapshot;if(!s||s.financialApproved!==false||s.modeRevision!==4||!uid(s.customerId)||!uid(s.teamId)||!integer(s.visitCount)||e.membership_count!==s.visitCount||e.confirmed_count!==s.visitCount||s.priceBasis!=='stored_petatoe_unit_price_requires_remote_mapping')return hold('SNAPSHOT_SCOPE_HOLD');
 if(s.taxRate!==15||money(s.requestDiscount)!==0n)return hold('TAX_OR_DISCOUNT_HOLD');
 if(!Array.isArray(s.lines)||s.lines.length<1||s.lines.length>100)return hold('LINES_HOLD');
 const seen=new Set();let net=0n,gross=0n;const lines=[];
 for(const l of s.lines){if(!uid(l.serviceId)||!uid(l.typeId)||seen.has(l.serviceId)||!integer(l.quantity))return hold('LINE_SCOPE_HOLD');seen.add(l.serviceId);const n=money(l.unitPrice);if(n===0n)return hold('ZERO_PRICE_HOLD');const g=n*115n;if(g%100n!==0n)return hold('UNIT_ROUNDING_HOLD');const gu=g/100n;net+=n*BigInt(l.quantity);gross+=gu*BigInt(l.quantity);lines.push({serviceId:l.serviceId,typeId:l.typeId,quantity:l.quantity,netUnit:fmt(n),grossUnit:fmt(gu)});}
 if(net!==money(s.net)||gross!==money(s.gross))return hold('TOTAL_MISMATCH');
 if(!Array.isArray(s.receipts)||!Array.isArray(e.current_receipts)||!Array.isArray(s.receiptEventIds)||s.receipts.length!==e.current_receipts.length||s.receiptEventIds.length!==s.receipts.length)return hold('RECEIPT_SCOPE_HOLD');
 const ids=new Set();let collected=0n;for(const r of s.receipts){const k=String(r.eventId);if(!/^[1-9]\d*$/.test(k)||ids.has(k)||!s.receiptEventIds.some(x=>String(x)===k)||!Array.isArray(r.visitIds)||!r.visitIds.length||!r.visitIds.every(uid)||typeof r.collectedAt!=='string'||typeof r.paymentMethod!=='string'||!r.paymentMethod.trim())return hold('RECEIPT_SCOPE_HOLD');ids.add(k);const a=e.current_receipts.filter(x=>String(x.eventId)===k);if(a.length!==1||money(a[0].amount)!==money(r.amount)||a[0].paymentMethod!==r.paymentMethod||a[0].collectedAt!==r.collectedAt||JSON.stringify(a[0].visitIds)!==JSON.stringify(r.visitIds))return hold('RECEIPT_CHANGED');const n=money(r.amount);if(n===0n)return hold('RECEIPT_AMOUNT_HOLD');collected+=n;}
 if(collected!==money(s.cumulativeCollectionInformational)||collected>gross)return hold('COLLECTION_TOTAL_HOLD');
 return {code:'P090607D_FROZEN_FINANCIAL_REVIEW',status:'REVIEW_REQUIRED',reason:'LOCAL_CANDIDATE_MATCHED',candidate:{lines,net:fmt(net),vat:fmt(gross-net),gross:fmt(gross),collected:fmt(collected),outstanding:fmt(gross-collected)},financialApproved:false,dispatchAllowed:false,writeAttempts:0};
 }catch{return hold('UNSUPPORTED_FINANCIAL_INPUT');}}
