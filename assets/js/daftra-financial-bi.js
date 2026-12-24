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
 function expenseReport(rows,year,month=0){
  if(!Array.isArray(rows)||!rows.every(validate)||new Set(rows.map(x=>x.period_year)).size!==rows.length||!Number.isInteger(year)||!Number.isInteger(month)||month<0||month>12)return null;
  const row=rows.find(x=>x.period_year===year),prev=rows.find(x=>x.period_year===year-1);
  if(!row)return null;
  const chosen=select(row,month);
  if(!chosen)return null;
  const monthly=row.payload.months.map((m,i)=>{const v=select(row,i+1),p=prev?select(prev,i+1):null,last=new Date(Date.UTC(year,i+1,0)).toISOString().slice(0,10),priorLast=new Date(Date.UTC(year-1,i+1,0)).toISOString().slice(0,10);
   const full=v.through===last,comparable=full&&p?.through===priorLast;
   return {month:i+1,from:v.from,through:v.through,full,expenses:v.expenses,prior:comparable?p.expenses:null,delta:comparable?v.expenses-p.expenses:null};
  });
  const matched=monthly.filter(x=>x.prior!==null&&(month===0||x.month===month));
  const comparison=matched.length?{months:matched.length,current:matched.reduce((n,x)=>n+x.expenses,0),prior:matched.reduce((n,x)=>n+x.prior,0)}:null;
  if(comparison){comparison.delta=comparison.current-comparison.prior;comparison.percent=comparison.prior>0?100*comparison.delta/comparison.prior:null;}
  const displayed=monthly.filter(x=>!month||x.month===month);
  const annualDelta=row.payload.total.expenses-monthly.reduce((n,x)=>n+x.expenses,0);
  return {year,month,from:chosen.from,through:chosen.through,observedAt:row.observed_at,expenses:chosen.expenses,monthly:displayed,comparison,annualDelta:month===0?annualDelta:null,fullYear:row.period_through===year+'-12-31',source:'DAFTRA_ACCRUAL_PAYMENTS_V1',detailAvailable:false};
 }

 // Only compare complete adjacent months; January may compare with December of the previous year.
 function expenseMovement(rows,year,month){
  if(!Array.isArray(rows)||!rows.every(validate)||new Set(rows.map(x=>x.period_year)).size!==rows.length||!Number.isInteger(year)||!Number.isInteger(month)||month<1||month>12)return null;
  const py=month===1?year-1:year,pm=month===1?12:month-1;
  const a=select(rows.find(r=>r.period_year===year),month),b=select(rows.find(r=>r.period_year===py),pm);
  if(!a||!b||a.through!==new Date(Date.UTC(year,month,0)).toISOString().slice(0,10)||b.through!==new Date(Date.UTC(py,pm,0)).toISOString().slice(0,10))return null;
  const delta=a.expenses-b.expenses;
  return {priorKey:monthKey(py,pm),current:a.expenses,prior:b.expenses,delta,percent:b.expenses>0?100*delta/b.expenses:null};
 }

 root.PetatoeFinancialBI=Object.freeze({KEYS,validate,select,years,expenseReport,expenseMovement});
})(typeof window==='object'?window:globalThis);
