import assert from 'node:assert/strict';
import {readFile, writeFile} from 'node:fs/promises';
import {runInNewContext} from 'node:vm';

const source = await readFile(new URL('../assets/js/installations-service.js', import.meta.url), 'utf8');
const baseline = process.argv[2] ? await readFile(process.argv[2], 'utf8') : null;
const columns = '*,customer:customers(id,customer_name,phone),technician:installation_technicians(id,full_name),representative:sales_representatives(id,full_name),team:installation_teams(id,name)';
const oldCall = `await db().from('installation_requests').select('${columns}').in('id',pendingRequestIds)`;
const fixedCall = `await scheduleContextRows('installation_requests','${columns}',pendingRequestIds)`;
assert.equal(source.split(fixedCall).length, 2);
const legacy = source.replace(fixedCall, oldCall);
const normalize = value => JSON.parse(JSON.stringify(value));
const uuid = (type, n) => `${type}0000000-0000-0000-0000-${String(n).padStart(12, '0')}`;
const checks = [];
const diagnostics = {};
async function test(name, run) {await run(); checks.push({name, pass: true}); console.log('PASS ' + name);}

function fixtures(count) {
  const request = n => ({id: uuid('1', n), request_number: `R${n}`, status: 'قيد التنفيذ',
    customer_order_number: `CO${n}`, created_at: '2026-11-01T09:00:00Z', completed_at: '2026-11-29T09:00:00Z',
    total_services_amount: 100, customer: {id: uuid('7', n), customer_name: `Fixture ${n}`, phone: `PHONE-${n}`},
    technician: {id: uuid('8', n), full_name: `Technician ${n}`}, representative_id: uuid('9', 1),
    representative: {id: uuid('9', 1), full_name: 'Fixture representative'},
    installation_team_id: uuid('6', 1), team: {id: uuid('6', 1), name: 'Fixture team'}});
  const requests = Array.from({length: count}, (_, i) => request(i + 1));
  const legacyRequest = {...request(count + 100), status: 'مكتمل'};
  const invoicedRequest = {...request(count + 101), status: 'مكتمل'};
  requests.push(legacyRequest, invoicedRequest);
  const visits = [], visitLines = [], quantities = new Map();
  function visit(n, visitNo, status, sequence = n) {
    const row = {id: uuid('2', sequence), installation_request_id: uuid('1', n), visit_no: visitNo,
      scheduled_date: status === 'مجدولة' ? '2026-12-02' : '2026-11-29', scheduled_time: '09:00',
      completed_at: status === 'مجدولة' ? null : '2026-11-29T09:00:00Z',
      installation_team_id: uuid('6', 1), team: {id: uuid('6', 1), name: 'Fixture team'},
      technician_name: `Technician ${n}`, status};
    visits.push(row);
    visitLines.push({visit_id: row.id, request_service_id: uuid('3', n), scheduled_quantity: 2, executed_quantity: status === 'مؤكدة' ? 2 : 0});
    quantities.set(row.id, [{request_service_id: uuid('3', n), service_name: 'Fixture service', requested_quantity: 10,
      scheduled_current_quantity: 2, executed_quantity: status === 'مؤكدة' ? 2 : 1, remaining_quantity: 8, unit_price: 25}]);
    return row;
  }
  for (let n = 1; n <= count; n++) visit(n, 1, 'بانتظار التأكيد');
  if (count) {visit(1, 2, 'بانتظار التأكيد', count + 10); visit(1, 3, 'مؤكدة', count + 11); visit(1, 4, 'مجدولة', count + 12);}
  if (count > 1) visit(2, 2, 'مجدولة', count + 13);
  const markers = [{installation_request_id: invoicedRequest.id, installation_execution_visit_id: null}];
  if (count > 1) markers.push({installation_request_id: uuid('1', count), installation_execution_visit_id: uuid('2', count)});
  const tables = {
    installation_requests: requests,
    installation_completion_reports: [{id: uuid('4', 1), installation_request_id: legacyRequest.id, work_summary: 'fixture report'}],
    installation_completion_files: [{id: uuid('4', 2), installation_request_id: legacyRequest.id, file_kind: 'before', original_name: 'fixture.jpg', storage_path: 'fixture/private.jpg'}],
    installation_request_services: requests.map(r => ({id: uuid('3', Number(r.id.slice(-12))), installation_request_id: r.id, quantity: 10, unit_price: 25, line_total: 250, service: {default_cost: 7}})),
    installation_execution_visits: visits, installation_execution_visit_services: visitLines,
    installation_request_collection: [{installation_request_id: legacyRequest.id, invoice_number: 'FIXTURE-COLLECTION'}]
  };
  const executionFiles = count ? [{id: uuid('5', 1), installation_request_id: uuid('1', 1), execution_visit_id: uuid('2', 1), storage_path: 'fixture/execution.jpg', original_name: 'execution.jpg', mime_type: 'image/jpeg', file_size: 123, file_kind: 'execution'}] : [];
  return {tables, markers, quantities, executionFiles, legacyRequest, invoicedRequest};
}

