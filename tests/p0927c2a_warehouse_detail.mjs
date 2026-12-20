import assert from 'node:assert/strict';
import {readWarehouseDetail,warehouseDetailHandler} from '../supabase/functions/daftra-execution/warehouse-detail.mjs';
const issue='00000000-0000-4000-8000-000000000027',ref='PETATOE-'+'a'.repeat(64);
const lines=[{productId:'900001',quantity:'2',stock:true,approvedUnitBasis:null},{productId:'900002',quantity:'1',stock:false,approvedUnitBasis:null}];
const scope={code:'P0927_INVENTORY_SCOPE',writeAllowed:false,issueId:issue,remoteInvoice:'401',invoiceDate:'2026-12-20',invoiceNumber:'900001',storeId:'2',intent:{branchId:'1',storeId:'2',sourceId:'1',reference:ref,lines}};
const inv={id:'401',branch_id:'1',store_id:'2',type:'0',draft:'0',currency_code:'SAR',no:'900001',date:'20/12/2026',po_number:ref,requisition_delivery_status:'3',InvoiceItem:lines.map((l,k)=>({id:String(600+k),product_id:l.productId,quantity:l.quantity,store_id:'2',unit_factor:null,unit_factor_id:null}))};
const req={id:'501',branch_id:'1',store_id:'2',to_store_id:null,type:'2',order_type:'3',order_id:'401',currency_code:'SAR',status:'1',RequisitionItem:[{id:'701',requisition_id:'501',product_id:'900001',quantity:'2',unit_factor:null,unit_factor_id:null}]};
let n=0,balance=2,reads=0;
const eq=(a,b)=>{assert.equal(a,b);n++;};
const ports={invoice:async()=>inv,requisitions:async()=>({complete:true,storeId:'2',rows:[req]}),balances:async(store)=>{reads++;return {readComplete:true,storeId:store,rows:[{productId:'900001',storeId:store,balance:store==='2'?balance:12}]};},chain:async()=>{throw Error('no chain');}};
for(const [amount,state,shortage] of [[2,'pending_review',0],[1,'insufficient_on_hand',1],[0,'insufficient_on_hand',2],[-1,'insufficient_on_hand',3]]){balance=amount;const x=await readWarehouseDetail(scope,ports);eq(x.state,state);eq(x.balances[0].shortage,shortage);eq(x.balances[0].stores[0].available,null);eq(x.writeAllowed,false);eq(x.requisitionId,'501');}
eq((await readWarehouseDetail(scope,{...ports,balances:async()=>null})).state,'balance_unknown');
const before=reads;
for(const [modified,reason] of [[[], 'WAREHOUSE_REQUISITION_NOT_FOUND'],[[req,{...req,id:'502'}],'WAREHOUSE_DUPLICATE_REQUISITION'],[[{...req,store_id:'3'}],'WAREHOUSE_REQUISITION_MISMATCH'],[[{...req,RequisitionItem:[{...req.RequisitionItem[0],quantity:'1'}]}],'WAREHOUSE_REQUISITION_MISMATCH'],[[{...req,RequisitionItem:[{...req.RequisitionItem[0],product_id:'900002'}]}],'WAREHOUSE_REQUISITION_MISMATCH']]){
 eq((await readWarehouseDetail(scope,{...ports,requisitions:async()=>({complete:true,storeId:'2',rows:modified})})).reason,reason);
}
eq(reads,before);
eq((await readWarehouseDetail(scope,{...ports,invoice:async()=>({...inv,po_number:'other'})})).reason,'WAREHOUSE_INVOICE_HOLD');
eq((await readWarehouseDetail(scope,{...ports,requisitions:async()=>({complete:false,storeId:'2',rows:[req]})})).reason,'WAREHOUSE_COVERAGE_HOLD');
eq((await readWarehouseDetail(scope,{...ports,invoice:async()=>({...inv,requisition_delivery_status:'1'}),requisitions:async()=>({complete:true,storeId:'2',rows:[{...req,status:'3'}]})})).state,'posted_review');
eq((await readWarehouseDetail(scope,{...ports,invoice:async()=>({...inv,requisition_delivery_status:'4'})})).state,'review_required');
let called=0;const h={authenticate:async()=>issue,scope:async()=>scope,transport:()=>{called++;return ports;}};
eq((await warehouseDetailHandler({action:'warehouse_detail',issueId:issue},null,h)).http,401);
eq((await warehouseDetailHandler({action:'warehouse_detail',issueId:issue,remoteInvoice:'401'},'Bearer x',h)).http,400);
eq((await warehouseDetailHandler({action:'warehouse_detail',issueId:issue},'Bearer x',{...h,scope:async()=>null})).http,403);eq(called,0);
eq((await warehouseDetailHandler({action:'warehouse_detail',issueId:issue},'Bearer x',h)).http,200);eq(called,1);
console.log('P0927C2A warehouse '+n+' PASS');
