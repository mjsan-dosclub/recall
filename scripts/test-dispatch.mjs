import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';
import http from 'node:http';
import {createECDH,randomBytes} from 'node:crypto';
import ts from 'typescript';
import webpush from 'web-push';
import {DispatchBudget,dispatchWorkers} from '../src/lib/dispatchBudget.ts';
import {reminderAt} from '../src/lib/reminders.ts';
import {dailySummaryMessage} from '../src/lib/dailySummary.ts';
import {pushReasons,pushFailureCode,countFailure} from '../src/lib/pushFailures.ts';
const failureHelpers={pushReasons,pushFailureCode,countFailure};

function load(file,dependencies){
 const exports={};
 const source=ts.transpileModule(readFileSync(file,'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true}}).outputText;
 vm.runInNewContext(source,{exports,require(name){if(name==='server-only')return {};if(name in dependencies)return dependencies[name];throw Error('Unexpected dependency '+name)},AbortController,AbortSignal,Uint8Array,TextDecoder,Date,performance,fetch,Map,Set,console});
 return exports;
}
const keys=webpush.generateVAPIDKeys();webpush.setVapidDetails('mailto:fixture@example.invalid',keys.publicKey,keys.privateKey);
const ecdh=createECDH('prime256v1');ecdh.generateKeys();
const subscription=endpoint=>({endpoint,keys:{auth:randomBytes(16).toString('base64url'),p256dh:ecdh.getPublicKey().toString('base64url')}});
const {deliverPush}=load('src/lib/pushDelivery.ts',{'web-push':webpush,'./dispatchBudget':{DispatchBudget},'./pushFailures':failureHelpers});
const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));
// Real encrypted request generation + real abortable loopback HTTP transport.
let captured,aborted=false;
const server=http.createServer((req,res)=>{
 if(req.url==='/stall'){req.on('close',()=>{aborted=true});return}
 if(req.url==='/bad-jwt'){res.writeHead(403);res.end(JSON.stringify({reason:'BadJwtToken',private:'must not appear in errors'}));return}
 if(req.url==='/untrusted'){res.writeHead(403);res.end(JSON.stringify({reason:'private-endpoint-token'}));return}
 if(req.url==='/oversized'){res.writeHead(403);res.end('x'.repeat(5000));return}
 const chunks=[];req.on('data',chunk=>chunks.push(chunk));req.on('end',()=>{captured={method:req.method,headers:req.headers,body:Buffer.concat(chunks)};res.writeHead(req.url==='/expired'?410:201);res.end()});
});
await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
const base=`http://127.0.0.1:${server.address().port}`;
try{
 await deliverPush(subscription(base+'/ok'),'private fixture',new DispatchBudget(1000),86400);
 assert.equal(captured.method,'POST');assert.equal(captured.headers.ttl,'86400');assert.match(captured.headers.authorization,/^vapid /);assert.equal(captured.headers['content-encoding'],'aes128gcm');assert(!captured.body.includes(Buffer.from('private fixture')));
 await assert.rejects(deliverPush(subscription(base+'/expired'),'fixture',new DispatchBudget(1000)),error=>error.statusCode===410);
 await assert.rejects(deliverPush(subscription(base+'/bad-jwt'),'fixture',new DispatchBudget(1000)),error=>pushFailureCode(error)==='http_403_BadJwtToken'&&!JSON.stringify(error).includes('must not appear'));
 for(const path of ['/untrusted','/oversized'])await assert.rejects(deliverPush(subscription(base+path),'fixture',new DispatchBudget(1000)),error=>pushFailureCode(error)==='http_403'&&!JSON.stringify(error).includes('private-endpoint-token'));
 const start=performance.now();await assert.rejects(deliverPush(subscription(base+'/stall'),'fixture',new DispatchBudget(80)));assert(performance.now()-start<600);
 await pause(20);assert(aborted,'absolute deadline must close the stalled request');
 console.log('PASS encrypted push/VAPID headers, expired status and actual stalled transport cancellation');
}finally{server.closeAllConnections();await new Promise(resolve=>server.close(resolve))}

