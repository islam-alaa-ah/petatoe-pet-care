/* Read-only transport helpers. Callers retain filters, permissions and business mapping. */
(function () {
  'use strict';
  const BATCH_SIZE = 75, PAGE_SIZE = 500;
  const currentUser = () => window.CustomerAuth?.getState?.().user?.id
    || window.KYUMOfflineSessionStore?.currentUserId?.() || window.CustomerAuth?.getState?.().profile?.id || null;
  let observedUser=currentUser(),revision=0;
  function captureOwner(){
    const user=currentUser();
    if(user!==observedUser){observedUser=user;revision++;}
    return {user,revision};
  }
  function assertOwner(owner,namespace){
    const current=captureOwner();
    if(!owner?.user || owner.user!==current.user || owner.revision!==current.revision || (namespace&&namespace!==`user:${owner.user}`))throw sessionError();
  }
  function sessionError() {
    const key = 'users.error.sessionExpired';
    const error = new Error(window.PetatoeLocalization?.t?.(key) || 'Your sign-in session changed; reopen the screen.');
    error.code = 'READ_SESSION_CHANGED';
    return error;
  }
  async function pages(factory, owner) {
    const rows = [];
    for (let offset = 0; ;) {
      try{assertOwner(owner);}catch(error){return {data:null,error};}
      const result = await factory().range(offset, offset + PAGE_SIZE - 1);
      try{assertOwner(owner);}catch(error){return {data:null,error};}
      if (result.error) return {data: null, error: result.error};
      const page = result.data || [];
      if (!Array.isArray(page)) throw new TypeError('Read pagination requires an array response.');
      // Exhaust the response instead of assuming that the server permits PAGE_SIZE rows.
      // A lower server-side cap must not turn into a silent partial workspace.
      if (!page.length) return {data: rows, error: null};
      rows.push(...page);
      offset += page.length;
    }
  }
  async function all(factory) {
    return pages(factory, captureOwner());
  }
  async function byIds(ids, factory) {
    const owner = captureOwner(), unique = [...new Set((ids || []).filter(Boolean))], rows = [];
    if(!unique.length)return {data:[],error:null};
    for (let offset = 0; offset < unique.length; offset += BATCH_SIZE) {
      const batch = unique.slice(offset, offset + BATCH_SIZE);
      const result = await pages(() => factory(batch), owner);
      if (result.error) return {data: null, error: result.error};
      rows.push(...result.data);
    }
    try{assertOwner(owner);}catch(error){return {data:null,error};}
    return {data: rows, error: null};
  }
  window.addEventListener?.('customer-auth-ready',captureOwner);
  window.addEventListener?.('kyum-auth-state-changed',captureOwner);
  window.PetatoeReadBatch = Object.freeze({version: '18.56.154-READSYNC01', batchSize: BATCH_SIZE, pageSize: PAGE_SIZE, all, byIds, captureOwner, assertOwner});
})();
