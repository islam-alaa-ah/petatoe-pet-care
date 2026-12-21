// Normalize the documented detailed advance report. Not proof of the journal,
// authority to apply an advance, or proof of absence of all other client credit.
const id=x=>/^[1-9]\d{0,14}$/.test(String(x))&&["string","number"].includes(typeof x)?String(x):null;
const minor=x=>{const s=String(x);if(!["number","string"].includes(typeof x)||!(/^-?\d{1,12}(?:\.\d{1,2})?$/.test(s)))throw Error("P10_ADVANCE_AMOUNT");const [a,b=""]=s.replace(/^-/,"").split(".");return (s.startsWith("-")?-1n:1n)*(BigInt(a)*100n+BigInt(b.padEnd(2,"0")))};
const fmt=x=>(x<0n?"-":"")+(x<0n?-x:x)/100n+"."+String((x<0n?-x:x)%100n).padStart(2,"0");
const check=(ok,why="P10_ADVANCE_REPORT_SCOPE")=>{if(!ok)throw Error(why)};
export function normalizeAdvanceReport(data,clientId,type){
 const client=id(clientId),f=data?.filters,m=data?.meta,r=data?.report;
 check(client&&["advance_payment","credit_note"].includes(type)&&r?.key==="advance_payments"&&r?.mode==="detailed"&&r?.group_by==="client"&&f?.group_by==="client"&&String(f.is_summary)==="0"&&f.currency==="SAR"&&f.invoice_type===type&&Array.isArray(f.client_id)&&f.client_id.length===1&&id(f.client_id[0])===client&&Array.isArray(f.branch_id)&&f.branch_id.length===1&&id(f.branch_id[0])==="1"&&!f.date_from&&!f.date_to&&!f.payment_method&&Array.isArray(f.staff_id)&&f.staff_id.length===0);
 check(Array.isArray(data.currencies)&&data.currencies.length<=1&&m?.is_summary===false&&m.currency_count===data.currencies.length);
 const documents=new Map();let rowCount=0,groupCount=0;
 const keys=["amount","unsettled_amount","tax","unsettled_tax"];
 const totals=()=>Object.fromEntries(keys.map(k=>[k,0n]));
 const eq=(actual,expected)=>keys.every(k=>minor(actual?.[k])===expected[k]);
 for(const cur of data.currencies){
  check(cur.currency==="SAR"&&Array.isArray(cur.groups)&&cur.groups.length<=2000);
  const ct=totals();
  for(const group of cur.groups){
   groupCount++;check(Array.isArray(group.rows)&&group.rows.length>0);
   const gt=totals();let last=null;
   for(const row of group.rows){
    rowCount++;check(rowCount<=20000,"P10_ADVANCE_REPORT_LIMIT");
    const doc=row.document,di=id(doc?.id);
    check(di&&id(doc?.client?.id)===client&&doc.type===type&&typeof doc.no==="string"&&doc.no.length>0&&typeof doc.date==="string"&&/^\d{4}-\d{2}-\d{2}$/.test(doc.date)&&typeof row.continues_document==="boolean");
    const a=minor(row.amount);
    check(type==="advance_payment"?a>=0n:a<=0n);
    let entry=documents.get(di);
    if(!row.continues_document){
     check(!entry,"P10_ADVANCE_DUPLICATE_DOCUMENT");
     const balance=minor(row.unsettled_amount),tax=minor(row.tax),unsettledTax=minor(row.unsettled_tax);
     check(type==="advance_payment"?balance>=0n&&tax>=0n&&unsettledTax>=0n&&unsettledTax<=tax:balance===0n&&unsettledTax===0n&&tax<=0n);
     entry={id:di,number:doc.no,date:doc.date,amount:0n,unsettled_amount:balance,tax,unsettled_tax:unsettledTax};documents.set(di,entry);
     for(const k of keys.slice(1))gt[k]+=entry[k];
    }else check(entry&&last===di&&entry.number===doc.no&&entry.date===doc.date&&keys.slice(1).every(k=>row[k]===null),"P10_ADVANCE_CONTINUATION");
    entry.amount+=a;gt.amount+=a;last=di;
   }
   check(eq(group.subtotals,gt),"P10_ADVANCE_GROUP_TOTAL");for(const k of keys)ct[k]+=gt[k];
  }
  check(eq(cur.totals,ct),"P10_ADVANCE_CURRENCY_TOTAL");
 }
 check(m.row_count===rowCount&&m.group_count===groupCount,"P10_ADVANCE_REPORT_COUNT");
 for(const d of documents.values())check(type!=="advance_payment"||d.unsettled_amount<=d.amount,"P10_ADVANCE_BALANCE");
 return {state:"report_observed",clientId:client,branchId:"1",currency:"SAR",type,rowCount,documents:[...documents.values()].map(d=>({...d,...Object.fromEntries(keys.map(k=>[k,fmt(d[k])]))})),allocationAllowed:false,refundAllowed:false,financialReady:false};
}
