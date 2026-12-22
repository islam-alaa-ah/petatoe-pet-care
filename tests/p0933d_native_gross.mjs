import assert from 'node:assert/strict';
import {nativeGrossAmounts,verifyNativeGrossEvidence,verifyNativeGrossXmlAmounts} from '../supabase/functions/daftra-execution/native-gross-v1.mjs';
let checks=0;const eq=(a,b,msg)=>{assert.deepEqual(a,b,msg);checks++};
const line=(productId,grossUnit,quantity=1)=>({productId,grossUnit,quantity});
const ratio=r=>Number(r.numerator)/Number(r.denominator);
for(let i=0;i<=100000;i++){
 const p=nativeGrossAmounts([line('1',(i/100).toFixed(2))]);
 eq(Math.round(Number(p.gross)*100),i);eq(Math.round(Number(p.net)*100)+Math.round(Number(p.vat)*100),i);eq(p.dispatchAllowed,false);
}
for(let i=0;i<=30700;i+=7){
 const p=nativeGrossAmounts([line('258','35.00',3),line('242','202.00')],(i/100).toFixed(2));
 eq(Math.round(Number(p.gross)*100),30700-i);eq(Math.round(Number(p.net)*100)+Math.round(Number(p.vat)*100),30700-i);
 assert.ok(Math.abs(p.lines.reduce((s,l)=>s+ratio(l.raw.gross),0)-Number(p.gross))<1e-8);checks++;
 assert.ok(Math.abs(p.lines.reduce((s,l)=>s+ratio(l.raw.vat),0)-ratio(p.raw.vat))<1e-8);checks++;
}
const cases=[
 {id:'1773',lines:[line('247','345'),line('258','35')],discount:'0',gross:380,netBefore:330.4347826086956,vat:49.565217391304344,net:'330.43',displayVat:'49.57',rows:[[345,45,0],[35,4.565217391304348,0]],journal:{receivableDebit:'380',salesCredit:'330.4347826087',vatCredit:'49.565217391304'}},
 {id:'1843',lines:[line('242','202'),line('263','115'),line('259','35')],discount:'0',gross:352,netBefore:306.0869565217391,vat:45.91304347826086,net:'306.09',displayVat:'45.91',rows:[[202,26.34782608695652,0],[115,15,0],[35,4.565217391304348,0]]},
 {id:'1841',lines:[line('241','230'),line('259','35'),line('260','35')],discount:'0',gross:300,netBefore:260.86956521739125,vat:39.13043478260869,net:'260.87',displayVat:'39.13',rows:[[230,30,0],[35,4.565217391304348,0],[35,4.565217391304348,0]]},
 {id:'1838',lines:[line('244','202'),line('259','35'),line('258','35')],discount:'0',gross:272,netBefore:236.52173913043478,vat:35.47826086956522,net:'236.52',displayVat:'35.48',rows:[[202,26.34782608695652,0],[35,4.565217391304348,0],[35,4.565217391304348,0]]},
 {id:'1446',lines:['259','258','260','255','256'].map(id=>line(id,'35')),discount:'25',gross:150,netBefore:155.43478260869563,vat:19.565217391304344,net:'130.43',displayVat:'19.57',rows:Array.from({length:5},()=>[30,3.913043478260869,4.999999999999999]),journal:{receivableDebit:'150',salesCredit:'130.4347826087',vatCredit:'19.565217391304'}}
];
for(const c of cases){
 const p=nativeGrossAmounts(c.lines,c.discount);eq(p.net,c.net);eq(p.vat,c.displayVat);eq(Number(p.gross),c.gross);
 const h={id:c.id,branch_id:'1',currency_code:'SAR',e_invoice_status:'Valid',summary_total:c.gross,summary_subtotal:c.netBefore,summary_discount:c.discount,adjustment_value:''};
 const rows=c.lines.map((l,i)=>({invoice_id:c.id,product_id:l.productId,quantity:l.quantity,unit_price:l.grossUnit,tax1:'1',tax2:null,subtotal:c.rows[i][0],summary_tax1:c.rows[i][1],calculated_discount:c.rows[i][2]}));
 const taxes=[{invoice_id:c.id,tax_id:'1',included:'1',value:'15.0000',invoice_value:c.vat}];
 const run=(header=h,rs=rows,ts=taxes,j=c.journal)=>verifyNativeGrossEvidence(c.lines,c.discount,header,rs,ts,j);
 if(Number(c.discount)>0){
  eq(run({...h,summary_subtotal:ratio(p.raw.netBeforeDiscount)}).reason,'GROSS_NATIVE_HEADER',c.id);
  eq(run({...h,summary_discount:Number(c.discount)+0.0000005}).reason,'GROSS_NATIVE_HEADER',c.id);
  eq(run(h,[{...rows[0],subtotal:Number(c.lines[0].grossUnit)},...rows.slice(1)]).reason,'GROSS_NATIVE_ROW',c.id);
 }
 const observed=run();eq(observed.amountsMatch,true,c.id+' '+observed.reason);eq(observed.dispatchAllowed,false);eq(observed.financialApproved,false);
 for(const bad of [{summary_total:c.gross-0.01},{summary_subtotal:h.summary_subtotal+0.01},{adjustment_value:'0.01'},{e_invoice_status:'Invalid'},{summary_discount:Number(c.discount)+0.01},{branch_id:'2'}])eq(run({...h,...bad}).amountsMatch,false);
 for(const bad of [{unit_price:'35.01'},{quantity:2},{product_id:'999999'},{summary_tax1:rows[0].summary_tax1+0.01},{subtotal:rows[0].subtotal-0.01},{calculated_discount:rows[0].calculated_discount+0.01},{tax1:'2'}])eq(run(h,[{...rows[0],...bad},...rows.slice(1)]).amountsMatch,false);
 eq(run(h,rows,[{...taxes[0],included:'0'}]).amountsMatch,false);
 eq(run(h,rows,[{...taxes[0],invoice_value:c.vat-0.01}]).amountsMatch,false);
 if(c.journal)eq(run(h,rows,taxes,{...c.journal,vatCredit:(c.vat-0.01).toFixed(8)}).amountsMatch,false);
}
eq(nativeGrossAmounts([line('1','35')]).gross,'35.00');eq(nativeGrossAmounts([line('1','10')]).vat,'1.30');
eq(nativeGrossAmounts([line('1','0')]).gross,'0.00');eq(nativeGrossAmounts([line('1','35')],'35').gross,'0.00');
for(const bad of [[],[line('1','-1')],[line('1','35.001')],[line('1','35',0)],[line('1','35',1.5)],[line('1','35'),line('1','10')],[line('1','10000000.01')]]){assert.throws(()=>nativeGrossAmounts(bad));checks++}
assert.throws(()=>nativeGrossAmounts([line('1','35')],'35.01'));checks++;
// Monetary fields only, transcribed from the observed undiscounted XML sample.
const inclusiveLines = [line('244','202'),line('259','35')];
const xmlSample = {
 currency:'SAR', discount:'0.00', prepaid:'0.00', payableRounding:null,
 lineExtension:'206.08', net:'206.08', taxable:'206.08', vat:'30.92', categoryVat:'30.92', gross:'237.00', payable:'237.00',
 lines:[
  {productId:'244',quantity:'1.00',baseQuantity:'1.00',taxRate:'15.00',netUnit:'175.65',net:'175.65',vat:'26.35',gross:'202.00'},
  {productId:'259',quantity:'1.00',baseQuantity:'1.00',taxRate:'15.00',netUnit:'30.43',net:'30.43',vat:'4.57',gross:'35.00'}
 ]
};
const aggregateView = nativeGrossAmounts(inclusiveLines);
eq([aggregateView.net,aggregateView.vat,aggregateView.gross],['206.09','30.91','237.00']);
const xmlView = verifyNativeGrossXmlAmounts(inclusiveLines,xmlSample);
eq([xmlView.amountsMatch,xmlView.net,xmlView.vat,xmlView.gross,xmlView.dispatchAllowed,xmlView.financialApproved],[true,'206.08','30.92','237.00',false,false]);
for(const [field,value] of Object.entries({currency:'USD',discount:'0.01',prepaid:'1.00',payableRounding:'0.01',payable:'236.99',vat:'30.91',categoryVat:'30.91',taxable:'206.09',lineExtension:'206.09'})){
 eq(verifyNativeGrossXmlAmounts(inclusiveLines,{...xmlSample,[field]:value}).amountsMatch,false,field);
}
for(const [field,value] of Object.entries({netUnit:'30.44',vat:'4.56',gross:'34.99',quantity:'2.00',baseQuantity:'2.00',taxRate:'0.00',productId:'244'})){
 eq(verifyNativeGrossXmlAmounts(inclusiveLines,{...xmlSample,lines:[xmlSample.lines[0],{...xmlSample.lines[1],[field]:value}]}).amountsMatch,false,field);
}
// Synthetic single-line fixture only. No issued document or dispatch authorization.
const single35Lines = [line('259','35.00')];
const single35Header = {id:'999999999999999',branch_id:'1',currency_code:'SAR',e_invoice_status:'Valid',summary_total:'35.00',summary_subtotal:'30.43478260869565',summary_discount:'0.00',adjustment_value:''};
const single35Rows = [{invoice_id:single35Header.id,product_id:'259',quantity:'1',unit_price:'35.00',tax1:'1',tax2:null,subtotal:'35.00',summary_tax1:'4.565217391304348',calculated_discount:'0.00'}];
const single35Taxes = [{invoice_id:single35Header.id,tax_id:'1',included:'1',value:'15.00',invoice_value:'4.565217391304348'}];
const single35Journal = {receivableDebit:'35.00',salesCredit:'30.43478260869565',vatCredit:'4.565217391304348'};
const single35Xml = {currency:'SAR',discount:'0.00',prepaid:'0.00',payableRounding:null,lineExtension:'30.43',net:'30.43',taxable:'30.43',vat:'4.57',categoryVat:'4.57',gross:'35.00',payable:'35.00',lines:[{productId:'259',quantity:'1',baseQuantity:'1',taxRate:'15.00',netUnit:'30.43',net:'30.43',vat:'4.57',gross:'35.00'}]};
const read35 = (h=single35Header,r=single35Rows,t=single35Taxes,j=single35Journal)=>verifyNativeGrossEvidence(single35Lines,'0.00',h,r,t,j);
const xml35 = x=>verifyNativeGrossXmlAmounts(single35Lines,x);
eq([read35().amountsMatch,read35().journalAmountsMatch,read35().dispatchAllowed,read35().financialApproved],[true,true,false,false]);
eq([xml35(single35Xml).amountsMatch,xml35(single35Xml).net,xml35(single35Xml).vat,xml35(single35Xml).gross,xml35(single35Xml).dispatchAllowed,xml35(single35Xml).financialApproved],[true,'30.43','4.57','35.00',false,false]);
for(const wrong of ['34.99','35.01']){
 eq(read35({...single35Header,summary_total:wrong}).amountsMatch,false);
 eq(read35(single35Header,[{...single35Rows[0],unit_price:wrong}]).amountsMatch,false);
 eq(read35(single35Header,single35Rows,single35Taxes,{...single35Journal,receivableDebit:wrong}).amountsMatch,false);
 eq(xml35({...single35Xml,payable:wrong}).amountsMatch,false);
}
eq(read35(single35Header,single35Rows,single35Taxes,{...single35Journal,salesCredit:'30.43',vatCredit:'4.57'}).amountsMatch,false);
eq(xml35({...single35Xml,vat:'4.56',categoryVat:'4.56'}).amountsMatch,false);
eq(xml35({...single35Xml,payableRounding:'0.01'}).amountsMatch,false);
eq(read35({...single35Header,e_invoice_status:'Invalid'}).amountsMatch,false);

console.log('P0933D_NATIVE_GROSS_PASS '+checks);