function harness({text = source, count = 628, uriLimit = 8192, rowLimit = 1000, visible = () => true, failure = null, denied = false, cached = null, offline = false} = {}) {
  const data = fixtures(count), calls = [], persists = [], events = [], warnings = [];
  let contextBatches = 0, active = 0, maxActive = 0;
  const cachedData = cached?.data || null;
  const permissions = [];
  function from(table) {
    const filters = [];
    let select = '*', range = null;
    const query = {select(value) {select = value; return query;},
      eq(field, value) {filters.push({field, values: [value]}); return query;},
      in(field, values) {filters.push({field, values: [...values]}); return query;},
      order() {return query;}, range(start, end) {range = [start, end]; return query;},
      then(resolve, reject) {return (async () => {
        const ids = filters.find(f => f.field === 'id')?.values || null;
        const url = new URL(`https://fixture.supabase.co/rest/v1/${table}`); url.searchParams.set('select', select);
        for (const filter of filters) url.searchParams.set(filter.field, `in.(${filter.values.join(',')})`);
        const context = table === 'installation_requests' && !!ids;
        const call = {table, select, ids, range, context, urlLength: url.href.length}; calls.push(call);
        if (context) {contextBatches++; active++; maxActive = Math.max(maxActive, active);}
        try {
          await Promise.resolve();
          if (url.href.length > uriLimit) return {data: null, error: {message: 'Bad Request'}, status: 400};
          if (context && failure && contextBatches === failure.batch) return {data: null, error: {message: failure.message, code: failure.code}, status: failure.status || 403};
          let rows = data.tables[table] || [];
          for (const filter of filters) rows = rows.filter(row => filter.values.includes(row[filter.field]));
          if (table === 'installation_requests') rows = rows.filter(visible);
          rows = range ? rows.slice(range[0], range[1] + 1) : rows.slice(0, rowLimit);
          return {data: rows, error: null, status: 200};
        } finally {if (context) active--;}
      })().then(resolve, reject);}}
    return query;
  }
  function rpc(name, args = {}) {
    assert.ok(['get_installation_completion_execution_files', 'get_installation_completion_invoice_markers', 'get_installation_execution_visit_quantity_summary'].includes(name), `Unexpected RPC: ${name}`);
    const result = {range(start, end) {result.slice = [start, end]; return result;},
      then(resolve, reject) {return (async () => {
        calls.push({rpc: name, args, range: result.slice});
        let rows = name === 'get_installation_completion_execution_files' ? data.executionFiles
          : name === 'get_installation_completion_invoice_markers' ? data.markers : data.quantities.get(args.p_visit_id) || [];
        if (result.slice) rows = rows.slice(result.slice[0], result.slice[1] + 1);
        return {data: rows, error: null, status: 200};
      })().then(resolve, reject);}}
    return result;
  }
  const window = {
    customerSupabase: {from, rpc},
    CustomerAuth: {getState: () => ({user: {id: 'fixture-user'}, profile: {role: 'super_admin'}})},
    CustomerPermissions: {requireAction(screen, action) {permissions.push({screen, action}); return !denied;}, canAction: () => !denied, currentRole: () => 'super_admin'},
    KYUMSmartCache: {
      hashValue: value => JSON.stringify(value),
      get: async key => key.startsWith('appointments:v1:data:') && cached ? cached : null,
      set: async (key, value, opts) => {if (key !== 'appointments:v1:scope') persists.push({key, data: value, opts}); return {updatedAt: Date.now(), recordCount: value?.length};}
    },
    dispatchEvent: event => {if (event.type === 'appointments-data-updated') events.push(event);}, addEventListener() {}
  };
  const hooked = text.replace('  window.InstallationsService={', '  window.__completionRequestTest={completionList,fetchAndPersistAppointment,appointmentCachedRead};\n  window.InstallationsService={');
  assert.notEqual(hooked, text);
  runInNewContext(hooked, {window, navigator: {onLine: !offline}, URL, setTimeout, clearTimeout,
    console: {warn: (...args) => warnings.push(args)}, CustomEvent: class {constructor(type, init) {this.type = type; this.detail = init?.detail;}}});
  return {window, data, calls, persists, events, warnings, permissions, cachedData, get maxActive() {return maxActive;}};
}

