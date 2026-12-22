import {setTimeout as pause} from 'node:timers/promises'

// Use a bounded native event wait after an unconfirmed action. A notification
// only shortens the time to the next scan. It is never evidence of success.
export async function waitForEffect({watch,window,signal,left,elapsed,attempt,stats,ceiling=1600,maxStep=Infinity}) {
  signal.throwIfAborted()
  const limit=Math.floor(Math.min(left(),ceiling-elapsed,maxStep,12+16*Math.min(3,attempt)))
  if(limit<1)return false
  const start=performance.now()
  stats.effectWaits=(stats.effectWaits??0)+1
  const result=await watch({op:'taskWait',window,quietMs:10,maxMs:limit})
  if(result?.stopped)throw Object.assign(Error('Control ended.'),{code:'stopped',stopped:result.stopped})
  signal.throwIfAborted()
  if(!result || result.error || result.skipped || result.displayReset ||
      result.completed!==1 || result.foreground!==window)
    throw Object.assign(Error('The foreground changed while waiting for the effect.'),{code:'window'})
  const event=result.results?.[0]
  const wake=event?.active===true && event.changed===true
  if(wake)stats.effectEvents=(stats.effectEvents??0)+1
  // Limit rescans on progress noise and fall back to a timer if hooks are disabled.
  const until=wake?Math.min(limit,12+Math.min(attempt,8)*4):limit
  const remaining=Math.min(left(),Math.ceil(until-(performance.now()-start)))
  if(remaining>0)await pause(remaining,undefined,{signal})
  left()
  stats.effectWaitMs=(stats.effectWaitMs??0)+Math.round(performance.now()-start)
  return true
}

// One fresh loading observation buys one wait. Only a new scan can establish readiness.
export async function waitForPage({watch,window,signal,left,elapsed,attempt=0,stats={},ceiling=3500}) {
  const start=performance.now()
  signal?.throwIfAborted()
  const maxMs=Math.floor(Math.min(left(),ceiling-elapsed,30+20*Math.min(attempt,3)))
  if(!(maxMs>0)) return

  stats.loadingWaits=(stats.loadingWaits??0)+1
  try {
    let delay=maxMs
    if(watch) {
      const r=await watch({op:'taskWait',window,quietMs:16,maxMs})
      if(r?.stopped) throw Object.assign(Error('Control ended.'),{code:'stopped',stopped:r.stopped})
      signal?.throwIfAborted()
      if(r?.error || r?.skipped || r?.displayReset || r?.completed!==1 || r.foreground!==window)
        throw Object.assign(Error('The foreground window or wait result was not confirmed.'),{code:'window'})
      const event=r.results?.[0]
      if(event?.active===true && event.changed===true) {
        stats.loadingEvents=(stats.loadingEvents??0)+1
        // Throttle repeated progress events, even when each burst goes quiet.
        delay=Math.min(maxMs,20+10*Math.min(attempt,4))
      }
    }
    // A disabled hook falls back to a timer. Charge time already spent on the wire.
    const remaining=Math.min(left(),Math.ceil(delay-(performance.now()-start)))
    if(remaining>0) await pause(remaining,undefined,{signal})
    signal?.throwIfAborted()
    left()
  } finally {
    stats.loadingWaitMs=(stats.loadingWaitMs??0)+Math.round(performance.now()-start)
  }
}
