// SCHEDULE-03: static RPC query-modifier gate, grounded in shipped SQL contracts.
import fs from 'node:fs';import path from 'node:path';import {fileURLToPath} from 'node:url';import {createHash} from 'node:crypto';import {acorn} from './read-sync-fixture.mjs';
const root=fileURLToPath(new URL('../',import.meta.url));
export const manifest=JSON.parse(fs.readFileSync(path.join(root,'docs/SCHEDULE03/rpc-read-contracts.json'),'utf8'));
const method=(n,key)=>n?.type==='CallExpression'&&n.callee.type==='MemberExpression'&&n.callee.property.name===key;
const modifiers=new Set(['order','range','limit','select','eq','neq','gt','gte','lt','lte','in','or','filter','match','not','is','like','ilike','contains','containedBy']);
function walk(n,parents,fn){if(!n?.type)return;fn(n,parents);for(const v of Object.values(n))Array.isArray(v)?v.forEach(x=>walk(x,[...parents,n],fn)):v?.type&&walk(v,[...parents,n],fn);}
export function auditSource(source,filename='source.js',contracts=manifest.contracts){
 const errors=[],sites=[],ast=acorn.parse(source,{ecmaVersion:'latest',sourceType:filename.endsWith('.mjs')?'module':'script',locations:true});
 walk(ast,[],(node,parents)=>{
  if(!method(node,'rpc'))return;
  const name=node.arguments[0]?.type==='Literal'?node.arguments[0].value:null,contract=contracts[name],chain=[];
  let cursor=node;
  for(let i=parents.length-1;i>=1;i-=2){const member=parents[i],call=parents[i-1];if(member?.type!=='MemberExpression'||member.object!==cursor||call?.type!=='CallExpression'||call.callee!==member)break;chain.push({method:member.property.name,arg:call.arguments[0]?.value});cursor=call;}
  const queryMods=chain.filter(x=>modifiers.has(x.method));
  const batched=parents.some(n=>n.type==='CallExpression'&&n.callee.type==='MemberExpression'&&['all','byIds'].includes(n.callee.property.name)&&source.slice(n.callee.start,n.callee.end).includes('PetatoeReadBatch'));
  if(!queryMods.length&&!batched)return;
  const site={file:filename,line:node.loc.start.line,rpc:name||'(dynamic)',kind:contract?.kind||'unknown',methods:queryMods.map(x=>x.method),sharedPagination:batched};sites.push(site);
  if(!contract)errors.push({...site,reason:'A paged/filtered RPC requires a checked SQL result contract.'});
  else if(contract.kind!=='table')errors.push({...site,reason:'A scalar JSON document must not use SQL row modifiers or shared table pagination.'});
  else for(const call of queryMods.filter(x=>x.method==='order'))if(typeof call.arg!=='string'||!contract.columns.includes(call.arg))errors.push({...site,reason:'Order column is absent from the RETURNS TABLE contract.',column:call.arg??'(dynamic)'});
 });
 return {sites,errors};
}
export function auditProject(project=root){
 const errors=[],sites=[];
 for(const file of fs.readdirSync(path.join(project,'assets/js')).filter(n=>/\.m?js$/.test(n))){try{const result=auditSource(fs.readFileSync(path.join(project,'assets/js',file),'utf8'),'assets/js/'+file);sites.push(...result.sites);errors.push(...result.errors);}catch(error){errors.push({file,error:error.message});}}
 for(const [rpc,c]of Object.entries(manifest.contracts)){
  const p=path.join(project,c.source);
  if(!fs.existsSync(p)){errors.push({rpc,file:c.source,reason:'The SQL contract source is unavailable.'});continue;}
  const content=fs.readFileSync(p),hash=createHash('sha256').update(content).digest('hex');
  if(hash!==c.sourceSha256)errors.push({rpc,file:c.source,reason:'SQL source changed; review the RPC contract before accepting modifiers.'});
 }
 return {phase:'APPT-SCHEDULE-FIX-03',status:errors.length?'REVIEW_REQUIRED':'RPC_MODIFIER_CONTRACTS_PASS',checkedContracts:Object.keys(manifest.contracts).length,sites,errors,productionRequestsExecuted:false};
}
if(process.argv[1]&&path.resolve(process.argv[1])===fileURLToPath(import.meta.url)){const report=auditProject(process.argv[2]||root);if(process.env.SCHEDULE_RPC_AUDIT_REPORT)fs.writeFileSync(process.env.SCHEDULE_RPC_AUDIT_REPORT,JSON.stringify(report,null,2)+'\n');console.log(JSON.stringify(report,null,2));if(report.errors.length)process.exitCode=1;}
