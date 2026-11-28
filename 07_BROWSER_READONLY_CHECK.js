// Paste once in the CRM browser console while signed in as Qasim.
// Two read requests only; no retries, cache clearing, app writes or token output.
(async () => {
  const phase = 'APPT-TIMEOUT-FIX-01-LIVE-READONLY';
  const emit = result => { console.log(JSON.stringify(result, null, 2)); return result; };
  const client = window.customerSupabase;
  if (!client?.auth?.getUser || !client?.from || !client?.rpc) {
    return emit({phase, status:'CLIENT_NOT_READY', notice:'Open the signed-in CRM first.'});
  }
  let auth;
  try { auth = await client.auth.getUser(); }
  catch (_) { return emit({phase, status:'AUTH_CHECK_FAILED'}); }
  const user = auth?.data?.user;
  if (auth?.error || !user?.id || user.is_anonymous === true) {
    return emit({phase, status:'NAMED_SIGN_IN_REQUIRED'});
  }
  const account = user.id === '422fd5a2-4f9c-483f-8c76-37f87c2f4cca' ? 'qasim'
    : user.id === '49d86d35-3cb9-49dd-9c59-ed6edcc8a3aa' ? 'super_admin_comparator' : 'other_signed_in_account';
  async function read(name, makeRequest) {
    const controller = new AbortController();
    const started = performance.now();
    let timer;
    try {
      const request = makeRequest();
      if (typeof request.abortSignal !== 'function') {
        return {name, ok:false, errorCode:'SDK_ABORT_SIGNAL_UNAVAILABLE'};
      }
      timer = setTimeout(() => controller.abort(), 9000);
      const result = await request.abortSignal(controller.signal);
      const status = Number(result?.status) || null;
      return {
        name, httpStatus:status, errorCode:result?.error?.code || null,
        ok:!result?.error && status >= 200 && status < 300 && Array.isArray(result?.data),
        returnedRows:Array.isArray(result?.data) ? result.data.length : null,
        elapsedMs:Math.round(performance.now()-started)
      };
    } catch (_) {
      return {name, ok:false, errorCode:controller.signal.aborted ? 'CLIENT_ABORT_AFTER_9000_MS' : 'CLIENT_READ_FAILED',
        elapsedMs:Math.round(performance.now()-started)};
    } finally { clearTimeout(timer); }
  }
  const schedule = await read('schedule_rpc', () => client.rpc('get_installation_schedule_global'));
  const execution = await read('execution_main_request', () => client.from('installation_requests')
    .select('*,customer:customers(id,customer_name,phone,location_notes),team:installation_teams(id,name,status,groomer_name,driver_name),representative:sales_representatives(id,full_name),services:installation_request_services(id,service_type_id,quantity,unit_price,line_total,service_type:installation_service_types(id,name,service_code)),collection:installation_request_collection(amount_collected,collection_status,payment_method,collection_reference,collection_notes,collected_at)')
    .or('installation_team_id.not.is.null,assigned_technician_name.not.is.null')
    .order('scheduled_date',{ascending:true,nullsFirst:false})
    .order('scheduled_time',{ascending:true,nullsFirst:false}));
  return emit({
    phase, checkedAt:new Date().toISOString(), account, sessionUserIsAnonymous:false,
    schedule, execution,
    status:schedule.ok && execution.ok ? 'BASIC_API_READS_PASS_SCREEN_AND_SCOPE_CHECKS_PENDING' : 'API_READ_FAILURE_REQUIRES_REVIEW',
    notice:'Two sequential API reads. Review both normal screens and allowed account data separately; parallel screen loads, other reads and write flows are not covered.'
  });
})();
