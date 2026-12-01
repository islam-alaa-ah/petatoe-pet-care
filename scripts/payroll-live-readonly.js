// Passive diagnostics only: no RPC calls, financial commands, storage writes or event listeners.
(() => {
  'use strict';
  const service=window.PayrollReportsService,data=service?.getData?.(),read=service?.getReadStatus?.(),diagnostics=service?.getDiagnostics?.();
  const selectedStatus=document.getElementById('payrollStatusFilter')?.value||'';
  const payment=document.getElementById('payrollPaymentFilter')?.value||'';
  const search=String(document.getElementById('payrollManagementSearch')?.value||'').trim().toLocaleLowerCase();
  const rows=Array.isArray(data?.rows)?data.rows:[],counts=Object.fromEntries(['draft','pending_chairman','pending_employee','ready_for_payment','paid'].map(status=>[status,rows.filter(row=>row.status===status).length]));
  const matched=rows.filter(row=>(!selectedStatus||row.status===selectedStatus)&&(!payment||row.paymentMethod===payment)&&(!search||String(row.employeeName||'').toLocaleLowerCase().includes(search))).length;
  const complete=data?.complete===true&&data?.months?.length===12;
  const result={phase:'PAYROLL01-LIVE-LOCAL-READONLY',checkedAt:new Date().toISOString(),runtimeVersion:service?.version||null,
    view:window.KYUMNavigation?.current?.()||null,tab:document.getElementById('payrollManagementView')?.dataset?.payrollTab||null,
    year:data?.year||null,completeYear:complete,readSource:read?.source||null,stale:read?.stale===true,refreshing:read?.refreshing===true,loadedMonths:read?.loadedMonths??null,readError:!!read?.error,
    snapshotRows:complete?rows.length:null,matchedRows:complete?matched:null,countsByStatementState:complete?counts:null,
    filters:{selectedStatus,hasPaymentFilter:!!payment,hasSearch:!!search},requestInFlight:diagnostics?.inFlight===true,
    status:complete&&read?.source==='network'&&!read?.stale&&!read?.error&&!read?.refreshing?'COMPLETE_NETWORK_YEAR_UI_AND_SCOPE_REVIEW_PENDING':complete?'COMPLETE_CACHED_YEAR_FRESHNESS_NOT_PROVEN':'OPEN_REPORT_AND_WAIT_FOR_A_COMPLETE_YEAR',
    notice:'Local capture of the loaded annual snapshot. No requests or writes. Salary amounts, employee names, account IDs and credentials are omitted. Check normal screens and permitted data separately.'};
  console.log(JSON.stringify(result,null,2));return result;
})();
