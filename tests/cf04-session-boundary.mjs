import {readFileSync} from 'node:fs';
const read=p=>readFileSync(new URL('../'+p,import.meta.url),'utf8');
const test=async function test(authSource,storeSource){
 let n=0;const eq=(a,b,why)=>{if(a!==b)throw Error(why+": "+a+" != "+b);n++};
 const user={id:"u",email:"u@example.test"},session={user,access_token:"synthetic"};
 const profile={id:"u",is_active:true,role:"viewer",full_name:"Test"};
 async function scenario({offline=false,profileResult={data:profile},sessionResult={data:{session}},cached=profile,configured=true}={}){
  const data=new Map(),localStorage={get length(){return data.size},key:i=>[...data.keys()][i]??null,getItem:k=>data.get(k)??null,setItem:(k,v)=>data.set(k,String(v)),removeItem:k=>data.delete(k)};
  const navigator={onLine:!offline},listeners={},docEvents={},auth={getSession:async()=>sessionResult,signOut:async()=>{},onAuthStateChange:f=>{listeners.auth=f}};
  const node=()=>({classList:{add(){},remove(){}},addEventListener(){},textContent:""}),nodes=new Map();
  const document={getElementById:k=>{if(!nodes.has(k))nodes.set(k,node());return nodes.get(k)},querySelector:()=>null,addEventListener:(e,f)=>{docEvents[e]=f}};
  let resets=0;const window={customerSupabaseStatus:{configured},customerSupabase:{auth,from:()=>({select:()=>({eq:()=>({single:async()=>profileResult})})})},PetatoeLocalization:{t:k=>k},CustomerPermissions:{apply(){},reset(){resets++},loadCurrentPermissions:async()=>{}},addEventListener:(e,f)=>{listeners[e]=f},dispatchEvent(){}};
  new Function("window","localStorage",storeSource)(window,localStorage);
  localStorage.setItem("kyum-customer-management-auth",JSON.stringify(session));
  window.KYUMOfflineSessionStore.saveProfile(cached,user);
  window.KYUMOfflineSessionStore.savePermissions("u",[{x:1}]);window.KYUMOfflineSessionStore.saveScope("u","new-domain",{x:1});localStorage.setItem("unrelated-queue","preserve");
  new Function("window","localStorage","navigator","document","CustomEvent",authSource)(window,localStorage,navigator,document,function(){});
  docEvents.DOMContentLoaded();for(let i=0;i<100&&!window.CustomerAuth.getState().initialized;i++)await Promise.resolve();
  if(!window.CustomerAuth.getState().initialized)throw Error("init not settled");
  return {window,localStorage,navigator,listeners,state:()=>window.CustomerAuth.getState(),setProfile:x=>profileResult=x,setSession:x=>sessionResult=x,resets:()=>resets};
 }
 const cache=x=>x.window.KYUMOfflineSessionStore.loadProfile("u");
 let r=await scenario();eq(r.state().profile.id,"u","online accepted");eq(r.state().offline,false,"online state");
 r=await scenario({profileResult:{data:{...profile,is_active:false}}});eq(r.state().profile,null,"inactive denied");eq(cache(r),null,"inactive cache purged");eq(r.localStorage.getItem("kyum-customer-management-auth"),null,"inactive token removed locally");
 r=await scenario({profileResult:{error:{code:"PGRST116",message:"No row"},status:406}});eq(r.state().profile,null,"missing profile denied");eq(cache(r),null,"missing cache removed");
 r=await scenario({profileResult:{error:{message:"Forbidden"},status:403}});eq(r.state().profile,null,"403 denied");eq(cache(r),null,"403 cache removed");
 r=await scenario({profileResult:{error:{message:"unknown server error"},status:500}});eq(r.state().profile,null,"unknown failure never falls back");
 r=await scenario({profileResult:{error:{message:"Failed to fetch"},status:0}});eq(r.state().offline,true,"real network failure offline");eq(r.state().profile.id,"u","offline identity");
 r=await scenario({sessionResult:{data:{session:null}}});eq(r.state().profile,null,"no online session denied");eq(cache(r),null,"no session purges cache");
 r=await scenario({sessionResult:{error:{name:"AuthSessionMissingError",message:"missing"}}});eq(r.state().profile,null,"missing auth denied");eq(cache(r),null,"missing auth purges");
 r=await scenario({configured:false});eq(r.state().profile,null,"online config failure denied");
 r=await scenario({offline:true});eq(r.state().offline,true,"offline boot retained");r.navigator.onLine=true;await r.listeners.online();eq(r.state().offline,false,"reconnect revalidates");eq(r.state().profile.id,"u","reconnect valid");
 r=await scenario({offline:true});r.setProfile({data:{...profile,is_active:false}});r.navigator.onLine=true;await r.listeners.online();eq(r.state().profile,null,"reconnect rejects disabled");eq(cache(r),null,"reconnect purge");
 r=await scenario({offline:true});r.setProfile({error:{message:"Failed to fetch"},status:0});r.navigator.onLine=true;await r.listeners.online();eq(r.state().offline,true,"reconnect transport retains offline");
 r=await scenario();await r.listeners.auth("SIGNED_OUT",null);eq(r.state().profile,null,"remote signout clears state");eq(cache(r),null,"remote signout clears cache");eq(r.window.KYUMOfflineSessionStore.loadScope("u","new-domain"),null,"all scoped cache keys removed");eq(r.localStorage.getItem("unrelated-queue"),"preserve","queue untouched");eq(r.window.KYUMOfflineSessionStore.currentUserId(),null,"last user cleared");
 r=await scenario({offline:true,cached:{...profile,is_active:false}});eq(r.state().profile,null,"offline inactive rejected");
 return n;
};
console.log('CF04_SESSION_PASS '+await test(read('assets/js/auth-session.js'),read('assets/js/offline-session-store.js')));
