// Isolated browser fixture: repository HTML, CSS and JS; all network is blocked.
// Run with Playwright installed: node scripts/p0931-confirmation-browser.mjs
import fs from 'node:fs';
import assert from 'node:assert/strict';
import {chromium} from 'playwright';
const html=fs.readFileSync('index.html','utf8');
const dialog=html.match(/<dialog id="installationQuantityConfirmationDialog"[\s\S]*?<\/dialog>/)?.[0];
assert.ok(dialog,'missing confirmation dialog');
const css=[...html.matchAll(/<link\b[^>]*href="(assets\/css\/[^"?]+)(?:\?[^"]*)?"[^>]*>/g)].map(m=>fs.readFileSync(m[1],'utf8')).join('\n');
const path='assets/js/installation-completion.js';
const source=fs.readFileSync(path,'utf8');
assert.match(source,/\}\)\(\);\s*$/);
const testSource=source.replace(/\}\)\(\);\s*$/, '$("installationQuantityDiscountAmount").addEventListener("input",syncConfirmationDiscount);window.__fixture={open:openQuantityConfirmation,reset:p0931Reset,paint:()=>p0931&&p0931Paint(p0931),get:()=>p0931};})();');
const browser=await chromium.launch({headless:true,args:['--no-sandbox'],...(process.env.PETATOE_CHROMIUM?{executablePath:process.env.PETATOE_CHROMIUM}:{})});
let checks=0;
try{
 for(const [lang,theme,width] of [['ar','light',1440],['en','dark',1440],['ar','dark',390],['en','light',390]]){
  const context=await browser.newContext({viewport:{width,height:900},colorScheme:theme});
  await context.route('**/*',r=>r.abort());
  const page=await context.newPage(),errors=[];
  page.on('pageerror',e=>errors.push(e.message));
  await page.route('https://petatoe-fixture.invalid/',route=>route.fulfill({contentType:'text/html',body:'<!doctype html><html lang="'+lang+'" dir="'+(lang==='ar'?'rtl':'ltr')+'"><head><meta name="viewport" content="width=device-width, initial-scale=1"></head><body data-theme="'+theme+'">'+dialog+'</body></html>'}));await page.goto('https://petatoe-fixture.invalid/');assert.equal(await page.evaluate(()=>typeof crypto.randomUUID),'function');
  await page.addStyleTag({content:css});
  await page.evaluate(({lang})=>{
   const id='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',visit='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',service='cccccccc-cccc-cccc-cccc-cccccccccccc';
   window.__mode='controlled';window.__calls=[];window.__actor=id;
   window.__record={id,visitId:visit,requestNumber:'INS-2026-000750',customerName:'Test customer',customerPhone:'0500000000',teamName:'Test',completedAt:'2026-12-20T12:00:00+03:00',executionFiles:[],groupVisitIds:[visit]};
   const detail={id,customerId:id,services:[{requestServiceId:service,serviceTypeId:service,quantity:1,unitPrice:100}],discountAmount:0,finalAmount:115,collection:{amountCollected:0,paymentMethod:'',notes:''}};
   window.__detail=detail;window.__receiptRows=[];
   window.PetatoeLocalization={effectiveLanguage:()=>lang};
   window.CustomerAuth={getState:()=>({user:{id:window.__actor},profile:{id:window.__actor,role:'super_admin'}})};
   window.CustomerPermissions={canAction:()=>true,currentRole:()=> 'super_admin'};
   window.PermissionEngine={can:()=>true,canView:()=>true};
   window.InstallationsServiceSafe={
    requestEditDetail:async(requestId,options)=>{if(requestId!==id||options?.financialReadback!==true)throw Error('uncached readback required');return structuredClone(detail)},requestEditOptions:async()=>({serviceTypes:[{id:service,name:'Test service'}]}),
    completionQuantitySummary:async()=>[{requestServiceId:service,serviceName:'Test service',requestedQuantity:1,remainingQuantity:1,scheduledCurrentQuantity:1,executedQuantity:0,unitPrice:100}],
    completionCollectionRecoveryState:async()=>({eligible:false,confirmed:true}),
    saveCompletionWorkspace:async payload=>{window.__calls.push('save');if(window.__cashScenario){detail.services=payload.services.map(s=>({...s}));detail.discountAmount=payload.discountAmount;const net=detail.services.reduce((a,s)=>a+s.quantity*s.unitPrice,0);detail.finalAmount=Math.round((net+Math.round(net*.15*100)/100-payload.discountAmount)*100)/100;detail.collection.amountCollected=payload.collection.amountCollected;detail.collection.paymentMethod=payload.collection.paymentMethod;detail.collection.notes=payload.collection.notes;detail.collection.collectionStatus='محصل جزئيًا';}},
    confirmActualQuantitiesAndInvoice:async p=>{if(!p.withoutInvoice||p.invoiceNumber)throw Error('unexpected invoice');window.__calls.push('local')},
    reviewDaftraIssueHandoff:async()=>({generalEligible:true,scopeReady:true,revision:6}),
    waitDaftraIssueReadiness:async(payload,options)=>{if(payload.id!==id||payload.visitId!==visit||options.revision!==6||!options.isCurrent())throw Error('unexpected readiness scope');await options.checkMode();window.__calls.push('readiness');return{generalEligible:true,scopeReady:true,revision:6}},
    prepareDaftraIssuePilot:async(payload)=>{if(payload.review?.revision!==6||!payload.authorizationRetry?.isCurrent())throw Error('unexpected preparation scope');await payload.authorizationRetry.checkMode();window.__calls.push('prepare');return{id:visit}}
   };
   window.customerSupabase={rpc:async(name,args)=>{
    if(name==='daftra_p0933d_exact_price_draft'){
     const prior=window.__exactPriceDraft||{status:'ready',dispatchAllowed:false,inputToken:'a'.repeat(64),revision:0,prices:null};
     if(!args.p_prices)return {data:structuredClone(prior)};
     if(args.p_expected_revision!==prior.revision||args.p_input_token!==prior.inputToken)throw Error('draft revision mismatch');
     window.__calls.push('exact-price-draft');
     window.__exactPriceDraft={...prior,revision:prior.revision+1,prices:structuredClone(args.p_prices)};
     return {data:structuredClone(window.__exactPriceDraft)};
    }
    if(name==='p10_contract_confirmation_policy')return {data:{request_id:args.p_request,kind:'ordinary'}};
    if(name==='daftra_p0931_confirmation_mode')return{data:{code:'P0931_CONFIRMATION_MODE',requested_mode:window.__mode==='simulation'?'simulation':'manual',selected_mode:window.__mode,controlled_enabled:window.__mode==='controlled',revision:6,controlled_generation:3,dispatchAllowed:false}};
    if(name==='daftra_p0931_confirmation_receipts')return{data:{code:'P0931_CONFIRMATION_RECEIPTS',state:window.__receiptRows.length?'verified':'uncollected',rows:structuredClone(window.__receiptRows),total:window.__receiptRows.reduce((s,r)=>s+Number(r.amount),0).toFixed(2),dispatchAllowed:false}};
    if(name==='daftra_p0931_append_confirmation_receipts'){
     if(!window.__cashScenario||args.p_expected_total!==202||args.p_expected_final!==451||args.p_expected_events.join()!=='127'||args.p_receipts.length!==1||args.p_receipts[0].amount!=='249.00'||args.p_receipts[0].method!=='نقدي')throw Error('incorrect batch');
     window.__calls.push('append');window.__receiptRows.push({eventId:'131',amount:'249.00',method:'نقدي',reference:null,collectedAt:'2026-12-22T10:28:03Z'});
     detail.collection.amountCollected=451;detail.collection.paymentMethod='نقدي';detail.collection.collectionStatus='محصل بالكامل';
     return{data:{code:'P0931_CONFIRMATION_RECEIPTS',state:'verified',rows:structuredClone(window.__receiptRows),total:'451.00',dispatchAllowed:false,batchId:args.p_batch,replay:false}}
    }
    throw Error('unexpected rpc '+name)
   },functions:{invoke:async(_,args)=>{const action=args.body.action;window.__calls.push(action);
    if(action==='appointment_preflight')return{data:{status:'READ_ONLY',requestNumber:window.__record.requestNumber,dispatchAllowed:false,writeAttempts:0,customer:{searchComplete:true,reason:'LINK_IDENTITY_MATCH',profile:{daftraId:'123'}}}};
    if(action==='customer_update_linked')return{data:{status:'VERIFIED',dispatchAllowed:false,remoteWrites:0}};
    throw Error('unexpected action '+action)
   }}};
   window.DaftraInvoiceWorkspace={confirm:async()=>true,runInline:async()=>{window.__calls.push('issue');return{state:'complete',stage:7,invoiceNumber:'TEST-INVOICE'}}};
  },{lang});
  await page.addScriptTag({content:fs.readFileSync('assets/js/financial-math.js','utf8')});
  await page.addScriptTag({content:testSource});
  const close=()=>page.evaluate(()=>{document.querySelector('#installationQuantityConfirmationDialog').close();window.__fixture.reset()});
  const open=mode=>page.evaluate(async m=>{window.__mode=m;await window.__fixture.open(window.__record)},mode);
  for(const mode of ['manual','simulation']){await open(mode);assert.equal(await page.locator('.p0931-live').count(),0);await close();checks++;}
  for(const route of ['no','invoice']){
   await open('controlled');
   const next=page.locator('.p0931-nav').nth(1),back=page.locator('.p0931-nav').nth(0);
   assert.equal(await next.isDisabled(),true);
   await page.locator('.p0931-choice').nth(route==='invoice'?0:1).click();
   await page.waitForFunction(()=>!document.querySelectorAll('.p0931-nav')[1].disabled);
   await next.click();
   assert.equal(await page.locator('.p0931-gross-input').inputValue(),'115.00');
   assert.equal(await page.locator('.p0931-executed-input').inputValue(),'1');
   await back.click();await next.click();
   await next.click();await page.waitForFunction(()=>!document.querySelectorAll('.p0931-nav')[1].disabled);
   await next.click();
   assert.equal(await page.locator('.p0931-live').getAttribute('data-p0931-page'),'4');
   await next.click();
   await page.waitForFunction(()=>window.__fixture.get()?.execution?.state==='complete'||window.__fixture.get()?.execution?.state==='hold');
   const status=await page.evaluate(()=>window.__fixture.get()?.execution);
   assert.equal(status.state,'complete',JSON.stringify(status));
   if(route==='invoice')assert.equal(status.invoiceNumber,'TEST-INVOICE');
   const calls=await page.evaluate(()=>window.__calls.splice(0));
   assert.equal(calls.filter(x=>x==='issue').length,route==='invoice'?1:0);
   assert.equal(calls.filter(x=>x==='readiness').length,route==='invoice'?1:0);
   assert.equal(calls.filter(x=>x==='prepare').length,route==='invoice'?1:0);
   assert.equal(calls.filter(x=>x==='customer_update_linked').length,route==='invoice'?1:0);
   assert.equal(calls.filter(x=>x==='local').length,route==='no'?1:0);
   await close();checks++;
  }
  for(const route of ['no','invoice']){
   await open('controlled');
   const next=page.locator('.p0931-nav').nth(1);
   await page.locator('.p0931-choice').nth(route==='invoice'?0:1).click();
   await page.waitForFunction(()=>!document.querySelectorAll('.p0931-nav')[1].disabled);
   await next.click();
   const input=page.locator('.p0931-gross-input');
   const total=page.locator('#installationQuantityFinalAmount');
   await input.fill('35,00');
   assert.equal(await input.inputValue(),'35.00');
   assert.equal(await input.getAttribute('aria-invalid'),'true');
   assert.equal(await total.textContent(),'—');
   assert.equal(await page.locator('.p0931-gross-output').textContent(),'—');
   await next.click();
   assert.equal(await page.locator('.p0931-live').getAttribute('data-p0931-page'),'2');
   assert.equal(await page.locator('.p0933-apply-price').count(),2);
   await input.fill('-35');
   assert.equal(await input.inputValue(),'-35');
   assert.equal(await total.textContent(),'—');
   assert.equal(await page.locator('.p0933-apply-price').count(),0);
   await input.fill('٣٥٫٠٠');
   assert.equal(await input.inputValue(),'35.00');
   await page.locator('.p0933-apply-price').last().click();
   assert.equal(await input.inputValue(),'35.006');
   assert.equal(await input.getAttribute('aria-invalid'),'false');
   assert.match(await total.textContent(),/35[.,]01/);
   const discount=page.locator('#installationQuantityDiscountAmount');
   await discount.fill('0.005');
   assert.equal(await discount.getAttribute('aria-invalid'),'true');
   assert.equal(await total.textContent(),'—');
   await next.click();
   assert.equal(await page.locator('.p0931-live').getAttribute('data-p0931-page'),'2');
   await discount.fill('٠٫٠١');
   assert.equal(await discount.inputValue(),'0.01');
   assert.match(await total.textContent(),/35[.,]00/);
   await next.click();
   assert.equal(await page.locator('.p0931-live').getAttribute('data-p0931-page'),'3');
   const calls=await page.evaluate(()=>window.__calls.splice(0));
   assert.equal(calls.some(x=>['save','append','issue','local'].includes(x)),false);
   await close();checks++;
  }
  await open('controlled');
  let draftNext=page.locator('.p0931-nav').nth(1);
  await page.locator('.p0931-choice').nth(0).click();
  await page.waitForFunction(()=>!document.querySelectorAll('.p0931-nav')[1].disabled);
  await draftNext.click();
  await page.locator('.p0931-gross-input').fill('٣٥٫٠٠');
  await page.locator('.p0933-save-exact-draft').click();
  await page.waitForFunction(()=>window.__fixture.get()?.exactPriceDraft?.revision===1);
  const stored=await page.evaluate(()=>window.__exactPriceDraft);
  assert.equal(stored.prices[0].grossUnit,'35.0000');
  assert.equal(stored.prices.length,1);
  assert.equal(await page.locator('#installationQuantityFinalAmount').textContent(),'—');
  await close();
  await open('controlled');
  draftNext=page.locator('.p0931-nav').nth(1);
  await page.locator('.p0931-choice').nth(0).click();
  await page.waitForFunction(()=>!document.querySelectorAll('.p0931-nav')[1].disabled);
  await draftNext.click();
  await page.locator('.p0933-restore-exact-draft').click();
  assert.equal(await page.locator('.p0931-gross-input').inputValue(),'35.0000');
  await draftNext.click();
  assert.equal(await page.locator('.p0931-live').getAttribute('data-p0931-page'),'2');
  const draftCalls=await page.evaluate(()=>window.__calls.splice(0));
  assert.equal(draftCalls.filter(x=>x==='exact-price-draft').length,1);
  assert.equal(draftCalls.some(x=>['save','append','issue','local'].includes(x)),false);
  await close();checks++;
  // Reproduce 202 + 249 cash on a 451 edited appointment with no Daftra invoice.
  await page.evaluate(()=>{window.__cashScenario=true;window.__detail.services[0].unitPrice=200;window.__detail.finalAmount=230;window.__detail.collection={amountCollected:202,paymentMethod:'نقدي',collectionStatus:'محصل جزئيًا',notes:''};window.__receiptRows=[{eventId:'127',amount:'202.00',method:'نقدي',reference:null,collectedAt:'2026-12-21T18:12:46Z'}]});
  await open('controlled');
  const next=page.locator('.p0931-nav').nth(1);
  await page.locator('.p0931-choice').nth(1).click();await next.click();
  await page.locator('.p0931-gross-input').fill('451');
  await next.click();
  await page.waitForFunction(()=>!document.querySelectorAll('.p0931-nav')[1].disabled&&window.__fixture.get()?.receiptEvidence?.state==='verified');
  await page.getByRole('button',{name:lang==='ar'?'إضافة دفعة مستلمة فعليًا':'Add funds actually received'}).click();
  const receipt=page.locator('.p0931-receipt').last();
  await receipt.locator('input').nth(0).fill('249');
  await receipt.locator('select').selectOption('نقدي');
  await next.click();assert.equal(await page.locator('.p0931-live').getAttribute('data-p0931-page'),'4');
  await next.click();await page.waitForFunction(()=>['complete','hold'].includes(window.__fixture.get()?.execution?.state));
  const cash=await page.evaluate(()=>({state:window.__fixture.get().execution,calls:window.__calls,amount:window.__detail.collection.amountCollected}));
  assert.equal(cash.state.state,'complete',JSON.stringify(cash.state));assert.equal(cash.amount,451);assert.equal(cash.calls.filter(x=>x==='append').length,1);assert.equal(cash.calls.filter(x=>x==='local').length,1);assert.equal(cash.calls.filter(x=>x==='issue').length,0);await close();checks++;
  assert.deepEqual(errors,[]);await context.close();
 }
 console.log(JSON.stringify({status:'P0931_BROWSER_FIXTURE_PASS',checks,productionWrites:false}));
}finally{await browser.close()}
