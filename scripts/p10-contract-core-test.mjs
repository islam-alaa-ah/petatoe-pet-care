import {ContractCore} from '../assets/js/contracts-core.mjs';
function test(core){
  const U="00000000-0000-4000-8000-000000000001",V="00000000-0000-4000-8000-000000000002",W="00000000-0000-4000-8000-000000000003";
  const s={date:"2027-01-03",time:"12:00",team_id:U,car_id:V,duration:60,services:[{service_type_id:W,quantity:1,unit_price:"100.00"}],discount:"0"};
  const p={customer_id:U,neighborhood_id:V,name:"Test",start_date:"2027-01-01",end_date:"2027-03-31",sessions:[s,{...s,date:"2027-01-10"}],expected_total:"230.00"};
  const out=[];const check=(name,f)=>{try{if(f()!==true)throw Error("assert");out.push({name,pass:true})}catch(e){out.push({name,pass:false,error:String(e)})}};const rejects=(f,code)=>{try{f();return false}catch(e){return e.message===code}};
  check("integer currency",()=>core.minor("2400.01")===240001);
  check("reject excess precision",()=>rejects(()=>core.minor("1.001"),"INVALID_MONEY"));
  check("reject invalid calendar date",()=>rejects(()=>core.date("2027-02-29"),"INVALID_DATE"));
  check("canonical gross",()=>core.sessionValue(s).total===11500);
  check("discount",()=>core.sessionValue({...s,discount:"15.00"}).total===10000);
  check("negative discount",()=>rejects(()=>core.sessionValue({...s,discount:"-1"}),"INVALID_MONEY"));
  check("unpaid valid booking plan",()=>core.validate(p).sessions.length===2);
  check("bad contract sum",()=>rejects(()=>core.validate({...p,expected_total:"229.99"}),"TOTAL_MISMATCH"));
  check("reject duplicate slot",()=>rejects(()=>core.validate({...p,sessions:[s,s]}),"DUPLICATE_SLOT"));
  check("reject unsupported time",()=>rejects(()=>core.validate({...p,sessions:[{...s,time:"10:00"}]}),"INVALID_SCHEDULE"));
  check("reject beyond term",()=>rejects(()=>core.validate({...p,sessions:[{...s,date:"2027-04-01"}]}),"INVALID_SCHEDULE"));
  check("bulk weekday preserves dates",()=>{const z=core.applyWeekday(p.sessions,[0,1],3,p);return z[0].date!==z[1].date&&z.every(x=>core.weekday(x.date)===3)});
  check("bulk only selected",()=>core.applyWeekday(p.sessions,[0],3,p)[1].date===p.sessions[1].date);
  check("unpaid",()=>core.receiptState(240000,0,0).payment==="unpaid");
  check("pending distinct",()=>core.receiptState(240000,100000,0).pending===100000);
  check("partial verified",()=>core.receiptState(240000,100000,100000).remaining===140000);
  check("full",()=>core.receiptState(240000,240000,240000).payment==="full");
  check("reject overpayment",()=>rejects(()=>core.receiptState(240000,240001,0),"INVALID_RECEIPT"));
  return out;
}
const result=test(ContractCore); console.log(JSON.stringify(result,null,2)); if(result.some(x=>!x.pass))process.exit(1);
