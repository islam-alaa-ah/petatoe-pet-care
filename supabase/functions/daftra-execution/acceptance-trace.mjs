// Request-local allowlisted diagnostics. Never return credentials, URLs or row values.
export function createProbeTrace({fetcher,readJson}){
 const entries=[],pending=new WeakMap();
 const shapes={
  requisitions:{wrap:"Requisition",fields:["id","staff_id","branch_id","store_id","to_store_id","type","status","order_type","order_id","date","currency_code"]},
  movements:{wrap:"StockTransaction",fields:["id","added_by","branch_id","store_id","product_id","order_id","ref_id","source_type","transaction_type","status","ignored","quantity","quantity2","unit_factor","unit_factor_id","cost","currency_code","currency_rate","received_date"]},
  product_entity:{fields:["id","branch_id","type","status","deactivate","track_stock","tax1","tax2","tracking_type","unit_template_id","default_retail_factor_id","default_buy_factor_id"]},
  product_detail:{wrap:"Product",fields:["id","branch_id","type","track_stock","unit_factors","factor"]},
  balances:{fields:["id","product_id","store_id","balance"]}
 };
 const route=url=>{const m=/^https:\/\/petatoecare\.daftra\.com(\/[^?#]+)(?:\?|$)/.exec(String(url)),path=m?.[1];return path==="/api2/requisitions"?"requisitions":path==="/api2/stock_transactions"||path==="/api2/stock_transactions.json"?"movements":path==="/v2/api/entity/product/list/1"?"product_entity":/^\/api2\/products\/\d+\.json$/.test(path??"")?"product_detail":path==="/v2/api/entity/store_stock_balance/list/1"?"balances":null};
 const numeric=v=>/^\d{1,8}$/.test(String(v))?Number(v):null;
 const recordShape=(entry,x)=>{
  if(!x||typeof x!=="object"||Array.isArray(x)){entry.envelope="INVALID";return}
  entry.envelope=x.result==="successful"?"SUCCESSFUL":x.result==="failed"||x.success===false?"FAILED":"OTHER";
  entry.apiCode=numeric(x.code);
  const p=x.pagination??x;
  entry.pagination={page:numeric(p.page??p.current_page),pages:numeric(p.page_count??p.last_page),total:numeric(p.total_results??p.total),perPage:numeric(p.per_page),hasPrev:Object.hasOwn(p,"prev"),hasNext:Object.hasOwn(p,"next")};
  const spec=shapes[entry.route],raw=x.data,rows=Array.isArray(raw)?raw:entry.route==="product_detail"&&raw&&typeof raw==="object"?[raw]:[];
  entry.dataShape=Array.isArray(raw)?"ARRAY":raw===null?"NULL":raw===false?"FALSE":raw&&typeof raw==="object"?"OBJECT":"OTHER";entry.rowCount=rows.length;
  const selected=rows.map(r=>spec.wrap?r?.[spec.wrap]:r);entry.missingWrapper=selected.filter(r=>!r||typeof r!=="object"||Array.isArray(r)).length;
  entry.missingFields=spec.fields.filter(k=>selected.some(r=>r&&typeof r==="object"&&!Object.hasOwn(r,k)));
  if(entry.route==="movements")entry.costNullCount=selected.filter(r=>r&&Object.hasOwn(r,"cost")&&r.cost===null).length;
 };
 return {
  fetcher:async(url,options)=>{
   const name=route(url);
   if(!name||options?.method!=="GET")throw Error("PROBE_ROUTE_DENIED");
   if(entries.length>=80)throw Error("PROBE_LIMIT_HOLD");
   const item={route:name,http:null,json:false};entries.push(item);
   try{const r=await fetcher(url,options);item.http=Number.isInteger(r.status)&&r.status>=100&&r.status<=599?r.status:null;item.json=!!r.headers.get("content-type")?.toLowerCase().includes("application/json");pending.set(r,item);return r;}catch(e){item.networkFailure=true;throw e;}
  },
  readJson:async(response,max)=>{
   const item=pending.get(response);
   try{const x=await readJson(response,max);if(item)recordShape(item,x);return x;}catch(e){if(item)item.decodeFailure=true;throw e;}
  },
  trace:()=>entries.map(x=>({...x}))
 };
}
