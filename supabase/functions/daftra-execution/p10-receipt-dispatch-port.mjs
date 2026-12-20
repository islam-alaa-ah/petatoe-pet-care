// Server-only adapter to the durable database claim; do not use a browser client.
export function createReceiptDispatchPort(serviceDb){
 const tokens=new Map();
 async function call(name,args){const {data,error}=await serviceDb.rpc(name,args);if(error)throw Error(error.message||"P10_DISPATCH_RPC_FAILED");return data}
 return {
  async claim(id,plan){const r=await call("p10_receipt_dispatch_claim",{p_receipt:id,p_plan:plan});if(!["held","fresh","unknown","verified"].includes(r?.kind))throw Error("P10_DISPATCH_CLAIM_INVALID");if(r.kind!=="held"){if(typeof r.claimToken!=="string")throw Error("P10_DISPATCH_TOKEN_MISSING");tokens.set(id,r.claimToken)}return r},
  async unknown(){/* persisted as sent_unknown before network call; no resend */},
  async verify(id,proof){const token=tokens.get(id);if(!token)throw Error("P10_DISPATCH_CLAIM_REQUIRED");const r=await call("p10_receipt_dispatch_verify",{p_receipt:id,p_token:token,p_observed:proof});if(r?.state!=="verified"||String(r.remoteId)!==String(proof.id))throw Error("P10_DISPATCH_VERIFY_INVALID");return r}
 };
}
