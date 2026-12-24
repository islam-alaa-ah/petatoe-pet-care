/* BI-03B: read-only reconciliation report, separate identity and comparison. */
(function(root){
'use strict';
const exact=r=>['execution_link','number_candidate'].includes(r.identity)&&r.comparison==='exact';
const eligible=r=>!['without_invoice','historical_adjustment','cancelled','unknown_status','invalid_amount_or_type'].includes(r.identity);
const difference=r=>['date_difference','amount_difference','date_and_amount_difference','number_difference'].includes(r.comparison);
const exception=r=>eligible(r)&&!exact(r);
// One halalah is a distinct review category, never an accepted match.
const oneHalalah=r=>r.comparison==='amount_difference'&&typeof r.gross_difference==='number'&&Math.abs(r.gross_difference)===0.01;
const largerAmount=r=>r.comparison==='amount_difference'&&typeof r.gross_difference==='number'&&Math.abs(r.gross_difference)>0.01;
function summarize(rows){
 const s={total:rows.length,eligible:0,linked:0,exact:0,candidateExact:0,differences:0,unresolved:0,without:0,adjustments:0,cancelled:0,invalid:0,amount:0,date:0,both:0,number:0,oneHalalah:0,largerAmount:0};
 for(const r of rows){
  if(eligible(r)){s.eligible++;if(r.identity==='execution_link')s.linked++;if(exact(r)){s.exact++;if(r.identity==='number_candidate')s.candidateExact++;}else if(difference(r)){s.differences++;if(oneHalalah(r))s.oneHalalah++;if(largerAmount(r))s.largerAmount++;s[({amount_difference:'amount',date_difference:'date',date_and_amount_difference:'both',number_difference:'number'})[r.comparison]]++;}else s.unresolved++;}
  else if(r.identity==='without_invoice')s.without++;else if(r.identity==='historical_adjustment')s.adjustments++;else if(r.identity==='cancelled')s.cancelled++;else s.invalid++;
 }return s;
}
const validRow=r=>r&&typeof r.id==='string'&&/^\d{4}-\d{2}-\d{2}$/.test(r.report_date)&&typeof r.identity==='string'&&typeof r.comparison==='string'&&['gross','net','remote_gross','gross_difference'].every(k=>r[k]==null||typeof r[k]==='number'&&Number.isFinite(r[k]));
function validPage(p,from,through,offset,digest){
 return !!p&&p.version===1&&p.from===from&&p.through===through&&p.offset===offset&&Number.isSafeInteger(p.total)&&p.total>=0&&p.total<=100000&&/^[a-f0-9]{64}$/.test(p.digest)&&(!digest||p.digest===digest)&&p.changed===false&&Array.isArray(p.rows)&&p.rows.length===Math.min(p.limit,Math.max(0,p.total-offset))&&p.rows.every(r=>validRow(r)&&r.report_date>=from&&r.report_date<=through)&&Array.isArray(p.groups)&&p.groups.reduce((n,g)=>n+g.n,0)===p.total&&p.coverage&&p.coverage.fullCoverageProven===false;
}
function validSnapshot(s,year,now=Date.now()){
 return !!s&&s.version===1&&s.year===year&&Number.isFinite(s.at)&&s.at<=now&&now-s.at<=7*86400000&&Array.isArray(s.rows)&&s.rows.length===s.total&&s.rows.every(r=>validRow(r)&&r.report_date.startsWith(String(year)+'-'))&&new Set(s.rows.map(r=>r.id)).size===s.total&&/^[a-f0-9]{64}$/.test(s.digest)&&s.coverage?.fullCoverageProven===false;
}
function filter(rows,f){
 return rows.filter(r=>(!f.month||Number(r.report_date.slice(5,7))===f.month)&&(!f.source||r.source===f.source)&&(!f.state||f.state==='exact'&&exact(r)||f.state==='difference'&&difference(r)||f.state==='one_halalah'&&oneHalalah(r)||f.state==='larger_amount'&&largerAmount(r)||f.state==='unresolved'&&eligible(r)&&!exact(r)&&!difference(r)||f.state===r.identity||f.state===r.comparison)&&(!f.search||[r.no,r.remote_no,r.id].some(v=>String(v??'').toLowerCase().includes(f.search.toLowerCase())))&&(f.min===''||r.gross!=null&&r.gross>=Number(f.min))&&(f.max===''||r.gross!=null&&r.gross<=Number(f.max)));
}
function validArchive(a,year){return a?.version===1&&a.year===year&&a.account==='petatoecare'&&a.branch===1&&a.fullCoverageProven===false&&typeof a.asOf==='string'&&Number.isFinite(Date.parse(a.asOf))&&Array.isArray(a.months)&&a.months.length===12&&a.months.every((m,i)=>m.month===i+1&&Number.isSafeInteger(m.cached)&&m.cached>=0);}
function archiveMonths(rows,a){return Array.from({length:12},(_,i)=>{const month=i+1,r=rows.filter(x=>Number(x.report_date.slice(5,7))===month),s=summarize(r);return {month,total:s.total,eligible:s.eligible,excluded:s.total-s.eligible,exact:s.exact,notCached:r.filter(x=>eligible(x)&&(x.identity==='not_in_read_cache'||x.comparison==='linked_document_not_cached')).length,cached:a?.months?.[i]?.cached??null};});}

root.PetatoeReconciliationCore=Object.freeze({validArchive,archiveMonths,exact,eligible,difference,exception,oneHalalah,largerAmount,summarize,validPage,validSnapshot,filter});
})(typeof window==='undefined'?globalThis:window);
