// Exactly one fixed GET, no caller-controlled URL, query, headers or body.
export const PROBE_URL = 'https://petatoecare.daftra.com/api2/invoices?limit=1&page=1&recursive=0&request_branch_id=1';
export async function probe(key, fetcher=fetch, timeoutMs=8000) {
 if (typeof key !== 'string' || !key.trim()) return 'not_configured';
 const controller=new AbortController(); let timedOut=false;
 const timer=setTimeout(()=>{timedOut=true;controller.abort();},timeoutMs);
 try {
  const r=await fetcher(PROBE_URL,{method:'GET',headers:{apikey:key.trim(),Accept:'application/json'},redirect:'error',signal:controller.signal,cache:'no-store'});
  if(r.status===401||r.status===403)return 'upstream_auth';
  if(r.status===429)return 'upstream_rate';
  if(!r.ok)return 'upstream_http';
  if(!r.headers.get('content-type')?.toLowerCase().includes('application/json'))return 'upstream_format';
  // Cap body even if the upstream ignores the page limit. Never persist or return invoice data.
  const reader=r.body?.getReader(); if(!reader)return 'upstream_format';
  const dec=new TextDecoder();let raw='',size=0;
  while(true){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>262144){await reader.cancel();return 'upstream_format';}raw+=dec.decode(value,{stream:true});}
  raw+=dec.decode();let body;try{body=JSON.parse(raw);}catch{return 'upstream_format';}
  return body?.code===200 && body?.result==='successful' && Array.isArray(body?.data) && body.data.every(row=>row?.Invoice && typeof row.Invoice==='object') ? 'ok':'upstream_format';
 }catch{return timedOut?'upstream_timeout':'upstream_network';}finally{clearTimeout(timer);}
}
