const assert = require('node:assert/strict');
const fs = require('node:fs');
const {chromium} = require('playwright');
const html = fs.readFileSync('index.html', 'utf8');
const inlineCss = [...html.matchAll(/<link[^>]+href="(assets\/css\/[^"?]+)(?:\?[^"]*)?"/g)]
 .map(([, path]) => fs.readFileSync(path,'utf8')).join('\n');
const id = '00000000-0000-4000-8000-000000000027';
const row = {requestNumber:'INS-BROWSER-FIXTURE',customerName:'Fixture',issueId:id,visitCount:1,executionDate:'2026-12-20',lines:[{name:'Service',quantity:2,unitPrice:50}],status:'awaiting_issue',net:100,gross:115,controlledLive:true,executionState:'reserved'};
(async () => {
 const browser=await chromium.launch({executablePath:process.env.PETATOE_BROWSER_PATH,headless:true,args:['--no-sandbox','--disable-dev-shm-usage']});
 let checks=0;
 try {
 for(const width of [1440,390]) for(const theme of ['light','dark']) for(const lang of ['ar','en']){
  const en=lang==='en', context=await browser.newContext({viewport:{width,height:900},isMobile:width===390});
  await context.route('**/*',route=>route.abort());
  const page=await context.newPage(),errors=[];
  page.setDefaultTimeout(8000);
  page.on('pageerror',e=>errors.push(e.message));
  await page.setContent(`<!doctype html><html lang="${lang}" dir="${en?'ltr':'rtl'}" data-theme="${theme}"><head><meta name="viewport" content="width=device-width,initial-scale=1"></head><body><div class="panel daftra-foundation-panel"><div id="daftraInvoiceWorkspace" hidden></div></div></body></html>`);
  await page.addStyleTag({content:inlineCss});
  await page.evaluate(({row,id})=>{
   window.fixture={row,actor:id,role:'super_admin',offline:false,invocations:0,polls:0};
   window.CustomerAuth={getState:()=>({profile:{id:fixture.actor,role:fixture.role},offline:fixture.offline})};
   window.PermissionEngine={can:()=>true};
   window.customerSupabase={rpc:async name=>name==='daftra_p0914_workspace'?{data:{code:'P0914_INVOICE_WORKSPACE',mode:'manual',revision:6,dispatchAllowed:false,queue:[structuredClone(fixture.row)],preview:[],completed:[]}}:(fixture.polls++,{error:true}),functions:{invoke:async()=>{fixture.invocations++;return {error:true}}}};
  },{row,id});
  await page.addScriptTag({path:'assets/js/daftra-invoice-workspace.js'});
  await page.evaluate(()=>DaftraInvoiceWorkspace.onViewChanged('daftraIssueInvoice'));
  await page.getByText(en?'Requests are ready to issue':'توجد طلبات جاهزة للإصدار',{exact:true}).waitFor();
  await page.waitForFunction(()=>window.fixture.polls>0);
  const first=page.locator('.diw-record');
  if(!(await first.evaluate(node=>node.open)))await first.locator('summary').click();
  await page.getByRole('button',{name:en?'Review issue details':'مراجعة تفاصيل الإصدار'}).click();
  await page.getByRole('button',{name:en?'Issue Daftra invoice':'إصدار فاتورة دفترة',exact:true}).waitFor();
  await page.getByRole('button',{name:en?'Close':'إغلاق',exact:true}).click();
  await page.evaluate(()=>{fixture.row.executionState='sent_unknown';fixture.row.controlledLive=false});
  await page.getByRole('button',{name:en?'Refresh':'تحديث',exact:true}).click();
  await page.getByText(en?'Issue and recovery actions depend on each request’s status and your permissions.':'تظهر خيارات الإصدار والاسترداد حسب حالة كل طلب وصلاحية المستخدم.',{exact:true}).waitFor();
  const details=page.locator('.diw-record');
  if(!(await details.evaluate(node=>node.open)))await details.locator('summary').click();
  await page.getByRole('button',{name:en?'Review issue details':'مراجعة تفاصيل الإصدار'}).click();
  assert(await page.getByRole('button',{name:en?'Complete local link without resending':'استكمال الربط المحلي دون إعادة إرسال'}).isVisible());
  assert.equal(await page.getByRole('button',{name:en?'Issue Daftra invoice':'إصدار فاتورة دفترة',exact:true}).count(),0);
  const viewport=await page.locator('dialog[open]').boundingBox();
  assert(viewport.x>=-1 && viewport.x+viewport.width<=width+1);
  await page.evaluate(()=>{fixture.offline=true;window.dispatchEvent(new Event('offline'));});
  await page.getByText(en?'Online connection required; financial data is not cached locally.':'الاتصال مطلوب؛ لم يتم حفظ بيانات مالية محليًا.',{exact:true}).waitFor();
  await page.evaluate(()=>{fixture.offline=false;fixture.role='viewer';window.dispatchEvent(new Event('customer-auth-ready'));});
  await page.getByText(en?'Current review is limited to authorized system administrators.':'المراجعة الحالية متاحة لمدير النظام المصرح له فقط.',{exact:true}).waitFor();
  assert.equal(await page.evaluate(()=>fixture.invocations),0);
  assert.deepEqual(errors,[]);
  checks++;
  await context.close();
 }
 console.log(`P0930_BROWSER_MOCK_PASS ${checks}/8`);
 } finally {await browser.close();}
})().catch(error=>{console.error(error);process.exitCode=1;});
