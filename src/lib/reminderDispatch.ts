import 'server-only';
import {cloud,dataOrThrow} from './cloud';
import {reminderAt} from './reminders';
import {DispatchBudget,dispatchWorkers} from './dispatchBudget';
import {deliverPush} from './pushDelivery';
import {countFailure} from './pushFailures';

type Action={id:string;user_id:string;contact_id:string|null;title:string;due_at:string|null;time_specified:number;reminder_minutes:number};
type Subscription={id:string;user_id:string;subscription_json:Parameters<typeof deliverPush>[0]};
export async function dispatchIndividualReminders(budget:DispatchBudget){
 const due=dataOrThrow(await cloud().from('recall_actions').select('id,user_id,contact_id,title,due_at,time_specified,reminder_minutes').eq('status','pending').eq('time_specified',1).is('notified_at',null).not('due_at','is',null).lte('due_at',new Date(Date.now()+86400000).toISOString()).order('due_at').limit(500).abortSignal(budget.signal())) as Action[];
 const userIds=[...new Set(due.map(a=>a.user_id))];
 const settings=userIds.length?dataOrThrow(await cloud().from('recall_user_settings').select('user_id,push_enabled').in('user_id',userIds).abortSignal(budget.signal())) as {user_id:string;push_enabled:boolean}[]:[];
 const enabled=new Set(settings.filter(setting=>setting.push_enabled).map(setting=>setting.user_id));
 const eligible=due.filter(action=>{const alert=reminderAt(action.due_at,action.time_specified!==0,action.reminder_minutes);return enabled.has(action.user_id)&&alert!==null&&Date.parse(alert)<=Date.now()});
 const ready=eligible.slice(0,50);
 const contactIds=[...new Set(ready.map(a=>a.contact_id).filter((id):id is string=>!!id))];
 const [contacts,subscriptions]=await Promise.all([
  contactIds.length?cloud().from('recall_contacts').select('id,name').in('id',contactIds).abortSignal(budget.signal()).then(dataOrThrow):[],
  ready.length?cloud().from('recall_push_subscriptions').select('id,user_id,subscription_json').in('user_id',[...new Set(ready.map(a=>a.user_id))]).abortSignal(budget.signal()).then(dataOrThrow):[],
 ]) as [{id:string;name:string}[],Subscription[]];
 const names=new Map(contacts.map(c=>[c.id,c.name]));
 const byUser=new Map<string,Subscription[]>();
 for(const sub of subscriptions)byUser.set(sub.user_id,[...(byUser.get(sub.user_id)||[]),sub]);
 const expired=new Set<string>();
 const failureReasons:Record<string,number>={};
 let sent=0,failed=0,marked=0;
 const batch=await dispatchWorkers(ready,budget,async action=>{
  let delivered=false;
  try{
   if(!(byUser.get(action.user_id)||[]).length)failureReasons.no_subscription=(failureReasons.no_subscription||0)+1;
   for(const sub of byUser.get(action.user_id)||[]){
    if(!budget.canStart()||expired.has(sub.id))continue;
    try{
     await deliverPush(sub.subscription_json,JSON.stringify({title:action.contact_id&&names.get(action.contact_id)?`Follow up with ${names.get(action.contact_id)}`:'Follow-up reminder',body:action.title,url:'/',tag:action.id}),budget);
     sent++;delivered=true;
    }catch(cause){countFailure(failureReasons,cause);const status=(cause as {statusCode?:number}).statusCode;if(status===404||status===410)expired.add(sub.id)}
   }
   // A failed or deferred delivery must remain pending for the next cron run.
   if(delivered){dataOrThrow(await cloud().from('recall_actions').update({notified_at:new Date().toISOString()}).eq('id',action.id).eq('status','pending').is('notified_at',null).select('id').abortSignal(budget.signal()));marked++}
  }catch{failed++;failureReasons.finalization_failed=(failureReasons.finalization_failed||0)+1}
  if(!delivered)failed++;
 });
 if(expired.size&&budget.canStart(1000)){
  try{dataOrThrow(await cloud().from('recall_push_subscriptions').delete().in('id',[...expired]).select('id').abortSignal(budget.signal()))}catch{ /* Pruning can retry next run. */ }
 }
 return {checked:ready.length,sent,marked,failed,deferred:batch.deferred+eligible.length-ready.length,failureReasons};
}
