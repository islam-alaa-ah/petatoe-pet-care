import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {ContractCore as core} from '../assets/js/contracts-core.mjs';
const ws=readFileSync(new URL('../assets/js/contracts-workspace.mjs',import.meta.url),'utf8');
let checks=0;
const eq=(a,b,l)=>{assert.equal(a,b,l);checks++};
const a=ws.indexOf(' function localContractBalanceCard('),z=ws.indexOf(' function detailPanel(',a);
assert.ok(a>=0&&z>a,'local balance UI helper missing');
const balance={state:'calculated',source:'petatoe_contract',dispatch_allowed:false,contract_value:6210,received:1000,receipt_matched:700,receipt_pending:300,billed:690,applied:690,remaining_credit:310,invoice_due:0,remaining_contract_payments:5210,unbilled:5520,invoice_count:1,pending_issue_count:0};
const render=(v,lang='ar')=>{const el=(tag,text,cls)=>({tag,text,cls}),card=(title,...items)=>({title,items,append(...x){this.items.push(...x)}});return new Function('core','el','card','en',ws.slice(a,z)+'\nreturn localContractBalanceCard;')(core,el,card,()=>lang==='en')(v)};
const ar=JSON.stringify(render(balance));
for(const x of ['رصيد العقد في بيتاتو','310.00','690.00','1000.00','5210.00','300.00','دفترة'])eq(ar.includes(x),true,x);
const en=JSON.stringify(render(balance,'en'));eq(en.includes('PETATOE contract balance'),true);eq(en.includes('310.00'),true);
for(const bad of [null,{...balance,state:'hold'},{...balance,remaining_credit:311},{...balance,source:'daftra'},{...balance,dispatch_allowed:true},{...balance,billed:690.001},{...balance,receipt_pending:0}]){
 const x=JSON.stringify(render(bad));eq(x.includes('تحتاج مراجعة'),true);eq(x.includes('310.00'),false);
}
const due={...balance,received:300,receipt_matched:300,receipt_pending:0,applied:300,remaining_credit:0,invoice_due:390,remaining_contract_payments:5910};eq(JSON.stringify(render(due)).includes('390.00'),true);
const pending={...balance,pending_issue_count:1};eq(JSON.stringify(render(pending)).includes('طلبات إصدار لم تكتمل'),true);
eq(ws.includes('if(f.local_contract_balance)panel.append(localContractBalanceCard(f.local_contract_balance));'),true);
console.log('P10 local contract balance UI '+checks+' PASS');
