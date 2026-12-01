import vm from 'node:vm';import fs from 'node:fs';import path from 'node:path';import test from 'node:test';import assert from 'node:assert/strict';import {fixture,read,plain,flush,acorn} from './read-sync-fixture.mjs';
const employee=(month,index=0,extra={})=>({id:`${month}:${index}`,employeeId:`employee-${index}`,employeeName:`Employee ${index+1}`,paymentMethod:index?'Cash':'Bank transfer',payrollMonth:month,baseSalary:2000.10,allowances:0,commissions:0,overtime:0,deductions:0,netSalary:2000.10,status:Number(month.slice(5,7))<=6?'paid':'ready_for_payment',adjustmentItems:[],...extra});
const workspace=(month,rows=[employee(month)])=>({month:`${month}-01`,rows,summary:{}});
function harness(options={}){
 const h=fixture({view:'payrollManagement',rpcs:{get_payroll_management_workspace:args=>workspace(args.p_month.slice(0,7))},...options});
 const view={dataset:{payrollTab:'reports'},classList:{contains:()=>false}},year={value:'2026'};const get=h.document.getElementById;h.document.getElementById=id=>id==='payrollManagementView'?view:id==='payrollReportYear'?year:get(id);
 h.context.AbortController=AbortController;h.load('assets/js/payroll-reports-service.js');return {...h,view,year,api:h.window.PayrollReportsService};
}
function functions(source){const map=new Map();function walk(n){if(!n?.type)return;if(n.type==='FunctionDeclaration')map.set(n.id.name,source.slice(n.start,n.end));for(const v of Object.values(n)){if(Array.isArray(v))v.forEach(walk);else if(v?.type)walk(v);}}walk(acorn.parse(source,{ecmaVersion:'latest'}));return map;}
test('the annual snapshot covers exactly twelve months with at most two concurrent read requests',async()=>{
 const h=harness(),data=await h.api.load(2026);assert.equal(data.complete,true);assert.equal(data.rows.length,12);assert.equal(h.calls.length,12);assert.ok(h.maxActive<=2);assert.equal(h.writes.length,1);assert.equal(h.api.getReadStatus().loadedMonths,12);assert.equal(h.api.getReadStatus().source,'network');assert.ok(h.calls.every(c=>c.table==='get_payroll_management_workspace'));assert.equal(new Set(data.months).size,12);
});
test('invalid years and hidden/current/dashboard/denied contexts never make a report request',async()=>{
 for(const bad of ['26','20260','2026-01','hello',1800,10000]){const h=harness();await assert.rejects(h.api.load(bad));assert.equal(h.calls.length,0);}
 for(const mode of ['hidden','current','dashboard','denied']){const h=harness();if(mode==='hidden')h.document.visibilityState='hidden';if(mode==='current')h.view.dataset.payrollTab='current';if(mode==='dashboard')h.setView('dashboard');if(mode==='denied')h.window.PermissionEngine.can=()=>false;await assert.rejects(h.api.load(2026));assert.equal(h.calls.length,0);assert.equal(h.registered.get('payroll_reports').options.isActive(),false);}
});
test('Arabic and Persian year digits normalize without changing the requested Gregorian year',()=>{const h=harness();assert.equal(h.api.normalizeYear('٢٠٢٦'),2026);assert.equal(h.api.normalizeYear('۲۰۲۶'),2026);});
test('same-year cached/forced readers coalesce into one complete refresh',async()=>{
 let delay=false,release;const gate=new Promise(resolve=>{release=resolve;});
 const h=harness({rpcs:{get_payroll_management_workspace:async args=>{if(delay)await gate;return workspace(args.p_month.slice(0,7));}}});
 await h.api.load(2026);delay=true;const a=h.api.load(2026),b=h.api.load(2026,{force:true});await flush();assert.ok(h.calls.length<=14);release();await Promise.all([a,b]);await flush();assert.equal(h.calls.length,24);assert.equal(h.writes.length,2);
});
test('a middle-month failure does not publish or persist a partial year',async()=>{
 const h=harness({rpcs:{get_payroll_management_workspace:args=>{if(args.p_month.startsWith('2026-06'))throw Error('Network unavailable');return workspace(args.p_month.slice(0,7));}}});
 await assert.rejects(h.api.load(2026),/Network unavailable/);await flush();assert.equal(h.writes.length,0);assert.equal(h.api.getData(),null);assert.ok(h.calls.length<=7);assert.ok(h.failures.some(f=>f.name==='payroll_reports'));
});
test('a failed refresh retains the last complete year as visibly stale cached data',async()=>{
 let fail=false;const h=harness({rpcs:{get_payroll_management_workspace:args=>{if(fail&&args.p_month.startsWith('2026-03'))throw Error('Network unavailable');return workspace(args.p_month.slice(0,7));}}});
 const before=await h.api.load(2026);fail=true;const result=await h.api.load(2026,{force:true});assert.deepEqual(plain(result),plain(before));assert.equal(h.writes.length,1);assert.equal(h.api.getReadStatus().source,'cache');assert.equal(h.api.getReadStatus().stale,true);assert.match(h.api.getReadStatus().error,/Network unavailable/);
});
test('permission errors preserve their backend code for the shared retry policy',async()=>{
 const h=harness();h.window.customerSupabase.rpc=()=>Promise.resolve({data:null,error:{message:'Permission denied',code:'42501'},status:403});
 await assert.rejects(h.api.load(2026),error=>error.code==='42501'&&error.status===403);assert.equal(h.writes.length,0);
});
test('incomplete month DTOs, duplicate statement IDs and invalid net amounts are rejected',async()=>{
 for(const kind of ['missingRows','wrongMonth','duplicate','invalidAmount','invalidBase']){const h=harness({rpcs:{get_payroll_management_workspace:args=>{const month=args.p_month.slice(0,7);if(kind==='missingRows')return {month:args.p_month};if(kind==='wrongMonth')return workspace('2025-01');if(kind==='duplicate')return workspace(month,[employee(month,0,{id:'same-id'})]);return workspace(month,[employee(month,0,kind==='invalidBase'?{baseSalary:'invalid'}:{netSalary:null})]);}}});await assert.rejects(h.api.load(2026));assert.equal(h.writes.length,0);}
});
test('switching years cancels retired results while keeping a global limit of two requests',async()=>{
 let release;const gate=new Promise(resolve=>{release=resolve;});const h=harness({rpcs:{get_payroll_management_workspace:async args=>{if(args.p_month.startsWith('2026'))await gate;return workspace(args.p_month.slice(0,7));}}});
 const old=h.api.load(2026).catch(error=>error);await flush();h.year.value='2025';const next=h.api.load(2025);await flush();assert.ok(h.calls.length<=2);release();const [cancelled,data]=await Promise.all([old,next]);assert.equal(cancelled.code,'READ_SESSION_CHANGED');assert.equal(data.year,2025);assert.ok(h.maxActive<=2);assert.ok(h.writes.every(w=>w.data.year===2025));assert.equal(h.calls.filter(c=>c.rpcArgs?.p_month?.startsWith('2026')).length<=2,true);
});
test('late account A data cannot enter account B cache or its report',async()=>{
 let release,first=true;const gate=new Promise(resolve=>{release=resolve;});const h=harness({rpcs:{get_payroll_management_workspace:async args=>{if(first)await gate;return workspace(args.p_month.slice(0,7));}}});
 const a=h.api.load(2026).catch(error=>error);await flush();first=false;h.setUser('B');const b=h.api.load(2026);release();const [error,data]=await Promise.all([a,b]);assert.equal(error.code,'READ_SESSION_CHANGED');assert.equal(data.rows.length,12);assert.ok(h.writes.every(w=>w.options.namespace==='user:B'));h.setUser('A');assert.equal(h.api.getData(),null);
});
test('navigation or permission revocation during a read stops subsequent months',async()=>{
 for(const kind of ['leave','permission']){let release;const gate=new Promise(resolve=>{release=resolve;});const h=harness({rpcs:{get_payroll_management_workspace:async args=>{await gate;return workspace(args.p_month.slice(0,7));}}});const job=h.api.load(2026).catch(error=>error);await flush();if(kind==='leave'){h.setView('dashboard');h.window.dispatchEvent({type:'kyum-view-changed',detail:{view:'dashboard'}});}else h.window.PermissionEngine.can=()=>false;release();assert.equal((await job).code,'READ_SESSION_CHANGED');assert.ok(h.calls.length<=2);assert.equal(h.writes.length,0);assert.equal(h.api.getData(),null);}
});
test('offline reads require a complete cached year and do not issue requests',async()=>{
 const h=harness();await h.api.load(2026);h.api.deactivate();h.context.navigator.onLine=false;const count=h.calls.length;assert.equal((await h.api.load(2026)).rows.length,12);assert.equal(h.calls.length,count);assert.equal(h.api.getReadStatus().source,'cache');h.api.deactivate();h.year.value='2025';await assert.rejects(h.api.load(2025));assert.equal(h.calls.length,count);
});
test('matrix totals use stored net amounts, exact cents and employee IDs rather than names',()=>{
 const h=harness(),months=Array.from({length:12},(_,i)=>`2026-${String(i+1).padStart(2,'0')}`),rows=[employee('2026-01',0,{employeeName:'Same name',netSalary:0.10}),employee('2026-01',1,{employeeName:'Same name',netSalary:0.20}),employee('2026-12',0,{employeeName:'Renamed employee',netSalary:3000.31,status:'ready_for_payment'})],snapshot={complete:true,year:2026,months,rows};
 const all=h.api.buildMatrix(snapshot);assert.equal(all.employees.length,2);assert.equal(all.months[0].total,30);assert.equal(all.grandTotal,300061);assert.equal(all.employees.find(e=>e.id==='employee-0').name,'Renamed employee');
 const paid=h.api.buildMatrix(snapshot,{status:'paid'});assert.equal(paid.grandTotal,30);assert.equal(paid.recordCount,2);assert.equal(h.api.buildMatrix(snapshot,{payment:'Cash'}).grandTotal,20);assert.equal(h.api.buildMatrix(snapshot,{search:'Renamed'}).grandTotal,300031);
});
test('negative and zero stored net values remain visible rather than being recalculated or clamped',()=>{
 const h=harness(),months=Array.from({length:12},(_,i)=>`2026-${String(i+1).padStart(2,'0')}`),snapshot={year:2026,complete:true,months,rows:[employee('2026-01',0,{netSalary:-20.50}),employee('2026-02',0,{netSalary:0})]};const m=h.api.buildMatrix(snapshot);assert.equal(m.grandTotal,-2050);assert.equal(m.employees[0].counts[1],1);assert.equal(m.employees[0].amounts[1],0);
});
test('monthly rows display genuine item names, notes and values beneath the correct totals with HTML escaped',()=>{
 const h=fixture(),source=read('assets/js/payroll.js').replace('  bind();','');const api=h.load('assets/js/payroll.js',['renderSalaryRow','managementAdjustmentDetails'],source);
 const row=employee('2026-12',0,{overtime:206,deductions:733,adjustmentItems:[{type:'addition',name:'Tips <img src=x>',amount:56,notes:'<script>bad</script>'},{type:'addition',name:'Extra bonus',amount:150,notes:''},{type:'deduction',name:'Advance repayment',amount:733,notes:''}]});const html=api.renderSalaryRow(row);assert.match(html,/Tips &lt;img src=x&gt;/);assert.ok(!html.includes('<script>bad'));assert.match(html,/Advance repayment/);assert.equal((html.match(/salary-adjustment-detail-row/g)||[]).length,3);assert.equal(api.managementAdjustmentDetails({...row,adjustmentItems:[],overtime:0},'addition'),'');const legacy=api.managementAdjustmentDetails({...row,adjustmentItems:[]},'addition');assert.match(legacy,/payroll-adjustment-legacy/);assert.ok(!legacy.includes('salary-adjustment-detail-row'));
});
test('all existing financial command bodies and salary transition controls are byte-identical to release 154',()=>{
 for(const [file,names]of [['payroll-service.js',['prepareMonth','saveAdjustmentItems','saveAdjustments','transition','refreshCommissions','saveEmployee','saveTier']],['payroll.js',['salaryActions','handleSalaryAction','collectAdjustmentItems','adjustmentItemsFor','updateAdjustmentTotals']]]){
  const next=functions(read('assets/js/'+file)),before=functions(process.env.PAYROLL_TEST_BASELINE?fs.readFileSync(path.join(process.env.PAYROLL_TEST_BASELINE,'assets/js',file),'utf8'):read('../baseline/assets/js/'+file));for(const name of names)assert.equal(next.get(name),before.get(name),name);
 }
});
test('new translations are in the central catalog with complete Arabic and English defaults',()=>{
 const labels=JSON.parse(read('docs/PAYROLL01/translation-keys.json')),source=read('assets/js/localization-center.js');assert.equal(new Set(labels.map(r=>r[0])).size,labels.length);for(const [key,type,ar,en]of labels){assert.ok(ar&&en);assert.ok(!/[\u0600-\u06ff]/.test(en));assert.ok(source.includes(JSON.stringify(key)));assert.ok(source.includes(JSON.stringify(en)));}
});

