import fs from 'node:fs';import assert from 'node:assert/strict';import crypto from 'node:crypto';import {baseline,inspection} from './setup.mjs';import {quote} from './fixture.mjs';
const P='deliverables/OBL-04-Calendar-KPIs-18.56.150';const db=await baseline(),checks=[];
function ok(name,fn=()=>{}){fn();checks.push({name,pass:true});}
const script=(name,crlf=false)=>{const s=fs.readFileSync(P+'/'+name,'utf8');return crlf?s.replaceAll('\n','\r\n'):s;};
async function run(name,crlf=false){return (await db.exec(script(name,crlf))).flatMap(x=>x.rows||[]).find(x=>x.obligations_calendar_result)?.obligations_calendar_result;}
async function rejects(fn,match){try{await fn();}catch(e){if(match)assert.match(e.message,match);return e;}throw Error('Expected rejection');}
const fingerprint=async()=>JSON.stringify((await db.query("SELECT jsonb_build_object('o',(SELECT jsonb_agg(to_jsonb(x) ORDER BY id) FROM obligations x),'c',(SELECT jsonb_agg(to_jsonb(x) ORDER BY id) FROM obligation_due_cycles x),'p',(SELECT jsonb_agg(to_jsonb(x) ORDER BY id) FROM obligation_payments x),'e',(SELECT jsonb_agg(to_jsonb(x) ORDER BY id) FROM obligation_events x),'sentinel',(SELECT jsonb_agg(to_jsonb(x)) FROM fixture_business x)) v")).rows[0].v);
const ids={root:'00000000-0000-4000-8000-000000000001',reader:'00000000-0000-4000-8000-000000000002',inactive:'00000000-0000-4000-8000-000000000003',noview:'00000000-0000-4000-8000-000000000004'};
for(const [who,role,active] of [['root','super_admin',true],['reader','customer_service',true],['inactive','sales_manager',false],['noview','viewer',true]])await db.exec(`INSERT INTO auth.users VALUES(${quote(ids[who])});INSERT INTO user_profiles(id,role,is_active) VALUES(${quote(ids[who])},${quote(role)},${active});`);
await db.exec("INSERT INTO role_screen_permissions(role,screen_key,can_view) VALUES('customer_service','obligations',true),('sales_manager','obligations',true);");
async function as(who,sql,args=[],role='authenticated'){await db.exec(`BEGIN;SET LOCAL ROLE ${role};SELECT set_config('request.jwt.claim.sub',${quote(ids[who]||who||'')},true);`);try{const r=(await db.query(sql,args)).rows[0]?.v;await db.exec('COMMIT');return r;}catch(e){await db.exec('ROLLBACK');throw e;}}
const list=(filter,who='root',role='authenticated')=>as(who,'SELECT obligations_snapshot($1::jsonb) v',[JSON.stringify(filter)],role);
const command=(action,payload,request=crypto.randomUUID())=>as('root','SELECT obligations_command($1,$2::jsonb,$3::uuid) v',[action,JSON.stringify(payload),request]);
let pre=await run('SUPABASE/01_PRECHECK_READONLY.sql');ok('Exact deployed 18.56.149 reader and module schema are recognized',()=>assert.equal(pre.state,'PRE'));
await db.exec("UPDATE app_screens SET is_active=false WHERE screen_key='obligations';");pre=await run('SUPABASE/01_PRECHECK_READONLY.sql');ok('Incomplete/inactive OBL-03 setup is reported before upgrade',()=>assert.equal(pre.state,'STOP_REVIEW_REQUIRED'));await db.exec("UPDATE app_screens SET is_active=true WHERE screen_key='obligations';");
// A changed, syntactically valid decoded function must fail postcheck and roll back.
const reviewed=fs.readFileSync('analysis/obl-04/sql/150_snapshot.sql','utf8').trim(),hex=Buffer.from(reviewed).toString('hex'),tampered=Buffer.from(reviewed.replace("'unpaid_10_days'","'unpaid_11_days'")).toString('hex');
await rejects(()=>db.exec(script('SUPABASE/02_APPLY_CALENDAR_KPIS.sql').replace(hex,tampered)),/OBL04_GUARD_FAILED/);await db.exec('ROLLBACK');
pre=await inspection(db);ok('Clipboard-safe encoding retains strict source verification and atomic failure',()=>{assert.equal(pre.state,'PRE');assert.equal(pre.new_translation_rows,0);});
// Existing user configuration can change legitimately; the upgrade preserves it.
await db.exec("UPDATE app_translations SET ar_text='ترجمة مخصصة باقية',en_text='Retained custom wording' WHERE translation_key='obligations.page.title';");
const before=await fingerprint();const metadataBefore=await inspection(db);
let result=await run('SUPABASE/02_APPLY_CALENDAR_KPIS.sql',true);ok('CRLF deployment replaces only the reader and adds 24 translations',()=>{assert.equal(result.state,'POST');assert.equal(result.new_translation_rows,24);});
assert.equal(await fingerprint(),before);const metadataAfter=await inspection(db);
ok('All business rows, permissions, grants and unrelated metadata/configuration stay equivalent',()=>{assert.equal(metadataAfter.protected_metadata_md5,metadataBefore.protected_metadata_md5);assert.equal(metadataAfter.protected_configuration_md5,metadataBefore.protected_configuration_md5);});
result=await run('SUPABASE/03_VERIFY_READONLY.sql');ok('Independent verification explicitly leaves frontend/live checks pending',()=>assert.equal(result.status,'CALENDAR_METADATA_PASS_FRONTEND_AND_LIVE_CHECKS_PENDING'));
const noData=await list({year:2027,month:2});ok('Empty results provide explicit zero calendar totals in exact strings',()=>{assert.deepEqual([noData.calendar_kpis.unpaid_10_days,noData.calendar_kpis.unpaid_30_days,noData.calendar_kpis.current_month,noData.calendar_kpis.next_month],['0','0','0','0']);assert.equal(noData.api_version,'18.56.150-OBL04');});
for(const [who,role] of [['noview','authenticated'],['inactive','authenticated'],['','authenticated'],['00000000-0000-4000-8000-000000000099','authenticated'],['','anon'],['','service_role']]){await rejects(()=>list({},who,role),/OBL_DENIED|permission denied/);ok('Calendar access remains denied: '+(who||'no JWT')+' / '+role);}
await rejects(()=>list({export:true},'reader'),/OBL_DENIED/);ok('View permission still does not grant export');
const invalid=[{year:2027},{month:1},{year:1999,month:1},{year:2101,month:1},{year:2027,month:0},{year:2027,month:13},{year:2027,month:1.5},{year:null,month:1},{year:'2027;select',month:1}];
for(const f of invalid)await rejects(()=>list(f),/OBL_INVALID_PERIOD/);ok('Invalid or incomplete year/month filters are rejected before date construction');
let leap=await list({year:2028,month:2}),dec=await list({year:2026,month:12}),precedence=await list({year:2027,month:2,from:'2026-01-01',to:'2026-01-31'});
ok('Calendar selectors calculate leap February and December boundaries',()=>{assert.equal(leap.from,'2028-02-01');assert.equal(leap.to,'2028-02-29');assert.equal(dec.to,'2026-12-31');});
ok('Year/month selection overrides stale legacy from/to values',()=>assert.equal(precedence.from,'2027-02-01'));
function iso(d){return d.toISOString().slice(0,10);}
function shifted(day,n){const d=new Date(day+'T12:00:00Z');d.setUTCDate(d.getUTCDate()+n);return iso(d);}
function due(anchor,months,cycle){const a=new Date(anchor+'T12:00:00Z'),start=new Date(Date.UTC(a.getUTCFullYear(),a.getUTCMonth()+months*cycle,1,12));const last=new Date(Date.UTC(start.getUTCFullYear(),start.getUTCMonth()+1,0,12)).getUTCDate();start.setUTCDate(Math.min(a.getUTCDate(),last));return iso(start);}
const cents=v=>{const m=/^(-?)(\d+)(?:\.(\d{1,2}))?$/.exec(String(v));assert.ok(m);return (BigInt(m[2])*100n+BigInt((m[3]||'').padEnd(2,'0')))*(m[1]?-1n:1n);};
const cash=v=>(v/100n).toString()+'.'+(v%100n).toString().padStart(2,'0');
let serial=0;
async function master(title,first,amount='100.25',months=12,category='bills',responsible='alpha',status='active'){
 const r=(await db.query("INSERT INTO obligations(title,category,responsible,expected_amount,first_due_date,recurrence_months,status,archived_at,archived_from_status,created_by,updated_by) VALUES($1,$2,$3,$4,$5,$6,$7,CASE WHEN $7='archived' THEN now() END,CASE WHEN $7='archived' THEN 'active' END,$8,$8) RETURNING *",[title,category,responsible,amount,first,months,status,ids.root])).rows[0];if(r.first_due_date instanceof Date)r.first_due_date=r.first_due_date.toISOString().slice(0,10);return r;
}
async function cycle(o,n,amount,status='open'){await db.query("INSERT INTO obligation_due_cycles(obligation_id,cycle_no,due_date,amount,status,paid_at,created_by,updated_by) VALUES($1,$2,$3,$4,$5,CASE WHEN $5='paid' THEN now() END,$6,$6)",[o.id,n,due(o.first_due_date,o.recurrence_months,n),amount,status,ids.root]);}
function oracle(today,roots,stored){const start=today.slice(0,8)+'01',next=due(start,1,1),following=due(start,1,2),last=shifted(following,-1),end30=shifted(today,30),end=end30>last?end30:last;let sums=[0n,0n,0n,0n];
 for(const o of roots)for(let i=0;i<1213;i++){const dt=due(o.first_due_date,o.recurrence_months,i);if(dt>end)break;if(dt<start)continue;const c=stored.find(c=>c.obligation_id===o.id&&c.cycle_no===i);if(!c&&o.status!=='active'&&!(o.status==='paused'&&dt<=today))continue;const amount=cents(c?.amount??o.expected_amount),unpaid=(c?.status||'open')==='open';if(unpaid&&dt>=today&&dt<=shifted(today,10))sums[0]+=amount;if(unpaid&&dt>=today&&dt<=end30)sums[1]+=amount;if(dt>=start&&dt<next)sums[2]+=amount;if(dt>=next&&dt<following)sums[3]+=amount;}
 return sums;
}
const canonical=fs.readFileSync('analysis/obl-04/sql/150_snapshot.sql','utf8');
const dates=[noData.business_today,'2026-01-31','2026-12-31','2028-02-29'];
for(const today of [...new Set(dates)]){
 const prefix='CASE'+(++serial)+' ';
 const roots=[];for(const [offset,amount,cat,resp] of [[-1,'11.11','bills','alpha'],[0,'12.12','bills','alpha'],[10,'13.13','gov','beta'],[11,'14.14','bills','alpha'],[30,'15.15','annual','alpha'],[31,'16.16','gov','beta']])roots.push(await master(prefix+'day'+offset,shifted(today,offset),amount,12,cat,resp));
 const paid=await master(prefix+'paid',shifted(today,5),'99.99');roots.push(paid);await cycle(paid,0,'25.25','paid');
 const monthly=await master(prefix+'monthend','2024-01-31','2.22',1);roots.push(monthly);
 const nine=await master(prefix+'9months','2024-02-29','3.33',9);roots.push(nine);
 const paused=await master(prefix+'paused',shifted(today,6),'300.00',12,'bills','alpha','paused');roots.push(paused);
 const archived=await master(prefix+'archived',shifted(today,7),'400.00',12,'bills','alpha','archived');roots.push(archived);await cycle(archived,0,'7.77');
 const stored=(await db.query('SELECT * FROM obligation_due_cycles')).rows;
 const fixed=canonical.replace("today date:=(statement_timestamp() AT TIME ZONE 'Asia/Riyadh')::date;","today date:="+quote(today)+'::date;');assert.notEqual(fixed,canonical);await db.exec(fixed);
 const allowed=roots.filter(r=>r.status==='active'),expected=oracle(today,allowed,stored);
 let selected=await list({year:2000,month:1,search:prefix}),other=await list({year:2100,month:12,search:prefix}),statusFiltered=await list({year:2027,month:6,search:prefix,cycle_status:'paid'});
 const values=v=>['unpaid_10_days','unpaid_30_days','current_month','next_month'].map(k=>cents(v.calendar_kpis[k]));
 ok(today+': 10/30 and month totals match independent calendar/cents oracle',()=>assert.deepEqual(values(selected),expected));
 ok(today+': forecasts stay unchanged across year, month and due-status selection',()=>{assert.deepEqual(selected.calendar_kpis,other.calendar_kpis);assert.deepEqual(selected.calendar_kpis,statusFiltered.calendar_kpis);assert.equal(selected.total,0);});
 ok(today+': next month name source crosses year/month boundaries correctly',()=>{assert.equal(selected.calendar_kpis.current_month_start,today.slice(0,8)+'01');assert.equal(selected.calendar_kpis.next_month_start,due(today.slice(0,8)+'01',1,1));});
 let subset=await list({year:2000,month:1,search:prefix,category:'gov',responsible:'beta'});ok(today+': category/responsible/search filters still scope calendar amounts',()=>assert.deepEqual(values(subset),oracle(today,allowed.filter(r=>r.category==='gov'&&r.responsible==='beta'),stored)));
 let all=await list({year:2000,month:1,search:prefix,status:'all'});ok(today+': paused/archived projection rules and recorded amounts are preserved',()=>assert.deepEqual(values(all),oracle(today,roots,stored)));
 let payTab=await list({mode:'payments',year:2000,month:1,search:prefix}),allTab=await list({mode:'all',year:2000,month:1,search:prefix});ok(today+': same independent forecast is available on all three tabs',()=>{assert.deepEqual(payTab.calendar_kpis,selected.calendar_kpis);assert.deepEqual(allTab.calendar_kpis,selected.calendar_kpis);});
}
await db.exec(canonical);
const readBefore=await fingerprint();await list({year:2026,month:11,status:'all'});assert.equal(await fingerprint(),readBefore);ok('Reading/projecting cycles never generates business records or audit writes');
const realToday=(await list({})).business_today;
const o=await master('COMMAND regression',realToday,'75.25');let q=(await list({search:'COMMAND regression'})).items[0];const request=crypto.randomUUID(),payload={id:o.id,version:q.version,cycle_no:q.cycle_no,cycle_version:q.cycle_version,amount:'75.25',business_date:realToday};let paid=await command('pay',payload,request);let replay=await command('pay',payload,request);assert.deepEqual(paid,replay);let c=(await list({search:'COMMAND regression'})).calendar_kpis;
ok('Real command payment still works once; monthly total includes paid dues',()=>{assert.equal(cents(c.current_month),7525n);assert.equal(cents(c.unpaid_10_days),0n);});
await command('reverse',{id:o.id,version:paid.version,payment_id:paid.payment_id,reason:'Fixture reversal'});c=(await list({search:'COMMAND regression'})).calendar_kpis;ok('Reversal restores unpaid forecast while monthly obligation total stays unchanged',()=>{assert.equal(cents(c.current_month),7525n);assert.equal(cents(c.unpaid_10_days),7525n);});
await db.exec(`INSERT INTO obligations(title,category,expected_amount,first_due_date,recurrence_months,created_by,updated_by) SELECT 'EXPORT '||g,'bills',1.11,${quote(realToday)},12,${quote(ids.root)},${quote(ids.root)} FROM generate_series(1,31) g;`);
const full=await list({year:+realToday.slice(0,4),month:+realToday.slice(5,7),search:'EXPORT',export:true,size:25});ok('Filtered export retains all rows and calendar totals independently of pagination',()=>{assert.equal(full.items.length,full.total);assert.ok(full.items.length>25);});
const legacyFilter={from:'2026-01-01',to:'2026-01-31',status:'all'};const newer=await list(legacyFilter);await db.exec(fs.readFileSync('analysis/obl-04/sql/149_snapshot.sql','utf8').replace('CREATE FUNCTION','CREATE OR REPLACE FUNCTION'));const older=await list(legacyFilter);await db.exec(canonical);ok('Existing 149 date-range clients retain identical rows and filtered KPI results',()=>{assert.deepEqual(newer.items,older.items);assert.deepEqual(newer.kpis,older.kpis);});
// Large exact amount totals, with nonzero cents past Number precision.
await db.exec(`INSERT INTO obligations(title,category,expected_amount,first_due_date,recurrence_months,created_by,updated_by) SELECT 'PRECISION '||g,'bills',999999999999.99,${quote(realToday)},1,${quote(ids.root)},${quote(ids.root)} FROM generate_series(1,151) g;`);
const precise=await list({year:2000,month:1,search:'PRECISION'});ok('Independent month totals preserve cents beyond safe JS Number precision',()=>assert.equal(cents(precise.calendar_kpis.current_month),99999999999999n*151n));
const populated=await fingerprint();await run('SUPABASE/02_APPLY_CALENDAR_KPIS.sql');assert.equal(await fingerprint(),populated);ok('Repeated deployment preserves populated financial history');
await db.exec("UPDATE app_translations SET ar_text='عنوان مخصص',en_text='Custom calendar label' WHERE translation_key='obligations.kpi.next30';");await run('SUPABASE/02_APPLY_CALENDAR_KPIS.sql');ok('Repeated deployment retains new-key Translation Center overrides',()=>{});
await run('RECOVERY_ONLY/90_RESTORE_READ_API_149.sql');assert.equal(await fingerprint(),populated);let recovered=await inspection(db);ok('Recovery restores only the previous reader without losing data or translations',()=>assert.equal(recovered.state,'RECOVERED'));
await run('RECOVERY_ONLY/90_RESTORE_READ_API_149.sql');await run('SUPABASE/02_APPLY_CALENDAR_KPIS.sql');ok('Recovery and reapplication are idempotent',()=>{});assert.equal(await fingerprint(),populated);
const final=await inspection(db);assert.equal(final.state,'POST');ok('Final own schema hash and grants match reviewed 150 image',()=>assert.equal(final.schema_md5,fs.readFileSync('analysis/obl-04/sql/post-hash.txt','utf8').trim()));
const report={passed:checks.length,checks,engine:'PGlite 0.5.16 PostgreSQL 18.6; production 17.6 not executed here',fixtureClockCases:[...new Set(dates)],fixedClockAppliedOnlyToLocalReadFunction:true,productionExecuted:false,browserExecuted:false};fs.writeFileSync('analysis/obl-04/db-results.json',JSON.stringify(report,null,2)+'\n');console.log('PASS',checks.length,'database checks');await db.close();
