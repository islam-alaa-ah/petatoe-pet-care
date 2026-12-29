import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const source=readFileSync(new URL('../assets/js/permission-engine.js',import.meta.url),'utf8');
const keys=['contractsDashboard','contractsNew','contractsList','contractsTemplates','contractsSessions','contractsReceipts','contractsRenewals','contractsSettlements','contractsReports','contractsSettings'];
const actions=['view','add','edit','delete','export'];
let count=0;
function check(a,b,label){assert.equal(a,b,label);count++}
function harness(role,permission){
 const window={CustomerPermissions:{permissionsLoaded:true,currentRole:()=>role,canScreen:(screen,action)=>role==='super_admin'||permission(screen,action)}};
 const document={readyState:'loading',addEventListener(){}};
 new Function('window','document',source)(window,document);
 return window.PermissionEngine;
}
const manager=harness('sales_manager',(k,a)=>keys.includes(k)||k==='installationSchedule'&&a==='view');
for(const key of keys)for(const action of actions)check(manager.can(key,action),key!=='contractsSessions'||action==='view','assigned manager '+key+'/'+action);
const chairman=harness('chairman',(k,a)=>keys.includes(k)&&a==='view'||k==='installationExecution'&&a==='view');
for(const key of keys)for(const action of actions)check(chairman.can(key,action),action==='view','read only '+key+'/'+action);
for(const role of ['viewer','sales_supervisor','sales_representative','customer_service']){
 const e=harness(role,()=>false);
 for(const key of keys)for(const action of actions)check(e.can(key,action),false,'unassigned '+role+'/'+key+'/'+action);
}
const single=harness('viewer',(k,a)=>k==='contractsReceipts'&&['view','add'].includes(a));
check(single.canView('contractsReceipts'),true,'explicit assignment');
check(single.canAdd('contractsReceipts'),true,'explicit add');
check(single.canEdit('contractsReceipts'),false,'edit denied');
check(single.canView('contractsList'),false,'no lateral screen access');
const writeOnly=harness('viewer',(k,a)=>k==='contractsReceipts'&&a==='add');
check(writeOnly.canAdd('contractsReceipts'),false,'view also required');
const noSchedule=harness('viewer',(k,a)=>k==='contractsSessions'&&a==='view');
check(noSchedule.canView('contractsSessions'),false,'calendar scope dependency');
const scopedCalendar=harness('viewer',(k,a)=>['contractsSessions','installationExecution'].includes(k)&&a==='view');
check(scopedCalendar.canView('contractsSessions'),true,'calendar via execution scope');
check(scopedCalendar.canEdit('contractsSessions'),false,'calendar stays read only');
const admin=harness('super_admin',()=>true);
for(const key of keys)for(const action of actions)check(admin.can(key,action),true,'admin unchanged '+key+'/'+action);
check(manager.canView('daftraExpenses'),false,'unrelated hard gate preserved');
check(manager.canView('installationSchedule'),true,'other assigned screen unchanged');
check(manager.canView('users'),false,'other unassigned screen unchanged');
console.log('P10 contract permission checks passed: '+count);
