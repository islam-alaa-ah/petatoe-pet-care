import {multiMarker,isMultiServiceV2,verifyMultiMath,verifyMultiIssueDate,verifyMultiTax,verifyMultiArithmetic,verifyMultiJournals} from './multi-service-v2.mjs';
// P09.19C: server-derived item payload rehearsal. No write or posting authority.
export function reviewExpandedCandidate(preview,products,balance,{checkBalance=true}={}){
 const stop=(reason,extra={})=>({status:"HOLD",reason,dispatchAllowed:false,financialApproved:false,inventoryPostingVerified:false,writeAttempts:0,...extra});
 try{
  const id=x=>typeof x==="string"&&/^[1-9]\d{0,14}$/.test(x),eq=(a,b)=>String(a)===String(b);
  const money=n=>{if(typeof n!=="number"||!Number.isFinite(n)||n<=0||n>10000000000||Math.abs(n*100-Math.round(n*100))>0.0001)throw Error("AMOUNT");return BigInt(Math.round(n*100));};
  const p=preview;
  if(p?.status!=="PREVIEW_ONLY"||p.branchId!=="1"||!id(p.storeId)||!id(p.sourceId)||p.dispatchAllowed!==false||p.financialApproved!==false||p.writeAttempts!==0||!Array.isArray(p.invoiceLines)||!Array.isArray(p.itemBasis)||p.invoiceLines.length<1||p.invoiceLines.length>100||p.invoiceLines.length!==p.itemBasis.length)return stop("EXPANDED_SCOPE_HOLD");
  const gross=money(p.gross),net=money(p.net),vat=money(p.vat),multi=multiMarker(p);let sum=0n,base=0n;
  if(multi&&!verifyMultiMath({...p,lines:p.invoiceLines.map((l,n)=>({...l,netUnit:p.itemBasis[n].netUnit,expectedType:p.itemBasis[n].expectedType,approvedUnitBasis:p.itemBasis[n].approvedUnitBasis}))}))return stop("MULTI_MATH_HOLD");
  const demand=new Map(),items=[];
  let unitHolds=0,mappingHolds=0;
  for(let n=0;n<p.invoiceLines.length;n++){
   const l=p.invoiceLines[n],b=p.itemBasis[n];
   if(!id(l.productId)||!Number.isSafeInteger(l.quantity)||l.quantity<1||l.quantity>999999||typeof l.stock!=="boolean"||l.taxId!==1||!eq(l.storeId,p.storeId)||l.productId!==b.productId||l.quantity!==b.quantity||l.stock!==b.stock||!["1","2"].includes(b.expectedType))return stop("EXPANDED_LINE_HOLD");
   if(!multi){const u=money(l.grossUnit),v=money(b.netUnit),q=BigInt(l.quantity);
   if((v*115n+50n)/100n!==u||(u*q*100n+57n)/115n!==v*q)return stop("EXPANDED_ROUNDING_HOLD");
   sum+=u*q;base+=v*q;}
   const matches=products.filter(x=>eq(x.id,l.productId));
   const r=matches[0],has=k=>r&&Object.hasOwn(r,k);
   if(matches.length!==1||!["id","branch_id","type","status","deactivate","track_stock","tax1","tax2","tracking_type"].every(has)||!eq(r.branch_id,1)||!eq(r.type,b.expectedType)||!eq(r.status,0)||!(eq(r.deactivate,0)||(["253","254"].includes(l.productId)&&r.deactivate===null&&!l.stock&&b.expectedType==="2"))||!eq(r.tax1,1)||!(r.tax2===null||eq(r.tax2,0))||r.tracking_type!=="quantity_only"||(l.stock?(!eq(r.track_stock,1)||b.expectedType!=="1"):!(r.track_stock===null||eq(r.track_stock,0))))mappingHolds++;
   else {
    const fields=["unit_template_id","default_retail_factor_id","default_buy_factor_id"];
    const approved=b.approvedUnitBasis;
    if(approved!=null){
     const factors=[[0,1,"عبوه"],[1,12,"شده"],[2,144,"كرتونة"]];
     const normalized=(rows,remote=false)=>Array.isArray(rows)&&rows.length===3?rows.map(x=>[Number(x.id),Number(x.factor),remote?x.factor_name:x.name]).sort((a,b)=>a[0]-b[0]):null;
     const basisMatch=["189","270","275"].includes(l.productId)&&l.stock&&b.expectedType==="1"&&approved.templateId===1&&approved.retailFactorId===0&&approved.buyFactorId===0&&approved.baseFactor===1&&approved.priceBasis==="crm_quantity_one_base_pack_gross_price_from_appointment"&&JSON.stringify(normalized(approved.factors))===JSON.stringify(factors);
     const remoteMatch=fields.every(has)&&eq(r.unit_template_id,1)&&eq(r.default_retail_factor_id,0)&&eq(r.default_buy_factor_id,0)&&r.unitDetail?.factor?.id!=null&&eq(r.unitDetail.factor.id,0)&&eq(r.unitDetail.factor.factor,1)&&r.unitDetail.factor.factor_name==="عبوه"&&JSON.stringify(normalized(r.unitDetail.unit_factors,true))===JSON.stringify(factors)&&r.unitDetail.unit_factors.filter(x=>String(x.id)!=="0").every(x=>String(x.unit_template_id)==="1"&&String(x.branch_id)==="1");
     if(!basisMatch||!remoteMatch)unitHolds++;
    }else if(!fields.every(has)||r.unit_template_id!==null||r.default_retail_factor_id!==null||r.default_buy_factor_id!==null)unitHolds++;
   }
   if(l.stock)demand.set(l.productId,(demand.get(l.productId)||0)+l.quantity);
   items.push({product_id:Number(l.productId),quantity:l.quantity,unit_price:l.grossUnit,tax1:1,tax2:null,store_id:Number(p.storeId)});
  }
  if((!multi&&(sum!==gross||base!==net))||net+vat!==gross||vat!==(net*15n+50n)/100n)return stop("EXPANDED_TOTAL_HOLD");
  let missing=0,short=0;
  if(demand.size&&checkBalance){
   if(balance?.readComplete!==true||balance.storeId!==p.storeId||!Array.isArray(balance.rows))return stop("EXPANDED_BALANCE_READ_HOLD",{mappingHolds,unitHolds});
   for(const [key,q] of demand){const rows=balance.rows.filter(x=>x.productId===key&&x.storeId===p.storeId);const value=rows[0]?.balance;if(rows.length!==1||!["string","number"].includes(typeof value)||!/^[-]?\d{1,12}(?:\.\d{1,12})?$/.test(String(value))||!Number.isFinite(Number(value))||Number(value)<0)missing++;else if(Number(value)<q)short++;}
  }
  return {...stop(mappingHolds?"EXPANDED_MAPPING_HOLD":unitHolds?"EXPANDED_UNIT_HOLD":missing||short?"EXPANDED_STOCK_HOLD":"EXPANDED_CANDIDATE_MATCH",{mappingHolds,unitHolds,missingStock:missing,insufficientStock:short,stockProductCount:demand.size,lineCount:items.length,stockLines:p.invoiceLines.filter(x=>x.stock).length,serviceLines:p.invoiceLines.filter(x=>!x.stock).length,net:p.net,vat:p.vat,gross:p.gross,payloadShapeVerified:true,liveBalanceRead:demand.size>0&&checkBalance}),status:mappingHolds||unitHolds||missing||short?"HOLD":"PREVIEW_ONLY"};
 }catch{return stop("EXPANDED_CANDIDATE_HOLD");}
}
