import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const js=readFileSync(new URL('../assets/js/installation-settings-management.js',import.meta.url),'utf8');
const html=readFileSync(new URL('../index.html',import.meta.url),'utf8');
new Function(js);
assert.match(html,/data-installation-settings-panel="paymentMethods"/);
assert.match(html,/<option value="paymentMethods"/);
for(const key of ['Representative','Driver','Groomer','Active'])assert.match(html,new RegExp('type="checkbox" id="pm01'+key+'"'));
for(const id of [...html.matchAll(/id="(pm01[^"]+)"/g)].map(m=>m[1]))assert.equal(html.split('id="'+id+'"').length-1,1,id);
for(const k of ['show_representative','show_driver','show_groomer'])assert.ok(js.includes(k));
assert.match(js,/rpc\('appointment_payment_methods_v1',\{p_manage:true\}\)/);
assert.match(js,/rpc\('save_appointment_payment_method_v1',\{p_record:record\}\)/);
assert.match(js,/record\.revision=r\.revision/);
assert.match(js,/if\(seq!==pmState\.seq\|\|actor!==pmActor\(\)\)return/);
console.log('PM01 settings structural checks passed');

assert.match(js,/لم تُفعّل بعد في المواعيد والتحصيل والفوترة/);
assert.match(html,/لم تُفعّل بعد في المواعيد والتحصيل والفوترة/);
assert.match(js,/profile\?\.is_active===true/);