const internal = h => h.window.__completionRequestTest;
const read = h => internal(h).completionList();
const persist = h => internal(h).fetchAndPersistAppointment('completion', {key: 'fixture-completion', namespace: 'user:fixture'}, () => read(h), {emit: true});
async function finishBackground(h) {for (let i = 0; i < 50 && !h.events.length && !h.warnings.length; i++) await new Promise(resolve => setImmediate(resolve));}

await test('The old unbounded read reproduces the screenshot error in the URI-limit model', async () => {
  const h = harness({text: legacy}); await assert.rejects(read(h), /تعذر تحميل طلبات زيارات التأكيد: Bad Request/);
  const call = h.calls.find(c => c.context); assert.equal(call.ids.length, 628); assert.ok(call.urlLength > 24000);
  diagnostics.unboundedUrlLength = call.urlLength; diagnostics.gatewayModelLimit = 8192;
});
for (const count of [0, 1, 74, 75, 76, 150, 628, 1150]) await test(`All completion request contexts are covered once at size ${count}`, async () => {
  const h = harness({count}); await read(h); const batches = h.calls.filter(c => c.context), ids = batches.flatMap(c => c.ids);
  assert.equal(batches.length, Math.ceil(count / 75)); assert.equal(ids.length, count); assert.equal(new Set(ids).size, count);
  assert.ok(batches.every(c => c.ids.length <= 75 && c.urlLength < 4096)); assert.ok(h.maxActive <= 1);
  assert.ok(batches.every(c => c.select === columns));
  if (count === 628) {diagnostics.boundedMaxUrlLength = Math.max(...batches.map(c => c.urlLength)); diagnostics.requestBatchesAt628 = batches.length;}
});
await test('The complete 628-request output equals the old reader with no transport ceiling', async () => {
  const next = harness(), before = harness({text: legacy, uriLimit: Infinity, rowLimit: Infinity});
  assert.deepEqual(normalize(await read(next)), normalize(await read(before)));
});
await test('More than 1000 IDs are not truncated by the normal server row limit', async () => {
  const next = harness({count: 1150}), before = harness({text: legacy, count: 1150, uriLimit: Infinity});
  const actual = await read(next), truncated = await read(before);
  assert.ok(actual.length > truncated.length); assert.ok(actual.some(row => row.id === uuid('1', 1149)));
});
await test('Same-day same-team grouping, quantities, values, next visits and attachments remain identical', async () => {
  const h = harness({count: 20}), prior = harness({text: legacy, count: 20}); const rows = await read(h);
  assert.deepEqual(normalize(rows), normalize(await read(prior)));
  const grouped = rows.find(row => row.id === uuid('1', 1)); assert.equal(grouped.groupVisitIds.length, 3);
  assert.equal(grouped.quantityConfirmed, false); assert.equal(grouped.executionFiles.length, 1);
  assert.equal(rows.find(row => row.id === uuid('1', 2)).nextScheduledVisit.scheduledDate, '2026-12-02');
  assert.ok(grouped.quantities.length); assert.ok(Number.isFinite(grouped.invoiceAmount)); assert.ok(Number.isFinite(grouped.installationExpenses));
});
await test('Canonical invoice markers still suppress legacy invoices and invoiced visits', async () => {
  const h = harness({count: 20}), rows = await read(h);
  assert.ok(!rows.some(r => r.id === h.data.invoicedRequest.id)); assert.ok(!rows.some(r => r.visitId === uuid('2', 20)));
  assert.ok(rows.some(r => r.id === h.data.legacyRequest.id && r.quantityConfirmed));
});
await test('Rows omitted by the server scope remain omitted and receive no quantity lookup', async () => {
  const visible = row => Number(row.id.slice(-12)) % 3 === 0;
  const next = harness({visible}), prior = harness({text: legacy, visible, uriLimit: Infinity});
  const rows = await read(next); assert.deepEqual(normalize(rows), normalize(await read(prior)));
  assert.ok(rows.every(row => visible({id: row.id})));
  assert.ok(next.calls.filter(c => c.rpc === 'get_installation_execution_visit_quantity_summary').every(c => visible({id: c.args.p_request_id})));
});
await test('Completion view denial is enforced before any database read', async () => {
  const h = harness({denied: true}); await assert.rejects(read(h), /ليس لديك صلاحية/); assert.equal(h.calls.length, 0);
  assert.deepEqual(h.permissions, [{screen: 'installationCompletion', action: 'view'}]);
});
for (const failure of [
  {batch: 2, message: 'Permission denied', code: '42501', status: 403},
  {batch: 5, message: 'Bad Request', code: null, status: 400},
  {batch: 9, message: 'Server unavailable', code: null, status: 503}
]) await test(`Batch ${failure.batch} failure keeps the previous workspace and prevents partial persistence`, async () => {
  const cached = {hit: true, stale: true, data: [{rowKey: 'existing-local-row'}], metadata: {updatedAt: Date.now() - 8 * 864e5}};
  const h = harness({failure, cached}), previous = JSON.stringify(cached);
  await assert.rejects(persist(h), /تعذر تحميل طلبات زيارات التأكيد/);
  assert.equal(h.persists.length, 0); assert.equal(h.events.length, 0); assert.equal(JSON.stringify(cached), previous);
  assert.equal(h.calls.filter(c => c.context).length, failure.batch);
});
await test('Successful reads persist a single complete workspace and emit the normal update', async () => {
  const h = harness(), rows = await persist(h);
  assert.equal(h.persists.length, 1); assert.deepEqual(normalize(h.persists[0].data), normalize(rows));
  assert.equal(h.events.length, 1); assert.equal(h.events[0].detail.kind, 'completion');
  assert.equal(h.events[0].detail.source, 'network-background'); assert.equal(h.window.InstallationsService.getReadStatus('completion').source, 'network');
});
await test('An eight-day cache remains available until the public reader receives fresh data', async () => {
  const cached = {hit: true, stale: true, data: [{rowKey: 'old-fixture-row'}], metadata: {updatedAt: Date.now() - 8 * 864e5}};
  const h = harness({cached}); const initial = await h.window.InstallationsService.completionList();
  assert.equal(initial, cached.data); await finishBackground(h);
  assert.equal(h.warnings.length, 0); assert.equal(h.events.length, 1); assert.ok(h.events[0].detail.data.length > 0);
  assert.equal(h.window.InstallationsService.getReadStatus('completion').source, 'network');
});
await test('A background failure preserves the stale cache and cannot emit a false fresh update', async () => {
  const cached = {hit: true, stale: true, data: [{rowKey: 'old-fixture-row'}], metadata: {updatedAt: Date.now() - 8 * 864e5}};
  const h = harness({cached, failure: {batch: 2, message: 'Bad Request'}});
  assert.equal(await h.window.InstallationsService.completionList(), cached.data); await finishBackground(h);
  assert.equal(h.persists.length, 0); assert.equal(h.events.length, 0); assert.equal(h.warnings.length, 1);
  assert.equal(h.window.InstallationsService.getReadStatus('completion').source, 'cache');
});
await test('Offline enforcement stops a network refresh without database or cache mutation', async () => {
  const h = harness({offline: true}); await assert.rejects(persist(h), /تحتاج اتصالًا/); assert.equal(h.calls.length, 0); assert.equal(h.persists.length, 0);
});
if (baseline) await test('The installed service differs only in the single targeted read call', async () => {
  assert.equal(source.replace(fixedCall, oldCall), baseline);
});

const report = {phase: 'APPT-COMPLETION-FIX-01', status: 'LOCAL_MODEL_AND_SOURCE_PASS_LIVE_PENDING', checks: checks.length,
  results: checks, diagnostics, batchSize: 75, maximumContextConcurrency: 1, sourceDiffBaselineProvided: !!baseline,
  actualProductionGatewayTested: false, actualAccountRlsTested: false, actualScreensTested: false,
  databaseChanges: false, businessWriteRpcsInvoked: false,
  limitation: 'The gateway ceiling and server scope are fixture models. Live confirmation, permissions and screen checks remain required.'};
if (process.env.COMPLETION_TEST_REPORT) await writeFile(process.env.COMPLETION_TEST_REPORT, JSON.stringify(report, null, 2) + '\n');
console.log(JSON.stringify(report));
