import timers from 'node:timers/promises'

// Only for a required second observation of a newly reached destination.
// Compare view to the planning snapshot. Even a scan that FINISHES after
// inference may have started earlier. Always read again before dispatch.
// Both callbacks close over the caller's signal and deadline.
export async function overlapDecision({decide,read,signal,stats,delayMs=0}){
  signal?.throwIfAborted()
  if(!Number.isFinite(delayMs) || delayMs<0 || delayMs>2147483647)
    throw new RangeError('Invalid stability delay')

  const gap=delayMs>0 ? new AbortController() : null
  const start=performance.now()
  let decided,scanning,scanned
  async function infer(){
    const decision=await decide()
    decided=performance.now()
    return decision
  }
  async function observe(){
    if(gap){
      const stop=signal ? AbortSignal.any([signal,gap.signal]) : gap.signal
      await timers.setTimeout(Math.ceil(delayMs),undefined,{signal:stop})
    }
    signal?.throwIfAborted()
    scanning=performance.now()
    const view=await read()
    scanned=performance.now()
    return view
  }

  const pending=[infer(),observe()]
  let result
  try {
    result=await Promise.all(pending)
  } catch(error){
    gap?.abort() // Skip a pending delay on inference failure.
    await Promise.allSettled(pending)
    signal?.throwIfAborted()
    throw error
  }
  signal?.throwIfAborted()
  if(stats){
    stats.overlapCount=(stats.overlapCount??0)+1
    stats.overlapMs=(stats.overlapMs??0)+Math.max(0,Math.min(decided,scanned)-scanning)
    stats.overlapGapMs=(stats.overlapGapMs??0)+Math.min(Math.ceil(delayMs),decided-start)
    stats.overlapWaitMs=(stats.overlapWaitMs??0)+Math.max(0,scanned-decided)
  }
  const [decision,view]=result
  return {decision,view}
}
