// Fixed, read-only diagnostic. No caller-provided URLs, periods, or database writes.
const URL_FIXED='https://petatoecare.daftra.com/api2/reports/accounts_profit_accrual?date_from=2026-01-01&date_to=2026-12-23&group_by_date=monthly&max_level=7&request_branch_id=1';
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const shape=(x,depth=0)=>{
 if(x===null)return 'null';
 if(depth>=6)return Array.isArray(x)?'array':typeof x;
 if(Array.isArray(x))return {length:x.length,first:x.length?shape(x[0],depth+1):null};
 if(typeof x==='object')return Object.fromEntries(Object.keys(x).slice(0,35).filter(k=>/^[a-zA-Z_][a-zA-Z_0-9]{0,63}$/.test(k)).map(k=>[k,shape(x[k],depth+1)]));
 return typeof x;
};
export function createProbe({env,now,sign,equal,fetcher,readJson,timeout}){
 const reply=(code,status,extra={})=>({status,body:{code,...extra}});
 return async req=>{
  if(req.method!=='POST')return reply('METHOD',405);
  const secret=env('DAFTRA_BG_WORKER_TOKEN');if(!secret)return reply('PROBE_NOT_CONFIGURED',503);
  const ts=req.headers.get('x-petatoe-bi-ts')??'',nonce=req.headers.get('x-petatoe-bi-nonce')??'',sig=req.headers.get('x-petatoe-bi-signature')??'';
  if(!/^\d{10}$/.test(ts)||!uuid.test(nonce)||!/^[0-9a-f]{64}$/.test(sig)||Math.abs(Math.floor(now()/1000)-Number(ts))>60||!equal(sign(secret,'bi-expense-probe:'+ts+':'+nonce),sig))return reply('DENIED',401);
  const key=env('DAFTRA_BI_API_KEY');if(!key?.trim())return reply('BI_KEY_NOT_CONFIGURED',503);
  try{
   const r=await fetcher(URL_FIXED,{method:'GET',headers:{apikey:key.trim(),Accept:'application/json'},redirect:'error',cache:'no-store',signal:timeout()});
   if(!r.ok)return reply('HTTP_'+r.status,502,{upstreamStatus:r.status});
   if(!r.headers.get('content-type')?.toLowerCase().includes('application/json'))return reply('FORMAT_HOLD',502);
   const x=await readJson(r);
   const d=x?.data,report=d?.report,filters=d?.filters;
   if(x?.result!=='successful'||Number(x.code)!==200||report?.key!=='accounts_profit_accrual'||report.basis!=='accrual'||report.currency!=='SAR'||filters?.date_from!=='2026-01-01'||filters?.date_to!=='2026-12-23'||filters?.group_by_date!=='monthly')return reply('REPORT_SHAPE_HOLD',502,{schema:shape(x)});
   return reply('REPORT_REACHABLE',200,{currency:report.currency,basis:report.basis,from:filters.date_from,to:filters.date_to,grouping:filters.group_by_date,schema:shape(d)});
  }catch{return reply('READ_HOLD',502);}
 };
}
