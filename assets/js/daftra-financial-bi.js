/* BI-02: read-only report snapshot contract. All monetary values are integer halalas. */
(function(root){
 'use strict';
 const KEYS=['income','expenses','profit','payments'],MANUAL='DAFTRA_ACCRUAL_XLS_V1';
 const money=v=>Number.isSafeInteger(v)&&Math.abs(v)<=99999999999999;
 const date=v=>typeof v==='string'&&/^\d{4}-(0[1-9]|1[0-2])-(0[1-9]|[12]\d|3[01])$/.test(v)&&new Date(v+'T00:00:00Z').toISOString().slice(0,10)===v;
 const monthKey=(y,m)=>String(y)+'-'+String(m).padStart(2,'0');
 function validValues(v,manual=false){
  if(manual)return !!v&&money(v.expenses)&&v.income===null&&v.profit===null&&v.payments===null;
  return !!v&&KEYS.every(k=>money(v[k]))&&Math.abs(v.income-v.expenses-v.profit)<=1;
 }
 function validate(row){
  try{
   if(!row||!Number.isInteger(row.period_year)||row.period_year<2000||row.period_year>2100||row.site_id!==4481171||row.branch_id!==1||row.currency!=='SAR'||!['DAFTRA_ACCRUAL_PAYMENTS_V1',MANUAL].includes(row.source_version))return null;
   const y=row.period_year,p=row.payload,manual=row.source_version===MANUAL;
   if(!date(row.period_from)||!date(row.period_through)||row.period_from!==y+'-01-01'||row.period_through.slice(0,4)!==String(y)||row.period_through<row.period_from||typeof row.observed_at!=='string'||!Number.isFinite(Date.parse(row.observed_at)))return null;
   if(!p||!validValues(p.total,manual)||!Array.isArray(p.months))return null;
   const last=Number(row.period_through.slice(5,7));
   if(p.months.length!==last||p.months.some((m,i)=>m.key!==monthKey(y,i+1)||!validValues(m,manual)))return null;
   for(const k of manual?['expenses']:KEYS){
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
  return [...new Set(rows.filter(r=>validate(r)&&r.payload.months.some(m=>KEYS.some(k=>money(m[k])&&m[k]!==0))).map(r=>r.period_year))].sort((a,b)=>b-a);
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
  return {year,month,from:chosen.from,through:chosen.through,observedAt:row.observed_at,expenses:chosen.expenses,monthly:displayed,comparison,annualDelta:month===0?annualDelta:null,fullYear:row.period_through===year+'-12-31',source:row.source_version,detailAvailable:false};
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

 // Expense detail evidence is supplemental to a matched trusted accrual snapshot.
 const validArray=v=>Array.isArray(v)&&v.length===13&&v.every(money);
 const validLabel=v=>typeof v==='string'&&v.trim()===v&&v.length>0&&v.length<=250;
 const close=(arr,target,tolerance)=>{const delta=arr.reduce((s,n)=>s+BigInt(n),0n)-BigInt(target);return delta<=BigInt(tolerance)&&delta>=-BigInt(tolerance);};
 function validateExpenseDetail(d,base){
  try{
   if(!validate(base)||!d||d.period_year!==base.period_year||d.matched_through!==base.period_through||typeof d.imported_at!=='string'||!Number.isFinite(Date.parse(d.imported_at))||!/^[a-f0-9]{64}$/.test(d.source_sha256))return null;
   const p=d.payload,last=base.payload.months.length;
   if(!p||p.version!==1||p.source!=='DAFTRA_ACCRUAL_XLS_V1'||!validArray(p.values)||p.values[12]!==base.payload.total.expenses||!p.values.slice(0,12).every((v,i)=>v===(base.payload.months[i]?.expenses??0))||!Array.isArray(p.groups)||!p.groups.length||p.groups.length>32)return null;
   const keys=new Set(),groupNames=new Set();let count=0;
   const valuesOk=r=>validArray(r.values)&&r.values.slice(last,12).every(v=>v===0)&&close(r.values.slice(0,12),r.values[12],12);
   for(const g of p.groups){
    if(!validLabel(g.key)||keys.has(g.key)||!validLabel(g.name)||groupNames.has(g.name)||!valuesOk(g)||!Array.isArray(g.accounts)||!g.accounts.length||g.accounts.length>200)return null;
    keys.add(g.key);groupNames.add(g.name);const ids=new Set(),names=new Set();count+=g.accounts.length;
    if(count>500)return null;
    for(const a of g.accounts){if(!validLabel(a.key)||ids.has(a.key)||!validLabel(a.name)||names.has(a.name)||!valuesOk(a))return null;ids.add(a.key);names.add(a.name);}
    for(let i=0;i<13;i++)if(!close(g.accounts.map(a=>a.values[i]),g.values[i],g.accounts.length))return null;
   }
   for(let i=0;i<13;i++)if(!close(p.groups.map(g=>g.values[i]),p.values[i],p.groups.length))return null;
   return d;
  }catch{return null;}
 }
 function expenseDetailReport(details,baseRows,year,month=0){
  if(!Array.isArray(details)||!Array.isArray(baseRows)||!baseRows.every(validate)||new Set(baseRows.map(r=>r.period_year)).size!==baseRows.length||new Set(details.map(r=>r?.period_year)).size!==details.length)return null;
  const base=baseRows.find(r=>r.period_year===year),cur=validateExpenseDetail(details.find(r=>r.period_year===year),base);
  if(!cur||!select(base,month))return null;
  const prevBase=baseRows.find(r=>r.period_year===year-1),prev=validateExpenseDetail(details.find(r=>r.period_year===year-1),prevBase);
  const months=prev?expenseReport(baseRows,year,month).monthly.filter(m=>m.prior!==null).map(m=>m.month):[];
  const ix=month===0?12:month-1,sum=(r)=>months.reduce((n,m)=>n+r.values[m-1],0);
  const item=(r,prior)=>{const currentComparable=months.length&&prior?sum(r):null,priorComparable=months.length&&prior?sum(prior):null;return {key:r.key,name:r.name,amount:r.values[ix],currentComparable,priorComparable,delta:currentComparable===null?null:currentComparable-priorComparable};};
  const groups=cur.payload.groups.map(g=>{const pg=prev?.payload.groups.find(x=>x.name===g.name);const accounts=g.accounts.map(a=>item(a,pg?.accounts.find(x=>x.name===a.name)));return {...item(g,pg),accounts,rounding:g.values[ix]-accounts.reduce((n,a)=>n+a.amount,0)};});
  return {year,month,through:cur.matched_through,importedAt:cur.imported_at,sourceTotal:cur.payload.values[ix],groups,comparisonMonths:months,rounding:cur.payload.values[ix]-groups.reduce((n,g)=>n+g.amount,0)};
 }

 root.PetatoeFinancialBI=Object.freeze({KEYS,validate,select,years,expenseReport,expenseMovement,validateExpenseDetail,expenseDetailReport});
})(typeof window==='object'?window:globalThis);
