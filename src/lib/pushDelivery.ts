import 'server-only';
import webpush from 'web-push';
import {DispatchBudget} from './dispatchBudget';
import {pushReasons} from './pushFailures';

async function rejectionReason(response:Response){
 // The same request deadline covers this bounded read. An unrecognized or
 // oversized error body is discarded, never returned or logged.
 const reader=response.body?.getReader();if(!reader)return undefined;
 let bytes=0,text='';
 try{
  while(true){const part=await reader.read();if(part.done)break;bytes+=part.value.length;if(bytes>4096)return undefined;text+=new TextDecoder().decode(part.value)}
  const reason=JSON.parse(text)?.reason;
  return typeof reason==='string'&&pushReasons.has(reason)?reason:undefined;
 }catch{return undefined}finally{void reader.cancel().catch(()=>{})}
}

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
  if(!result.ok)throw Object.assign(new Error('Push service rejected delivery'),{statusCode:result.status,reason:await rejectionReason(result)});
 }finally{cleanup.abort()}
}