let clock=0,active=0,peak=0;
const budget=new DispatchBudget(12000,()=>clock);
const batch=await dispatchWorkers(Array.from({length:30},(_,i)=>i),budget,async()=>{peak=Math.max(peak,++active);await pause(1);clock+=1500;active--});
assert(peak<=4);assert(batch.deferred>0);assert.equal(batch.started+batch.deferred,30);
assert.throws(()=>new DispatchBudget(0).signal(),/deadline/);
console.log('PASS bounded concurrency stops claiming work before the deadline');

function database(tables,claims=[]){
 const calls=[],finishes=[];
 const db={from:table=>query(table),rpc:(name,args)=>query(name,args)};
 function query(table,args){
  let operation='select',values,signal;
  const filters=[];
  const q={select(){return q},eq(k,v){filters.push(row=>row[k]===v);return q},in(k,v){filters.push(row=>v.includes(row[k]));return q},is(k,v){filters.push(row=>(row[k]??null)===v);return q},not(k,_op,v){filters.push(row=>row[k]!==v);return q},lte(k,v){filters.push(row=>row[k]<=v);return q},order(){return q},limit(){return q},update(v){operation='update';values=v;return q},delete(){operation='delete';return q},abortSignal(s){signal=s;return q},then(resolve,reject){
   return Promise.resolve().then(()=>{
    assert(signal instanceof AbortSignal,'every database operation must have an abort signal');signal.throwIfAborted();calls.push({table,operation,args});
    if(table==='recall_claim_daily_summaries'){assert.equal(args.p_limit,20);return {data:claims,error:null}}
    if(table==='recall_finish_daily_summary'){finishes.push(args);return {data:true,error:null}}
    const rows=(tables[table]||[]).filter(row=>filters.every(filter=>filter(row)));
    if(operation==='update')rows.forEach(row=>Object.assign(row,values));
    if(operation==='delete')tables[table]=tables[table].filter(row=>!rows.includes(row));
    return {data:rows,error:null};
   }).then(resolve,reject);
  }};
  return q;
 }
 return {db,calls,finishes};
}
const dataOrThrow=result=>{if(result.error||result.data===null)throw Error('Database failure');return result.data};
const past=new Date(Date.now()-60000).toISOString(),future=new Date(Date.now()+7200000).toISOString();
const action=(id,user,due=past)=>({id,user_id:user,contact_id:user==='a'?'contact-a':null,title:'Fixture',due_at:due,time_specified:1,reminder_minutes:0,status:'pending',notified_at:null});
const tables={
 recall_actions:[action('success','a'),action('slow','b'),action('expired','c'),action('disabled','d'),action('no-subscription','e'),action('future','a',future),{...action('date-only','a'),time_specified:0},{...action('lead-time','a',new Date(Date.now()+1200000).toISOString()),reminder_minutes:30}],
 recall_user_settings:['a','b','c','d','e'].map(user_id=>({user_id,push_enabled:user_id!=='d'})),
 recall_contacts:[{id:'contact-a',name:'Account A'}],
 recall_push_subscriptions:['a','b','c'].map(user_id=>({id:'sub-'+user_id,user_id,subscription_json:{endpoint:user_id}})),
};
const fixture=database(tables),payloads=[];
const push=async(sub,text)=>{payloads.push({endpoint:sub.endpoint,text:JSON.parse(text)});if(sub.endpoint==='b')throw Error('timeout');if(sub.endpoint==='c')throw Object.assign(Error('gone'),{statusCode:410})};
const deps={'./cloud':{cloud:()=>fixture.db,dataOrThrow},'./reminders':{reminderAt},'./dispatchBudget':{DispatchBudget,dispatchWorkers},'./pushDelivery':{deliverPush:push},'./pushFailures':failureHelpers};
const {dispatchIndividualReminders}=load('src/lib/reminderDispatch.ts',deps);
const result=await dispatchIndividualReminders(new DispatchBudget());
assert.equal(result.failureReasons.http_410,1);assert(result.failureReasons.push_error>0);assert.equal(result.failureReasons.no_subscription,1);assert.equal(result.checked,5);assert.equal(result.sent,2);assert.equal(result.marked,2);
assert(tables.recall_actions[0].notified_at);assert.equal(tables.recall_actions[1].notified_at,null);assert.equal(tables.recall_actions[2].notified_at,null);
assert(!tables.recall_push_subscriptions.some(row=>row.user_id==='c'));assert(tables.recall_push_subscriptions.some(row=>row.user_id==='b'));
assert.equal(payloads.find(p=>p.endpoint==='a').text.title,'Follow up with Account A');assert.equal(payloads.find(p=>p.endpoint==='b').text.title,'Follow-up reminder');
assert.equal(payloads.length,4);assert(payloads.some(row=>row.text.tag==='lead-time'));assert.equal(fixture.calls.filter(call=>call.table==='recall_push_subscriptions'&&call.operation==='select').length,1);
console.log('PASS opt-out/date-only/future filtering, scoped payloads, batched subscription reads, success marking and retry/pruning semantics');

