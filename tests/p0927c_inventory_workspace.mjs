import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const source=readFileSync(new URL('../assets/js/daftra-foundation.js',import.meta.url),'utf8');
const listeners={};const elements={};
class Node {
 constructor(tag){this.tagName=tag;this.textContent='';this.children=[];this.handlers={};this.hidden=false;this.disabled=false;}
 append(...xs){this.children.push(...xs);}
 replaceChildren(...xs){this.children=xs;}
 setAttribute(){}
 addEventListener(k,v){this.handlers[k]=v;}
}
const host=elements.daftraInventoryWorkspace=new Node('div');
const doc={documentElement:{lang:'ar'},getElementById:id=>elements[id]||null,createElement:tag=>new Node(tag)};
let user='u',role='super_admin',permitted=true,offline=false,readCount=0,resolveRead=null,hold=false,bad=false;
const row={invoiceNumber:'900001',remoteInvoice:'401',requestNumber:'TEST-001',invoiceDate:'2026-12-20',storeId:'2',routeName:'VAN A',dispatchState:'pending',lines:[{name:'Test item',productId:'900001',quantity:2}]};
const model=()=>({data:{code:'P0927_INVENTORY_WORKSPACE',writeAllowed:bad,limit:50,offset:0,rows:[row]}});
const win={CustomerAuth:{getState:()=>({profile:{id:user,role},offline})},PermissionEngine:{can:()=>permitted},customerSupabase:{rpc:(name,args)=>{assert.equal(name,'daftra_p0927_inventory_workspace');assert.equal(args.p_limit,50);readCount++;return hold?new Promise(r=>resolveRead=r):Promise.resolve(model());}},addEventListener:(n,fn)=>{listeners[n]=fn;}};
new Function('window','document',source)(win,doc);
const tick=async()=>{for(let i=0;i<8;i++)await Promise.resolve();};
const all=n=>[n.textContent,...n.children.flatMap(all)].join(' ');
const fire=k=>listeners[k]?.();
win.DaftraFoundationUI.onViewChanged('daftraInventory');await tick();
assert.equal(readCount,1);assert.equal(host.hidden,false);assert.ok(all(host).includes('لم يتم الصرف'));assert.ok(all(host).includes('900001'));assert.ok(all(host).includes('Test item × 2'));
doc.documentElement.lang='en';fire('petatoe-language-changed');assert.ok(all(host).includes('Not dispatched'));assert.equal(readCount,1);
permitted=false;fire('kyum-navigation-permissions-applied');assert.equal(host.hidden,true);assert.equal(host.children.length,0);
permitted=true;role='viewer';fire('customer-auth-ready');assert.equal(host.hidden,true);assert.equal(readCount,1);
role='super_admin';offline=true;fire('customer-auth-ready');assert.equal(host.hidden,true);assert.equal(readCount,1);
offline=false;hold=true;fire('online');assert.equal(readCount,2);
win.DaftraFoundationUI.onViewChanged('daftraSales');resolveRead(model());await tick();assert.equal(host.hidden,true);assert.equal(host.children.length,0);
hold=false;bad=true;win.DaftraFoundationUI.onViewChanged('daftraInventory');await tick();assert.ok(all(host).includes('Could not read'));assert.ok(!all(host).includes('900001'));
console.log('P0927C warehouse UI permissions, stale responses, bilingual status and safe read PASS');
