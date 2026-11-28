import 'server-only';
import {cloud,dataOrThrow} from './cloud';
import {dailySummaryMessage,type DailySummaryCounts} from './dailySummary';
import {DispatchBudget,dispatchWorkers} from './dispatchBudget';
import {deliverPush} from './pushDelivery';
import {countFailure} from './pushFailures';
type Claim=DailySummaryCounts&{user_id:string;summary_date:string;claim_token:string};
type Subscription={id:string;user_id:string;subscription_json:Parameters<typeof deliverPush>[0]};
export async function dispatchDailySummaries(budget=new DispatchBudget()){
 const claims=dataOrThrow(await cloud().rpc('recall_claim_daily_summaries',{p_limit:20}).abortSignal(budget.signal())) as Claim[];
 const subscriptions=claims.length?dataOrThrow(await cloud().from('recall_push_subscriptions').select('id,user_id,subscription_json').in('user_id',claims.map(c=>c.user_id)).abortSignal(budget.signal())) as Subscription[]:[];
 const expired=new Set<string>();
 const failureReasons:Record<string,number>={};
 let sent=0,failed=0;
 const batch=await dispatchWorkers(claims,budget,async claim=>{
  let delivered=false;
  try{
   if(!subscriptions.some(sub=>sub.user_id===claim.user_id))failureReasons.no_subscription=(failureReasons.no_subscription||0)+1;
   for(const sub of subscriptions.filter(sub=>sub.user_id===claim.user_id)){
    if(!budget.canStart()||expired.has(sub.id))continue;
    try{
     await deliverPush(sub.subscription_json,JSON.stringify({...dailySummaryMessage(claim),url:'/app#home',tag:`daily-followups-${claim.summary_date}`}),budget,86400);
     sent++;delivered=true;
    }catch(error){
     countFailure(failureReasons,error);
     const status=(error as {statusCode?:number}).statusCode;
     if(status===404||status===410)expired.add(sub.id);
    }
   }
  }finally{
   // Unfinished claims have a durable five-minute lease and can retry. Do not
   // mark a timed-out attempt as sent or let one failed finish block the pool.
   try{dataOrThrow(await cloud().rpc('recall_finish_daily_summary',{p_user_id:claim.user_id,p_summary_date:claim.summary_date,p_claim_token:claim.claim_token,p_delivered:delivered}).abortSignal(budget.signal()))}catch{failed++;failureReasons.finalization_failed=(failureReasons.finalization_failed||0)+1;return}
  }
  if(!delivered)failed++;
 });
 if(expired.size&&budget.canStart(1000)){
  try{dataOrThrow(await cloud().from('recall_push_subscriptions').delete().in('id',[...expired]).select('id').abortSignal(budget.signal()))}catch{ /* Retry stale subscriptions next run. */ }
 }
 return {claimed:claims.length,sent,failed,deferred:batch.deferred,failureReasons};
}
