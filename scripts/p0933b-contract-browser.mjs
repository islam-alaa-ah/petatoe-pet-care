import fs from 'node:fs';
import assert from 'node:assert/strict';
import { chromium } from 'playwright';
const html=fs.readFileSync('index.html','utf8');
const css=[...html.matchAll(/<link\b[^>]*href="(assets\/css\/[^"?]+)(?:\?[^"]*)?"[^>]*>/g)].map(m=>fs.readFileSync(m[1],'utf8')).join('\n');
const core=fs.readFileSync('assets/js/contracts-core.mjs','utf8').replace('export const ContractCore','const ContractCore');
const calendar=fs.readFileSync('assets/js/contracts-calendar.mjs','utf8').replace(/^import .*;\r?\n/gm,'').replace(/export function/g,'function').replaceAll('core.','ContractCore.');
const original=fs.readFileSync('assets/js/contracts-workspace.mjs','utf8').replace(/^import .*;\r?\n/gm,'');
const source=core+'\n'+calendar+'\n'+original.replace(/\n}\s*init\(ContractCore\);\s*$/, '\nwindow.fixture={activate,render,loadDetail,sendChange,change,captureView,button,stage:(op)=>{pendingChange=op;pendingView=view},state:()=>({view,owner,busy,pendingChange,pendingView,detailId,detail,notice}),seedDetail:(d)=>{detail=d}};\n}\ninit(ContractCore);');
assert(source.includes('window.fixture='));
const browser=await chromium.launch({headless:true,args:['--no-sandbox']});
let checks=0;const ok=x=>{assert.ok(x);checks++},eq=(a,b)=>{assert.equal(a,b);checks++};
try{
 for(const [lang,theme,width] of [['ar','light',1440],['en','dark',1440],['ar','dark',390],['en','light',390]]){
  const context=await browser.newContext({viewport:{width,height:900},colorScheme:theme});
  await context.route('**/*',r=>r.abort());
  const page=await context.newPage(),errors=[];
  page.on('pageerror',e=>errors.push(e.message));
  const screens=['contractsDashboard','contractsNew','contractsList','contractsTemplates','contractsSessions','contractsReports','contractsSettings','contractsReceipts','contractsRenewals','contractsSettlements'];
  await page.setContent('<!doctype html><html lang="'+lang+'" dir="'+(lang==='ar'?'rtl':'ltr')+'"><head><meta name="viewport" content="width=device-width, initial-scale=1"></head><body data-theme="'+theme+'">'+screens.map(s=>'<div class="panel p10-workspace" data-p10-root="'+s+'"></div>').join('')+'</body></html>');
  await page.addStyleTag({content:css});
  await page.evaluate(()=>{
   window.actor='a';window.role='super_admin';window.permit=true;window.calls=[];window.ready=true;window.changeReply=null;window.readReply=null;
   const counts={contracts:0,sessions:0,completed:0,contracted_value:'0.00'};
   const base=()=>({drafts:[],contracts:[],financial_ready:window.ready,booking_ready:true});
   const catalog={services:[],receipt_routes:[],teams:[],customers:[],neighborhoods:[]};
   const admin={counts,templates:[],sessions:[]};
   window.CustomerAuth={getState:()=>({user:{id:window.actor},profile:{id:window.actor,role:window.role}})};
   window.CustomerPermissions={currentRole:()=>window.role};
   window.PermissionEngine={canView:()=>window.permit,can:()=>window.permit};
   window.KYUMNavigation={current:()=>''};
   window.customerSupabase={rpc:async(name,args)=>{
    window.calls.push({name,args});
    if(name==='p10_contract_workspace')return {data:base()};
    if(name==='p10_contract_catalog')return {data:catalog};
    if(name==='p10_contract_admin_read')return {data:admin};
    if(name==='p10_contract_alerts')return {data:{alerts:[],total:0}};
    if(name==='p10_contract_scoped_overview_p0932c')return {data:{counts,contracts:[]}};
    if(name==='p10_contract_scoped_context_p0932d')return {data:{workspace:base(),catalog,admin}};
    if(name==='p10_contract_calendar_read')return {data:{from:args.p_from,to:args.p_to,rows:[],complete:true}};
    if(name==='p10_contract_change')return await window.changeReply;
    throw Error('unexpected RPC '+name);
   }};
  });
  await page.addScriptTag({content:source});
  const activate=s=>page.evaluate(s=>window.fixture.activate(s),s);
  const root=s=>page.locator('[data-p10-root="'+s+'"]');
  await activate('contractsReports');
  ok((await root('contractsReports').innerText()).includes(lang==='ar'?'التكامل المالي متاح للعمليات المؤهلة':'Financial integration available for eligible operations'));
  ok(!(await root('contractsReports').innerText()).includes(lang==='ar'?'التكامل المالي غير مفعل':'Financial integration disabled'));
  await page.evaluate(()=>window.ready=false);await activate('contractsReports');
  ok((await root('contractsReports').innerText()).includes(lang==='ar'?'التكامل المالي غير مفعل':'Financial integration disabled'));
  await page.evaluate(()=>{window.ready=true;window.role='manager'});await activate('contractsSettings');
  ok((await root('contractsSettings').innerText()).includes(lang==='ar'?'حسب صلاحيات الشاشات الممنوحة':'Assigned screen permissions'));
  await activate('contractsDashboard');ok((await root('contractsDashboard').innerText()).includes(lang==='ar'?'بيانات العقود ضمن نطاق صلاحياتك':'Scoped contract information'));
  await activate('contractsSessions');ok(await root('contractsSessions').locator('.p10-calendar-cell').count()===7);
  // Simulate a pending local command and navigation. No financial or production network call is made.
  await activate('contractsRenewals');
  await page.evaluate(()=>window.fixture.stage({p_op:'same-operation',p_contract:'contract-1',p_kind:'extend',p_input:{}}));
  await activate('contractsReceipts');
  eq(await root('contractsReceipts').getByRole('button',{name:lang==='ar'?'إعادة تحقق من العملية':'Recheck operation'}).count(),0);
  ok((await root('contractsReceipts').innerText()).includes(lang==='ar'?'ارجع إلى شاشتها الأصلية':'Return to its original screen'));
  await page.evaluate(()=>window.fixture.sendChange(window.fixture.state().pendingChange));
  eq(await page.evaluate(()=>window.calls.filter(c=>c.name==='p10_contract_change').length),0);
  await activate('contractsRenewals');
  eq(await root('contractsRenewals').getByRole('button',{name:lang==='ar'?'إعادة تحقق من العملية':'Recheck operation'}).count(),1);
  await page.evaluate(()=>{window.changeReply=Promise.resolve({error:{message:'fixture hold'}})});
  await root('contractsRenewals').getByRole('button',{name:lang==='ar'?'إعادة تحقق من العملية':'Recheck operation'}).click();
  await page.waitForFunction(()=>!window.fixture.state().busy);
  eq(await page.evaluate(()=>window.calls.filter(c=>c.name==='p10_contract_change').length),1);
  eq(await page.evaluate(()=>window.fixture.state().pendingChange.p_op),'same-operation');
  await page.evaluate(()=>{window.actor='b';window.dispatchEvent(new CustomEvent('kyum-permissions-refreshed'))});
  await page.waitForFunction(()=>window.fixture.state().owner==='b');
  eq(await page.evaluate(()=>window.fixture.state().pendingChange),null);
  await page.evaluate(()=>{window.permit=false;window.dispatchEvent(new CustomEvent('kyum-permissions-refreshed'))});
  ok((await root('contractsRenewals').innerText()).includes(lang==='ar'?'غير مصرح':'Not authorized'));
  eq(errors.length,0);
  // Browser layout smoke: calendar cards are present in the actual CSS at both widths.
  await page.evaluate(()=>window.permit=true);await activate('contractsSessions');
  const dimensions=await root('contractsSessions').locator('.p10-calendar-grid').boundingBox();ok(dimensions&&dimensions.width>0&&dimensions.height>0);
  await context.close();
 }
 console.log('P0933B_CONTRACT_BROWSER_PASS '+checks);
}finally{await browser.close()}
