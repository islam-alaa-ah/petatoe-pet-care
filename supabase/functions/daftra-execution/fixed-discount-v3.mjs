// P09.20C2: isolated fixed gross discount candidate and arithmetic readback. No dispatch or financial authorization.
export function discountMoney(v,scale=2){
 if(!["number","string"].includes(typeof v)||!/^\d{1,12}(?:\.\d{1,14})?$/.test(String(v)))throw Error("MONEY");
 const [a,b=""]=String(v).split(".");const d=10n**BigInt(scale),f=(b+"0".repeat(scale)).slice(0,scale);
 return BigInt(a)*d+BigInt(f||"0")+(b.length>scale&&Number(b[scale])>=5?1n:0n);
}

export function exactDiscountCents(v){if(!["number","string"].includes(typeof v)||!/^\d{1,10}(?:\.\d{1,2})?$/.test(String(v)))throw Error("CENTS");return discountMoney(v);}

export function buildFixedDiscountPayload(snapshot,issueId){
 const fail=()=>{throw Error("P0920_DISCOUNT_CONTRACT_HOLD")};
 const uuid=v=>typeof v==="string"&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(v);
 const id=v=>typeof v==="string"&&/^[1-9]\d{0,14}$/.test(v)?Number(v):fail();
 const date=v=>typeof v==="string"&&/^\d{4}-\d{2}-\d{2}$/.test(v)&&Number.isFinite(Date.parse(v))&&new Date(v).toISOString().slice(0,10)===v;
 const p=snapshot?.plan,i=p?.intent;
 if(!["UNRESERVED_PLAN_PREVIEW","STORED_PLAN_INTEGRITY_PASS"].includes(snapshot?.reason)||!/^[a-f0-9]{64}$/.test(snapshot?.fingerprint??"")||!/^visits:[a-f0-9]{64}$/.test(snapshot?.scopeKey??"")||!uuid(issueId)||p?.issueRequestId!==issueId||p.schemaVersion!==3||p.environment!=="production"||!uuid(p.requestId)||!uuid(p.anchorVisitId)||!/^[a-f0-9]{64}$/.test(p.snapshotSha256??"")||!i||i.reference!=="PETATOE-"+snapshot.scopeKey.slice(7)||!date(i.executionDate)||i.branchId!=="1"||!["1:2","2:3"].includes(i.sourceId+":"+i.storeId)||i.routeName!==({"1":"VAN A - AXB 2558","2":"VAN B - SXB 6066"})[i.sourceId]||i.pricePrecision!=="UNIT_2DP"||i.discountKind!=="fixed_gross_amount"||!Array.isArray(i.lines)||i.lines.length!==1)fail();
 const l=i.lines[0];if(l.stock!==false||l.expectedType!=="2"||l.taxId!=="1"||l.approvedUnitBasis!==null||l.discount!=null||typeof l.quantity!=="string"||!/^[1-9]\d{0,5}$/.test(l.quantity))fail();
 const unit=exactDiscountCents(l.grossUnit),netUnit=exactDiscountCents(l.netUnit),quantity=BigInt(l.quantity),before=unit*quantity,d=exactDiscountCents(i.headerDiscount),gross=exactDiscountCents(i.gross),net=exactDiscountCents(i.net),vat=exactDiscountCents(i.vat);
 const rounded=(a,b)=>(2n*a+b)/(2n*b);
 if(netUnit<=0n||unit!==rounded(netUnit*115n,100n)||rounded(before*100n,115n)!==netUnit*quantity||before!==exactDiscountCents(i.grossBeforeDiscount)||d<=0n||gross<=0n||before-d!==gross||net<=0n||vat<=0n||net+vat!==gross||net!==rounded(gross*100n,115n)||vat!==rounded(net*15n,100n)||!Array.isArray(p.paymentEvents)||p.paymentEvents.length!==1)fail();
 const e=p.paymentEvents[0];if(!uuid(e.paymentIntentId)||e.reference!=="PETATOE-PAY-"+e.paymentIntentId||e.date!==i.executionDate||e.method!=="manual_payment_20"||e.treasuryId!=="2"||exactDiscountCents(e.amount)!==gross)fail();
 const n=v=>Number(v)/100,store=id(i.storeId);
 return {contract:"P0920_FIXED_GROSS_DISCOUNT_V3",url:"https://petatoecare.daftra.com/api2/invoices?request_branch_id=1",body:{Invoice:{client_id:id(i.clientId),store_id:store,branch_id:1,order_source_id:id(i.sourceId),currency_code:"SAR",date:i.executionDate,po_number:i.reference,notes:i.reference,draft:false,is_offline:true,discount_amount:n(d)},InvoiceItem:[{product_id:id(l.productId),quantity:Number(quantity),unit_price:n(unit),tax1:1,tax2:null,store_id:store}],Payment:[{amount:n(gross),payment_method:e.method,treasury_id:2,date:e.date,transaction_id:e.reference}]},dispatchAllowed:false,remoteEvidenceVerified:false,financialApproved:false,writeAttempts:0};
}

