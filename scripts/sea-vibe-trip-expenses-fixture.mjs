import fs from 'node:fs';import vm from 'node:vm';import {root,id,keys as summaryKeys} from './sea-vibe-trip-summary-fixture.mjs';
export const keys=[...summaryKeys,...JSON.parse(fs.readFileSync(new URL('../docs/SVTRIP02/translation-keys.json',import.meta.url),'utf8'))];
export const record=()=>({id:'',date:'2026-12-14',startTime:'08:00',durationHours:8,peopleCount:5,tripTypeId:id(2),customerId:id(3),customerNumber:'+966 50 000 0000',customerName:'Sample Customer',totalValue:1500,notes:'Sample trip'});
export const lines=()=>[{catalogId:id(10),amount:'115.25',paymentMethodId:id(20),notes:'Recorded manual expense'},{catalogId:id(11),amount:'30.00',paymentMethodId:'',notes:''}];
export const plain=value=>JSON.parse(JSON.stringify(value));
export function fixture({storage=new Map(),backend={trips:new Map(),expenses:new Map(),tripWrites:0,expenseWrites:0}}={}){
 const state={user:id(90),view:true,online:true,tripPermission:true,expensePermission:true,language:'ar',denyStorage:false,tripRefreshFailures:0,expenseRefreshFailures:0,tripHook:null,expenseHook:null};
 const calls=[],events=new Map(),docEvents=new Map(),elements=new Map();
 function element(name){if(!elements.has(name))elements.set(name,{id:name,value:'',innerHTML:'',textContent:'',disabled:false,hidden:false,dataset:{},setAttribute(k,v){this[k]=v;},classList:{contains:()=>name==='seaVibeTripNewView'?!state.view:false,toggle(){}},dispatchEvent(){},querySelector(){return {focus(){}}}});return elements.get(name);}
 const formIds=['seaVibeTripManualExpenses','seaVibeTripManualExpenseRows','seaVibeTripEntryFields','seaVibeTripAddExpenseBtn','seaVibeTripFormStatus','seaVibeTripNewView','seaVibeTripId','seaVibeTripType','seaVibeTripDate','seaVibeTripStartTime','seaVibeTripDuration','seaVibeTripPeople','seaVibeTripValue','seaVibeTripNotes','seaVibeTripCustomerId','seaVibeTripCustomerNumberSearch','seaVibeTripCustomerNameSearch','seaVibeTripSerialPreview'];formIds.forEach(element);
 const window={addEventListener:(key,fn)=>{if(!events.has(key))events.set(key,[]);events.get(key).push(fn);},CustomerAuth:{getState:()=>({user:state.user?{id:state.user}:null})},CustomerPermissions:{canAction:(screen)=>screen==='seaVibeExpenseNew'?state.expensePermission:state.tripPermission},
  PetatoeLocalization:{effectiveLanguage:()=>state.language,t:(key,vars={})=>Object.entries(vars).reduce((text,[k,v])=>text.replaceAll('{'+k+'}',v),keys.find(row=>row[0]===key)?.[state.language==='ar'?2:3]||(key==='seaVibe.trip.save'?'Save Trip':key))},
  SeaVibeService:{getSnapshot:()=>({trips:[{id:id(1),serial:'SV-2026-000026'}],expenseCatalog:[{id:id(10),nameAr:'مصروف أول',nameEn:'First expense',isActive:true,allowTrip:true},{id:id(11),nameAr:'مصروف ثان',nameEn:'Second expense',isActive:true,allowTrip:true},{id:id(12),nameAr:'مصروف نظامي',nameEn:'Automatic expense',isActive:true,isSystem:true,allowTrip:true}],paymentMethods:[{id:id(20),nameAr:'تحويل بنكي',nameEn:'Bank transfer',isActive:true}]}),
   async saveTrip(input,options){
    calls.push({kind:'trip',record:plain(input),options:plain(options)});await state.tripHook?.();
    if(!backend.trips.has(options.operationKey)){backend.trips.set(options.operationKey,{id:id(1),record:plain(input)});backend.tripWrites++;}
    else if(JSON.stringify(backend.trips.get(options.operationKey).record)!==JSON.stringify(input))throw Error('IDEMPOTENCY_PAYLOAD_CHANGED');
    if(state.tripRefreshFailures>0){state.tripRefreshFailures--;throw Error('Trip committed, refresh failed');}return backend.trips.get(options.operationKey).id;
   },
   async addExpenses(input,options){
    calls.push({kind:'expense',rows:plain(input),options:plain(options)});await state.expenseHook?.();
    if(!backend.expenses.has(options.operationKey)){backend.expenses.set(options.operationKey,plain(input));backend.expenseWrites++;}
    else if(JSON.stringify(backend.expenses.get(options.operationKey))!==JSON.stringify(input))throw Error('IDEMPOTENCY_PAYLOAD_CHANGED');
    if(state.expenseRefreshFailures>0){state.expenseRefreshFailures--;throw Error('Expenses committed, refresh failed');}return {movement_group_id:id(5)};
   }}
 };
 const document={getElementById:name=>elements.get(name)||null,querySelector:()=>element('submit'),addEventListener:(key,fn)=>{if(!docEvents.has(key))docEvents.set(key,[]);docEvents.get(key).push(fn);}};
 const localStorage={getItem:key=>storage.get(key)??null,setItem:(key,value)=>{if(state.denyStorage)throw Error('Storage denied');storage.set(key,value);},removeItem:key=>{if(state.denyStorage)throw Error('Storage denied');storage.delete(key);}};
 const context=vm.createContext({window,document,localStorage,navigator:{get onLine(){return state.online}},crypto:globalThis.crypto,Date,Math,Event,console});
 vm.runInContext(fs.readFileSync(new URL('../assets/js/read-batches.js',import.meta.url),'utf8'),context);
 const code=fs.readFileSync(new URL('../assets/js/sea-vibe-trip-expenses.js',import.meta.url),'utf8').replace('  window.SeaVibeTripExpenses=','  window.__test={seed(values){rows=values.map((row,i)=>({...row,key:"fixture-"+i}));render();},state:()=>({rows,pending,editing,busy}),validateLines};\n  window.SeaVibeTripExpenses=');vm.runInContext(code,context);
 return {state,storage,backend,calls,elements,api:window.SeaVibeTripExpenses,test:window.__test,event:(name,detail={})=>(events.get(name)||[]).forEach(fn=>fn({detail})),click:add=>(docEvents.get('click')||[]).forEach(fn=>fn({preventDefault(){},target:{closest:selector=>selector===(add?'#seaVibeTripAddExpenseBtn':'[data-sv-remove-trip-expense]')?(add?element('seaVibeTripAddExpenseBtn'):{dataset:{svRemoveTripExpense:window.__test.state().rows[0]?.key}}):null}}))};
}
