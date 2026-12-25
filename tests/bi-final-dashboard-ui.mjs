import {readFileSync} from 'node:fs';
const files=['daftra-executive-core.js','daftra-financial-bi.js','daftra-executive.js'].map(p=>readFileSync(new URL('../assets/js/'+p,import.meta.url),'utf8'));
const test=function test(core,financial,ui){
 let n=0;const eq=(a,b,msg)=>{if(JSON.stringify(a)!==JSON.stringify(b))throw Error(msg+': '+JSON.stringify(a)+' != '+JSON.stringify(b));n++};
 class Node{
  constructor(tag){this.tag=tag;this.children=[];this.attrs={};this.events={};this.style={setProperty(){}};this.className='';this._text='';this.classList={contains:c=>this.className.split(' ').includes(c),add:c=>{this.className+=' '+c;}};}
  set textContent(v){this._text=String(v);this.children=[];}get textContent(){return this._text+this.children.map(x=>x.textContent).join(' ');}
  get lastChild(){return this.children.at(-1);}
  append(...xs){this.children.push(...xs);}prepend(...xs){this.children.unshift(...xs);}replaceChildren(...xs){this.children=xs;}
  insertBefore(a,b){this.children.splice(this.children.indexOf(b),0,a);}
  setAttribute(k,v){this.attrs[k]=String(v);}removeAttribute(k){delete this.attrs[k];}addEventListener(k,fn){this.events[k]=fn;}
  all(fn){return [...(fn(this)?[this]:[]),...this.children.flatMap(c=>c.all(fn))];}
  querySelector(s){return this.all(x=>s.startsWith('#')&&x.id===s.slice(1))[0]??null;}focus(){this.focused=true;}scrollIntoView(){this.scrolled=true;}click(){this.events.click?.();}
 }
 const host=new Node('div'),document={documentElement:{lang:'en'},createElement:t=>new Node(t),createElementNS:(_,t)=>new Node(t),getElementById:()=>host,querySelector:()=>null,addEventListener(){}},navigator={onLine:true};
 let p={id:'admin',role:'super_admin',is_active:true},scope={mode:'all',representativeIds:[]},permission=true;
 const w={addEventListener(){},CustomerAuth:{getState:()=>({profile:p})},PermissionEngine:{can:()=>permission},KYUMDataAccessScope:{current:()=>scope}};
 new Function('window',core)(w);new Function('window',financial)(w);
 const anchor=' window.PetatoeExecutiveUI=Object.freeze({onViewChanged});';
 if(!ui.includes(anchor))throw Error('test anchor');
 new Function('window','document','navigator',ui.replace(anchor,anchor+`\n window.testFixture={mount(m){active=true;owner=profile().id;model=m;year=2026;month=0;busy=false;error='';targetRows=[];setTargetDraft(2026);render();},render};`))(w,document,navigator);
 const visits=[],sales=[],collections=[],registry=[];
 for(let i=0;i<2;i++){const id=String(i),without=i===1;visits.push({id:'v'+id,installation_request_id:'r'+id,status:'مؤكدة',scheduled_date:'2026-11-01',scheduled_time:'12:00',request:{customer_id:'c'+id}});sales.push({id:'s'+id,installation_request_id:'r'+id,installation_execution_visit_id:'v'+id,source_type:'installation',status:'صادرة',invoice_number:without?'':'I'+id,is_without_invoice:without,invoice_amount:100+i*100,final_amount:100+i*100});collections.push({installation_request_id:'r'+id,amount_collected:100});registry.push({id:'s'+id,invoiceDate:'2026-11-01',invoiceNumber:without?'':'I'+id,isWithoutInvoice:without,status:'صادرة',invoiceAmount:100+i*100,invoiceAmountInclTax:100+i*100});}
 const m={visits,sales,collections,registry,financial:[],history:null,profitEvidence:[],lines:[],teams:new Map(),serviceNames:new Map(),years:[2026],operationsAvailable:true,scopeKey:JSON.stringify(['all',[]]),role:'super_admin',complete:true,syncedAt:Date.now(),at:'fixture',syncLabel:'complete'};
 w.testFixture.mount(m);
 eq(host.querySelector('#bi08-summary').children[0].textContent.includes('300.00 SAR'),true,'gross total');
 const button=(node,label)=>node.all(x=>x.tag==='button'&&x.textContent===label)[0];
 const chart=(label)=>host.all(x=>x.tag==='svg'&&x.attrs['aria-label']===label)[0];
 eq(!!chart('Sales registry distribution'),true,'registry chart accessible identity');
 eq(host.all(x=>x.id?.startsWith('bi08-')).length,10,'all section anchors');
 button(host.querySelector('#bi08-billing'),'Value').click();
 eq(chart('Sales registry distribution').textContent.includes('Sales records'),true,'appointment toggle must not change sales chart unit');
 eq(chart('Appointment distribution').textContent.includes('Recorded SAR'),true,'appointment values');
 const salesSection=host.querySelector('#bi08-registry');
 eq(!!salesSection,true,'registry own section anchor');
 button(salesSection,'Value').click();
 eq(chart('Sales registry distribution').textContent.includes('Recorded SAR'),true,'registry independent toggle');
 button(host.querySelector('#bi08-billing'),'Count').click();
 eq(chart('Sales registry distribution').textContent.includes('Recorded SAR'),true,'registry value retained');
 eq(chart('Appointment distribution').textContent.includes('Appointments'),true,'appointment count retained');
 const nav=host.all(x=>x.tag==='nav')[0];button(nav,'Sales registry').click();eq(host.querySelector('#bi08-registry').focused,true,'registry jump');
 document.documentElement.lang='ar';w.testFixture.render();eq(!!chart('توزيع سجل المبيعات'),true,'Arabic chart identity');document.documentElement.lang='en';w.testFixture.render();
 scope={mode:'assigned',representativeIds:['other']};w.testFixture.render();eq(host.querySelector('#bi08-summary'),null,'no stale admin display');
 scope={mode:'all',representativeIds:[]};p={...p,is_active:false};w.testFixture.render();eq(host.querySelector('#bi08-summary'),null,'inactive user blocked');
 p={...p,is_active:true};permission=false;w.testFixture.render();eq(host.querySelector('#bi08-summary'),null,'revoked permission blocked');
 const C=w.PetatoeExecutiveCore,series=Array.from({length:12},(_,i)=>({key:'2026-'+String(i+1).padStart(2,'0'),value:10000})),revenue=series.map((x,i)=>({...x,value:i===11?5000:10000})),expenses=series.map((x,i)=>({...x,value:i===11?4500:5000}));const alert=C.forecastReport({last:'2026-12',sales:revenue,revenue,expenses}).alert;
 eq(alert.expenseChange,-10,'declining expense');eq(alert.revenueChange,-50,'declining revenue');eq(ui.includes('Expense percentage change exceeded operational revenue percentage change'),true,'neutral alert wording');eq(ui.includes('Stored expense snapshots (not dashboard refresh time)'),true,'expense provenance');
 return n;
};
console.log('BI_FINAL_UI_PASS '+test(...files));
