import {readFileSync} from 'node:fs';
import * as P from '../assets/js/daftra-expense-import.mjs';
const files=['daftra-financial-bi.js','daftra-expenses.js'].map(f=>readFileSync(new URL('../assets/js/'+f,import.meta.url),'utf8'));
const test=async function test(financial,ui,P){
 let n=0;const eq=(x,y)=>{if(JSON.stringify(x)!==JSON.stringify(y))throw Error(JSON.stringify(x)+" != "+JSON.stringify(y));n++};
 class Node{constructor(tag){this.tag=tag;this.children=[];this.events={};this.attrs={};this._text='';this.value='';this.checked=false;}set textContent(v){this._text=String(v);this.children=[];}get textContent(){return this._text+this.children.map(x=>x.textContent).join(' ');}append(...xs){this.children.push(...xs)}prepend(...xs){this.children.unshift(...xs)}replaceChildren(...xs){this.children=xs}setAttribute(k,v){this.attrs[k]=v}addEventListener(k,fn){this.events[k]=fn}all(fn){return [...(fn(this)?[this]:[]),...this.children.flatMap(c=>c.all(fn))]}click(){if(!this.disabled)this.events.click?.()}}
 const host=new Node('div'),document={documentElement:{lang:'en'},createElement:t=>new Node(t),getElementById:()=>host},navigator={onLine:true};let admin={id:'fixture',is_active:true,role:'super_admin'},edit=true,scope={mode:'all'},calls=[],events=[];
 const cells=[["","2026-01","2026-02","الإجمالي"],["إجمالي الإيراد",100,100,200],["المصروفات"],["مجموعة"],["حساب",10,20,30],["مجموعة المجموع",10,20,30],["إجمالي المصروفات",10,20,30],["إجمالي الربح",90,80,170]];
 const mockParser={...P,readExpenseXls:()=>cells};
 const base={period_year:2026,site_id:4481171,branch_id:1,currency:'SAR',source_version:'DAFTRA_ACCRUAL_PAYMENTS_V1',period_from:'2026-01-01',period_through:'2026-02-15',observed_at:'2026-02-15T00:00:00Z',payload:{total:{expenses:2900,income:10000,profit:7100,payments:11100},months:[{key:'2026-01',expenses:900,income:5000,profit:4100,payments:5550},{key:'2026-02',expenses:2000,income:5000,profit:3000,payments:5550}]}};
 const w={CustomerAuth:{getState:()=>({profile:admin})},PermissionEngine:{can:(_,act)=>act==='edit'?edit:true},KYUMDataAccessScope:{current:()=>scope,resolve:async()=>scope},addEventListener(){},dispatchEvent(e){events.push(e.type)},customerSupabase:{from:name=>({select:()=>({order:async()=>({data:name==='daftra_bi_expense_snapshots_v1'?[base]:[],error:null})})}),rpc:async(name,args)=>{calls.push({name,args});return {data:{status:'imported'},error:null}}}};
 new Function('window',financial)(w);
 const anchor=" window.addEventListener('petatoe-language-changed',()=>{if(active)render();});";
 const injected=ui.replace("const parser=()=>import('./daftra-expense-import.mjs?v=18.56.257-BI04B4');","const parser=async()=>P;").replace(anchor,anchor+"\n window.testFixture={mount(){active=true;owner=profile().id;rows=[base];details=[];year=2026;render();},chooseFile,previewImport,saveImport,render,get:()=>upload};");
 if(injected===ui||!injected.includes("window.testFixture"))throw Error("test injection");
 new Function('window','document','navigator','crypto','CustomEvent','P','base',injected)(w,document,navigator,{subtle:{digest:async()=>new Uint8Array(32).buffer}},class{constructor(type){this.type=type}},mockParser,base);
 const t=w.testFixture,find=(tag,text)=>host.all(x=>x.tag===tag&&x.textContent===text)[0];
 t.mount();eq(!!find('button','Choose XLS file'),true);eq(calls.length,0);
 await t.chooseFile({name:'fixture.xls',size:3000,arrayBuffer:async()=>new ArrayBuffer(3000)});eq(t.get().year,2026);eq(t.get().through,'');eq(find('button','Preview differences').disabled,true);
 await t.saveImport();eq(calls.length,0);
 const date=host.all(x=>x.type==='date')[0];date.value='2026-02-15';date.events.change();const check=host.all(x=>x.type==='checkbox')[0];check.checked=true;check.events.change();
 await t.previewImport();eq(t.get().preview.prepared.payload.values[12],3000);eq(calls.length,0);eq(host.textContent.includes('1.00 SAR'),true);
 edit=false;t.render();eq(!!find('button','Confirm expense import'),false);await t.saveImport();eq(calls.length,0);edit=true;t.render();
 await t.saveImport();eq(calls.length,1);eq(calls[0].name,'daftra_bi_save_expense_import_v1');eq(calls[0].args.p_expected_at,base.observed_at);eq(calls[0].args.p_payload.values[12],3000);eq(calls[0].args.p_attested,true);eq(events,['petatoe-expense-imported']);eq(t.get(),null);eq(host.textContent.includes('Imported expense snapshot saved.'),true);
 admin={...admin,is_active:false};t.render();eq(host.hidden,true);return n;
};
console.log('BI04B4_IMPORT_UI_PASS '+await test(...files,P));
