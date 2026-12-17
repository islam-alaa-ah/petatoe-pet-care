// Positive confirmation only, based on the observed api2 Invoice / InvoiceItem / InvoiceTax shape.
// Requires complete branch-scoped read and authoritative CRM expected amounts; not a ledger commit.
const hold=()=>({state:'hold',retry:false});
const id=x=>/^[1-9]\d{0,14}$/.test(String(x));
const same=(a,b)=>String(a)===String(b);
function fixed(x){const s=String(x);if(!/^\d{1,12}(\.\d{1,6})?$/.test(s))throw Error('DECIMAL_HOLD');const [a,b='']=s.split('.');return BigInt(a)*1000000n+BigInt((b+'000000').slice(0,6));}
const cents=x=>(fixed(x)+5000n)/10000n;
export function reconcileInvoice(intent,rows,complete){
 try{
  if(complete!==true||!Array.isArray(rows)||!/^PETATOE-[A-Za-z0-9_-]{1,80}$/.test(intent.reference)||!Array.isArray(intent.lines)||!intent.lines.length)return hold();
  const matches=rows.filter(x=>x.po_number===intent.reference||x.notes===intent.reference);if(matches.length!==1)return hold();const x=matches[0];
  if(!id(x.id)||!id(intent.clientId)||!id(intent.storeId)||!id(intent.sourceId)||!id(intent.branchId)||x.po_number!==intent.reference||!same(x.client_id,intent.clientId)||!same(x.store_id,intent.storeId)||!same(x.order_source_id,intent.sourceId)||!same(x.branch_id,intent.branchId)||x.date!==intent.executionDate||x.currency_code!=='SAR'||String(x.draft)!=='0'||String(x.type)!=='0'||!x.no||x.deleted_at!=null)return hold();
  if(cents(x.summary_total)!==cents(intent.gross)||!Array.isArray(x.InvoiceItem)||x.InvoiceItem.length!==intent.lines.length||!Array.isArray(x.InvoiceTax))return hold();
  // Header discount evidence is limited to the observed single-line, no-line-discount cases.
  const h=intent.headerDiscount;let headerCents=0n;
  if(h!==undefined){
   if(!h||!['percent','fixed'].includes(h.type)||intent.lines.length!==1||intent.lines.some(l=>fixed(l.discount??0)!==0n))return hold();
   if(fixed(h.value)<=0n||h.type==='percent'&&fixed(h.value)>100000000n)return hold();
   if(fixed(x.discount??0)!==(h.type==='percent'?fixed(h.value):0n)||fixed(x.discount_amount??0)!==(h.type==='fixed'?fixed(h.value):0n))return hold();
   headerCents=cents(h.grossDiscount);if(headerCents<=0n||cents(x.summary_discount)!==headerCents)return hold();
  }else if(fixed(x.summary_discount??0)!==0n||fixed(x.discount??0)!==0n||fixed(x.discount_amount??0)!==0n)return hold();
  if(fixed(x.adjustment_value??0)!==0n||fixed(x.shipping_amount??0)!==0n||fixed(x.retention_value??0)!==0n)return hold();
  const expected=new Map();for(const l of intent.lines){if(!id(l.productId)||!id(l.taxId))return hold();const k=JSON.stringify([String(l.productId),String(l.taxId),String(fixed(l.quantity)),String(fixed(l.grossUnit)),String(fixed(l.discount??0)),fixed(l.discount??0)===0n?'0':String(l.discountType)]);expected.set(k,(expected.get(k)??0)+1);}
  const lineIds=new Set();for(const l of x.InvoiceItem){if(!id(l.id)||lineIds.has(String(l.id))||!same(l.invoice_id,x.id)||!same(l.store_id,intent.storeId)||l.tax2!=null&&String(l.tax2)!=='0')return hold();lineIds.add(String(l.id));const k=JSON.stringify([String(l.product_id),String(l.tax1),String(fixed(l.quantity)),String(fixed(l.unit_price)),String(fixed(l.discount??0)),fixed(l.discount??0)===0n?'0':String(l.discount_type)]);if(!expected.get(k))return hold();expected.set(k,expected.get(k)-1);}
  if([...expected.values()].some(n=>n!==0))return hold();
  let vat=0n;const taxIds=new Set(intent.lines.map(l=>String(l.taxId)));const seen=new Set();for(const t of x.InvoiceTax){if(!same(t.invoice_id,x.id)||String(t.included)!=='1'||!taxIds.has(String(t.tax_id))||seen.has(String(t.tax_id)))return hold();seen.add(String(t.tax_id));vat+=fixed(t.invoice_value);}
  if(seen.size!==taxIds.size||(vat+5000n)/10000n!==cents(intent.vat)||cents(intent.net)+cents(intent.vat)!==cents(intent.gross)||cents(x.summary_subtotal)-headerCents!==cents(intent.net))return hold();
  return {state:'remote_verified',remoteId:String(x.id),invoiceNumber:String(x.no),retry:false,localCommitRequired:true};
 }catch{return hold();}
}
