import assert from 'node:assert/strict';
import {nativeGrossAmounts,verifyNativeGrossEvidence} from '../supabase/functions/daftra-execution/native-gross-v1.mjs';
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
 if(c.id==='1446'){
  eq(run({...h,summary_subtotal:ratio(p.raw.netBeforeDiscount)}).reason,'GROSS_NATIVE_HEADER',c.id);
  eq(Math.abs(ratio(p.raw.daftraHeaderSubtotal)-c.netBefore)<1e-9,true);
 }
 const observed=run();eq(observed.amountsMatch,true,c.id+' '+observed.reason);eq(observed.dispatchAllowed,false);eq(observed.financialApproved,false);
 for(const bad of [{summary_total:c.gross-0.01},{summary_subtotal:h.summary_subtotal+0.01},{adjustment_value:'0.01'},{e_invoice_status:'Invalid'},{summary_discount:Number(c.discount)+0.01},{branch_id:'2'}])eq(run({...h,...bad}).amountsMatch,false);
 for(const bad of [{unit_price:'35.01'},{quantity:2},{product_id:'999999'},{summary_tax1:rows[0].summary_tax1+0.01},{subtotal:rows[0].subtotal-0.01},{calculated_discount:rows[0].calculated_discount+0.01},{tax1:'2'}])eq(run(h,[{...rows[0],...bad},...rows.slice(1)]).amountsMatch,false);
 eq(run(h,rows,[{...taxes[0],included:'0'}]).amountsMatch,false);
 eq(run(h,rows,[{...taxes[0],invoice_value:c.vat-0.01}]).amountsMatch,false);
 if(c.journal)eq(run(h,rows,taxes,{...c.journal,vatCredit:'49.56'}).amountsMatch,false);
}
eq(nativeGrossAmounts([line('1','35')]).gross,'35.00');eq(nativeGrossAmounts([line('1','10')]).vat,'1.30');
eq(nativeGrossAmounts([line('1','0')]).gross,'0.00');eq(nativeGrossAmounts([line('1','35')],'35').gross,'0.00');
for(const bad of [[],[line('1','-1')],[line('1','35.001')],[line('1','35',0)],[line('1','35',1.5)],[line('1','35'),line('1','10')],[line('1','10000000.01')]]){assert.throws(()=>nativeGrossAmounts(bad));checks++}
assert.throws(()=>nativeGrossAmounts([line('1','35')],'35.01'));checks++;
// Independent corroboration: legacy 4DP invoice 1858 is not eligible for new
// 2DP input but its actual header subtotal confirms the same discount convention.
eq(Math.abs(600/1.15+31.99-553.7291304347826)<1e-9,true);
console.log('P0933D_NATIVE_GROSS_PASS '+checks);
