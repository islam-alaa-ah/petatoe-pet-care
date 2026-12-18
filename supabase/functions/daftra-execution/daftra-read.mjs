// Server-only read adapter. No write transport or browser entry point.
const endpoints=Object.freeze({catalog:'/api2/products',taxes:'/api2/taxes.json',stores:'/api2/stores',treasuries:'/api2/treasuries.json',sources:'/v2/api/entity/order_source/list/1',gateways:'/v2/api/entity/site_payment_gateway/list/1',invoices:'/api2/invoices',invoice_headers:'/api2/invoices',invoice_readback:'/api2/invoices',clients:'/api2/clients',payments:'/api2/invoice_payments.json',refunds:'/api2/refund_receipts.json',refunds_coverage:'/api2/refund_receipts.json',credit_notes_coverage:'/api2/credit_notes.json',requisitions:'/api2/requisitions',stock:'/api2/stock_transactions'});
const origins=Object.freeze({sandbox:'https://dev-islam-alaa-106.daftra.me',production:'https://petatoecare.daftra.com'});
const positive=(v)=>{if(!/^[1-9]\d{0,8}$/.test(String(v)))throw Error('INVALID_QUERY');return String(v)};
export function buildReadURL(environment,resource,{page=1,storeId,productId,requestReference,executionDate,clientId}={}){
 if(!Object.hasOwn(origins,environment)||!Object.hasOwn(endpoints,resource))throw Error('READ_ROUTE_DENIED');
 const u=new URL(endpoints[resource],origins[environment]);if(resource==='taxes'){if(positive(page)!=='1')throw Error('INVALID_QUERY');}else{u.searchParams.set('page',positive(page));u.searchParams.set(['gateways','sources'].includes(resource)?'per_page':'limit','100');}u.searchParams.set('request_branch_id','1');
 if(['refunds_coverage','credit_notes_coverage'].includes(resource)){u.searchParams.set('client_id',positive(clientId));u.searchParams.set('limit','10');}else if(clientId!==undefined)throw Error('INVALID_QUERY');
 if(resource==='requisitions'){if(storeId===undefined)throw Error('STORE_REQUIRED');u.searchParams.set('store_id',positive(storeId));}else if(storeId!==undefined)throw Error('INVALID_QUERY');
 if(resource==='stock'){if(productId===undefined)throw Error('PRODUCT_REQUIRED');u.searchParams.set('product_id',positive(productId));}else if(productId!==undefined)throw Error('INVALID_QUERY');
 if(resource==='invoice_headers'||resource==='invoice_readback'){
  if((requestReference===undefined)===(executionDate===undefined))throw Error('INVOICE_FILTER_REQUIRED');
  if(resource==='invoice_readback'&&requestReference!==undefined)throw Error('INVALID_QUERY');
  if(requestReference!==undefined){if(typeof requestReference!=='string'||!/^INS-[0-9]{4}-[0-9]{1,12}$/.test(requestReference))throw Error('INVALID_QUERY');u.searchParams.set('keywords',requestReference);}
  if(executionDate!==undefined){if(typeof executionDate!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(executionDate))throw Error('INVALID_QUERY');u.searchParams.set('date_from',executionDate);u.searchParams.set('date_to',executionDate);}
  u.searchParams.set('recursive',resource==='invoice_readback'?'1':'-1');u.searchParams.set('limit','100');
 }else if(requestReference!==undefined||executionDate!==undefined)throw Error('INVALID_QUERY');
 if(['invoices','refunds'].includes(resource))u.searchParams.set('recursive','1');return u.href;
}
export function createReadAdapter({environment,key,sourceToken,sourceTokenProvider,fetcher=fetch,timeoutMs=10000}){
 if(!Object.hasOwn(origins,environment)||typeof key!=='string'||!key.trim()||!Number.isInteger(timeoutMs)||timeoutMs<1||timeoutMs>60000)throw Error('CONFIG_HOLD');
 return Object.freeze({async read(resource,query){const url=buildReadURL(environment,resource,query);let token=sourceToken;if(['sources','gateways'].includes(resource)&&sourceTokenProvider){const a=await sourceTokenProvider();if(typeof a==='string')token=a;else if(a?.ok===true)token=a.token;else return {ok:false,code:/^SOURCE_OAUTH_[A-Z0-9_]+$/.test(a?.code)?a.code:'SOURCE_OAUTH_REQUIRED'};}if(['sources','gateways'].includes(resource)&&(typeof token!=='string'||!token.trim()||/\s/.test(token.trim())))return {ok:false,code:'SOURCE_OAUTH_REQUIRED'};const controller=new AbortController();const timer=setTimeout(()=>controller.abort(),timeoutMs);
 try{const r=await fetcher(url,{method:'GET',headers:{...(['sources','gateways'].includes(resource)?{Authorization:'Bearer '+token.trim()}:{apikey:key.trim()}),Accept:'application/json'},redirect:'error',cache:'no-store',signal:controller.signal});const diagnostic=['invoice_headers','invoice_readback','refunds_coverage','credit_notes_coverage'].includes(resource)?{httpStatus:r.status}:{};if(!r.ok)return {ok:false,code:'HTTP_'+r.status,...diagnostic};if(!r.headers.get('content-type')?.toLowerCase().includes('application/json'))return {ok:false,code:'FORMAT_HOLD',...diagnostic};
 const reader=r.body?.getReader();if(!reader)return {ok:false,code:'FORMAT_HOLD',...diagnostic};let size=0;const decoder=new TextDecoder();let raw='';try{while(true){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>4194304){await reader.cancel();return {ok:false,code:'SIZE_HOLD',...diagnostic};}raw+=decoder.decode(value,{stream:true});}raw+=decoder.decode();}finally{reader.releaseLock();}
 let data;try{data=JSON.parse(raw);}catch{return {ok:false,code:'FORMAT_HOLD',...diagnostic};}
 // Endpoint-specific normalization remains a separate gate. Never equate HTTP 200 with successful operation.
 if(!data||typeof data!=='object'||Array.isArray(data)||data.result==='failed'||data.success===false||Number(data.code)>=400)return {ok:false,code:'UPSTREAM_HOLD',...diagnostic};
 return {ok:true,data,...diagnostic};
 }catch{return {ok:false,code:controller.signal.aborted?'TIMEOUT_HOLD':'NETWORK_HOLD'};}finally{clearTimeout(timer);}}});
}
