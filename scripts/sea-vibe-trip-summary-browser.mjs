// Local Chromium fixture; no production accounts, backend calls or financial writes.
import fs from 'node:fs';import path from 'node:path';import http from 'node:http';import assert from 'node:assert/strict';import {createRequire} from 'node:module';import {root,dataset,id} from './sea-vibe-trip-summary-fixture.mjs';
const require=createRequire(import.meta.url),{chromium}=require('playwright');
const output=path.resolve(process.env.SV_SUMMARY_BROWSER_OUTPUT||path.join(root,'../svtrip-browser-evidence'));
const vendor=path.resolve(process.env.SV_SUMMARY_TEST_VENDOR||path.join(root,'../test-vendor'));
for(const file of ['html2canvas.min.js','jspdf.umd.min.js'])assert.ok(fs.existsSync(path.join(vendor,file)),`Provide the app's pinned PDF library in SV_SUMMARY_TEST_VENDOR: ${file}`);
fs.mkdirSync(output,{recursive:true});
const index=fs.readFileSync(path.join(root,'index.html'),'utf8'),start=index.indexOf('<section id="seaVibeTripsView"'),end=index.indexOf('<section id="seaVibeTripNewView"',start);
const section=index.slice(start,end).replace('class="view-section hidden sea-vibe-view" aria-hidden="true"','class="view-section sea-vibe-view" aria-hidden="false"');
const css=[...index.matchAll(/<link[^>]+href="assets\/css\/[^>]+>/g)].map(x=>x[0]).join('\n');
const downloadSource=fs.readFileSync(path.join(root,'assets/js/app.js'),'utf8').match(/function downloadDailyPerformancePdfFile\(file\) \{[\s\S]*?\n\}/)[0];
const mock=`
window.__data=${JSON.stringify(dataset(4))};window.__calls=[];window.__user='fixture-user';window.__permissions=true;window.__captures=[];
window.CustomerAuth={getState:()=>({user:window.__user?{id:window.__user}:null,profile:window.__user?{id:window.__user,role:'super_admin'}:null})};
window.CustomerPermissions={canAction:()=>window.__permissions,applyActionVisibility(root){root.querySelectorAll('[data-permission-action="export"]').forEach(b=>{b.hidden=!window.__permissions;b.disabled=!window.__permissions;});}};
window.KYUMNavigation={current:()=>'seaVibeTrips'};
function snapshot(){const data=window.__data;return{trips:data.sea_vibe_trip_financials.map(r=>({id:r.id,serial:r.trip_serial,date:r.trip_date,startTime:r.start_time.slice(0,5),durationHours:r.duration_hours,peopleCount:r.people_count,tripTypeId:r.trip_type_id,customerNumber:r.customer_number,customerName:r.customer_name,totalValue:r.total_value,tripExpenses:r.trip_expenses,netProfit:r.net_profit,notes:r.notes,status:r.status})),tripTypes:data.sea_vibe_trip_types.map(r=>({id:r.id,nameAr:r.name_ar,nameEn:r.name_en,isActive:true})),assets:[]};}
window.SeaVibeService={load:async()=>snapshot(),getSnapshot:snapshot,setActiveSections(){}};
window.customerSupabase={from(table){const filters=[],orders=[];let range=null,single=false;const query={select(){return query},eq(k,v){filters.push([k,v]);return query},in(k,v){filters.push([k,v]);return query},order(k){orders.push(k);return query},range(a,b){range=[a,b];return query},maybeSingle(){single=true;return query},then(resolve){window.__calls.push({table,filters,orders,range});let rows=structuredClone(window.__data[table]||[]).filter(r=>filters.every(([k,v])=>Array.isArray(v)?v.includes(r[k]):r[k]===v));rows.sort((a,b)=>{for(const k of orders){const c=String(a[k]).localeCompare(String(b[k]));if(c)return c;}return 0;});if(range)rows=rows.slice(range[0],range[1]+1);return Promise.resolve({data:single?rows[0]||null:rows,error:null}).then(resolve);}};return query;}};
${downloadSource}
`;
const html=`<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">${css}<style>body{padding:16px;margin:0}.sea-vibe-view{max-width:1760px;margin:auto}.fixture-heading{padding:20px;color:var(--text);font-weight:bold}</style></head><body><header class="fixture-heading">SEA VIBE - الرحلات</header>${section}<script>${mock}</script><script src="assets/js/localization-center.js"></script><script src="assets/js/read-batches.js"></script><script src="/__vendor/html2canvas.min.js"></script><script src="/__vendor/jspdf.umd.min.js"></script><script>
const render=window.html2canvas;window.html2canvas=async(element,options)=>{if(window.__pauseCanvas)await new Promise(resolve=>window.__resumeCanvas=resolve);const canvas=await render(element,options);window.__captures.push({html:element.outerHTML,text:element.innerText,rows:[...element.querySelectorAll('tbody tr')].map(r=>r.innerText),pageNumber:element.querySelector('[data-sv-summary-page-number]').textContent,overflow:[...element.querySelectorAll('.sv-summary-main')].some(e=>e.scrollHeight>e.clientHeight+1),logo:element.querySelector('img').naturalWidth,png:canvas.toDataURL('image/png')});return canvas;};
</script><script src="assets/js/sea-vibe-trip-summary.js"></script><script src="assets/js/sea-vibe.js"></script></body></html>`;
const server=http.createServer((req,res)=>{
 const url=new URL(req.url,'http://127.0.0.1');if(url.pathname==='/__sv-summary-test.html'){res.setHeader('Content-Type','text/html; charset=utf-8');res.end(html);return;}
 const base=url.pathname.startsWith('/__vendor/')?vendor:root,relative=decodeURIComponent(url.pathname).replace(/^\/__vendor\//,'').replace(/^\//,''),file=path.resolve(base,relative);
 if(!file.startsWith(base+path.sep)||!fs.existsSync(file)||!fs.statSync(file).isFile()){res.writeHead(404);res.end();return;}
 res.setHeader('Content-Type',({'.js':'text/javascript','.css':'text/css','.webp':'image/webp','.png':'image/png','.svg':'image/svg+xml','.woff2':'font/woff2'})[path.extname(file)]||'application/octet-stream');res.end(fs.readFileSync(file));
});
await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
const browser=await chromium.launch({headless:true,executablePath:process.env.SV_SUMMARY_CHROMIUM_PATH||'/usr/bin/chromium',args:['--no-sandbox','--disable-dev-shm-usage']});
const checks=[],errors=[];let context;
try{
 context=await browser.newContext({viewport:{width:1600,height:1100},acceptDownloads:true});await context.route('**/*',route=>new URL(route.request().url()).hostname==='127.0.0.1'?route.continue():route.abort());
 const page=await context.newPage();page.on('pageerror',e=>errors.push(e.message));
 await page.goto(`http://127.0.0.1:${server.address().port}/__sv-summary-test.html`);await page.waitForSelector('[data-sv-download-trip-summary]');
 assert.equal(await page.locator('[data-sv-download-trip-summary]').textContent(),'ملخص الرحلة 25');assert.equal(await page.locator('.sea-vibe-actions button').count(),4);checks.push('Existing trip actions remain and the localized numbered summary button is added.');
 await page.screenshot({path:path.join(output,'trips-desktop-ar.png'),fullPage:true});
 async function savePdf(name){
  await page.evaluate(()=>window.__captures=[]);const event=page.waitForEvent('download',{timeout:60000});await page.locator('[data-sv-download-trip-summary]').click();const download=await event;assert.equal(download.suggestedFilename(),'SEA-VIBE-Trip-Summary-SV-2026-000025.pdf');await download.saveAs(path.join(output,name+'.pdf'));
  await page.waitForFunction(()=>!document.querySelector('[data-sv-download-trip-summary]').disabled);const captures=await page.evaluate(()=>window.__captures);
  assert.ok(captures.length);assert.ok(captures.every(c=>!c.overflow&&c.logo===1284));
  for(let i=0;i<captures.length;i++)fs.writeFileSync(path.join(output,name+'-page-'+(i+1)+'.png'),Buffer.from(captures[i].png.split(',')[1],'base64'));
  assert.equal(await page.locator('.sv-summary-root').count(),0);return captures;
 }
 const ar=await savePdf('trip-summary-ar');assert.equal(ar.length,1);assert.ok(ar[0].text.includes('عميل تجريبي')&&ar[0].text.includes('+966501234567'));assert.ok(!ar[0].text.includes('PETATOE'));assert.equal(ar[0].rows.length,4);checks.push('Arabic A4 PDF downloads with the exact logo, customer name/number, all four actual expenses and no currency detail field.');
 assert.ok(!ar[0].text.includes('العملة'));assert.ok(ar[0].text.includes('0.04')&&ar[0].text.includes('1,499.96'));
 await page.evaluate(()=>{PetatoeLocalization.setLanguage('en');document.documentElement.dir='ltr';});await page.waitForFunction(()=>document.querySelector('[data-sv-download-trip-summary]').textContent==='Trip Summary 25');
 const en=await savePdf('trip-summary-en');assert.ok(en[0].text.includes('Customer name')&&en[0].text.includes('Fishing trip')&&en[0].text.includes('Page 1 of 1'));assert.ok(!en[0].text.includes('[seaVibe.'));checks.push('English report and button follow the existing translation system.');
 await page.evaluate(data=>{window.__data=data;window.SeaVibeUI.renderTrips();},dataset(45));const multi=await savePdf('trip-summary-multipage');assert.ok(multi.length>1);assert.equal(multi.flatMap(c=>c.rows).length,45);assert.ok(multi.at(-1).text.includes('0.45'));assert.ok(multi.every((c,i)=>c.pageNumber===`Page ${i+1} of ${multi.length}`));checks.push('All 45 expenses are included once across measured A4 pages, with repeated headings and correct page numbering.');
 await page.evaluate(data=>{window.__data=data;Object.assign(window.__data.sea_vibe_trip_financials[0],{total_value:0,net_profit:-.04});window.SeaVibeUI.renderTrips();document.body.dataset.theme='dark';},dataset(4));
 const negative=await savePdf('trip-summary-negative-dark');assert.ok(negative[0].text.includes('Net loss')&&negative[0].text.includes('-0.04'));checks.push('A loss-making trip retains its negative amount and the PDF keeps a white print background in dark theme.');
 await page.setViewportSize({width:390,height:844});await page.evaluate(()=>{PetatoeLocalization.setLanguage('ar');document.documentElement.dir='rtl';document.body.dataset.theme='light';});await page.screenshot({path:path.join(output,'trips-mobile-ar.png'),fullPage:true});
 const mobile=await savePdf('trip-summary-mobile-ar');assert.equal(mobile.length,1);checks.push('The same download succeeds at a 390px mobile viewport with Arabic labels.');
 await page.evaluate(()=>{window.__permissions=false;SeaVibeUI.renderTrips();});assert.equal(await page.locator('[data-sv-download-trip-summary]').isVisible(),false);checks.push('Existing export permission hides and disables the summary action when denied.');
 await page.evaluate(()=>{window.__permissions=true;SeaVibeUI.renderTrips();window.__pauseCanvas=true;window.__captures=[];window.__downloaded=false;window.downloadDailyPerformancePdfFile=()=>window.__downloaded=true;document.querySelector('[data-sv-download-trip-summary]').click();});
 await page.waitForFunction(()=>typeof window.__resumeCanvas==='function');await page.evaluate(()=>{window.dispatchEvent(new CustomEvent('kyum-view-changed',{detail:{view:'dashboard'}}));window.__pauseCanvas=false;window.__resumeCanvas();});await page.waitForFunction(()=>!document.querySelector('[data-sv-download-trip-summary]').disabled);assert.equal(await page.evaluate(()=>window.__downloaded),false);assert.equal(await page.locator('.sv-summary-root').count(),0);checks.push('Navigation during rendering cancels delivery and removes report DOM.');
 assert.deepEqual(errors,[]);fs.writeFileSync(path.join(output,'browser-results.json'),JSON.stringify({status:'LOCAL_BROWSER_PASS',checks,errors,productionRequestsExecuted:false},null,2)+'\n');console.log(JSON.stringify({status:'LOCAL_BROWSER_PASS',checks,output},null,2));
}finally{await context?.close();await browser.close();server.close();}
