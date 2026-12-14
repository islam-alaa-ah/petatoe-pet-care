import fs from 'node:fs';import vm from 'node:vm';import {fileURLToPath} from 'node:url';
export const root=fileURLToPath(new URL('../',import.meta.url));
export const keys=JSON.parse(fs.readFileSync(new URL('../docs/SVTRIP01/translation-keys.json',import.meta.url),'utf8'));
export const id=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
export function dataset(count=4){
 const trip={id:id(1),trip_serial:'SV-2026-000025',trip_date:'2026-10-29',start_time:'23:00:00',duration_hours:8,people_count:6,trip_type_id:id(2),customer_id:id(3),customer_number:'+966501234567',customer_name:'عميل تجريبي - Sample Customer',total_value:1500,trip_expenses:count*.01,net_profit:1500-count*.01,notes:'ملاحظات تجريبية\nSample trip notes',status:'closed',updated_at:'2026-12-14T12:00:00Z'};
 const catalog=Array.from({length:Math.min(count,80)},(_,i)=>({id:id(100+i),name_ar:'مصروف '+(i+1),name_en:'Expense '+(i+1)}));
 const expenses=Array.from({length:count},(_,i)=>({id:id(1000+i),trip_id:id(1),expense_scope:'trip',expense_catalog_id:catalog[i%catalog.length].id,amount:.01,notes:'مصروف مسجل '+(i+1)+' - Recorded expense',expense_date:'2026-10-29'}));
 return {sea_vibe_trip_financials:[trip],sea_vibe_expenses:expenses,sea_vibe_expense_catalog:catalog,sea_vibe_trip_types:[{id:id(2),name_ar:'رحلة صيد',name_en:'Fishing trip'}]};
}
export function fixture({count=4,cap=500,language='ar'}={}){
 const data=dataset(count),calls=[],handlers=new Map(),messages=[];
 const state={user:'fixture-user',view:true,language,online:true,viewPermission:true,exportPermission:true,failTable:'',beforeRequest:null};
 const status={textContent:'',className:''},window={};
 Object.assign(window,{CustomerAuth:{getState:()=>({user:state.user?{id:state.user}:null})},CustomerPermissions:{canAction:(_,action)=>action==='export'?state.exportPermission:state.viewPermission},
  PetatoeLocalization:{effectiveLanguage:()=>state.language,t:(key,vars={})=>{const row=keys.find(r=>r[0]===key);return Object.entries(vars).reduce((v,[k,s])=>v.replaceAll('{'+k+'}',s),row?.[state.language==='en'?3:2]||key);}},
  addEventListener:(key,fn)=>{if(!handlers.has(key))handlers.set(key,[]);handlers.get(key).push(fn);},downloadDailyPerformancePdfFile:file=>messages.push(file)});
 function query(table){
  const filters=[],orders=[];let range=null,single=false;
  const q={select(){return q},eq(k,v){filters.push([k,v]);return q},in(k,v){filters.push([k,v]);return q},order(k){orders.push(k);return q},range(a,b){range=[a,b];return q},maybeSingle(){single=true;return q},
   async then(resolve,reject){try{
    calls.push({table,filters:structuredClone(filters),orders:[...orders],range});await state.beforeRequest?.(calls.at(-1),calls.length);
    if(table===state.failTable)return resolve({data:null,error:{code:'42501',message:'Denied'}});
    let rows=structuredClone(data[table]||[]).filter(r=>filters.every(([k,v])=>Array.isArray(v)?v.includes(r[k]):r[k]===v));
    rows.sort((a,b)=>{for(const key of orders){const c=String(a[key]).localeCompare(String(b[key]));if(c)return c;}return 0;});
    if(range)rows=rows.slice(range[0],Math.min(range[1]+1,range[0]+cap));return resolve({data:single?rows[0]||null:rows,error:null});
   }catch(e){return reject?.(e);}}};return q;
 }
 window.customerSupabase={from:query};
 const document={getElementById:key=>key==='seaVibeTripsView'?{classList:{contains:()=>!state.view}}:status,addEventListener(){}};
 const context=vm.createContext({window,document,navigator:{get onLine(){return state.online}},Intl,Date,File,console});
 vm.runInContext(fs.readFileSync(new URL('../assets/js/read-batches.js',import.meta.url),'utf8'),context);
 const code=fs.readFileSync(new URL('../assets/js/sea-vibe-trip-summary.js',import.meta.url),'utf8').replace('  window.SeaVibeTripSummary=','  window.__test={load,cents,validTrip,guard};\n  window.SeaVibeTripSummary=');vm.runInContext(code,context);
 return {state,data,calls,messages,status,api:window.SeaVibeTripSummary,test:window.__test,owner:()=>({owner:window.PetatoeReadBatch.captureOwner(),revision:0}),event:name=>(handlers.get(name)||[]).forEach(fn=>fn())};
}
