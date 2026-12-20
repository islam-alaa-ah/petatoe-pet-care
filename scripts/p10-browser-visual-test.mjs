import assert from 'node:assert/strict';
import {createRequire} from 'node:module';
import {createServer} from 'node:http';
import {readFile,mkdir,writeFile} from 'node:fs/promises';
import {resolve,extname} from 'node:path';
const {chromium}=createRequire(import.meta.url)(process.env.P10_PLAYWRIGHT);
const base=process.cwd(), index=await readFile('index.html','utf8');
const screens=['contractsDashboard','contractsNew','contractsList','contractsTemplates','contractsSessions','contractsReports','contractsSettings','contractsReceipts','contractsRenewals','contractsSettlements'];
const sections=screens.map(k=>{const m=index.match(new RegExp('<section id="'+k+'View"[^>]*><div[^>]*data-p10-root="'+k+'"[^>]*></div></section>'));assert.ok(m,k);return m[0]}).join('');
const links=[...index.matchAll(/<link\b[^>]*rel="stylesheet"[^>]*>/g)].map(x=>x[0]).filter(x=>/href="assets\/css\//.test(x)).join('');
const shell='<!doctype html><html lang="en" dir="ltr" data-theme="light"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">'+links+'<style>body{margin:0}#fixture-shell{width:100%;max-width:1120px;margin:auto;padding:12px;box-sizing:border-box}#fixture-shell .view-section.hidden{display:none!important}</style></head><body><main id="fixture-shell"><h1 id="pageTitle"></h1>'+sections+'</main><script type="module" src="/assets/js/contracts-workspace.mjs"></script></body></html>';
const server=createServer(async(req,res)=>{try{const u=new URL(req.url,'http://localhost');if(u.pathname==='/'){res.setHeader('Content-Type','text/html; charset=utf-8');res.end(shell);return}const path=resolve(base,'.'+u.pathname);assert.ok(path.startsWith(base+'/'));const type={'.js':'application/javascript','.mjs':'application/javascript','.css':'text/css','.woff2':'font/woff2','.svg':'image/svg+xml'}[extname(path)]??'application/octet-stream';res.setHeader('Content-Type',type);res.end(await readFile(path))}catch{res.statusCode=404;res.end()}});
await new Promise(r=>server.listen(0,'127.0.0.1',r));const origin='http://127.0.0.1:'+server.address().port;
await mkdir('p10-visual-output',{recursive:true});const results=[];let browser;
try{
 browser=await chromium.launch({headless:true});
 for(const lang of ['ar','en'])for(const theme of ['light','dark'])for(const width of [390,768,1440]){
  const context=await browser.newContext({viewport:{width,height:900},colorScheme:theme});
  await context.route('**/*',r=>r.request().url().startsWith(origin)?r.continue():r.abort());
  const page=await context.newPage(),errors=[];page.on('pageerror',e=>errors.push(e.message));
  await page.addInitScript(({lang,theme})=>{
   const id='10000000-0000-4000-8000-000000000001',cid='20000000-0000-4000-8000-000000000001',team='30000000-0000-4000-8000-000000000001',car='40000000-0000-4000-8000-000000000001';
   const receipt={id:'receipt-a',reference:'PETATOE-FIXTURE-RECEIPT-2026-12345678901234567890123456789',received_date:'2026-11-30',amount:'115.00',method:'bank'};
   const contract={id:cid,number:'CTR-FIXTURE-2026-1234567890',name:'عقد تجريبي / Fixture subscription',customer_name:'عميل تجريبي / Fixture customer',start:'2026-12-21',end:'2027-03-21',value:'230.00',status:'نشط'};
   const session={id:'session-a',ordinal:1,request_id:'10000000-0000-4000-8000-000000000009',date:'2027-01-03',time:'12:00',team_id:team,agreed_value:'115.00',status:'مجدول',unstarted:true,snapshot:{animals:[]}};
   window.__writes=[];window.__permitted=true;window.__role='super_admin';window.__view='';
   window.CustomerAuth={getState:()=>({user:{id}})};window.PermissionEngine={canView:()=>window.__permitted};window.CustomerPermissions={currentRole:()=>window.__role};
   window.KYUMNavigation={current:()=>window.__view,open:k=>window.__open(k)};
   window.__open=k=>{window.__view=k;document.querySelectorAll('[data-p10-root]').forEach(x=>{const on=x.dataset.p10Root===k,s=x.parentElement;s.classList.toggle('hidden',!on);s.inert=!on;s.setAttribute('aria-hidden',String(!on))});window.dispatchEvent(new CustomEvent('kyum-view-changed',{detail:{view:k}}))};
   window.customerSupabase={rpc:async(name,args={})=>{
    const data={
     p10_contract_workspace:{drafts:[],contracts:[{id:cid,contract_number:contract.number,contract_type:'اشتراك',status:contract.status,contract_value:contract.value,session_count:2}],booking_ready:false,financial_ready:false},
     p10_contract_catalog:{customers:[{id,name:contract.customer_name}],neighborhoods:[{id,name:'حي تجريبي'}],services:[{id,name:'خدمة تجريبية / Fixture service',default_price:100}],teams:[{id:team,name:'الفرقة الأولى',car_id:car,car_name:'Vehicle 1'}]},
     p10_contract_admin_read:{templates:[{id,revision:1,name:'Fixture template',duration_days:90,sessions:[{duration:60,discount:'0',services:[]}]}],sessions:[],counts:{contracts:1,sessions:2,completed:0,contracted_value:'230.00'}},
     p10_contract_alerts:{alerts:[{contract_number:contract.number,kind:'planned_due',alert_date:'2027-01-01'}],total:1,as_of:'2026-12-21'},
     p10_contract_detail:{contract,sessions:[session],due_plan:[{date:'2027-01-01',amount:'115.00'}],invoices:[],changes:[]},
     p10_contract_financial_read:{contract_id:cid,receipts:[receipt],reviews:[],capture_ready:false,declared_received:115,remaining_against_declarations:115},
     p10_contract_operational_read:{contract_id:cid,hold:'none',ready:false,eligible_future_count:1,all_unstarted:true,has_declared_receipts:true},
     p10_receipt_dispatch_read:{contract_id:cid,ready:false,receipts:[{id:receipt.id,state:'verified',remote_id:77}]},
     p10_contract_value_amend_read:{contract_id:cid,eligible:false,ready:false},
     p10_contract_settlement_evidence:{contract_id:cid,financial_state:'review_required',refund_allowed:false,allocation_allowed:false,sessions:[{id:session.id,category:'eligible_future'}],future_agreed_value:'115.00',protected_agreed_value:'115.00',declared_received:'115.00',previously_matched_received:'115.00',unknown_dispatch_amount:'0.00',unsent_amount:'0.00',invoice_history_count:0,issue_history_count:0,session_total_matches:true},
     p10_contract_calendar_read:{from:args.p_from,to:args.p_to,complete:true,rows:[{id:'event-a',kind:'contract',day:args.p_from,slot:'12:00',contract_number:contract.number,ordinal:1,team_id:team,team_name:'الفرقة الأولى',car_name:'Vehicle 1',status:'مجدول'}]}
    }[name];if(!data){window.__writes.push(name);throw Error('Unexpected RPC '+name)}return {data};
   },functions:{invoke:async(name,{body})=>{if(body.action!=='contract_receipt_audit'){window.__writes.push(body.action);throw Error('Unexpected action')}return {data:{state:'review',reason:'FIXTURE',audit:true,ready:false,receiptMatch:'matched',openSalesInvoices:1,outsideKnownReceipts:2,knownReceiptMismatches:0,allocationAllowed:false,refundAllowed:false,availableCredit:null,dispatchAllowed:false,financialPostingVerified:false,retryAllowed:false,writeAttempts:0}}}}};
   document.addEventListener('DOMContentLoaded',()=>{document.documentElement.lang=lang;document.documentElement.dir=lang==='ar'?'rtl':'ltr';document.documentElement.dataset.theme=theme;document.documentElement.style.colorScheme=theme;document.body.classList.toggle('dark-mode',theme==='dark');document.body.dataset.theme=theme});
  },{lang,theme});
  await page.goto(origin);await page.waitForFunction(()=>typeof window.__open==='function');
  const code=lang+'-'+theme+'-'+width;
  for(const screen of screens){
   await page.evaluate(k=>window.__open(k),screen);
   const root=page.locator('[data-p10-root="'+screen+'"]');
   if(['contractsReceipts','contractsRenewals','contractsSettlements'].includes(screen)){await root.locator('select').first().waitFor();await root.locator('select').first().selectOption({index:1});await root.getByRole('heading',{name:'CTR-FIXTURE-2026-1234567890',exact:true}).waitFor();}
   else await root.locator('.p10-card').first().waitFor({timeout:10000});
   if(screen==='contractsSessions')await root.locator('.p10-calendar-event').first().waitFor();
   if(screen==='contractsList'){await root.getByRole('button',{name:lang==='ar'?'تفاصيل العقد':'Contract details',exact:true}).click();await root.getByRole('heading',{name:'CTR-FIXTURE-2026-1234567890',exact:true}).waitFor();}
   if(screen==='contractsNew'){await root.getByRole('button',{name:lang==='ar'?'التالي':'Next',exact:true}).click();await root.getByRole('button',{name:lang==='ar'?'إضافة دفعة مستلمة':'Add actual receipt',exact:true}).click();const date=root.locator('input[type=date]').first();await date.fill('2026-11-30');assert.equal(await date.inputValue(),'2026-11-30');assert.equal(await root.locator('[aria-current=step]').count(),1);}
   if(screen==='contractsSettlements'){await root.getByRole('button',{name:lang==='ar'?'إعادة فحص سند دفترة (قراءة فقط)':'Recheck Daftra receipt (read-only)',exact:true}).click();await root.getByRole('status').filter({hasText:'PETATOE-FIXTURE-RECEIPT'}).waitFor();assert.match(await root.getByRole('status').textContent(),/PETATOE-FIXTURE-RECEIPT/);}
   const layout=await root.evaluate(e=>({w:e.clientWidth,scroll:e.scrollWidth,body:document.documentElement.scrollWidth,viewport:innerWidth,dir:getComputedStyle(e).direction,fields:[...e.querySelectorAll('input,select,button')].filter(x=>x.getClientRects().length&&x.type!=='checkbox').map(x=>({w:x.getBoundingClientRect().width,h:x.getBoundingClientRect().height}))}));
   assert.ok(layout.scroll<=layout.w+2,code+' '+screen+' overflow '+JSON.stringify(layout));assert.ok(layout.body<=layout.viewport+2,code+' body overflow');assert.equal(layout.dir,lang==='ar'?'rtl':'ltr');assert.ok(layout.fields.every(x=>x.w>0&&x.h>=30),code+' '+screen+' control sizing');assert.deepEqual(errors,[]);assert.deepEqual(await page.evaluate(()=>window.__writes),[]);
   await page.screenshot({path:'p10-visual-output/'+code+'-'+screen+'.png',fullPage:true});results.push({lang,theme,width,screen,pass:true});
  }
  await page.evaluate(()=>{window.__permitted=false;window.dispatchEvent(new CustomEvent('kyum-permissions-refreshed'))});await page.locator('[data-p10-root=contractsSettlements]').getByText(lang==='ar'?'غير مصرح':'Not authorized',{exact:true}).waitFor();
  await context.close();
 }
 console.log('P10_CHROMIUM_VISUAL_MATRIX_PASS '+results.length);
}finally{await writeFile('p10-visual-output/results.json',JSON.stringify(results,null,2));await browser?.close();await new Promise(r=>server.close(r))}
