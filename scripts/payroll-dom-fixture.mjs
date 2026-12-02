// Minimal deterministic DOM adapter for UI behavior; not a browser layout engine.
import {fixture,read,flush} from './read-sync-fixture.mjs';
class Node {
 constructor(id,attrs={}){this.id=id;this.attrs=attrs;this.dataset={};this.style={setProperty(){}};this.listeners=new Map();this._value=attrs.value||'';this._html='';this.textContent='';this.disabled=false;this.open=false;this.children=[];const classes=new Set((attrs.class||'').split(/\s+/));this.classList={contains:c=>classes.has(c),add:c=>classes.add(c),remove:c=>classes.delete(c),toggle(c,on){const value=on??!classes.has(c);value?classes.add(c):classes.delete(c);return value;}};}
 get value(){return this._value;}set value(v){this._value=String(v);}
 get innerHTML(){return this._html;}set innerHTML(value){this._html=String(value);if(this.id==='payrollPaymentFilter')this._value='';}
 addEventListener(type,fn){if(!this.listeners.has(type))this.listeners.set(type,[]);this.listeners.get(type).push(fn);}
 setAttribute(key,value){this.attrs[key]=String(value);}getAttribute(key){return this.attrs[key]??null;}removeAttribute(key){delete this.attrs[key];}
 querySelectorAll(selector){return selector==='[data-payroll-tab]'?this.children:[];}querySelector(){return null;}matches(){return false;}
 closest(selector){if(selector==='[data-payroll-tab]'&&this.dataset.payrollTab)return this;return null;}
 emit(type){const e={type,target:this,currentTarget:this,preventDefault(){}};for(let node=this;node;node=node.parentElement){e.currentTarget=node;for(const fn of node.listeners.get(type)||[])fn(e);}}
 focus(){}showModal(){this.open=true;}close(){this.open=false;}
}
export function uiFixture(options={}){
 const h=fixture({view:'payrollManagement',...options}),nodes=new Map();
 for(const match of read('index.html').matchAll(/<[a-zA-Z][^>]*\bid="([^"]+)"[^>]*>/g)){
  const attrs=Object.fromEntries([...match[0].matchAll(/([\w-]+)="([^"]*)"/g)].map(m=>[m[1],m[2]]));nodes.set(match[1],new Node(match[1],attrs));
 }
 nodes.get('payrollManagementView').classList.remove('hidden');nodes.get('payrollManagementView').dataset.payrollTab='current';
 const current=new Node('tab-current'),reports=new Node('tab-reports');current.dataset.payrollTab='current';reports.dataset.payrollTab='reports';nodes.get('payrollManagementTabs').children=[current,reports];current.parentElement=nodes.get('payrollManagementTabs');reports.parentElement=nodes.get('payrollManagementTabs');
 Object.assign(h.document,{getElementById:id=>nodes.get(id)||null,documentElement:new Node('html'),body:new Node('body'),querySelectorAll:()=>[],querySelector:()=>null,addEventListener(){}});
 const local=new Map();h.context.localStorage={getItem:k=>local.get(k)||null,setItem:(k,v)=>local.set(k,String(v))};h.context.navigator.language='ar-SA';h.context.AbortController=AbortController;
 h.window.KYUMSmartCache.removePrefix=async(prefix,options)=>{for(const key of h.cache.keys())if(key.startsWith(options.namespace+':'+prefix))h.cache.delete(key);};
 h.window.CustomerPermissions.applyActionVisibility=()=>{};h.load('assets/js/localization-center.js');h.load('assets/js/payroll-service.js');if(options.historyEnabled)h.load('assets/js/payroll-history-service.js');h.load('assets/js/payroll-reports-service.js');h.load('assets/js/payroll.js');if(options.historyEnabled)h.load('assets/js/payroll-history-ui.js');
 return {...h,nodes,current,reports,async settle(){await flush();await flush();},async activate(){nodes.get('payrollManagementMonth').value='2026-12';await h.window.PayrollUI.activate('payrollManagement');await flush();}};
}
