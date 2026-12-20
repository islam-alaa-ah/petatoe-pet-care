import {unitMatchesPlan} from './expanded-execution.mjs';
import {verifyStockReadback} from './stock-readback.mjs';
// No write route. Reads are scoped to a locally verified stock invoice.
const id=x=>typeof x==='string'&&/^[1-9][0-9]{0,14}$/.test(x);
const eq=(a,b)=>String(a)===String(b);
const qty=x=>['string','number'].includes(typeof x)&&/^\d{1,12}(?:\.0{1,12})?$/.test(String(x))&&Number.isSafeInteger(Number(x))&&Number(x)>0;
const day=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(x)&&Number.isFinite(Date.parse(x))&&new Date(x).toISOString().slice(0,10)===x;
const date=x=>typeof x==='string'&&/^\d{4}-\d{2}-\d{2}(?: \d{2}:\d{2}:\d{2})?$/.test(x)?x.slice(0,10):typeof x==='string'&&/^\d{2}\/\d{2}\/\d{4}$/.test(x)?x.split('/').reverse().join('-'):'';
const uuid=x=>typeof x==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(x);
const uniq=a=>Array.isArray(a)&&a.every(x=>id(String(x?.id)))&&new Set(a.map(x=>String(x.id))).size===a.length;
const agg=(a,key,quantity)=>{const m=new Map();for(const x of a){const k=String(key(x)),n=Number(quantity(x));m.set(k,(m.get(k)||0)+n);}return m;};
const same=(a,b)=>a.size===b.size&&[...a].every(([k,v])=>b.get(k)===v);
const stop=reason=>({code:'P0927_WAREHOUSE_DETAIL',state:'review_required',reason,writeAllowed:false,writeAttempts:0});
export async function readWarehouseDetail(scope,ports,{internal=false}={}){
 try{
  const i=scope?.intent,ls=i?.lines;
  if(scope?.code!=='P0927_INVENTORY_SCOPE'||scope.writeAllowed!==false||!uuid(scope.issueId)||!id(scope.remoteInvoice)||!day(scope.invoiceDate)||typeof scope.invoiceNumber!=='string'||!['2','3'].includes(scope.storeId)||i?.branchId!=='1'||i.storeId!==scope.storeId||!['1:2','2:3'].includes(i.sourceId+':'+i.storeId)||!/^PETATOE-[a-f0-9]{64}$/.test(i.reference??'')||!Array.isArray(ls)||!ls.length||ls.length>100||ls.some(l=>!id(l.productId)||!qty(l.quantity)||typeof l.stock!=='boolean'||!Object.hasOwn(l,'approvedUnitBasis')))return stop('WAREHOUSE_SCOPE_HOLD');
  const stock=agg(ls.filter(l=>l.stock),l=>l.productId,l=>l.quantity),all=agg(ls,l=>l.productId,l=>l.quantity);
  if(!stock.size||ls.some(l=>!l.stock&&stock.has(l.productId)))return stop('WAREHOUSE_LINES_HOLD');
  const units=r=>ls.filter(l=>eq(l.productId,r.product_id)).length>0&&ls.filter(l=>eq(l.productId,r.product_id)).every(l=>unitMatchesPlan(r,l));
  const inv=await ports.invoice(scope.remoteInvoice);
  if(!inv||!eq(inv.id,scope.remoteInvoice)||!eq(inv.branch_id,1)||!eq(inv.store_id,scope.storeId)||!eq(inv.type,0)||!eq(inv.draft,0)||inv.currency_code!=='SAR'||inv.no!==scope.invoiceNumber||date(inv.date)!==scope.invoiceDate||inv.po_number!==i.reference||!uniq(inv.InvoiceItem)||inv.InvoiceItem.some(x=>!qty(x.quantity)||!eq(x.store_id,scope.storeId)||!units(x))||!same(all,agg(inv.InvoiceItem,x=>x.product_id,x=>x.quantity)))return stop('WAREHOUSE_INVOICE_HOLD');
  const reqs=await ports.requisitions(scope.remoteInvoice,scope.storeId);
  if(reqs?.complete!==true||reqs.storeId!==scope.storeId||!uniq(reqs.rows))return stop('WAREHOUSE_COVERAGE_HOLD');
  const matches=reqs.rows.filter(x=>eq(x.order_id,scope.remoteInvoice)&&eq(x.order_type,3));
  if(matches.length!==1)return stop(matches.length?'WAREHOUSE_DUPLICATE_REQUISITION':'WAREHOUSE_REQUISITION_NOT_FOUND');
  const r=matches[0];
  if(!eq(r.branch_id,1)||!eq(r.store_id,scope.storeId)||!eq(r.type,2)||r.to_store_id!==null||r.currency_code!=='SAR'||!uniq(r.RequisitionItem)||r.RequisitionItem.some(x=>!eq(x.requisition_id,r.id)||!qty(x.quantity)||!units(x))||!same(stock,agg(r.RequisitionItem,x=>x.product_id,x=>x.quantity)))return stop('WAREHOUSE_REQUISITION_MISMATCH');
  const delivery=String(inv.requisition_delivery_status),status=String(r.status);
  const base={code:'P0927_WAREHOUSE_DETAIL',issueId:scope.issueId,remoteInvoice:scope.remoteInvoice,storeId:scope.storeId,requisitionId:String(r.id),deliveryStatus:delivery,requisitionStatus:status,writeAllowed:false,writeAttempts:0};
  if(status==='3'&&delivery==='1'){
   // The accounting posting day is read from the accepted requisition, then
   // independently matched against every stock movement and the stock journal.
   let chain=null;try{const evidence=await ports.chain(scope.remoteInvoice,scope.storeId);const postingDate=date(r.date);if(day(postingDate)&&postingDate>=scope.invoiceDate)chain=verifyStockReadback({expected:{branchId:'1',invoiceId:scope.remoteInvoice,storeId:scope.storeId,executionDate:scope.invoiceDate,invoiceDate:scope.invoiceDate,postingDate,lines:ls},invoice:inv,...evidence});}catch{}
   const matched=chain?.stockEvidenceMatched===true&&chain.requisitionId===String(r.id);
   return {...base,state:matched?'posted_verified':'posted_review',reason:chain?.reason??'STOCK_CHAIN_UNVERIFIED',stockJournalId:matched?chain.journalId:null,postingDate:matched?chain.postingDate:null,balances:[],...(internal&&matched?{proof:{remoteInvoice:scope.remoteInvoice,storeId:scope.storeId,requisitionId:chain.requisitionId,stockJournalId:chain.journalId,postingDate:chain.postingDate,stockCost:chain.cost,movementIds:chain.movementIds,stockLines:chain.stockLines}}:{})};
  }
  if(status!=='1'||delivery!=='3')return {...base,state:'review_required',reason:'WAREHOUSE_DELIVERY_CONFLICT',balances:[]};
  const ids=[...stock.keys()],stores=['1','2','3'];
  const reads=await Promise.all(stores.map(store=>Promise.resolve().then(()=>ports.balances(store,ids)).catch(()=>null)));
  // Read the report on demand, not in invoice preflight. Bound the number of
  // requests and retain unknowns on access/shape/unit failures.
  const reports=new Map();
  if(typeof ports.availability==='function'&&ids.length<=20){
   const jobs=ids.filter(productId=>ls.filter(l=>l.productId===productId).every(l=>l.approvedUnitBasis===null)).flatMap(productId=>stores.map(store=>({productId,store})));
   for(let n=0;n<jobs.length;n+=6)await Promise.all(jobs.slice(n,n+6).map(async({productId,store})=>{try{const r=await ports.availability(store,productId);if(r)reports.set(store+':'+productId,r);}catch{}}));
  }
  const balances=ids.map(productId=>{
   const required=stock.get(productId),rows=stores.map((store,n)=>{
    const b=reads[n],r=b?.readComplete===true&&b.storeId===store&&Array.isArray(b.rows)?b.rows.filter(x=>x.productId===productId&&x.storeId===store):[];
    const value=r.length===1&&['number','string'].includes(typeof r[0].balance)&&/^-?\d{1,12}(?:\.\d{1,12})?$/.test(String(r[0].balance))?Number(r[0].balance):null;
    const report=reports.get(store+':'+productId),match=report?.storeId===store&&report.productId===productId&&value!==null&&Math.abs(value-report.on_hand)<1e-7&&Number.isFinite(report.pending)&&Number.isFinite(report.available);
    return {storeId:store,onHand:value,available:match?report.available:null,pending:match?report.pending:null};
   });
   const onHand=rows.find(x=>x.storeId===scope.storeId).onHand;
   return {productId,required,onHand,shortage:onHand===null?null:Math.max(0,required-onHand),stores:rows};
  });
  return {...base,state:balances.some(x=>x.shortage===null)?'balance_unknown':balances.some(x=>x.shortage>0)?'insufficient_on_hand':'pending_review',reason:'WAREHOUSE_PENDING_MATCH',balances};
 }catch{return stop('WAREHOUSE_READ_HOLD');}
}
export async function warehouseDetailHandler(body,token,ports){
 if(!body||Object.keys(body).sort().join(',')!=='action,issueId'||body.action!=='warehouse_detail'||!uuid(body.issueId))return {http:400,data:stop('INPUT_HOLD')};
 if(typeof token!=='string'||!/^Bearer [^\s]+$/.test(token))return {http:401,data:stop('AUTH_REQUIRED')};
 try{const actor=await ports.authenticate(token);if(!uuid(actor))return {http:403,data:stop('AUTH_REQUIRED')};const scope=await ports.scope(token,body.issueId);if(scope?.issueId!==body.issueId)return {http:403,data:stop('WAREHOUSE_SCOPE_HOLD')};return {http:200,data:await readWarehouseDetail(scope,ports.transport())};}catch{return {http:403,data:stop('WAREHOUSE_SCOPE_HOLD')};}
}
