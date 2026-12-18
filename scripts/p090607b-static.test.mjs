import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
const root=path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const read=f=>fs.readFileSync(path.join(root,f),'utf8');
const sql=read('sql/01_install.sql'), rehearsal=read('sql/00_rehearsal_rollback.sql'), ui=read('assets/js/installation-completion.js'), svc=read('assets/js/installations-service.js'), html=read('index.html');
const old=read('rollback/assets/js/installations-service.js');
let n=0;function test(name,fn){fn();n++;console.log('PASS static '+name);}
test('private handoff not granted',()=>{assert.match(sql,/REVOKE ALL ON FUNCTION public\.daftra_p09_prepare_issue_request_v2[^;]+FROM PUBLIC,anon,authenticated,service_role;/);assert.doesNotMatch(sql,/GRANT EXECUTE ON FUNCTION public\.daftra_p09_prepare_issue_request_v2/);});
test('no mode activation in release',()=>assert.doesNotMatch(sql,/UPDATE public\.daftra_integration_settings/));
test('review explicitly cannot dispatch',()=>assert.match(sql,/'handoffAllowed',false,'financialApproved',false,'dispatchAllowed',false,'writeAttempts',0/));
test('review is only new UI RPC',()=>{const a=[...svc.matchAll(/\.rpc\(['"]([^'"]+)/g)].map(x=>x[1]);const b=[...old.matchAll(/\.rpc\(['"]([^'"]+)/g)].map(x=>x[1]);assert.deepEqual(a.filter(x=>!b.includes(x)),['daftra_p09_review_issue_handoff']);});
test('rehearsal never attaches production triggers and rolls back',()=>{assert.doesNotMatch(rehearsal,/CREATE TRIGGER p090607b_queue_guard/);assert.match(rehearsal,/\nROLLBACK;\n/);assert.doesNotMatch(rehearsal,/\nCOMMIT;/);});
test('install checks 26 fixture assertions before guards and commit',()=>{assert.ok(sql.indexOf('FIXTURE_COUNT_MISMATCH')<sql.indexOf('CREATE TRIGGER p090607b_queue_guard'));assert.ok(sql.indexOf('CREATE TRIGGER p090607b_queue_guard')<sql.indexOf('\nCOMMIT;'));});
test('review wired to unique live region',()=>{assert.equal((html.match(/id="p09HandoffReviewStatus"/g)||[]).length,1);assert.match(ui,/addEventListener\('click',reviewP09Handoff\)/);});
test('rollback refuses nonempty queue',()=>assert.match(read('sql/03_rollback.sql'),/ROLLBACK_QUEUE_NOT_EMPTY/));
console.log(`STATIC TOTAL ${n}/${n}`);
