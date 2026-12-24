import { readFileSync } from 'node:fs';
const source=readFileSync(new URL('../assets/js/daftra-reconciliation.js',import.meta.url),'utf8');
const core=readFileSync(new URL('../assets/js/daftra-reconciliation-core.js',import.meta.url),'utf8');
const test=async function test(source,coreSource){
 const W={};new Function("window",coreSource)(W);const C=W.PetatoeReconciliationCore;
 const loadSource=source.slice(source.indexOf("async function load("),source.indexOf("\nfunction clear()"));
 if(!loadSource.startsWith("async function load("))throw Error("load extraction failed");
 const makeRow=i=>({id:String(i),identity:"number_candidate",comparison:"exact",gross:100,report_date:"2026-01-01",source:"installation",no:String(i)});
 const A="a".repeat(64),B="b".repeat(64);let checks=0;
 const eq=(actual,expected,label)=>{if(JSON.stringify(actual)!==JSON.stringify(expected))throw Error(label+":"+JSON.stringify(actual));checks++};
 async function scenario({n=1625,cached=null,digest=A,failAt=-1,changedAt=-1,denied=false}={}){
  const rows=Array.from({length:n},(_,i)=>makeRow(i)),calls=[];
  const snapshot=(d,r=rows)=>({version:1,year:2026,at:Date.now(),total:r.length,rows:r,digest:d,coverage:{fullCoverageProven:false},correctionEvidence:{}});
  const window={KYUMDataAccessScope:{current:()=>({mode:denied?"none":"all"}),resolve:async()=>({mode:denied?"none":"all"})},KYUMSmartCache:{get:async()=>({hit:!!cached,data:cached?snapshot(cached):null}),set:async()=>{}},customerSupabase:{rpc:async(name,p)=>{calls.push([p.p_offset,p.p_limit,p.p_digest]);if(calls.length===failAt)return {error:{code:"57014"}};return {data:{version:1,from:p.p_from,through:p.p_through,offset:p.p_offset,limit:p.p_limit,total:n,digest:calls.length===changedAt?B:digest,changed:calls.length===changedAt,rows:rows.slice(p.p_offset,p.p_offset+p.p_limit),groups:[{n}],coverage:{fullCoverageProven:false},correctionEvidence:{}}};}}};
  const harness=new Function("window","C",`let active=true,epoch=0,owner=null,year=2026,model=null,busy=false,error='';const profile=()=>({id:'u'}),can=()=>true,online=()=>true,render=()=>{},bounded=fn=>fn();${loadSource};return {run:()=>load(),state:()=>({model,error,busy})};`)(window,C);
  await harness.run();return {calls,state:harness.state()};
 }
 let r=await scenario();eq(r.calls,[[0,2000,null]],"cold calls");eq(r.state.model.total,1625,"cold rows");eq(r.state.error,"","cold success");
 r=await scenario({cached:A});eq(r.calls,[[0,100,null]],"warm probe");eq(r.state.model.total,1625,"warm rows");
 r=await scenario({cached:B});eq(r.calls,[[0,100,null],[0,2000,null]],"changed calls");eq(r.state.model.digest,A,"changed snapshot");
 r=await scenario({n:4501});eq(r.calls,[[0,2000,null],[2000,2000,A],[4000,2000,A]],"serial overflow");eq(r.state.model.total,4501,"overflow rows");
 r=await scenario({n:2500,changedAt:2});eq(r.state.model,null,"changed batch rejected");eq(r.state.error,"read","changed batch error");
 r=await scenario({cached:B,failAt:2});eq(r.state.model.digest,B,"retain stale verified snapshot");eq(r.state.error,"read","stale error");
 r=await scenario({denied:true});eq(r.calls,[],"scope denied");eq(r.state.model,null,"scope no data");
 r=await scenario({failAt:1});eq(r.state.model,null,"cold failure no snapshot");eq(r.state.busy,false,"cold failure unblocked");
 return checks;
};
console.log('BI03C2_PASS '+await test(source,core));