const claim=user_id=>({user_id,summary_date:'2026-11-28',claim_token:'lease-'+user_id,today_count:1,overdue_count:0,undated_count:0});
const dailyDb=database({recall_push_subscriptions:['a','b'].map(user_id=>({id:'sub-'+user_id,user_id,subscription_json:{endpoint:user_id}}))},[claim('a'),claim('b'),claim('c')]);
const {dispatchDailySummaries}=load('src/lib/dailySummaryDispatch.ts',{'./cloud':{cloud:()=>dailyDb.db,dataOrThrow},'./dailySummary':{dailySummaryMessage},'./dispatchBudget':{DispatchBudget,dispatchWorkers},'./pushDelivery':{deliverPush:push},'./pushFailures':failureHelpers});
const summary=await dispatchDailySummaries(new DispatchBudget());assert.equal(summary.sent,1);assert.equal(summary.failed,2);assert.equal(summary.failureReasons.no_subscription,1);
assert.equal(dailyDb.finishes.find(row=>row.p_user_id==='a').p_delivered,true);assert.equal(dailyDb.finishes.find(row=>row.p_user_id==='b').p_delivered,false);assert.equal(dailyDb.finishes.find(row=>row.p_user_id==='a').p_claim_token,'lease-a');
assert(payloads.some(row=>row.text.tag==='daily-followups-2026-11-28'));
console.log('PASS summary claim tokens, failure retries, unchanged notification tags and durable success finalization');

// Simulate a stalled PostgREST query that only settles when actually aborted.
let dbAborted=false;
const stalled={from(){const q=new Proxy({},{get(_target,key){if(key==='abortSignal')return signal=>new Promise(resolve=>{signal.addEventListener('abort',()=>{dbAborted=true;resolve({data:null,error:{message:'aborted'}})},{once:true})});return ()=>q}});return q}};
const blocked=load('src/lib/reminderDispatch.ts',{...deps,'./cloud':{cloud:()=>stalled,dataOrThrow}});
await Promise.all([assert.rejects(blocked.dispatchIndividualReminders(new DispatchBudget(50))),pause(80)]);assert(dbAborted);
console.log('PASS stalled database requests abort instead of consuming the function limit');

assert.equal(pushFailureCode({name:'TimeoutError',message:'private'}),'request_timeout');
assert.equal(pushFailureCode({name:'TypeError',cause:{code:'CERT_HAS_EXPIRED'}}),'network_CERT_HAS_EXPIRED');
assert.equal(pushFailureCode({statusCode:403,reason:'private input',message:'private body'}),'http_403');
console.log('PASS failure codes contain only numeric HTTP status, allowlisted reasons and safe network categories');
