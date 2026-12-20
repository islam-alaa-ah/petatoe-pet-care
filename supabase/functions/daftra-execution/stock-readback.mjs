import {unitMatchesPlan} from './expanded-execution.mjs';
// Read-only historical stock-chain verifier. Never issues, reverses, or approves financial operations.
export function verifyStockReadback({expected,invoice,requisitions,movements,journals,accounts}){
 const hold=(reason,extra={})=>({reason,stockEvidenceMatched:false,inventoryPostingVerified:false,dispatchAllowed:false,stockWriteAllowed:false,writeAttempts:0,...extra});
 try{
  const id=x=>["string","number"].includes(typeof x)&&/^[1-9]\d{0,14}$/.test(String(x)),eq=(a,b)=>String(a)===String(b),num=x=>["string","number"].includes(typeof x)&&/^-?\d{1,12}(?:\.\d{1,15})?$/.test(String(x))?Number(x):NaN,qty=x=>Number.isSafeInteger(num(x))&&num(x)>0;
  const day=x=>typeof x==="string"&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
  const date=x=>typeof x==="string"&&/^\d{4}-\d{2}-\d{2}(?: \d{2}:\d{2}:\d{2})?$/.test(x)?x.slice(0,10):typeof x==="string"&&/^\d{2}\/\d{2}\/\d{4}$/.test(x)?x.split("/").reverse().join("-"):"";
  const unique=(a)=>Array.isArray(a)&&a.every(r=>id(r.id))&&new Set(a.map(r=>String(r.id))).size===a.length;
  const unit=r=>{const lines=expected?.lines?.filter(l=>String(l.productId)===String(r.product_id));return Array.isArray(lines)&&lines.length>0&&lines.every(l=>unitMatchesPlan(r,l));};
  const moneyEqual=(a,b)=>Number.isFinite(a)&&Number.isFinite(b)&&Math.abs(a-b)<=0.0000001;
  const agg=(rows,project)=>{const m=new Map();for(const r of rows){const [k,v]=project(r);m.set(k,(m.get(k)||0)+v);}return m;};
  const sameMap=(a,b)=>a.size===b.size&&[...a].every(([k,v])=>b.get(k)===v);
  const scope=expected;
  if(!scope||scope.branchId!=="1"||!id(scope.invoiceId)||!id(scope.storeId)||!day(scope.executionDate)||!day(scope.invoiceDate??scope.executionDate)||!day(scope.postingDate??scope.executionDate)||(scope.postingDate??scope.executionDate)<(scope.invoiceDate??scope.executionDate)||!Array.isArray(scope.lines)||scope.lines.length<1||scope.lines.length>100||scope.lines.some(r=>!id(r.productId)||!qty(r.quantity)||typeof r.stock!=="boolean"))return hold("STOCK_SCOPE_HOLD");
  if(!invoice||!eq(invoice.id,scope.invoiceId)||!eq(invoice.branch_id,1)||!eq(invoice.store_id,scope.storeId)||!eq(invoice.type,0)||!eq(invoice.draft,0)||invoice.currency_code!=="SAR"||date(invoice.date)!==(scope.invoiceDate??scope.executionDate)||!unique(invoice.InvoiceItem)||invoice.InvoiceItem.some(r=>!id(r.product_id)||!qty(r.quantity)||!eq(r.store_id,scope.storeId)||!unit(r)))return hold("STOCK_INVOICE_UNIT_HOLD");
  const all=agg(scope.lines,r=>[String(r.productId),num(r.quantity)]),inv=agg(invoice.InvoiceItem,r=>[String(r.product_id),num(r.quantity)]),stock=agg(scope.lines.filter(r=>r.stock),r=>[String(r.productId),num(r.quantity)]);
  if(!sameMap(all,inv)||scope.lines.some(r=>!r.stock&&stock.has(String(r.productId))))return hold("STOCK_INVOICE_CONTENT_HOLD");
  // Coverage means all pages in the specified store were collected, not a proof of account-wide visibility.
  if(requisitions?.complete!==true||movements?.complete!==true||!eq(requisitions.storeId,scope.storeId)||!eq(movements.storeId,scope.storeId)||!unique(requisitions.rows)||!unique(movements.rows)||requisitions.rows.some(r=>!eq(r.branch_id,1)||(!eq(r.store_id,scope.storeId)&&!(eq(r.type,3)&&eq(r.to_store_id,scope.storeId))))||movements.rows.some(r=>!eq(r.branch_id,1)||!eq(r.store_id,scope.storeId)))return hold("STOCK_PAGE_COVERAGE_HOLD");
  const linked=requisitions.rows.filter(r=>eq(r.order_id,scope.invoiceId)&&eq(r.order_type,3));
  // Never initiate a compensating issue when no linked requisition is found.
  if(stock.size===0)return hold(linked.length?"UNEXPECTED_SERVICE_STOCK_HOLD":"NONSTOCK_NO_LINK_VISIBLE",{linkedCount:linked.length});
  if(linked.length!==1)return hold(linked.length?"DUPLICATE_REQUISITION_HOLD":"REQUISITION_NOT_VISIBLE_HOLD",{linkedCount:linked.length});
  const r=linked[0];
  if(!eq(r.store_id,scope.storeId)||!eq(r.type,2)||!eq(r.status,3)||r.currency_code!=="SAR"||r.to_store_id!==null||date(r.date)!==(scope.postingDate??scope.executionDate)||!unique(r.RequisitionItem)||r.RequisitionItem.some(x=>!eq(x.requisition_id,r.id)||!id(x.product_id)||!qty(x.quantity)||!unit(x)))return hold("REQUISITION_CONTENT_HOLD");
  if(!sameMap(stock,agg(r.RequisitionItem,x=>[String(x.product_id),num(x.quantity)])))return hold("REQUISITION_QUANTITY_HOLD");
  const refs=new Set(r.RequisitionItem.map(x=>String(x.id)));
  const related=movements.rows.filter(x=>eq(x.order_id,r.id)&&eq(x.source_type,103)||refs.has(String(x.ref_id)));
  if(related.length!==r.RequisitionItem.length||related.some(x=>!eq(x.order_id,r.id)||!eq(x.source_type,103)||!eq(x.transaction_type,2)||!eq(x.status,4)||!eq(x.ignored,0)||!unit(x)||x.quantity2!==null||date(x.received_date)!==(scope.postingDate??scope.executionDate)||x.currency_code!=="SAR"||num(x.currency_rate)!==1||!Number.isFinite(num(x.cost))||num(x.cost)<=0))return hold("STOCK_MOVEMENT_HOLD");
  let total=0;
  for(const x of r.RequisitionItem){const m=related.filter(y=>eq(y.ref_id,x.id));if(m.length!==1||!eq(m[0].product_id,x.product_id)||num(m[0].quantity)!==-num(x.quantity))return hold("STOCK_MOVEMENT_QUANTITY_HOLD");total+=num(x.quantity)*num(m[0].cost);}
  const a=accounts?.cost,b=accounts?.store;
  if(!a||!b||!id(a.id)||!id(b.id)||eq(a.id,b.id)||a.entity_type!=="sales_cost"||!eq(a.entity_id,0)||b.entity_type!=="store"||!eq(b.entity_id,scope.storeId)||![a,b].every(x=>eq(x.branch_id,1)&&eq(x.type,1)&&eq(x.is_hidden,0))||!eq(a.journal_cat_id,70)||!eq(b.journal_cat_id,37))return hold("STOCK_ACCOUNT_HOLD");
  if(journals?.complete!==true||!unique(journals.rows)||journals.rows.length!==1)return hold("STOCK_JOURNAL_COUNT_HOLD");
  const j=journals.rows[0];
  if(j.entity_type!=="requisition"||!eq(j.entity_id,r.id)||!eq(j.branch_id,1)||!eq(j.is_automatic,1)||!eq(j.draft,0)||date(j.date)!==(scope.postingDate??scope.executionDate)||j.currency_code!=="SAR"||num(j.currency_rate)!==1||!moneyEqual(num(j.total_debit),total)||!moneyEqual(num(j.total_credit),total)||!moneyEqual(num(j.currency_debit),total)||!moneyEqual(num(j.currency_credit),total)||!unique(j.JournalTransaction)||j.JournalTransaction.length!==2)return hold("STOCK_JOURNAL_HEADER_HOLD");
  for(const [sub,account,debit,credit] of [["account",a.id,total,0],["store",b.id,0,total]]){const lines=j.JournalTransaction.filter(x=>x.subkey===sub);if(lines.length!==1)return hold("STOCK_JOURNAL_LINE_HOLD");const x=lines[0];if(!eq(x.journal_id,j.id)||!eq(x.journal_account_id,account)||x.currency_code!=="SAR"||num(x.currency_rate)!==1||!moneyEqual(num(x.debit),debit)||!moneyEqual(num(x.credit),credit)||!moneyEqual(num(x.currency_debit),debit)||!moneyEqual(num(x.currency_credit),credit))return hold("STOCK_JOURNAL_LINE_HOLD");}
  return {...hold("HISTORICAL_STOCK_CHAIN_MATCH"),stockEvidenceMatched:true,postingDate:scope.postingDate??scope.executionDate,requisitionId:String(r.id),journalId:String(j.id),movementCount:related.length,stockProductCount:stock.size,cost:total.toFixed(2),movementIds:related.map(x=>String(x.id)).sort((a,b)=>Number(a)-Number(b)),stockLines:[...stock.entries()].sort((a,b)=>a[0]<b[0]?-1:a[0]>b[0]?1:0).map(([productId,quantity])=>({productId,quantity}))};
 }catch{return hold("STOCK_EVIDENCE_HOLD");}
}
