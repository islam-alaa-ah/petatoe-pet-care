import test from 'node:test';import assert from 'node:assert/strict';import fs from 'node:fs';import path from 'node:path';import vm from 'node:vm';import {fixture,read,uuid,plain,flush} from './read-sync-fixture.mjs';import {auditSource,auditProject} from './rpc-contract-audit.mjs';
const old=file=>fs.readFileSync(process.env.SCHEDULE_TEST_BASELINE?path.join(process.env.SCHEDULE_TEST_BASELINE,file):new URL('../../baseline/'+file,import.meta.url),'utf8');
function seed(count=628,{masked=false}={}){
 const visible=n=>!masked||n%3===0;
 const feed=Array.from({length:count},(_,i)=>{const n=i+1;return {id:uuid('1',n),request_number:`R${n}`,customer_name:visible(n)?`Customer ${n}`:'',customer_phone:visible(n)?'fixture-phone':'',customer_masked:!visible(n),can_operate:visible(n),team_id:null,scheduled_date:'2026-12-02',scheduled_time:'09:00',total_services_amount:100,tax_amount:15,status:'مجدول',services:[{id:uuid('3',n),name:'Service',quantity:2,unit_price:50,line_total:100}]};});
 const requests=feed.map((r,i)=>({id:r.id,neighborhood_id:uuid('2',i+1),quotation_id:uuid('4',i+1),customer_order_number:'CO'+(i+1),notes:'Note '+(i+1),customer_map_url:'https://example.invalid/location',total_services_amount:100,tax_amount:15,discount_amount:5,final_amount:110,customer:{location_notes:'Location '+(i+1)}}));
 return {feed,tables:{installation_requests:requests,installation_neighborhoods:requests.map((r,i)=>({id:r.neighborhood_id,name:'Area '+(i+1)})),quotations:requests.map((r,i)=>({id:r.quotation_id,quotation_number:'Q'+(i+1)})),installation_execution_visits:[],installation_execution_visit_services:[]},rpcs:{get_installation_schedule_global:feed},visible:(table,row)=>table!=='installation_requests'||visible(Number(row.id.slice(-12)))};
}
function setup(options={}){const seeded=seed(options.count??628,options),h=fixture({...seeded,view:'installationSchedule',...options});const api=h.load('assets/js/installations-service.js',['scheduleList','fetchAndPersistAppointment']);return {...h,api,seeded};}
const context={key:'test-schedule',namespace:'user:A'};
test('release 156 reproduces the exact missing SQL id-column error in the screenshot',async()=>{
 const h=setup();const previous=h.load('assets/js/installations-service.js',['scheduleList','fetchAndPersistAppointment'],old('assets/js/installations-service.js'));
 await assert.rejects(previous.fetchAndPersistAppointment('schedule',context,()=>previous.scheduleList()),/column get_installation_schedule_global\.id does not exist/);assert.equal(h.writes.length,0);const rpc=h.calls.find(c=>c.table==='get_installation_schedule_global');assert.equal(rpc.orders[0].field,'id');assert.deepEqual(rpc.range,[0,499]);
});
test('the corrected scheduling RPC is requested once without SQL order/range/filter/select modifiers',async()=>{
 const h=setup(),rows=await h.api.fetchAndPersistAppointment('schedule',context,()=>h.api.scheduleList());assert.equal(rows.length,628);const calls=h.calls.filter(c=>c.table==='get_installation_schedule_global');assert.equal(calls.length,1);assert.equal(calls[0].range,null);assert.equal(calls[0].orders.length,0);assert.equal(calls[0].filters.length,0);assert.equal(h.writes.length,1);assert.equal(h.writes[0].data.length,628);assert.equal(h.window.InstallationsService.readVersion,'18.56.157-SCHEDULE03');
});
test('more than 1000 schedule rows retain the complete JSON document and bounded context lookups',async()=>{
 const h=setup({count:1501}),rows=await h.api.scheduleList();assert.equal(rows.length,1501);assert.equal(rows.at(-1).id,uuid('1',1501));assert.equal(rows.at(-1).quotationNumber,'Q1501');assert.equal(rows.at(-1).finalAmount,110);assert.equal(rows.at(-1).services[0].quantity,2);assert.equal(h.calls.filter(c=>c.table==='get_installation_schedule_global').length,1);assert.ok(h.calls.filter(c=>c.filters.some(f=>f.op==='in')).every(c=>c.filters.find(f=>f.op==='in').v.length<=75&&c.urlLength<4096));
});
test('JSON documents at 0, 500, 1000 and 6501 items are not treated as multiple SQL pages',async()=>{
 for(const count of [0,500,1000,6501]){const h=fixture({rpcs:{get_installation_schedule_global:Array.from({length:count},(_,i)=>({id:String(i)}))}});const result=await h.window.PetatoeReadBatch.jsonArray(()=>h.window.customerSupabase.rpc('get_installation_schedule_global'),{requiredKeys:['id']});assert.equal(result.data.length,count);assert.equal(h.calls.length,1);assert.equal(result.error,null);}
});
test('real empty JSON arrays remain valid while null, object, string and malformed rows fail closed',async()=>{
 for(const data of [null,{},'[]',[null],[{}],[{id:''}]]){const h=fixture({rpcs:{get_installation_schedule_global:data}});const result=await h.window.PetatoeReadBatch.jsonArray(()=>h.window.customerSupabase.rpc('get_installation_schedule_global'),{requiredKeys:['id']});assert.equal(result.data,null);assert.equal(result.error.code,'READ_RESPONSE_CONTRACT');assert.equal(result.error.status,422);}
 const h=setup({count:0});const rows=await h.api.fetchAndPersistAppointment('schedule',context,()=>h.api.scheduleList());assert.equal(rows.length,0);assert.equal(h.writes.length,1);
});
test('malformed scheduling responses cannot become a successful empty cache or sync result',async()=>{
 const h=setup({rpcs:{get_installation_schedule_global:{rows:[]}}});await assert.rejects(h.api.fetchAndPersistAppointment('schedule',context,()=>h.api.scheduleList()),e=>e.code==='READ_RESPONSE_CONTRACT'&&e.status===422);assert.equal(h.writes.length,0);assert.equal(h.successes.length,0);
});
test('masked customer rows remain masked and action flags are preserved for an allowed non-super-admin profile',async()=>{
 const h=setup({masked:true}),auth=h.window.CustomerAuth.getState;h.window.CustomerAuth.getState=()=>{const s=auth();s.profile.role='admin';return s;};const rows=await h.api.scheduleList();assert.equal(rows.length,628);const hidden=rows[0],allowed=rows[2];assert.equal(hidden.customerName,'');assert.equal(hidden.customerPhone,'');assert.equal(hidden.customerLocationNotes,'');assert.equal(hidden.requestNotes,'');assert.equal(hidden.canOperate,false);assert.equal(hidden.customerMasked,true);assert.equal(allowed.customerName,'Customer 3');assert.equal(allowed.customerLocationNotes,'Location 3');assert.equal(allowed.canOperate,true);
});
test('schedule-view denial stops before making any backend request',async()=>{
 const h=setup();h.window.CustomerPermissions.requireAction=()=>false;await assert.rejects(h.api.scheduleList(),/صلاحية/);assert.equal(h.calls.length,0);
});
test('backend SQL/auth error codes and HTTP status survive the scheduling read layer',async()=>{
 for(const [code,status]of [['42501',403],['42703',400],['PGRST301',401]]){const h=setup({fail:info=>info.table==='get_installation_schedule_global'?{message:'backend denied',code,status}:null});await assert.rejects(h.api.fetchAndPersistAppointment('schedule',context,()=>h.api.scheduleList()),e=>e.code===code&&e.status===status);assert.equal(h.writes.length,0);}
});
test('session changes while a JSON read is in flight cannot publish into another account',async()=>{
 let release;const gate=new Promise(r=>release=r);const h=setup({rpcs:{get_installation_schedule_global:async()=>{await gate;return seed(1).feed;}}});const request=h.api.fetchAndPersistAppointment('schedule',context,()=>h.api.scheduleList());await flush();h.setUser('B');release();await assert.rejects(request);assert.equal(h.writes.length,0);
});
test('leaving and returning to the same account still invalidates an earlier scalar JSON result',async()=>{
 const h=fixture({rpcs:{get_installation_schedule_global:[{id:'one'}]},onQuery:(_,api)=>{api.setUser('B');api.setUser('A');}});const response=await h.window.PetatoeReadBatch.jsonArray(()=>h.window.customerSupabase.rpc('get_installation_schedule_global'));assert.equal(response.data,null);assert.equal(response.error.code,'READ_SESSION_CHANGED');
});
test('one document failure leaves existing cached data untouched',async()=>{
 const h=setup();h.cache.set('user:A:test-schedule',{hit:true,data:[{id:'previous'}]});h.window.customerSupabase.rpc=()=>Promise.resolve({data:[{id:'partial'}],error:{code:'57014',message:'statement timeout'},status:500});await assert.rejects(h.api.fetchAndPersistAppointment('schedule',context,()=>h.api.scheduleList()),e=>e.code==='57014');assert.equal(h.writes.length,0);assert.equal(h.cache.get('user:A:test-schedule').data[0].id,'previous');
});
test('genuine RETURNS TABLE RPCs retain paging beyond 1000 rows and real column ordering',async()=>{
 const rows=Array.from({length:1501},(_,i)=>({id:String(1501-i).padStart(4,'0'),full_name:'Same'})),h=fixture({rpcs:{sea_vibe_commission_employee_options_r44r7:rows}});const result=await h.window.PetatoeReadBatch.all(()=>h.window.customerSupabase.rpc('sea_vibe_commission_employee_options_r44r7').order('full_name').order('id'));assert.equal(result.data.length,1501);assert.equal(result.data[0].id,'0001');assert.equal(result.data.at(-1).id,'1501');assert.ok(h.calls.length>3);
});
test('the RPC source gate rejects reintroducing JSON ordering, shared pagination, unknown contracts or invalid TABLE columns',()=>{
 for(const source of ["db.rpc('get_installation_schedule_global').order('id')","db.rpc('get_installation_schedule_global').range(0,499)","window.PetatoeReadBatch.all(()=>db.rpc('get_installation_schedule_global'))","db.rpc('unknown_rpc').range(0,499)","db.rpc('sea_vibe_commission_employee_options_r44r7').order('missing')"]){assert.ok(auditSource(source).errors.length,source);}
 assert.equal(auditSource("window.PetatoeReadBatch.jsonArray(()=>db.rpc('get_installation_schedule_global'))").errors.length,0);assert.equal(auditSource("db.rpc('sea_vibe_commission_employee_options_r44r7').order('id').range(0,499)").errors.length,0);
});
test('the SQL-grounded RPC modifier inventory passes across every current source module',()=>{const report=auditProject();assert.equal(report.status,'RPC_MODIFIER_CONTRACTS_PASS',JSON.stringify(report.errors));assert.equal(report.checkedContracts,6);assert.ok(report.sites.length>=9);});
test('live diagnostic refuses mixed release files before making any request',async()=>{
 const forbidden=()=>{throw Error('No reads allowed');};const result=await vm.runInNewContext(read('scripts/schedule-live-readonly.js'),{window:{PetatoeReadBatch:{version:'18.56.154-READSYNC01'},InstallationsService:{readVersion:'old',scheduleList:forbidden,refreshActiveContexts:forbidden}},console:{log(){}},document:{visibilityState:'visible'}});assert.equal(result.status,'RELEASE_FILES_NOT_MATCHED_REFRESH_APP_FIRST');
});
test('live diagnostic reports a fresh service read without queue operations or sensitive output',async()=>{
 let refreshed=0;const forbidden=()=>{throw Error('Unexpected direct request or financial operation');},service={readVersion:'18.56.157-SCHEDULE03',getReadStatus:()=>({source:'network',stale:false,metadata:{updatedAt:refreshed?Date.now():1,recordCount:628,privateField:'secret'}}),refreshActiveContexts:async()=>{refreshed++;},scheduleList:forbidden};
 const result=await vm.runInNewContext(read('scripts/schedule-live-readonly.js'),{window:{InstallationsService:service,PetatoeReadBatch:{version:'18.56.157-SCHEDULE03'},KYUMNavigation:{current:()=> 'installationSchedule'},CustomerAuth:{getState:()=>({user:{id:'secret-user'},profile:{id:'secret-user',is_active:true}})},KYUMOfflineQueue:{process:forbidden},KYUMSyncEngine:{triggerAll:forbidden},fetch:forbidden},document:{visibilityState:'visible'},console:{log(){}}});assert.equal(refreshed,1);assert.equal(result.status,'FRESH_SCHEDULE_READ_PASS_SCREEN_AND_SCOPE_REVIEW_PENDING');assert.equal(result.read.recordCount,628);assert.ok(!JSON.stringify(result).includes('secret'));
});
test('live diagnostic never calls a stale cached report a successful fresh read',async()=>{
 const service={readVersion:'18.56.157-SCHEDULE03',getReadStatus:()=>({source:'cache',stale:true,metadata:{updatedAt:1,recordCount:628}}),refreshActiveContexts:async()=>{}};
 const result=await vm.runInNewContext(read('scripts/schedule-live-readonly.js'),{window:{InstallationsService:service,PetatoeReadBatch:{version:'18.56.157-SCHEDULE03'},KYUMNavigation:{current:()=> 'installationSchedule'},CustomerAuth:{getState:()=>({user:{id:'A'},profile:{id:'A'}})}},document:{visibilityState:'visible'},console:{log(){}}});assert.equal(result.status,'FRESH_SCHEDULE_READ_NOT_PROVEN');
});
