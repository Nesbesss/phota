// Read-only scheduling hints. Even a stable changed view needs its own action
// postcondition and a fresh owner check before dispatch.
import {setTimeout as sleep} from 'node:timers/promises'

export const profiles = Object.freeze({
  type:     Object.freeze({gapMs:8, maxGapMs:24, quietMs:16, idleMs:45, timeoutMs:350}),
  click:    Object.freeze({gapMs:14, maxGapMs:48, quietMs:40, idleMs:140, timeoutMs:1400}),
  navigate: Object.freeze({gapMs:22, maxGapMs:96, quietMs:90, idleMs:450, timeoutMs:3200}),
  dialog:   Object.freeze({gapMs:12, maxGapMs:48, quietMs:35, idleMs:180, timeoutMs:1800})
})

// Supply raw 8-bit luma summaries from capture, never compressed JPEG bytes.
function pixels(value) {
  if (!(value instanceof Uint8Array) || !value.length) throw TypeError('Expected a nonempty luma sample')
  return value
}

export function changed(a,b,level=8) {
  if (pixels(a).length !== pixels(b).length) throw Error('Sample size changed')
  let count=0
  for (let i=0;i<a.length;i++) if (Math.abs(a[i]-b[i])>level) count++
  return count
}

// Legacy 120x84 summaries use 60x42 tiles. Sum four absolute differences
// instead of differencing means so opposing changes cannot cancel out.
const tileCount=60*42
export function difference(a,b) {
  if (a.owner!==b.owner || a.width!==b.width || a.height!==b.height ||
      pixels(a.pixels).length!==tileCount*4 || pixels(b.pixels).length!==tileCount*4)
    throw Error('Observation context changed')
  const u=a.pixels,v=b.pixels
  let count=0
  for (let y=0;y<84;y+=2) for (let x=0;x<120;x+=2) {
    const i=y*120+x,j=i+120
    if (Math.abs(u[i]-v[i])+Math.abs(u[i+1]-v[i+1])+
        Math.abs(u[j]-v[j])+Math.abs(u[j+1]-v[j+1])>=30) count++
  }
  return count
}

// A normalized ratio for other sample sizes (96x64 in the field trials).
export function frameDiff(a,b,level=8) {
  return changed(a,b,level)/a.length
}

function observation(value) {
  if (typeof value==='string' || typeof value==='number') value={fingerprint:value}
  if (value instanceof Uint8Array) value={pixels:value}
  if (value?.frame?.pixels) value={...value,...value.frame,frame:value.frame.frame}
  const fingerprint=value?.fingerprint ?? value?.uia
  const data=value?.pixels ?? (value?.frame instanceof Uint8Array ? value.frame : undefined)
  const delta=value?.pixelDelta ?? value?.frameDelta
  if (fingerprint==null && data==null && delta==null) throw Error('Missing observation')
  if (fingerprint!=null && typeof fingerprint!=='string' && !Number.isFinite(fingerprint))
    throw TypeError('Expected a UIA fingerprint')
  if (delta!=null && !(Number.isFinite(delta) && delta>=0 && delta<=1))
    throw RangeError('Expected a normalized pixelDelta')
  const id=typeof value.frame==='number' ? value.frame : value.frameId
  if (id!=null && !Number.isSafeInteger(id)) throw Error('Invalid frame number')
  // Capture workers can reuse their buffer on the next tick.
  return {fingerprint,pixels:data==null ? undefined : new Uint8Array(pixels(data)),delta,id,
    owner:value.owner,width:value.width,height:value.height}
}

function differs(a,b,o,motion=false) {
  if (a.fingerprint!==b.fingerprint || a.width!==b.width || a.height!==b.height ||
      a.pixels?.length!==b.pixels?.length) return true
  if (!a.pixels) return false
  if (a.pixels.length===tileCount*4)
    return difference(a,b)>=(motion ? Math.min(3,o.minTiles) : o.minTiles)
  return frameDiff(a.pixels,b.pixels,o.level)>=o.threshold
}

// Compare against both the pre-action view and the start of the quiet span.
// This catches slow fades whose individual steps are smaller than the threshold.
function stability(before,o,checkFrame=true) {
  let first=before==null ? null : observation(before)
  let last=first,anchor=first,since,wasChanged=false,deltaSeen=false
  return (value,at)=>{
    const current=observation(value)
    if (last && last.owner!==current.owner) throw Error('Observation owner changed')
    if (checkFrame && last?.id!=null && !(current.id>last.id)) throw Error('Stale frame')
    first??=current
    const moving=current.delta>=o.threshold
    deltaSeen ||= moving
    const changed=deltaSeen || differs(first,current,o)
    const reset=since==null || moving || wasChanged!==changed ||
      differs(last,current,o,changed) || differs(anchor,current,o,changed)
    if (reset) { since=at; anchor=current }
    last=current
    wasChanged=changed
    return {changed,reset,quietFor:at-since}
  }
}

