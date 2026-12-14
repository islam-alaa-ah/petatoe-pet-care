// Optional real-browser fixture. No production accounts, backend calls or financial writes.
import fs from 'node:fs';import path from 'node:path';import http from 'node:http';import assert from 'node:assert/strict';import {createRequire} from 'node:module';import {root,dataset} from './sea-vibe-trip-summary-fixture.mjs';
const require=createRequire(import.meta.url),{chromium}=require('playwright');
const output=path.resolve(process.env.SV_SUMMARY_BROWSER_OUTPUT||path.join(root,'../sv159-browser-evidence'));
const vendor=path.resolve(process.env.SV_SUMMARY_TEST_VENDOR||path.join(root,'../test-vendor'));assert.ok(fs.existsSync(path.join(vendor,'jspdf.umd.min.js')));fs.mkdirSync(output,{recursive:true});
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
const html=`<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">${css}<style>body{padding:16px;margin:0}.sea-vibe-view{max-width:1760px;margin:auto}</style></head><body>${section}<script>${mock}</script><script src="assets/js/localization-center.js"></script><script src="assets/js/read-batches.js"></script><script src="/__vendor/jspdf.umd.min.js"></script><script src="assets/js/sea-vibe-trip-pdf.js"></script><script src="assets/js/sea-vibe-trip-summary.js"></script><script src="assets/js/sea-vibe.js"></script></body></html>`;
const server=http.createServer((req,res)=>{
 const url=new URL(req.url,'http://127.0.0.1');if(url.pathname==='/__sv-summary-test.html'){res.setHeader('Content-Type','text/html; charset=utf-8');res.end(html);return;}
 const base=url.pathname.startsWith('/__vendor/')?vendor:root,relative=decodeURIComponent(url.pathname).replace(/^\/__vendor\//,'').replace(/^\//,''),file=path.resolve(base,relative);
 if(!file.startsWith(base+path.sep)||!fs.existsSync(file)||!fs.statSync(file).isFile()){res.writeHead(404);res.end();return;}
 res.setHeader('Content-Type',({'.js':'text/javascript','.css':'text/css','.webp':'image/webp','.png':'image/png','.svg':'image/svg+xml','.woff2':'font/woff2'})[path.extname(file)]||'application/octet-stream');res.end(fs.readFileSync(file));
});
await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
let browser,context;const checks=[],errors=[];
try{
 browser=await chromium.launch({headless:true,...(process.env.SV_SUMMARY_CHROMIUM_PATH?{executablePath:process.env.SV_SUMMARY_CHROMIUM_PATH}:{}),args:['--no-sandbox','--disable-dev-shm-usage']});
 context=await browser.newContext({viewport:{width:1600,height:1100},acceptDownloads:true});await context.route('**/*',route=>new URL(route.request().url()).hostname==='127.0.0.1'?route.continue():route.abort());
 const page=await context.newPage();page.on('pageerror',e=>errors.push(e.message));await page.goto(`http://127.0.0.1:${server.address().port}/__sv-summary-test.html`);await page.waitForSelector('[data-sv-download-trip-summary]');
 assert.equal(await page.locator('[data-sv-download-trip-summary]').textContent(),'ملخص الرحلة 25');
 const boxes={};for(const key of ['view','edit','status','summary'])boxes[key]=await page.locator(`[data-sv-trip-action="${key}"]`).boundingBox();
 assert.ok(Math.abs(boxes.view.y-boxes.edit.y)<2);assert.ok(Math.abs(boxes.status.y-boxes.summary.y)<2);assert.ok(boxes.status.y>boxes.view.y);checks.push('Trip actions appear in the requested two rows.');
 async function save(name){const event=page.waitForEvent('download',{timeout:60000});await page.locator('[data-sv-download-trip-summary]').click();const file=await event;assert.equal(file.suggestedFilename(),'SEA-VIBE-Trip-Summary-SV-2026-000025.pdf');const target=path.join(output,name+'.pdf');await file.saveAs(target);assert.ok(fs.statSync(target).size>20000);assert.equal(fs.readFileSync(target).subarray(0,4).toString(),'%PDF');await page.waitForFunction(()=>!document.querySelector('[data-sv-download-trip-summary]').disabled);}
 await save('trip-ar');await page.evaluate(()=>{PetatoeLocalization.setLanguage('en');document.documentElement.dir='ltr';});await save('trip-en');checks.push('Arabic and English summary buttons download native A4 PDFs.');
 await page.evaluate(data=>{window.__data=data;SeaVibeUI.renderTrips();},dataset(45));await save('trip-many-expenses');checks.push('Multiple-page trip PDF downloads.');
 await page.setViewportSize({width:390,height:844});await page.evaluate(()=>{PetatoeLocalization.setLanguage('ar');document.documentElement.dir='rtl';document.body.dataset.theme='dark';});await save('trip-mobile-dark');checks.push('The same report downloads in a mobile dark viewport.');
 await page.evaluate(()=>{window.__permissions=false;SeaVibeUI.renderTrips();});assert.equal(await page.locator('[data-sv-download-trip-summary]').isVisible(),false);checks.push('Export permission controls action visibility.');
 assert.deepEqual(errors,[]);fs.writeFileSync(path.join(output,'browser-results.json'),JSON.stringify({status:'LOCAL_BROWSER_PASS',checks,errors,productionRequestsExecuted:false},null,2)+'\n');console.log(JSON.stringify({status:'LOCAL_BROWSER_PASS',checks,output},null,2));
}finally{await context?.close();await browser?.close();server.close();}
