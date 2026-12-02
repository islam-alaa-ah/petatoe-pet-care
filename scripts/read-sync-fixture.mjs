// Local deterministic transport model. No real requests, accounts or storage.
import fs from 'node:fs';
import vm from 'node:vm';
import {createHash} from 'node:crypto';
const runtime={exports:{}};
new Function('exports','module',process.binding('natives')['internal/deps/acorn/acorn/dist/acorn'])(runtime.exports,runtime);
export const acorn=runtime.exports;
export const plain=value=>JSON.parse(JSON.stringify(value));
export const digest=value=>createHash('sha256').update(JSON.stringify(value)).digest('hex');
export const uuid=(group,n)=>`${group}0000000-0000-0000-0000-${String(n).padStart(12,'0')}`;
export const flush=async()=>{for(let n=0;n<10;n++)await new Promise(resolve=>setImmediate(resolve));};
const root=new URL('../',import.meta.url);
const checkedRpcContracts=JSON.parse(fs.readFileSync(new URL('docs/SCHEDULE03/rpc-read-contracts.json',root),'utf8')).contracts;
export const read=file=>{
 if(file.startsWith('../baseline/')&&process.env.PETATOE_TEST_BASELINE)return fs.readFileSync(new URL(file.slice('../baseline/'.length),'file://'+process.env.PETATOE_TEST_BASELINE.replace(/\/$/,'')+'/'),'utf8');
 return fs.readFileSync(new URL(file,root),'utf8');
};
export function inject(source,names){
 const ast=acorn.parse(source,{ecmaVersion:'latest'});
 const call=ast.body.find(n=>n.type==='ExpressionStatement'&&n.expression.type==='CallExpression').expression;
 const end=call.callee.body.end-1;
 return source.slice(0,end)+`;window.__readSyncTest={${names.join(',')}};`+source.slice(end);
}
export function fixture({tables={},rpcs={},rpcContracts={},uriLimit=8192,serverLimit=1000,visible=()=>true,fail=()=>null,onQuery=()=>{},cacheSeed=null,view='salesInvoices'}={}){
 const calls=[],cache=new Map(),writes=[],events=[],warnings=[],registered=new Map(),failures=[],successes=[],listeners=new Map();
 let user='A',active=0,maxActive=0;
 const dialogs={manualSalesInvoiceDialog:{open:false},salesInvoiceEditDialog:{open:false}};
 const valueOf=(row,key)=>key.split('.').reduce((v,k)=>v?.[k],row);
 function query(table,rpcArgs=null){
  const filters=[],orders=[];let columns='*',range=null,limit=null,singleton=false;
  const q={maybeSingle(){singleton=true;return q;},single(){singleton=true;return q;},select(s){columns=s.replace(/\s+/g,'');return q;},order(field,options={}){orders.push({field,...options});return q;},range(a,b){range=[a,b];return q;},limit(n){limit=n;return q;},
   eq(field,v){filters.push({field,op:'eq',v});return q;},neq(field,v){filters.push({field,op:'neq',v});return q;},
   in(field,v){filters.push({field,op:'in',v:[...v]});return q;},gte(field,v){filters.push({field,op:'gte',v});return q;},
   lte(field,v){filters.push({field,op:'lte',v});return q;},lt(field,v){filters.push({field,op:'lt',v});return q;},
   or(v){filters.push({op:'or',v});return q;},then(resolve,reject){return(async()=>{
    const url=new URL(`https://fixture.supabase.co/${rpcArgs?'rpc':'rest/v1'}/${table}`);url.searchParams.set('select',columns);
    for(const f of filters)url.searchParams.append(f.field||'or',f.op==='in'?`in.(${f.v.join(',')})`:`${f.op}.${f.v}`);
    if(orders.length)url.searchParams.set('order',orders.map(o=>`${o.field}.${o.ascending===false?'desc':'asc'}`).join(','));
    if(range){url.searchParams.set('offset',range[0]);url.searchParams.set('limit',range[1]-range[0]+1);}
    const info={table,columns,filters:plain(filters),orders:plain(orders),range:range&&[...range],rpcArgs,urlLength:url.href.length};calls.push(info);active++;maxActive=Math.max(maxActive,active);
    try{
     await Promise.resolve();onQuery(info,api);
     if(url.href.length>uriLimit)return {data:null,error:{message:'Bad Request',status:400},status:400};
     const error=fail(info,calls);if(error)return {data:null,error,status:error.status||503};
     if(rpcArgs){
      const contract=rpcContracts[table]||checkedRpcContracts[table],modified=Boolean(range||orders.length||filters.length||limit!==null||columns!=='*');
      if(modified&&!contract)throw Error('Fixture requires an explicit RPC result contract: '+table);
      const invalidOrder=contract&&orders.find(o=>!contract.columns.includes(o.field));
      if(invalidOrder)return {data:null,error:{code:'42703',message:`column ${table}.${invalidOrder.field} does not exist`},status:400};
      if(contract?.kind==='json-array'&&modified)throw Error('Fixture guard: SQL modifiers cannot paginate properties inside a scalar JSON document: '+table);
      const entry=rpcs[table];let result=typeof entry==='function'?await entry(rpcArgs):entry;
      if(Array.isArray(result)&&orders.length)result=[...result].sort((a,b)=>{for(const o of orders){const x=valueOf(a,o.field),y=valueOf(b,o.field);if(x===y)continue;if(x==null||y==null)return x==null?1:-1;return (x<y?-1:1)*(o.ascending===false?-1:1);}return 0;});
      if(Array.isArray(result)&&range)result=result.slice(range[0],Math.min(range[1]+1,range[0]+serverLimit));
      return {data:plain(contract?.kind==='json-array'?(result??null):(result??[])),error:null};
     }
     let rows=(tables[table]||[]).filter(row=>visible(table,row));
     for(const f of filters)rows=rows.filter(row=>{const v=valueOf(row,f.field);if(f.op==='or')return f.v.split(',').some(part=>{const field=part.split('.')[0];return row[field]!=null;});if(f.op==='in')return f.v.includes(v);if(v==null)return false;if(f.op==='eq')return v===f.v;if(f.op==='neq')return v!==f.v;if(f.op==='gte')return v>=f.v;if(f.op==='lte')return v<=f.v;return v<f.v;});
     if(orders.length)rows=[...rows].sort((a,b)=>{for(const o of orders){const x=valueOf(a,o.field),y=valueOf(b,o.field);if(x===y)continue;const asc=o.ascending!==false;if(x==null||y==null){const nf=o.nullsFirst??!asc;return x==null?(nf?-1:1):(nf?1:-1);}const n=x<y?-1:1;return asc?n:-n;}return 0;});
     if(range)rows=rows.slice(range[0],Math.min(range[1]+1,range[0]+serverLimit));else rows=rows.slice(0,limit??serverLimit);
     return {data:singleton?plain(rows[0]??null):plain(rows),error:null,status:200};
    }finally{active--;}
   })().then(resolve,reject);}};
  return q;
 }
 const window={
  CustomerAuth:{getState:()=>({user:user?{id:user}:null,profile:user?{id:user,role:'super_admin',is_active:true}:null})},
  KYUMOfflineSessionStore:{currentUserId:()=>user},
  customerSupabase:{from:table=>query(table),rpc:(name,args={})=>query(name,args),auth:{getUser:async()=>({data:{user:{id:user}}})}},
  KYUMNavigation:{current:()=>view},CustomerPermissions:{requireAction:()=>true,currentRole:()=> 'super_admin',canAction:()=>true,canScreen:()=>true},PermissionEngine:{can:()=>true,snapshot:()=>({rows:[]})},
  PetatoeLocalization:{t:key=>key==='users.error.sessionExpired'?'Session changed.':`[${key}]`},
  KYUMDataAccessScope:{resolve:async()=>({mode:'all',representativeIds:[]})},
  KYUMSmartCache:{hashValue:JSON.stringify,get:async(key,options)=>cache.get(`${options.namespace}:${key}`)||(cacheSeed?.(key,options))||null,
   set:async(key,data,options)=>{const metadata={updatedAt:Date.now(),recordCount:Array.isArray(data)?data.length:null};cache.set(`${options.namespace}:${key}`,{hit:true,stale:false,data:plain(data),metadata});writes.push({key,data:plain(data),options});return metadata;},remove:async(key,o)=>cache.delete(`${o.namespace}:${key}`)},
  KYUMSyncEngine:{register:(name,fn,options)=>registered.set(name,{fn,options}),reportFailure:(name,error)=>failures.push({name,error}),reportSuccess:name=>successes.push(name)},
  dispatchEvent:event=>{events.push(event);for(const fn of listeners.get(event.type)||[])fn(event);},addEventListener(type,fn){if(!listeners.has(type))listeners.set(type,new Set());listeners.get(type).add(fn);},removeEventListener(type,fn){listeners.get(type)?.delete(fn);}
 };
 const document={visibilityState:'visible',getElementById:id=>dialogs[id]||{classList:{contains:()=>false}},addEventListener(){}};
 const context={window,document,navigator:{onLine:true},console:{warn:(...v)=>warnings.push(v),log(){}},CustomEvent:class{constructor(type,init){this.type=type;this.detail=init?.detail;}},URL,setTimeout,clearTimeout};
 vm.createContext(context);vm.runInContext(read('assets/js/read-batches.js'),context);
 const api={window,document,context,calls,cache,writes,events,warnings,registered,failures,successes,tables,dialogs,setUser:id=>{user=id;for(const fn of listeners.get('customer-auth-ready')||[])fn({type:'customer-auth-ready'});},setView:v=>view=v,get maxActive(){return maxActive;},
  load(file,names=[],source=null){vm.runInContext(names.length?inject(source||read(file),names):source||read(file),context);return window.__readSyncTest;}};
 return api;
}