export function verifyFixedDiscountArithmetic(expected,header,rows,taxes){
 const hold=reason=>({reason,mathVerified:false,dispatchAllowed:false,financialApproved:false});
 const id=x=>["string","number"].includes(typeof x)&&/^[1-9]\d{0,14}$/.test(String(x));
 const zero=x=>x===null||["string","number"].includes(typeof x)&&discountMoney(x,6)===0n;
 const c=discountMoney,ec=exactDiscountCents;
 try{
  if(!expected||!header||!id(header.id)||String(header.branch_id)!=="1"||String(header.draft)!=="0"||String(header.type)!=="0"||header.e_invoice_status!=="Valid"||header.currency_code!=="SAR"||!Array.isArray(rows)||rows.length!==1||!Array.isArray(taxes)||taxes.length!==1)return hold("DOCUMENT_SCOPE_HOLD");
  const gross=ec(expected.gross),net=ec(expected.net),vat=ec(expected.vat),d=ec(expected.headerDiscount),before=ec(expected.grossBeforeDiscount),unit=ec(expected.grossUnit),q=BigInt(expected.quantity);
  if(q<=0n||d<=0n||before!==unit*q||before-d!==gross||gross!==net+vat||vat!==(net*15n+50n)/100n||net!==(gross*100n+57n)/115n)return hold("EXPECTED_TOTAL_HOLD");
  if(!Object.hasOwn(header,"discount")||!zero(header.discount)||ec(header.discount_amount)!==d||c(header.summary_discount)!==d||c(header.summary_total)!==gross||c(header.summary_subtotal)!==net+d||c(header.summary_paid)!==gross||!zero(header.summary_unpaid)||!zero(header.summary_refund)||!zero(header.summary_credit_note??null)||!zero(header.item_discount_amount)||!zero(header.shipping_amount??null)||!zero(header.retention_value??null)||(header.adjustment_value!==""&&!zero(header.adjustment_value)))return hold("HEADER_DISCOUNT_HOLD");
  const l=rows[0],t=taxes[0];
  if(!id(l.id)||String(l.invoice_id)!==String(header.id)||String(l.product_id)!==String(expected.productId)||String(l.tax1)!=="1"||!(l.tax2===null||String(l.tax2)==="0")||c(l.unit_price,6)!==unit*10000n||c(l.quantity,6)!==q*1000000n||!zero(l.discount)||c(l.calculated_discount)!==d||c(l.subtotal)!==gross||c(l.summary_tax1)!==vat)return hold("LINE_DISCOUNT_HOLD");
  if(String(t.invoice_id)!==String(header.id)||String(t.tax_id)!=="1"||String(t.included)!=="1"||c(t.value,4)!==150000n||c(t.invoice_value)!==vat)return hold("TAX_DETAIL_HOLD");
  return {reason:"FIXED_GROSS_DISCOUNT_ARITHMETIC_MATCH",mathVerified:true,taxDetailMatch:true,dispatchAllowed:false,financialApproved:false};
 }catch{return hold("DISCOUNT_SCHEMA_HOLD");}
}

export function reviewFixedDiscountCandidate(precision,lines){
 const hold=reason=>({contract:"P0920_FIXED_GROSS_DISCOUNT_V3",status:"HOLD",reason,dispatchAllowed:false,financialApproved:false,writeAttempts:0});
 try{
  if(precision?.mathVerified!==true||precision.pricePrecision!=="UNIT_2DP"||precision.headerDiscountKind!=="fixed_gross_amount"||!Array.isArray(lines)||lines.length!==1)return hold("FIXED_DISCOUNT_SCOPE_HOLD");
  const t=precision.totals,l=lines[0];
  if(!/^[1-9]\d{0,5}$/.test(String(l.quantity)))return hold("QUANTITY_HOLD");
  const n=exactDiscountCents(l.unit_price),q=BigInt(l.quantity),u=(n*115n+50n)/100n,d=exactDiscountCents(t.grossDiscount),gross=exactDiscountCents(t.gross),net=exactDiscountCents(t.net),vat=exactDiscountCents(t.vat);
  if(n<=0n||d<=0n||gross<=0n||u*q!==exactDiscountCents(t.grossBeforeDiscount)||u*q-d!==gross||net+vat!==gross||net!==(gross*100n+57n)/115n||vat!==(net*15n+50n)/100n)return hold("TOTAL_HOLD");
  const fmt=v=>`${v/100n}.${String(v%100n).padStart(2,"0")}`;
  return {...hold("FIXED_DISCOUNT_CANDIDATE_MATH_MATCH"),status:"PREVIEW_ONLY",mathVerified:true,quantityRecorded:precision.quantitiesRecorded===true,requiresFrozenPlan:true,requiresNonStockMapping:true,remoteWriteSchemaVerified:false,invoiceFields:{discount_amount:fmt(d)},unitPrice:fmt(u),quantity:String(q),paymentAmount:fmt(gross),net:fmt(net),vat:fmt(vat)};
 }catch{return hold("FIXED_DISCOUNT_CANDIDATE_HOLD");}
}

