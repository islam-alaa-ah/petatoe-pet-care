import assert from 'node:assert/strict';
import {reviewExpandedCandidate} from '../supabase/functions/daftra-execution/expanded-candidate.mjs';
import {canonicalStockCoverage,verifyExpandedCoverage,verifyExpandedInputs} from '../supabase/functions/daftra-execution/expanded-execution.mjs';
import {verifyStockReadback} from '../supabase/functions/daftra-execution/stock-readback.mjs';
import {makeOperationEvidence,executeGeneral} from '../supabase/functions/daftra-execution/general-execution.mjs';
const day='2026-12-20',t0=Date.parse(day+'T10:00:00Z'),digest='a'.repeat(64),clone=x=>JSON.parse(JSON.stringify(x));
let passes=0;
const check=(a,b,label)=>{assert.equal(a,b,label);passes++;};
const line=(productId,stock,quantity,netUnit,grossUnit)=>({productId,stock,quantity,netUnit,grossUnit,expectedType:stock?'1':'2',approvedUnitBasis:null,taxId:'1'});
const lines=[line('900001',true,'2','100.00','115.00'),line('900002',false,'1','50.00','57.50')];
const plan={schemaVersion:2,intent:{branchId:'1',storeId:'2',sourceId:'1',routeName:'VAN A - AXB 2558',clientId:'901',executionDate:day,net:'250.00',vat:'37.50',gross:'287.50',lines},paymentEvents:[{method:'manual_payment_20',treasuryId:'2'}]};
const product=l=>({id:l.productId,branch_id:1,type:l.expectedType,status:0,deactivate:0,track_stock:l.stock?1:0,tax1:1,tax2:null,tracking_type:'quantity_only',unit_template_id:null,default_retail_factor_id:null,default_buy_factor_id:null});
const balance=n=>({readComplete:true,storeId:'2',rows:[{productId:'900001',storeId:'2',balance:n}]});
const preview={status:'PREVIEW_ONLY',branchId:'1',storeId:'2',sourceId:'1',dispatchAllowed:false,financialApproved:false,writeAttempts:0,net:250,vat:37.5,gross:287.5,invoiceLines:lines.map(l=>({productId:l.productId,quantity:Number(l.quantity),grossUnit:Number(l.grossUnit),taxId:1,storeId:2,stock:l.stock})),itemBasis:lines.map(l=>({...l,quantity:Number(l.quantity),netUnit:Number(l.netUnit)}))};
const products=lines.map(product);
for(const [n,reason] of [[2,'EXPANDED_CANDIDATE_MATCH'],[10,'EXPANDED_CANDIDATE_MATCH'],[1,'EXPANDED_STOCK_HOLD'],[0,'EXPANDED_STOCK_HOLD'],[-1,'EXPANDED_STOCK_HOLD']])check(reviewExpandedCandidate(preview,products,balance(n)).reason,reason,'balance '+n);
check(reviewExpandedCandidate(preview,products,{...balance(2),readComplete:false}).reason,'EXPANDED_BALANCE_READ_HOLD','incomplete');
check(reviewExpandedCandidate(preview,products,{...balance(2),storeId:'3'}).reason,'EXPANDED_BALANCE_READ_HOLD','wrong store');
check(reviewExpandedCandidate(preview,products,{...balance(2),rows:[...balance(2).rows,...balance(2).rows]}).reason,'EXPANDED_STOCK_HOLD','duplicate balance');
check(reviewExpandedCandidate(preview,[{...products[0],track_stock:0},products[1]],balance(2)).reason,'EXPANDED_MAPPING_HOLD','type mismatch');
check(reviewExpandedCandidate(preview,[{...products[0],unit_template_id:1},products[1]],balance(2)).reason,'EXPANDED_UNIT_HOLD','unit change');
let calls=[];
const inputs={productUnit:async id=>{calls.push('product');return products.find(x=>x.id===id);},stockBalances:async()=>{calls.push('balance');return balance(2);},reviewCandidate:reviewExpandedCandidate};
check(await verifyExpandedInputs(plan,inputs,{absence:true}),true,'inputs');
check(calls.at(-1),'balance','balance after product reads');
calls=[];check(await verifyExpandedInputs(plan,inputs,{absence:false}),true,'readback inputs');
check(calls.includes('balance'),false,'no balance requirement after issue');
const shared={branch_id:1,store_id:'2',currency_code:'SAR'};
const req={...shared,id:'501',staff_id:3,to_store_id:null,type:2,status:3,order_type:3,order_id:'401',date:day,RequisitionItem:[{id:'601',requisition_id:'501',product_id:'900001',quantity:2,unit_factor:null,unit_factor_id:null}]};
const move={...shared,id:'701',added_by:3,product_id:'900001',order_id:'501',ref_id:'601',source_type:103,transaction_type:2,status:4,ignored:0,quantity:-2,quantity2:null,unit_factor:null,unit_factor_id:null,cost:5,currency_rate:1,received_date:day};
const invoice={...shared,id:'401',type:0,draft:0,date:day,InvoiceItem:lines.map((l,i)=>({id:String(801+i),product_id:l.productId,quantity:Number(l.quantity),store_id:'2',unit_factor:null,unit_factor_id:null}))};
const account=(id,entity_type,entity_id,journal_cat_id)=>({id,entity_type,entity_id,journal_cat_id,branch_id:1,type:1,is_hidden:0});
const accounts={cost:account('911','sales_cost',0,70),store:account('912','store','2',37)};
const j={id:'901',entity_type:'requisition',entity_id:'501',branch_id:1,is_automatic:1,draft:0,date:day,currency_code:'SAR',currency_rate:1,total_debit:10,total_credit:10,currency_debit:10,currency_credit:10,JournalTransaction:[{id:'921',subkey:'account',journal_id:'901',journal_account_id:'911',currency_code:'SAR',currency_rate:1,debit:10,credit:0,currency_debit:10,currency_credit:0},{id:'922',subkey:'store',journal_id:'901',journal_account_id:'912',currency_code:'SAR',currency_rate:1,debit:0,credit:10,currency_debit:0,currency_credit:10}]};
const readback={expected:{branchId:'1',invoiceId:'401',storeId:'2',executionDate:day,lines},invoice,requisitions:{complete:true,storeId:'2',rows:[req]},movements:{complete:true,storeId:'2',rows:[move]},journals:{complete:true,rows:[j]},accounts};
const chain=verifyStockReadback(readback);check(chain.stockEvidenceMatched,true,'stock chain');check(chain.cost,'10.00','stock cost');
for(const [label,mutate] of [
 ['duplicate requisition',x=>x.requisitions.rows.push({...req,id:'502'})],
 ['duplicate movement',x=>x.movements.rows.push({...move,id:'702'})],
 ['missing movement',x=>x.movements.rows=[]],
 ['wrong quantity',x=>x.movements.rows[0].quantity=-1],
 ['wrong store',x=>x.movements.rows[0].store_id='3'],
 ['wrong cost',x=>x.movements.rows[0].cost=6],
 ['wrong journal',x=>x.journals.rows[0].JournalTransaction[0].journal_account_id='999'],
 ['missing journal',x=>x.journals.rows=[]],
 ['service included in stock',x=>x.requisitions.rows[0].RequisitionItem.push({id:'602',requisition_id:'501',product_id:'900002',quantity:1,unit_factor:null,unit_factor_id:null})],
 ['missing stock unit',x=>delete x.invoice.InvoiceItem[0].unit_factor],
 ['wrong invoice day',x=>x.invoice.date='2026-12-19'],
 ['incomplete coverage',x=>x.movements.complete=false]
]){const x=clone(readback);mutate(x);check(verifyStockReadback(x).stockEvidenceMatched,false,label);}
const stores=['1','2','3'].map((storeId,k)=>({requisitions:{complete:true,storeId,rows:[{...req,id:String(11+k),staff_id:2,store_id:storeId,order_id:String(21+k)}]},movements:{complete:true,storeId,rows:[{...move,id:String(31+k),added_by:2,store_id:storeId,order_id:String(11+k),ref_id:String(41+k)}]}}));
const base={adminVerified:true,branchId:1,staffId:3,roleId:4,usernameSha256:digest,observedAt:new Date(t0-60000).toISOString(),expiresAt:new Date(t0+600000).toISOString()};
const stockPolicy={...base,stores:stores.map(s=>canonicalStockCoverage(s.movements.storeId,s))};
const opts={plan,usernameDigest:()=>digest,now:()=>t0};
check(!!await verifyExpandedCoverage(stockPolicy,stores,opts),true,'pre-send coverage');
const after=clone(stores);after[1].requisitions.rows.push(req);after[1].movements.rows.push(move);
const proof=await verifyExpandedCoverage(stockPolicy,after,{...opts,invoice,chain});check(proof?.inventoryEvidence?.requisitionId,'501','readback coverage');
const dup=clone(after);dup[0].movements.rows.push({...move,id:'799',store_id:'1'});check(await verifyExpandedCoverage(stockPolicy,dup,{...opts,invoice,chain}),null,'unrelated concurrent movement');
check(await verifyExpandedCoverage(stockPolicy,after,{...opts,invoice,chain:{...chain,movementIds:['701','701']}}),null,'duplicate movement evidence');
check(await verifyExpandedCoverage(stockPolicy,stores,{...opts,now:()=>t0+600000}),null,'expired coverage');
const resource=(row)=>({state:'read_complete',rows:[{branch_id:1,...row}]});
const linkedRows=[[1,'901','2',null,null,null,null,null,null]];
let clock=t0,liveBalance=2;
const ports={...inputs,now:()=>clock,usernameDigest:()=>digest,
 catalog:()=>({taxes:resource({id:1,value:15,included:1,is_active:1}),stores:resource({id:2,active:1,name:plan.intent.routeName}),sources:resource({id:1,status:1,name:plan.intent.routeName}),treasuries:resource({id:2,active:1}),gateways:resource({id:20,active:1,treasury_id:2,payment_gateway:'manual_payment_20'})}),
 accounts:()=>[['sales','0',0,69],['income_tax','1',0,72],['treasury','2',1,36],['client','901',1,31]].map(([entity_type,entity_id,type,journal_cat_id],k)=>({reason:'ACCOUNT_NATIVE_MATCH',rows:[{id:100+k,entity_type,entity_id,type,journal_cat_id,branch_id:1,is_hidden:0}]})),
 coverage:()=>({...base,permissions:[24,2109,2118,4,25,131],refunds:linkedRows,credits:linkedRows}),branch:()=>({refunds:linkedRows,credits:linkedRows}),linked:()=>({refunds:linkedRows,credits:linkedRows}),canonical:x=>x,
 references:()=>({invoices:[],payments:[]}),documents:()=>({invoices:[],payments:[]}),customer:()=>({id:'901',branch_id:1}),
 stockPolicy:()=>stockPolicy,stockScans:()=>{calls.push('scan');return {stores};},
 stockBalances:async()=>{calls.push('balance');return balance(liveBalance);}
};
const snap={plan,fingerprint:'test'};
calls=[];check((await makeOperationEvidence(snap,ports,{absence:true})).reason,'PRE_SEND_MATCH','integrated preflight');
check(calls[0],'scan','coverage before final inputs');check(calls.at(-1),'balance','balance last');
liveBalance=1;check((await makeOperationEvidence(snap,ports,{absence:true})).reason,'EXPANDED_DIRECT_MAPPING_OR_BALANCE_HOLD','stock changed');
liveBalance=2;const expiring={...ports,stockBalances:async()=>{clock=t0+600000;return balance(2);}};
check((await makeOperationEvidence(snap,expiring,{absence:true})).reason,'STOCK_PREFLIGHT_EVIDENCE_EXPIRED','expiry during last read');clock=t0;
let sends=0,claims=0,readCount=0;
const issue='test',ledger={...snap,plan:{...plan,issueRequestId:issue},scopeKey:'scope',operationId:'op',ledgerRevision:0,ledgerState:'reserved',reason:'STORED_PLAN_INTEGRITY_PASS'};
const state={mode:'manual',controlledLive:true,revision:6,queueState:'awaiting_issue',ledger};
const dispatch={status:()=>clone(state),build:()=>({}),reserve:()=>({state:'reserved',operationId:'op',fingerprint:'test'}),evidence:(s,o)=>{readCount++;liveBalance=readCount===1?2:1;return makeOperationEvidence(s,ports,o);},claim:()=>{claims++;},send:()=>{sends++;}};
const stopped=await executeGeneral({actor:'test',issueId:issue,revision:6,action:'issue'},dispatch);
check(stopped.reason,'EXPANDED_DIRECT_MAPPING_OR_BALANCE_HOLD','second stock read');
check(claims,0,'no claim');check(sends,0,'no send');check(readCount,2,'two preflight reads');
console.log('P0927B '+passes+' PASS');
