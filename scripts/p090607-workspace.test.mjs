import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
const base=process.argv[2]||'.',read=p=>fs.readFileSync(`${base}/${p}`,'utf8');
const js=read('assets/js/daftra-invoice-workspace.js'),html=read('index.html'),app=read('assets/js/app.js'),loc=read('assets/js/localization-center.js'),sw=read('service-worker.js');
class N{constructor(tag){this.tag=tag;this.children=[];this.listeners={};this.attrs={};this.textContent='';}append(...a){this.children.push(...a);}replaceChildren(...a){this.children=a;}addEventListener(k,f){this.listeners[k]=f;}setAttribute(k,v){this.attrs[k]=v;}get text(){return this.textContent+this.children.map(x=>x.text).join(' ');}find(f){if(f(this))return this;for(const n of this.children){const v=n.find(f);if(v)return v;}}}
const root=new N('div'),doc={documentElement:{lang:'ar'},getElementById:id=>id==='daftraInvoiceWorkspace'?root:null,createElement:t=>new N(t)},nav={onLine:true},events={},calls=[];
let profile={id:'u1',role:'super_admin'},perm=true,offline=false,reply;
const preview={requestNumber:'INS-TEST',customerName:'<img onerror=alert(1)>',executionDate:'2026-12-18',visitCount:1,status:'preview_only',lines:[{name:'test',quantity:null,unitPrice:100}]};
const data={code:'P090607_INVOICE_WORKSPACE',mode:'manual',revision:4,dispatchAllowed:false,queue:[],preview:[preview]};
reply=()=>Promise.resolve({data});
const win={CustomerAuth:{getState:()=>({profile,offline})},PermissionEngine:{can:()=>perm},customerSupabase:{rpc:(...a)=>{calls.push(a);return reply();}},addEventListener:(k,f)=>events[k]=f};
vm.runInNewContext(js,{window:win,document:doc,navigator:nav});const ui=win.DaftraInvoiceWorkspace,tick=()=>new Promise(r=>setImmediate(r));let count=0;
async function test(n,f){await f();count++;console.log('PASS',n);}
await test('unique hidden nav, route, localization, cache assets',()=>{assert.equal((html.match(/data-view="daftraIssueInvoice"/g)||[]).length,1);assert.match(html,/data-view="daftraIssueInvoice"[^>]+hidden disabled/);assert.ok(html.includes('id="daftraIssueInvoiceView"'));assert.ok(app.includes('daftraIssueInvoice: document.getElementById'));assert.ok(app.includes('DaftraInvoiceWorkspace?.onViewChanged'));assert.ok(loc.includes('Daftra Invoice Creation'));assert.ok(sw.includes('daftra-invoice-workspace.js'));assert.ok(sw.includes('daftra-invoice-workspace.css'));});
await test('no background call on other routes',async()=>{ui.onViewChanged('daftraCenter');await tick();assert.equal(calls.length,0);assert.equal(root.hidden,true);});
await test('permission denied: no data',async()=>{perm=false;ui.onViewChanged('daftraIssueInvoice');await tick();assert.equal(calls.length,0);assert.equal(root.hidden,true);perm=true;});
await test('role guard: no data for non-admin',async()=>{profile.role='viewer';ui.onViewChanged('daftraIssueInvoice');await tick();assert.equal(calls.length,0);assert.ok(root.text.includes('مدير النظام'));profile.role='super_admin';});
await test('authorized load uses exactly one read RPC',async()=>{ui.onViewChanged('daftraIssueInvoice');await tick();assert.equal(calls.length,1);assert.equal(calls[0][0],'daftra_p09_invoice_workspace');assert.ok(root.text.includes('لا توجد طلبات إصدار محفوظة'));});
await test('preview separately displayed, no issue action, text only',()=>{root.find(n=>n.tag==='button'&&n.textContent==='معاينة قبل التأكيد').listeners.click();assert.ok(root.text.includes('INS-TEST'));assert.ok(root.text.includes('<img onerror=alert(1)>'));assert.equal(root.find(n=>n.tag==='img'),undefined);assert.equal(root.find(n=>n.tag==='button'&&n.textContent==='إنشاء فاتورة دفترة'),undefined);});
await test('search filters current preview',()=>{const i=root.find(n=>n.tag==='input');i.value='NOTFOUND';i.listeners.input();assert.ok(!root.text.includes('INS-TEST'));i.value='INS-TEST';i.listeners.input();assert.ok(root.text.includes('INS-TEST'));});
await test('English localization',()=>{doc.documentElement.lang='en';events['petatoe-language-changed']();assert.ok(root.text.includes('Daftra Invoice Creation'));assert.ok(root.text.includes('Before-confirmation preview'));});
await test('offline clears and blocks read',async()=>{const n=calls.length;nav.onLine=false;events.offline();ui.onViewChanged('daftraIssueInvoice');await tick();assert.equal(calls.length,n);assert.ok(!root.text.includes('INS-TEST'));nav.onLine=true;});
await test('unsafe payload rejected',async()=>{reply=()=>Promise.resolve({data:{...data,dispatchAllowed:true}});ui.onViewChanged('daftraIssueInvoice');await tick();assert.ok(root.text.includes('Unable to load'));assert.ok(!root.text.includes('INS-TEST'));});
await test('late response after account change ignored',async()=>{let resolve;reply=()=>new Promise(r=>resolve=r);ui.onViewChanged('daftraIssueInvoice');profile={id:'u2',role:'super_admin'};events['kyum-navigation-permissions-applied']();resolve({data});await tick();assert.ok(!root.text.includes('INS-TEST'));});
await test('late response after navigating away ignored',async()=>{let resolve;reply=()=>new Promise(r=>resolve=r);ui.onViewChanged('daftraIssueInvoice');ui.onViewChanged('dashboard');resolve({data});await tick();assert.equal(root.hidden,true);assert.ok(!root.text.includes('INS-TEST'));});
await test('all calls were read-only workspace RPC',()=>assert.ok(calls.every(c=>c.length===1&&c[0]==='daftra_p09_invoice_workspace')));
console.log(`TOTAL ${count}/${count}`);