const defaults={level:8,threshold:60/(96*64),minTiles:7}
export function tracker(before,{quietMs=75,...options}={}) {
  // Replays can reuse the same fixture at multiple timestamps. Only the
  // live probe loop also requires strictly increasing capture IDs.
  const update=stability(before,{...defaults,...options},false)
  let previous=-1
  return (frame,at)=>{
    if (!Number.isFinite(at) || at<=previous) throw Error('Frame order changed')
    previous=at
    const state=update(frame,at)
    return state.changed && state.quietFor>=quietMs
  }
}

/**
 * probe(signal) returns a UIA fingerprint, Uint8Array, or
 * {fingerprint, pixels?, pixelDelta?, owner?, frame?, width?, height?}.
 * pixelDelta is a caller-computed ratio from the previous frame. Pass raw
 * summaries for reversion detection. Supply before for fast first-probe wins.
 * Use requireChange and/or ready(sample,signal) for delayed loading states.
 * Workflow ctx.profile selects the action and ctx.ms caps the whole wait.
 * On timeout sample holds the last complete observation, possibly undefined.
 */
export async function waitUntilSettled(probe,options={}) {
  const action=options.action ?? options.profile ?? 'click'
  if (!Object.hasOwn(profiles,action)) throw RangeError('Unknown settle action')
  const o={...defaults,...profiles[action],...options}
  const {now=()=>performance.now(),pause=sleep,signal,ready}=o
  const timeoutMs=Math.min(o.timeoutMs,o.ms??Infinity)
  signal?.throwIfAborted()
  if (![o.gapMs,o.maxGapMs,o.quietMs,o.idleMs,timeoutMs].every(n=>Number.isFinite(n) && n>=0) ||
      o.gapMs<1 || o.maxGapMs<o.gapMs || timeoutMs>2147483647 ||
      !(o.threshold>0 && o.threshold<=1) || !Number.isInteger(o.minTiles) || o.minTiles<1 ||
      !Number.isFinite(o.level) || o.level<0 || o.level>255) throw RangeError('Invalid settle options')
  const update=stability(o.before,o)
  const start=now(),elapsed=()=>now()-start
  let sample,probes=0,changed=false
  const result=reason=>({settled:reason!=='timeout',changed,probes,elapsedMs:Math.round(elapsed()),reason,sample})
  if (!timeoutMs) return result('timeout')

  const deadline=new AbortController()
  const active=signal ? AbortSignal.any([signal,deadline.signal]) : deadline.signal
  const timer=setTimeout(()=>deadline.abort(),timeoutMs)
  let cancel
  const interrupted=new Promise((_,reject)=>{
    cancel=()=>reject(active.reason)
    active.addEventListener('abort',cancel,{once:true})
  })
  async function run() {
    let gap=o.gapMs
    while (elapsed()<timeoutMs) {
      active.throwIfAborted()
      probes++
      const next=await probe(active)
      active.throwIfAborted()
      const at=elapsed()
      if (at>=timeoutMs) break
      const state=update(next,at)
      sample=next
      changed=state.changed
      const remaining=Math.max(o.quietMs-state.quietFor,changed ? 0 : o.idleMs-at)
      if (remaining<=0 && (changed || !o.requireChange) && (!ready || await ready(next,active)===true)) {
        active.throwIfAborted()
        if (elapsed()>=timeoutMs) break
        return result(changed ? 'stable' : 'idle')
      }
      active.throwIfAborted()
      if (state.reset) gap=o.gapMs
      const delay=Math.min(timeoutMs-elapsed(),gap,remaining>0 ? Math.ceil(remaining) : Infinity)
      if (delay<=0) break
      await pause(delay,undefined,{signal:active})
      gap=Math.min(o.maxGapMs,Math.ceil(gap*1.5))
    }
    return result('timeout')
  }
  try {
    return await Promise.race([interrupted,run()])
  } catch (error) {
    signal?.throwIfAborted()
    if (deadline.signal.aborted) return result('timeout')
    throw error
  } finally {
    clearTimeout(timer)
    active.removeEventListener('abort',cancel)
  }
}
