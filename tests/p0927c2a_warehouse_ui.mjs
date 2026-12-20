import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const source=readFileSync(new URL('../assets/js/daftra-foundation.js',import.meta.url),'utf8');
const listeners={},elements={};
class Node {constructor(tag){this.tagName=tag;this.textContent='';this.children=[];this.handlers={};this.hidden=false;this.disabled=false;}append(...xs){this.children.push(...xs);}replaceChildren(...xs){this.children=xs;}setAttribute(){}addEventListener(k,v){this.handlers[k]=v;}}
const host=elements.daftraInventoryWorkspace=new Node('div'),doc={documentElement:{lang:'ar'},getElementById:id=>elements[id]||null,createElement:tag=>new Node(tag)};
const issue='00000000-0000-4000-8000-000000000027',row={issueId:issue,invoiceNumber:'900001',remoteInvoice:'401',storeId:'2',dispatchState:'pending',lines:[{name:'Test item',productId:'900001',quantity:2}]};
const data={code:'P0927_WAREHOUSE_DETAIL',issueId:issue,remoteInvoice:'401',storeId:'2',requisitionId:'501',state:'insufficient_on_hand',writeAllowed:false,writeAttempts:0,balances:[{productId:'900001',required:2,onHand:1,shortage:1,stores:[{storeId:'1',onHand:5,available:null},{storeId:'2',onHand:1,available:null},{storeId:'3',onHand:null,available:null}]}]};
let permitted=true,calls=0,hold=false,resolveRead;
const win={CustomerAuth:{getState:()=>({profile:{id:'u',role:'super_admin'},offline:false})},PermissionEngine:{can:()=>permitted},customerSupabase:{rpc:async()=>({data:{code:'P0927_INVENTORY_WORKSPACE',writeAllowed:false,limit:50,offset:0,rows:[row]}}),functions:{invoke:(name,args)=>{assert.equal(name,'daftra-execution');assert.equal(args.body.action,'warehouse_detail');assert.equal(args.body.issueId,issue);calls++;return hold?new Promise(r=>resolveRead=r):Promise.resolve({data});}}},addEventListener:(n,fn)=>listeners[n]=fn};
new Function('window','document',source)(win,doc);
const tick=async()=>{for(let i=0;i<12;i++)await Promise.resolve();};
const nodes=n=>[n,...n.children.flatMap(nodes)],all=n=>nodes(n).map(x=>x.textContent).join(' ');
const find=()=>nodes(host).find(x=>x.tagName==='button'&&(/فحص إذن الصرف/.test(x.textContent)||/Check requisition/.test(x.textContent)));
win.DaftraFoundationUI.onViewChanged('daftraInventory');await tick();assert.equal(calls,0);assert.ok(find());find().handlers.click();await tick();assert.equal(calls,1);assert.ok(all(host).includes('501'));assert.ok(all(host).includes('عجز بالرصيد الفعلي'));assert.ok(all(host).includes('المتاح بعد الحجوزات غير مثبت'));
doc.documentElement.lang='en';listeners['petatoe-language-changed']();assert.ok(all(host).includes('on-hand shortage'));assert.ok(all(host).includes('Available after reservations is unverified'));
hold=true;find().handlers.click();await tick();assert.equal(calls,2);permitted=false;listeners['kyum-navigation-permissions-applied']();resolveRead({data});await tick();assert.equal(host.hidden,true);assert.equal(host.children.length,0);
console.log('P0927C2A UI live read and stale-response guards PASS');
