// Branch 1 approved treasury routes, verified against native Daftra journal accounts.
// Cash treasury 1 is category 35; bank treasury 2 is category 36. Unknown routes fail closed.
export function approvedTreasuryCategory(treasuryId){
 const id=String(treasuryId);
 if(id==="1")return 35;
 if(id==="2")return 36;
 throw Error("TREASURY_ACCOUNT_ROUTE_HOLD");
}