test('real UI functions switch between monthly breakdowns and annual matrix and apply filters',async()=>{
 const {uiFixture}=await import('./payroll-dom-fixture.mjs');const h=uiFixture({rpcs:{get_payroll_management_workspace:args=>{const month=args.p_month.slice(0,7);return workspace(month,[employee(month,0,{status:month==='2026-12'?'ready_for_payment':'paid',overtime:206,deductions:733,adjustmentItems:[{type:'addition',name:'Tips',amount:56},{type:'addition',name:'Extra bonus',amount:150},{type:'deduction',name:'Advance payment deduction',amount:733}]})]);}}});
 await h.activate();assert.match(h.nodes.get('payrollManagementBody').innerHTML,/Extra bonus/);assert.equal(h.nodes.get('payrollAnnualReport').classList.contains('hidden'),true);
 h.reports.emit('click');await h.settle();assert.equal(h.window.PayrollReportsService.getReadStatus().loadedMonths,12);assert.equal((h.nodes.get('payrollAnnualBody').innerHTML.match(/<tr>/g)||[]).length,12);assert.equal(h.nodes.get('payrollCurrentTable').classList.contains('hidden'),true);assert.match(h.nodes.get('payrollAnnualCaption').textContent,/2026/);
 h.nodes.get('payrollStatusFilter').value='paid';h.nodes.get('payrollStatusFilter').emit('change');assert.match(h.nodes.get('payrollAnnualTotals').innerHTML,/22,001\.10/);h.nodes.get('payrollClearFilters').emit('click');assert.match(h.nodes.get('payrollAnnualTotals').innerHTML,/24,001\.20/);
 h.nodes.get('payrollReportYear').value='2025';h.nodes.get('payrollReportYear').emit('change');await h.settle();assert.equal(h.window.PayrollReportsService.getData().year,2025);assert.equal(h.nodes.get('payrollManagementMonth').value,'2026-12');h.current.emit('click');await h.settle();assert.equal(h.nodes.get('payrollAnnualReport').classList.contains('hidden'),true);assert.match(h.nodes.get('payrollManagementBody').innerHTML,/Advance payment deduction/);
});
test('actual central translation runtime switches the new UI and month names between Arabic and English',async()=>{
 const {uiFixture}=await import('./payroll-dom-fixture.mjs');const h=uiFixture({rpcs:{get_payroll_management_workspace:args=>workspace(args.p_month.slice(0,7))}});await h.activate();h.reports.emit('click');await h.settle();
 const keys=JSON.parse(read('docs/PAYROLL01/translation-keys.json'));h.window.PetatoeLocalization.setLanguage('en');assert.equal(h.nodes.get('payrollAnnualTitle').textContent,'Annual payroll report');assert.match(h.nodes.get('payrollAnnualBody').innerHTML,/January/);assert.equal(h.document.documentElement.dir,'ltr');for(const [key,,,en]of keys)assert.equal(h.window.PetatoeLocalization.t(key),en);
 h.window.PetatoeLocalization.setLanguage('ar');assert.equal(h.nodes.get('payrollAnnualTitle').textContent,'تقرير الرواتب السنوي');assert.match(h.nodes.get('payrollAnnualBody').innerHTML,/يناير/);assert.equal(h.document.documentElement.dir,'rtl');
});
test('UI failure and empty states do not leave a previous year displayed as current data',async()=>{
 const {uiFixture}=await import('./payroll-dom-fixture.mjs');let fail=false;const h=uiFixture({rpcs:{get_payroll_management_workspace:args=>{if(fail&&args.p_month.startsWith('2025'))throw Error('Network unavailable');return workspace(args.p_month.slice(0,7));}}});await h.activate();h.reports.emit('click');await h.settle();assert.equal(h.window.PayrollReportsService.getData().year,2026);
 fail=true;h.nodes.get('payrollReportYear').value='2025';h.nodes.get('payrollReportYear').emit('change');await h.settle();assert.equal(h.window.PayrollReportsService.getData(),null);assert.match(h.nodes.get('payrollAnnualBody').innerHTML,/التقرير غير متاح/);assert.match(h.nodes.get('payrollManagementStatus').textContent,/Network unavailable/);assert.equal(h.nodes.get('payrollKpiNet').textContent,'—');assert.match(h.nodes.get('payrollAnnualCaption').textContent,/2025/);
});
test('paid-only annual filters do not hide the monthly current salaries when returning to that tab',async()=>{
 const {uiFixture}=await import('./payroll-dom-fixture.mjs');const h=uiFixture({rpcs:{get_payroll_management_workspace:args=>{const month=args.p_month.slice(0,7);return workspace(month,[employee(month,0,{status:month==='2026-12'?'ready_for_payment':'paid'})]);}}});await h.activate();h.reports.emit('click');await h.settle();h.nodes.get('payrollStatusFilter').value='paid';h.nodes.get('payrollStatusFilter').emit('change');h.current.emit('click');await h.settle();assert.equal(h.nodes.get('payrollStatusFilter').value,'');assert.match(h.nodes.get('payrollManagementBody').innerHTML,/data-salary-id/);h.reports.emit('click');await h.settle();assert.equal(h.nodes.get('payrollStatusFilter').value,'paid');
});
test('an interrupted annual read stops dispatching offline and clears the UI error after recovery',async()=>{
 const {uiFixture}=await import('./payroll-dom-fixture.mjs');let delay=false,release;const gate=new Promise(resolve=>{release=resolve;});const h=uiFixture({rpcs:{get_payroll_management_workspace:async args=>{if(delay)await gate;return workspace(args.p_month.slice(0,7));}}});await h.activate();delay=true;h.reports.emit('click');await h.settle();h.context.navigator.onLine=false;release();await h.settle();assert.ok(h.calls.length<=3);assert.match(h.nodes.get('payrollManagementStatus').textContent,/اتصال/);assert.equal(h.window.PayrollReportsService.getData(),null);
 delay=false;h.context.navigator.onLine=true;await h.registered.get('payroll_reports').fn();await h.settle();assert.equal(h.window.PayrollReportsService.getReadStatus().source,'network');assert.equal(h.nodes.get('payrollManagementStatus').textContent,'');assert.equal((h.nodes.get('payrollAnnualBody').innerHTML.match(/<tr>/g)||[]).length,12);
});
test('recent complete network reports avoid redundant foreground/view reads while manual refresh remains effective',async()=>{
 const h=harness();await h.api.load(2026);const task=h.registered.get('payroll_reports');await task.fn({reason:'foreground'});await task.fn({reason:'view'});assert.equal(h.calls.length,12);await task.fn({reason:'manual'});assert.equal(h.calls.length,24);
});
test('explicit permission revocation clears the displayed annual salary data without another request',async()=>{
 const {uiFixture}=await import('./payroll-dom-fixture.mjs');const h=uiFixture({rpcs:{get_payroll_management_workspace:args=>workspace(args.p_month.slice(0,7))}});await h.activate();h.reports.emit('click');await h.settle();assert.match(h.nodes.get('payrollAnnualHead').innerHTML,/Employee 1/);const count=h.calls.length;h.window.PermissionEngine.can=()=>false;h.window.dispatchEvent({type:'kyum-permissions-refreshed'});await h.settle();assert.equal(h.window.PayrollReportsService.getData(),null);assert.ok(!h.nodes.get('payrollAnnualHead').innerHTML.includes('Employee 1'));assert.equal(h.nodes.get('payrollKpiNet').textContent,'—');assert.equal(h.calls.length,count);
});
test('the delivered live capture is passive and omits salary amounts, employee names and account IDs',()=>{
 const forbidden=()=>{throw Error('Unexpected request or mutation');},nodes={payrollStatusFilter:{value:'paid'},payrollPaymentFilter:{value:''},payrollManagementSearch:{value:'private employee'},payrollManagementView:{dataset:{payrollTab:'reports'}}};const snapshot={year:2026,complete:true,months:Array(12).fill('fixture'),rows:[{employeeName:'private employee',id:'secret-account-005',netSalary:123456.78,status:'paid'}]};
 const result=vm.runInNewContext(read('scripts/payroll-live-readonly.js'),{window:{PayrollReportsService:{version:'18.56.155-PAYROLL01',getData:()=>snapshot,getReadStatus:()=>({source:'network',stale:false,loadedMonths:12}),getDiagnostics:()=>({inFlight:false})},KYUMNavigation:{current:()=> 'payrollManagement'},customerSupabase:{rpc:forbidden}},document:{getElementById:id=>nodes[id]},console:{log(){}},fetch:forbidden,localStorage:{setItem:forbidden},setTimeout:forbidden});assert.equal(result.matchedRows,1);assert.equal(result.status,'COMPLETE_NETWORK_YEAR_UI_AND_SCOPE_REVIEW_PENDING');for(const secret of ['private employee','secret-account-005','123456.78'])assert.ok(!JSON.stringify(result).includes(secret));
});
test('source cache invalidation refreshes an open annual report without new financial commands',async()=>{
 const {uiFixture}=await import('./payroll-dom-fixture.mjs');let net=2000.10;const h=uiFixture({rpcs:{get_payroll_management_workspace:args=>workspace(args.p_month.slice(0,7),[employee(args.p_month.slice(0,7),0,{netSalary:net})])}});await h.activate();h.reports.emit('click');await h.settle();assert.equal(h.window.PayrollReportsService.buildMatrix(h.window.PayrollReportsService.getData()).grandTotal,2400120);net=2500.20;await h.window.PayrollService.invalidateCache();await h.settle();assert.equal(h.window.PayrollReportsService.buildMatrix(h.window.PayrollReportsService.getData()).grandTotal,3000240);assert.ok(h.calls.every(call=>call.table==='get_payroll_management_workspace'));assert.equal(h.nodes.get('payrollManagementStatus').textContent,'');
 h.current.emit('click');await h.settle();const count=h.calls.length;await h.window.PayrollService.invalidateCache();await h.settle();assert.equal(h.calls.length,count);
});
