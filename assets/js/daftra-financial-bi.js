/* BI-02: read-only report snapshot contract. All monetary values are integer halalas. */
(function(root){
 'use strict';
 const KEYS=['income','expenses','profit','payments'];
 const money=v=>Number.isSafeInteger(v)&&Math.abs(v)<=99999999999999;
 const date=v=>typeof v==='string'&&/^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$/.test(v)&&new Date(v+'T00:00:00Z').toISOString().slice(0,10)===v;
 const monthKey=(y,m)=>String(y)+'-'+String(m).padStart(2,'0');
 function validValues(v){
  return !!v&&KEYS.every(k=>money(v[k]))&&Math.abs(v.income-v.expenses-v.profit)<=1;
 }
 function validate(row){
  try{
   if(!row||!Number.isInteger(row.period_year)||row.period_year<2000||row.period_year>2100||row.site_id!==4481171||row.branch_id!==1||row.currency!=='SAR'||row.source_version!=='DAFTRA_ACCRUAL_PAYMENTS_V1')return null;
   const y=row.period_year,p=row.payload;
   if(!date(row.period_from)||!date(row.period_through)||row.period_from!==y+'-01-01'||row.period_through.slice(0,4)!==String(y)||row.period_through<row.period_from||typeof row.observed_at!=='string'||!Number.isFinite(Date.parse(row.observed_at)))return null;
   if(!p||!validValues(p.total)||!Array.isArray(p.months))return null;
   const last=Number(row.period_through.slice(5,7));
   if(p.months.length!==last||p.months.some((m,i)=>m.key!==monthKey(y,i+1)||!validValues(m)))return null;
   for(const k of KEYS){
    let sum=0n;for(const m of p.months)sum+=BigInt(m[k]);
    const d=sum-BigInt(p.total[k]);if(d>BigInt(last)||d< -BigInt(last))return null;
   }
   return row;
  }catch{return null;}
 }
 function select(row,month){
  if(!validate(row)||!Number.isInteger(month)||month<0||month>12)return null;
  if(month===0)return {...row.payload.total,from:row.period_from,through:row.period_through};
  const m=row.payload.months[month-1];if(!m)return null;
  const from=m.key+'-01',last=new Date(Date.UTC(row.period_year,month,0)).toISOString().slice(0,10);
  return {...m,from,through:row.period_through<last?row.period_through:last};
 }
 function years(rows){
  return [...new Set(rows.filter(r=>validate(r)&&r.payload.months.some(m=>KEYS.some(k=>m[k]!==0))).map(r=>r.period_year))].sort((a,b)=>b-a);
 }
 root.PetatoeFinancialBI=Object.freeze({KEYS,validate,select,years});
})(typeof window==='object'?window:globalThis);
