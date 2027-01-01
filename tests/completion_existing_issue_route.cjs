const fs=require('node:fs');const assert=require('node:assert/strict');
async function verify(src,workspace){
 const start=src.indexOf("  async function routeExistingCompletionInvoice(r)"),end=src.indexOf("  async function openInstallation(r)",start);
 if(start<0||end<0)return {pass:0,total:9};
 const fn=src.slice(start,end);
 const id="0eee3f86-db09-471f-a1b9-b7541955b8ab";
 let pass=0;
 for(const name of ["legacy","review","blocked","complete","error","bad_id","denied","actor_changed","offline"]){
  let nav=[],handoffs=[],reloads=0,actor="a",err=false,result;
  const data={route:name==="bad_id"||name==="denied"||name==="actor_changed"?"review":name,issueId:name==="bad_id"?"bad":id,revision:6};
  const window={CustomerAuth:{getState:()=>({profile:{id:actor}})},PetatoeReadBatch:{captureOwner:()=>1,assertOwner:()=>{}},customerSupabase:{rpc:async(n,p)=>{if(n!=="daftra_completion_issue_route"||p.p_request!=="req"||p.p_visit!=="visit")throw Error("wrong scope");if(name==="actor_changed")actor="b";return {data,error:name==="error"?{}:null}}},DaftraInvoiceWorkspace:{beginHandoff:x=>{handoffs.push(x);return name!=="denied"}},KYUMNavigation:{open:(...x)=>nav.push(x)}};
  const f=new Function("window","navigator","$","lang","load","status",fn+";return routeExistingCompletionInvoice;")(window,{onLine:name!=="offline"},()=>({close(){},classList:{contains:()=>false}}),()=>"ar",async()=>{reloads++},()=>{});
  try{result=await f({id:"req",visitId:"visit"})}catch{err=true}
  const ok=name==="legacy"?result===false&&!err&&nav.length===0:name==="review"?result===true&&!err&&nav.length===1&&nav[0][0]==="daftraIssueInvoice"&&handoffs[0].issue===false&&handoffs[0].reviewSaved===true:name==="complete"?result===true&&!err&&reloads===1&&nav.length===0:err&&nav.length===0;
  if(ok)pass++;
 }
 if(!workspace.includes('autoRecoverySeen.add(x.actor+":"+x.issueId)')||!workspace.includes('if(x.reviewSaved===true)')||!workspace.includes('openReview(r,null);schedulePoll(0);'))return {pass:0,total:9};
 return {pass,total:9};
}
verify(fs.readFileSync('assets/js/installation-completion.js','utf8'),fs.readFileSync('assets/js/daftra-invoice-workspace.js','utf8')).then(r=>{assert.equal(r.pass,r.total);console.log('COMPLETION_ROUTE_PASS '+r.pass+'/'+r.total)}).catch(e=>{console.error(e);process.exitCode=1});