export function verifyFixedDiscountJournals(expected,invoiceJournal,paymentJournal){
 const fail=reason=>({financialPostingVerified:false,reason});
 const id=x=>{if(!["string","number"].includes(typeof x)||!/^[1-9]\d{0,14}$/.test(String(x)))throw Error("ID");return String(x);};
 const eq=(a,b)=>id(a)===id(b);
 const scale=100000000000000n,tol=100000000n;
 const money=x=>{if(!["number","string"].includes(typeof x)||!/^\d{1,12}(?:\.\d{1,14})?$/.test(String(x)))throw Error("MONEY");const [a,b=""]=String(x).split(".");return BigInt(a)*scale+BigInt(b.padEnd(14,"0"));};
 const cents=v=>(v+scale/200n)/(scale/100n);
 const close=(a,b)=>a>=b?a-b<=tol:b-a<=tol;
 const date=x=>typeof x==="string"&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
 try{
  if(expected?.accountMappingVerified!==true||expected.branchId!=="1"||expected.currency!=="SAR"||!date(expected.executionDate))return fail("ACCOUNT_MAPPING_HOLD");
  const a=expected.accounts,gross=money(expected.gross),net=money(expected.net),vat=money(expected.vat);
  if(gross<=0n||net<=0n||vat<=0n||gross!==net+vat||[gross,net,vat].some(v=>v%(scale/100n)!==0n)||new Set([a.client,a.sales,a.vat,a.treasury].map(id)).size!==4||eq(invoiceJournal.id,paymentJournal.id))return fail("FIXED_DISCOUNT_JOURNAL_TOTAL_HOLD");
  const exactNet=(gross*100n+57n)/115n,exactVat=gross-exactNet;
  if(cents(exactNet)!==cents(net)||cents(exactVat)!==cents(vat))return fail("FIXED_DISCOUNT_JOURNAL_VAT_HOLD");
  const seen=new Set();
  function check(j,type,entity,rules){
   if(j.entity_type!==type||!eq(j.entity_id,entity)||!eq(j.branch_id,expected.branchId)||j.date!==(type==="invoice"?(expected.invoiceDate??expected.executionDate):(expected.paymentDate??expected.executionDate))||j.currency_code!=="SAR"||String(j.draft)!=="0"||String(j.is_automatic)!=="1"||String(j.currency_rate)!=="1"||!Array.isArray(j.journal_transaction)||j.journal_transaction.length!==rules.length||[j.total_debit,j.total_credit,j.currency_debit,j.currency_credit].some(v=>!close(money(v),gross)))return false;
   const matched=new Set();let debit=0n,credit=0n;
   for(const t of j.journal_transaction){
    const key=t.subkey,r=rules.find(x=>x.key===key),tid=id(t.id);
    if(!r||matched.has(key)||seen.has(tid)||!eq(t.journal_id,j.id)||!eq(t.journal_account_id,r.account)||t.currency_code!=="SAR"||String(t.currency_rate)!=="1")return false;
    const d=money(t.debit),c=money(t.credit),cd=money(t.currency_debit),cc=money(t.currency_credit);
    if((r.debit===0n?d!==0n:!close(d,r.debit))||(r.credit===0n?c!==0n:!close(c,r.credit))||d!==cd||c!==cc)return false;
    debit+=d;credit+=c;matched.add(key);seen.add(tid);
   }
   return matched.size===rules.length&&close(debit,gross)&&close(credit,gross)&&close(debit,credit);
  }
  if(!check(invoiceJournal,"invoice",expected.invoiceId,[{key:"client",account:a.client,debit:gross,credit:0n},{key:"sales",account:a.sales,debit:0n,credit:exactNet},{key:"1-VAT",account:a.vat,debit:0n,credit:exactVat}]))return fail("FIXED_DISCOUNT_INVOICE_JOURNAL_HOLD");
  if(!check(paymentJournal,"invoice_payment",expected.paymentId,[{key:"treasury",account:a.treasury,debit:gross,credit:0n},{key:"client",account:a.client,debit:0n,credit:gross}]))return fail("FIXED_DISCOUNT_PAYMENT_JOURNAL_HOLD");
  return {financialPostingVerified:true,invoiceJournal:id(invoiceJournal.id),paymentJournal:id(paymentJournal.id),reason:"FIXED_DISCOUNT_JOURNALS_MATCH",dispatchAllowed:false};
 }catch{return fail("FIXED_DISCOUNT_JOURNAL_SCHEMA_HOLD");}
}
