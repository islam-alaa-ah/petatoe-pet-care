import test from 'node:test';import assert from 'node:assert/strict';import fs from 'node:fs';import {randomUUID} from 'node:crypto';
import {fixture,read,flush,plain,acorn} from './read-sync-fixture.mjs';import {uiFixture} from './payroll-dom-fixture.mjs';
const ID1='11111111-1111-4111-8111-111111111111',ID2='22222222-2222-4222-8222-222222222222',HID='33333333-3333-4333-8333-333333333333';
const person=(id=ID1,extra={})=>({id,name:id===ID1?'Employee A':'Employee B',paymentMethod:'Cash',active:true,...extra});
const record=(extra={})=>({id:HID,employeeId:ID1,employeeName:'Employee A',payrollMonth:'2025-01',paymentMethod:'Cash',netSalary:123.45,status:'historical',notes:'',revision:1,historical:true,baseSalary:0,allowances:0,commissions:0,overtime:0,deductions:0,...extra});
const history=(year=2025,extra={})=>({version:1,year,employees:[person(),person(ID2)],occupied:[],rows:[record({payrollMonth:`${year}-01`})],...extra});
const current=(month,extra={})=>({id:`live-${month}`,employeeId:ID2,employeeName:'Employee B',payrollMonth:month,paymentMethod:'Bank transfer',status:'paid',baseSalary:200,allowances:0,commissions:0,overtime:0,deductions:0,netSalary:200,...extra});
const workspace=(month,rows=[current(month)])=>({month:`${month}-01`,rows,summary:{employees:rows.length,netSalary:rows.reduce((s,r)=>s+r.netSalary,0)}});
const input=(extra={})=>({employeeId:ID1,amount:'123.45',paymentMethod:'Cash',status:'historical',notes:'',...extra});
const rpcs={get_payroll_history_workspace:args=>history(args.p_year),get_payroll_management_workspace:args=>workspace(args.p_month.slice(0,7)),save_payroll_history_batch:args=>({requestId:args.p_request_id,month:args.p_month.slice(0,7),savedCount:args.p_rows.length})};
function harness(extra={}){
 const h=fixture({view:'payrollManagement',rpcs:{...rpcs,...extra.rpcs},...extra});
 const view={dataset:{payrollTab:'reports'},classList:{contains:()=>false}},year={value:'2025'};
 const get=h.document.getElementById;h.document.getElementById=id=>id==='payrollManagementView'?view:id==='payrollReportYear'?year:get(id);h.window.crypto={randomUUID};h.context.AbortController=AbortController;h.load('assets/js/payroll-history-service.js');return {...h,view,year,history:h.window.PayrollHistoryService};
}
test('paid historical months remain visible in the monthly table and match the month totals',async()=>{
 const h=uiFixture({rpcs:{get_payroll_management_workspace:args=>workspace(args.p_month.slice(0,7))}});await h.activate();
 for(const month of ['2026-10','2026-09','2026-01']){h.nodes.get('payrollManagementMonth').value=month;h.nodes.get('payrollManagementMonth').emit('change');await h.settle();assert.match(h.nodes.get('payrollManagementBody').innerHTML,new RegExp(`live-${month}`));assert.match(h.nodes.get('payrollManagementBody').innerHTML,/paid/);assert.match(h.nodes.get('payrollManagementTotals').innerHTML,/200/);assert.match(h.nodes.get('payrollKpiNet').textContent,/200/);}
 assert.ok(h.calls.every(c=>c.table==='get_payroll_management_workspace'));
 h.nodes.get('payrollStatusFilter').value='draft';h.nodes.get('payrollStatusFilter').emit('change');assert.ok(!h.nodes.get('payrollManagementBody').innerHTML.includes('data-salary-id'));
});
test('late monthly responses and background events cannot replace the newly selected month',async()=>{
 let release;const gate=new Promise(r=>release=r);const h=uiFixture({rpcs:{get_payroll_management_workspace:async args=>{if(args.p_month.startsWith('2026-09'))await gate;return workspace(args.p_month.slice(0,7));}}});await h.activate();
 h.nodes.get('payrollManagementMonth').value='2026-09';h.nodes.get('payrollManagementMonth').emit('change');await flush();h.nodes.get('payrollManagementMonth').value='2026-10';h.nodes.get('payrollManagementMonth').emit('change');await h.settle();release();await h.settle();assert.match(h.nodes.get('payrollManagementBody').innerHTML,/live-2026-10/);assert.ok(!h.nodes.get('payrollManagementBody').innerHTML.includes('live-2026-09'));
});
test('a failed month clears prior rows and KPI amounts instead of claiming an empty successful month',async()=>{
 const h=uiFixture({rpcs:{get_payroll_management_workspace:args=>{if(args.p_month.startsWith('2026-10'))throw Error('Network unavailable');return workspace(args.p_month.slice(0,7));}}});await h.activate();h.nodes.get('payrollManagementMonth').value='2026-10';h.nodes.get('payrollManagementMonth').emit('change');await h.settle();assert.ok(!h.nodes.get('payrollManagementBody').innerHTML.includes('live-2026-12'));assert.equal(h.nodes.get('payrollKpiNet').textContent,'—');assert.match(h.nodes.get('payrollManagementStatus').textContent,/Network unavailable/);
});
test('history reads use only the new permission-checked RPC and validate the complete DTO',async()=>{
 const h=harness();assert.equal((await h.history.readYear(2025)).rows.length,1);assert.equal(h.calls.length,1);assert.equal(h.calls[0].table,'get_payroll_history_workspace');assert.deepEqual(plain(h.calls[0].rpcArgs),{p_year:2025});assert.equal(h.writes.length,0);
 for(const broken of [history(2024),history(2025,{rows:[record({netSalary:null})]}),history(2025,{rows:[record({netSalary:'NaN'})]}),history(2025,{rows:[record(),record()]}),history(2025,{employees:[person(),person()]}),history(2025,{occupied:[{employeeId:'bad',payrollMonth:'2025-01'}]})]){
  const q=harness({rpcs:{get_payroll_history_workspace:()=>broken}});await assert.rejects(q.history.readYear(2025));
 }
});
test('history amounts preserve zero, negatives and Arabic/Persian decimal input and reject invalid precision',()=>{
 const h=harness();for(const [raw,out]of [['0','0.00'],['-12.50','-12.50'],['١٢٣٫٤٥','123.45'],['۱۲۳.۴۵','123.45'],['000012','12.00']])assert.equal(h.history.amountOf(raw),out);
 for(const bad of ['',null,'NaN','Infinity','1e3','1,000','1.234','1000000000000','1.00 SAR'])assert.throws(()=>h.history.amountOf(bad));
});
test('history save never runs offline, without permission, for this/future months or invalid input',async()=>{
 for(const mode of ['offline','noView','noAdd','future','duplicate','badAmount','noRows','invalidStatus','invalidEmployee','longNotes','badRevision']){
  const h=harness();let month='2020-01',rows=[input()];if(mode==='offline')h.context.navigator.onLine=false;if(mode==='noView')h.window.PermissionEngine.can=()=>false;if(mode==='noAdd')h.window.PermissionEngine.can=(_,a)=>a==='view';if(mode==='future')month='2099-01';if(mode==='duplicate')rows.push(input());if(mode==='badAmount')rows[0].amount='12.345';if(mode==='noRows')rows=[];if(mode==='invalidStatus')rows[0].status='draft';if(mode==='invalidEmployee')rows[0].employeeId='bad';if(mode==='longNotes')rows[0].notes='x'.repeat(2001);if(mode==='badRevision')Object.assign(rows[0],{id:HID,revision:0});await assert.rejects(h.history.saveBatch(month,rows),mode);assert.equal(h.calls.length,0,mode);
 }
});
test('new and edited history rows enforce add and edit independently',async()=>{
 const h=harness();h.window.PermissionEngine.can=(_,a)=>a==='view'||a==='add';await h.history.saveBatch('2020-01',[input()]);await assert.rejects(h.history.saveBatch('2020-01',[input({id:HID,revision:1})]));h.window.PermissionEngine.can=(_,a)=>a==='view'||a==='edit';await h.history.saveBatch('2020-01',[input({id:HID,revision:1})]);await assert.rejects(h.history.saveBatch('2020-02',[input()]));assert.equal(h.calls.length,2);
});
test('an uncertain save retries the same idempotency key and never queues or calls a salary transition',async()=>{
 let first=true;const h=harness({rpcs:{...rpcs,save_payroll_history_batch:args=>{if(first){first=false;throw Error('connection lost after possible commit');}return rpcs.save_payroll_history_batch(args);}}});h.window.KYUMOfflineQueue={enqueue(){throw Error('must not queue');}};await assert.rejects(h.history.saveBatch('2020-01',[input()]));await h.history.saveBatch('2020-01',[input()]);assert.equal(h.calls.length,2);assert.equal(h.calls[0].rpcArgs.p_request_id,h.calls[1].rpcArgs.p_request_id);assert.ok(h.calls.every(c=>c.table==='save_payroll_history_batch'));assert.equal(h.writes.length,0);
});
test('concurrent clicks do not issue two history writes',async()=>{
 let release;const gate=new Promise(r=>release=r);const h=harness({rpcs:{...rpcs,save_payroll_history_batch:async args=>{await gate;return rpcs.save_payroll_history_batch(args);}}});const save=h.history.saveBatch('2020-01',[input()]);await flush();await assert.rejects(h.history.saveBatch('2020-01',[input()]));release();await save;assert.equal(h.calls.length,1);
});
test('history results are fenced after account switches or permission loss',async()=>{
 for(const mode of ['account','permission']){let release;const gate=new Promise(r=>release=r);const h=harness({rpcs:{...rpcs,get_payroll_history_workspace:async args=>{await gate;return history(args.p_year);}}});const result=h.history.readYear(2025);await flush();if(mode==='account')h.setUser('B');else h.window.PermissionEngine.can=()=>false;release();await assert.rejects(result);assert.equal(h.writes.length,0);}
});
test('history workspace distinguishes a missing migration from a failed or denied read',async()=>{
 const h=harness();h.window.customerSupabase.rpc=()=>Promise.resolve({data:null,error:{code:'PGRST202',message:'function not found'}});assert.equal((await h.history.readYear(2025,{allowMissing:true})).unavailable,true);await assert.rejects(h.history.readYear(2025));h.window.customerSupabase.rpc=()=>Promise.resolve({data:null,error:{code:'42501',message:'permission denied'}});await assert.rejects(h.history.readYear(2025,{allowMissing:true}),e=>e.code==='42501');
});
test('annual report merges history once, preserves explicit paid status and excludes operational duplicates',async()=>{
 const h=harness({rpcs:{...rpcs,get_payroll_history_workspace:args=>history(args.p_year,{rows:[record({payrollMonth:`${args.p_year}-01`}),record({id:'44444444-4444-4444-8444-444444444444',employeeId:ID2,payrollMonth:`${args.p_year}-02`,netSalary:999,status:'paid'})]})}});h.load('assets/js/payroll-reports-service.js');const service=h.window.PayrollReportsService,data=await service.load(2025);assert.equal(data.rows.length,13);assert.equal(data.historicalCount,1);assert.equal(data.excludedHistoryCount,1);assert.equal(data.historyUnavailable,false);assert.equal(h.calls.length,13);assert.ok(h.maxActive<=2);assert.equal(service.buildMatrix(data).grandTotal,252345);assert.equal(service.buildMatrix(data,{status:'paid'}).grandTotal,240000);assert.equal(service.buildMatrix(data,{status:'historical'}).grandTotal,12345);
});
test('an annual history failure cannot publish or cache a misleading incomplete year',async()=>{
 const h=harness({rpcs:{...rpcs,get_payroll_history_workspace:()=>{throw Error('offline');}}});h.load('assets/js/payroll-reports-service.js');await assert.rejects(h.window.PayrollReportsService.load(2025));assert.equal(h.writes.length,0);assert.equal(h.window.PayrollReportsService.getData(),null);
});
test('a missing history migration is explicit while monthly payroll reads remain usable',async()=>{
 const h=harness();const old=h.window.customerSupabase.rpc;h.window.customerSupabase.rpc=(name,args)=>name==='get_payroll_history_workspace'?Promise.resolve({data:null,error:{code:'PGRST202',message:'not installed'}}):old(name,args);h.load('assets/js/payroll-reports-service.js');const data=await h.window.PayrollReportsService.load(2025);assert.equal(data.historyUnavailable,true);assert.equal(data.historicalCount,0);assert.equal(data.rows.length,12);
});
test('old version-one annual caches are not reused by the history-enabled release',async()=>{
 const h=harness({cacheSeed:key=>key.startsWith('payroll-reports:v1:')?{hit:true,data:{year:2025,complete:true,rows:[],months:Array(12).fill('bad')}}:null});h.load('assets/js/payroll-reports-service.js');await h.window.PayrollReportsService.load(2025);assert.equal(h.calls.length,13);assert.ok(h.writes[0].key.startsWith('payroll-reports:v2:'));
});
test('successful save invalidates only the owner annual cache and does not refresh hidden screens',async()=>{
 const h=harness();h.window.KYUMSmartCache.removePrefix=async(prefix,options)=>{h.events.push({type:'cache-prefix-removed',prefix,namespace:options.namespace});};h.load('assets/js/payroll-reports-service.js');await h.window.PayrollReportsService.load(2025);const result=await h.history.saveBatch('2020-01',[input()]);assert.equal(result.cacheInvalidated,true);assert.ok(h.events.some(e=>e.type==='cache-prefix-removed'&&e.prefix==='payroll-reports:v2:'&&e.namespace==='user:A'));assert.equal(h.calls.length,14);
});
test('dialog displays real employee records, preserves saved zero and blocks operational entries',async()=>{
 const h=uiFixture({historyEnabled:true,rpcs:{...rpcs,get_payroll_history_workspace:args=>history(args.p_year,{rows:[record({payrollMonth:`${args.p_year}-12`,netSalary:0})],occupied:[{employeeId:ID2,payrollMonth:`${args.p_year}-12`}]})}});h.window.crypto={randomUUID};await h.activate();h.reports.emit('click');await h.settle();h.nodes.get('payrollReportYear').value='2025';h.nodes.get('payrollHistoryAdd').emit('click');await h.settle();assert.equal(h.nodes.get('payrollHistoryDialog').open,true);const html=h.nodes.get('payrollHistoryBody').innerHTML;assert.match(html,/value="0.00"/);assert.match(html,/data-history-blocked="1"/);assert.match(html,/Employee A/);assert.equal(h.nodes.get('payrollHistorySave').disabled,false);
});
test('history button is hidden for view-only users and the dialog closes on permission change',async()=>{
 const h=uiFixture({historyEnabled:true,rpcs});await h.activate();h.window.PermissionEngine.can=(_,a)=>a==='view';h.window.dispatchEvent({type:'kyum-permissions-refreshed'});assert.equal(h.nodes.get('payrollHistoryAdd').classList.contains('hidden'),true);h.nodes.get('payrollHistoryAdd').emit('click');await h.settle();assert.equal(h.nodes.get('payrollHistoryDialog').open,false);assert.ok(!h.calls.some(c=>c.table==='get_payroll_history_workspace'));
});
test('new historical labels have matching Arabic/English placeholders and central defaults',()=>{
 const source=read('assets/js/localization-center.js'),keys=JSON.parse(read('docs/PAYROLL02/translation-keys.json'));assert.equal(keys.length,25);for(const [key,,ar,en]of keys){assert.ok(source.includes(JSON.stringify(key)));assert.ok(ar&&en);assert.ok(!/[\u0600-\u06ff]/.test(en));assert.deepEqual([...ar.matchAll(/\{(\w+)\}/g)].map(m=>m[1]).sort(),[...en.matchAll(/\{(\w+)\}/g)].map(m=>m[1]).sort());}
});
test('existing salary writer and workflow function bodies are unchanged from release 155',()=>{
 const collect=source=>{const functions=new Map();function walk(n){if(!n?.type)return;if(n.type==='FunctionDeclaration')functions.set(n.id.name,source.slice(n.start,n.end));for(const x of Object.values(n))Array.isArray(x)?x.forEach(walk):x?.type&&walk(x);}walk(acorn.parse(source,{ecmaVersion:'latest'}));return functions;};
 for(const [file,functions]of [['assets/js/payroll-service.js',['prepareMonth','saveAdjustmentItems','saveAdjustments','transition','refreshCommissions','saveEmployee','saveTier']],['assets/js/payroll.js',['salaryActions','handleSalaryAction','collectAdjustmentItems','adjustmentItemsFor','updateAdjustmentTotals']]]){
  const next=collect(read(file)),before=collect(process.env.PAYROLL156_BASELINE?fs.readFileSync(process.env.PAYROLL156_BASELINE+'/'+file,'utf8'):read('../baseline/'+file));for(const name of functions)assert.equal(next.get(name),before.get(name),name);
 }
});
test('the real dialog save submits explicit zero, skips blank employees and refreshes the selected annual year',async()=>{
 let saved=[];const h=uiFixture({historyEnabled:true,rpcs:{...rpcs,get_payroll_history_workspace:args=>history(args.p_year,{rows:saved.map(r=>record({payrollMonth:`${args.p_year}-12`,employeeId:r.employeeId,netSalary:Number(r.amount)}))}),save_payroll_history_batch:args=>{saved=plain(args.p_rows);return rpcs.save_payroll_history_batch(args);}}});h.window.crypto={randomUUID};h.context.confirm=()=>true;await h.activate();h.reports.emit('click');await h.settle();h.nodes.get('payrollReportYear').value='2025';h.nodes.get('payrollHistoryAdd').emit('click');await h.settle();
 const fields=[];const fakeRow=(id,amount)=>{const values={amount,paymentMethod:'Cash',status:'historical',notes:''},inputs=Object.fromEntries(Object.entries(values).map(([k,value])=>[k,{value,disabled:false,dataset:{}}]));fields.push(...Object.values(inputs));return {dataset:{historyEmployee:id,historyId:'',historyRevision:''},querySelector:selector=>inputs[selector.match(/="([^"]+)"/)[1]]};};const rows=[fakeRow(ID1,'0'),fakeRow(ID2,'')];h.nodes.get('payrollHistoryBody').querySelectorAll=selector=>selector==='[data-history-employee]'?rows:selector==='input,select'?fields:[];
 h.nodes.get('payrollHistoryForm').emit('submit');await h.settle();assert.equal(saved.length,1);assert.equal(saved[0].employeeId,ID1);assert.equal(saved[0].amount,'0.00');assert.equal(h.nodes.get('payrollHistoryDialog').open,false);assert.equal(h.nodes.get('payrollReportYear').value,'2025');assert.equal(h.window.PayrollReportsService.getData().historicalCount,1);assert.ok(h.events.some(e=>e.type==='payroll-history-committed'));assert.ok(h.calls.filter(c=>c.table==='save_payroll_history_batch').length===1);
});
test('history input labels and report notices switch through the actual central language runtime',async()=>{
 const h=uiFixture({historyEnabled:true,rpcs});await h.activate();h.reports.emit('click');await h.settle();h.window.PetatoeLocalization.setLanguage('en');assert.equal(h.window.PetatoeLocalization.t('payroll.history.open'),'Add historical salaries');assert.match(h.nodes.get('payrollHistoryNotice').textContent,/net salary only/);assert.equal(h.document.documentElement.dir,'ltr');h.window.PetatoeLocalization.setLanguage('ar');assert.match(h.nodes.get('payrollHistoryNotice').textContent,/صافي الراتب فقط/);assert.equal(h.document.documentElement.dir,'rtl');
});
test('changing the operating month while viewing annual reports leaves the annual data and KPIs intact',async()=>{
 const h=uiFixture({historyEnabled:true,rpcs});await h.activate();h.reports.emit('click');await h.settle();const count=h.calls.length,kpi=h.nodes.get('payrollKpiNet').textContent;h.nodes.get('payrollManagementMonth').value='2025-01';h.nodes.get('payrollManagementMonth').emit('change');await h.settle();assert.equal(h.calls.length,count);assert.equal(h.nodes.get('payrollKpiNet').textContent,kpi);assert.equal(h.window.PayrollReportsService.getData().year,2026);h.current.emit('click');await h.settle();assert.match(h.nodes.get('payrollManagementBody').innerHTML,/live-2025-01/);
});
test('switching accounts clears visible monthly payroll rows and totals before the next read',async()=>{
 const h=uiFixture({rpcs});await h.activate();assert.match(h.nodes.get('payrollManagementBody').innerHTML,/live-2026-12/);h.setUser('B');await h.settle();assert.ok(!h.nodes.get('payrollManagementBody').innerHTML.includes('live-2026-12'));assert.equal(h.nodes.get('payrollKpiNet').textContent,'—');assert.match(h.nodes.get('payrollManagementTotals').innerHTML,/0.00/);
});
test('duplicate operational employee/month keys never publish or double-count the annual report',async()=>{
 const h=harness({rpcs:{...rpcs,get_payroll_management_workspace:args=>{const month=args.p_month.slice(0,7);return workspace(month,[current(month),current(month,{id:`duplicate-${month}`})]);}}});h.load('assets/js/payroll-reports-service.js');await assert.rejects(h.window.PayrollReportsService.load(2025));assert.equal(h.writes.length,0);
});
test('annual totals reject sums beyond exact integer-cent precision',()=>{
 const h=harness();h.load('assets/js/payroll-reports-service.js');const rows=Array.from({length:100},(_,i)=>current('2025-01',{id:'x'+i,employeeId:'e'+i,netSalary:999999999999.99}));assert.throws(()=>h.window.PayrollReportsService.buildMatrix({year:2025,complete:true,months:Array.from({length:12},(_,i)=>`2025-${String(i+1).padStart(2,'0')}`),rows}));
});
test('rapid year changes keep the historical read inside the two-request annual limit',async()=>{
 let entered=false,release;const gate=new Promise(r=>release=r);const h=harness({rpcs:{...rpcs,get_payroll_history_workspace:async args=>{if(args.p_year===2025){entered=true;await gate;}return history(args.p_year);}}});h.load('assets/js/payroll-reports-service.js');const first=h.window.PayrollReportsService.load(2025).catch(e=>e);await flush();assert.equal(entered,true);h.year.value='2024';const second=h.window.PayrollReportsService.load(2024);await flush();release();await first;await second;assert.ok(h.maxActive<=2);assert.equal(h.window.PayrollReportsService.getData().year,2024);
});
