// A wall-clock deadline shared by database work and push delivery. Abort the
// underlying request rather than racing it against a timer and leaving it alive.
export class DispatchBudget {
 private deadline:number;
 private clock:()=>number;
 constructor(milliseconds=24000,clock=()=>performance.now()){this.clock=clock;this.deadline=clock()+milliseconds}
 remaining(){return Math.max(0,Math.floor(this.deadline-this.clock()))}
 canStart(reserve=5000){return this.remaining()>reserve}
 signal(maximum=4000){
  const remaining=this.remaining();
  if(!remaining)throw new Error('Dispatch deadline reached');
  return AbortSignal.timeout(Math.min(remaining,maximum));
 }
}

export async function dispatchWorkers<T>(items:T[],budget:DispatchBudget,work:(item:T)=>Promise<void>,concurrency=4){
 let next=0;
 await Promise.all(Array.from({length:Math.min(concurrency,items.length)},async()=>{
  while(next<items.length&&budget.canStart())await work(items[next++]);
 }));
 return {started:next,deferred:items.length-next};
}
