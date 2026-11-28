import 'server-only';
import webpush from 'web-push';
import {DispatchBudget} from './dispatchBudget';

// web-push's timeout is a socket-inactivity timeout. Generate the same encrypted
// payload/VAPID headers, but send with an absolute abortable fetch deadline so
// DNS, TLS and response waits cannot hold a cron invocation indefinitely.
export async function deliverPush(subscription:webpush.PushSubscription,payload:string,budget:DispatchBudget,ttl?:number){
 const details=webpush.generateRequestDetails(subscription,payload,ttl===undefined?{}:{TTL:ttl});
 const cleanup=new AbortController();
 try{
  const result=await fetch(details.endpoint,{
   method:details.method,headers:details.headers,
   body:details.body?new Uint8Array(details.body):undefined,
   signal:AbortSignal.any([budget.signal(4000),cleanup.signal]),
   redirect:'error',
  });
  if(!result.ok)throw Object.assign(new Error('Push service rejected delivery'),{statusCode:result.status});
 }finally{cleanup.abort()}
}
