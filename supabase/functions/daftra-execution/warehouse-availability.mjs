// Official Daftra warehouse_stock_balance report. Missing or ambiguous cells
// are unknown, never zero. This report does not authorize an inventory write.
const id=x=>typeof x==='string'&&/^[1-9][0-9]{0,14}$/.test(x);
const num=x=>['number','string'].includes(typeof x)&&/^-?\d{1,12}(?:\.\d{1,12})?$/.test(String(x))?Number(x):NaN;
const eq=(a,b)=>String(a)===String(b);
export function parseWarehouseAvailability(body,store,product){
 const d=body?.data,keys=['on_hand','pending','available'];
 if(!['1','2','3'].includes(store)||!id(product)||body?.result!=='successful'||Number(body.code)!==200||d?.report?.key!=='warehouse_stock_balance'||d?.meta?.shows_pending_stock!==true||Number(d.meta.row_count)!==1||Number(d.meta.warehouse_count)!==1||!eq(d.filters?.product_id,product)||!Array.isArray(d.filters?.warehouse_id)||d.filters.warehouse_id.length!==1||!eq(d.filters.warehouse_id[0],store)||!Array.isArray(d.columns)||!Array.isArray(d.rows)||d.rows.length!==1||!eq(d.rows[0].product_id,product))return null;
 const r=d.rows[0],out={productId:product,storeId:store};
 for(const measure of keys){const key='warehouse_'+store+'_'+measure,cols=d.columns.filter(c=>c.key===key);if(cols.length!==1||cols[0].scope!=='warehouse'||!eq(cols[0].warehouse_id,store)||cols[0].measure!==measure||!Object.hasOwn(r,key)||!Number.isFinite(num(r[key])))return null;out[measure]=num(r[key]);}
 // Daftra documentation shows both signed and unsigned pending conventions.
 // Require agreement with one convention, use the reported available value,
 // and never use available above on-hand for an outgoing transfer.
 if(Math.abs(out.on_hand+out.pending-out.available)>1e-7&&Math.abs(out.on_hand-out.pending-out.available)>1e-7)return null;
 return out;
}
