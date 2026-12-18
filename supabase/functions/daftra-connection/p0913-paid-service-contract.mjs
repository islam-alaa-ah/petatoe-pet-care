// P09.13 development-only candidate. No HTTP, credentials or dispatch authorization.
// Proven pilot shape: VAT-inclusive service invoice with one embedded full card payment.
// Other scenarios deliberately fail closed until their external posting contracts are verified.
const fail=(s)=>{throw new Error(s);};
const id=v=>{if(typeof v!=='string'||!/^[1-9]\d{0,14}$/.test(v))fail('ID');return Number(v);};
const uuid=v=>typeof v==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(v);
const date=v=>typeof v==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(v)&&Number.isFinite(Date.parse(v))&&new Date(v).toISOString().slice(0,10)===v;
const cents=v=>{if(typeof v!=='string'||!/^\d{1,10}(?:\.\d{1,2})?$/.test(v))fail('MONEY');const [a,b='']=v.split('.');return BigInt(a)*100n+BigInt(b.padEnd(2,'0'));};
const num=v=>Number(v)/100;
export function buildPaidServiceCandidate(snapshot, facts){
 const p=snapshot?.plan,i=p?.intent;
 if(snapshot?.reason!=='STORED_PLAN_INTEGRITY_PASS'||!uuid(snapshot.operationId)||!/^visits:[a-f0-9]{64}$/.test(snapshot.scopeKey)||!/^[a-f0-9]{64}$/.test(snapshot.fingerprint)||p?.schemaVersion!==1||p.environment!=='production'||!uuid(p.requestId)||!uuid(p.anchorVisitId)||!i||i.reference!=='PETATOE-'+snapshot.scopeKey.slice(7))fail('PLAN');
 if(!date(i.executionDate)||facts?.executionDate!==i.executionDate||i.branchId!=='1'||i.headerDiscount!=null)fail('SCOPE');
 if(facts.customerVerified!==true||facts.sourceVerified!==true||facts.storeVerified!==true||facts.collectionVerified!==true||facts.taxVerified!==true||facts.clientId!==i.clientId||facts.sourceId!==i.sourceId||facts.storeId!==i.storeId)fail('EVIDENCE');
 const store=id(i.storeId),client=id(i.clientId),source=id(i.sourceId);
 const net=cents(i.net),gross=cents(i.gross),vat=cents(i.vat);
 if(net<=0n||net+vat!==gross||vat!==(net*15n+50n)/100n)fail('TOTAL');
 if(!Array.isArray(i.lines)||!i.lines.length||i.lines.length>100||!Array.isArray(facts.services))fail('LINES');
 let total=0n,base=0n;
 const items=i.lines.map(l=>{
  const matches=facts.services.filter(f=>f.productId===l.productId);
  if(matches.length!==1||matches[0].verified!==true||matches[0].nonStock!==true||matches[0].grossUnit!==l.grossUnit||l.taxId!=='1'||(l.discount!=null&&cents(l.discount)!==0n)||typeof l.quantity!=='string'||!/^[1-9]\d{0,5}$/.test(l.quantity))fail('SERVICE');
  const g=cents(l.grossUnit)*BigInt(l.quantity);if(g<=0n)fail('ZERO');
  total+=g;base+=(g*100n+57n)/115n;
  return {product_id:id(l.productId),quantity:Number(l.quantity),unit_price:num(cents(l.grossUnit)),tax1:1,tax2:null,store_id:store};
 });
 if(total!==gross||base!==net)fail('LINE_TOTAL');
 if(!Array.isArray(p.paymentEvents)||p.paymentEvents.length!==1)fail('PAYMENT_COUNT');
 const e=p.paymentEvents[0];
 if(!uuid(e.paymentIntentId)||e.reference!=='PETATOE-PAY-'+e.paymentIntentId||e.method!=='manual_payment_20'||e.treasuryId!=='2'||e.date!==i.executionDate||cents(e.amount)!==gross||facts.paymentRouteVerified!==true)fail('PAYMENT');
 return {url:'https://petatoecare.daftra.com/api2/invoices?request_branch_id=1',body:{Invoice:{client_id:client,store_id:store,branch_id:1,order_source_id:source,currency_code:'SAR',date:i.executionDate,po_number:i.reference,notes:i.reference,draft:false,is_offline:true},InvoiceItem:items,Payment:[{amount:num(gross),payment_method:e.method,treasury_id:2,date:e.date,transaction_id:e.reference}]},dispatchAllowed:false};
}
