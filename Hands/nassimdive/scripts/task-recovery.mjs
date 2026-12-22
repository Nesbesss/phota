// A per-task ledger of successful input dispatches. No I/O, model calls, retries
// or persisted control values. A refusal asks the calling operator to inspect.
import {requestedMessage} from './verify-action.mjs'
const ok=Object.freeze({ok:true})
const normalize=s=>String(s??'').normalize('NFKC').toLowerCase().replace(/\s+/g,' ').trim()
const full=v=>v?.complete===true && !v.limited && !v.pageMissing
const target=r=>[r.type,r.name,r.context??'']
const controls=new Set(['Button','MenuItem','SplitButton','Hyperlink'])
const activate=(action,focused)=>action.op==='click'?action.row:
  action.op==='key' && ['space','enter'].includes(action.keys)?focused:undefined
const observe=v=>v.rows.map(r=>[...target(r),r.observed?r.value:null,r.toggle,r.selected])
// Ignore ephemeral scan IDs, screen coordinates and focus churn on mouse clicks.
// Keyboard focus matters for tabbing between fields.
const fingerprint=({action,view,focused})=>JSON.stringify([action.op,action.keys,action.text,
  action.row?.key,action.op==='key'?focused?.key:null,observe(view)])
const negative=/\b(?:fail(?:ed|ure)?|error|invalid|required|denied|unable|couldn't|cannot|can't|not|unsuccessful|cancelled|canceled|pending|queued|unsent|retry|declined|rejected|offline|incomplete|insufficient|unsaved)\b|^(?:please wait|saving|processing|sending|uploading|loading|working|updating)\b|(?:\.\.\.|…)$/i
const verbs=[
  [/\b(?:send|reply|forward)\b/,/\b(?:sent|delivered|forwarded)\b/],
  [/\b(?:pay|payment)\b/,/\bpaid\b|\bpayment (?:completed?|successful|received)\b/],
  [/\b(?:place (?:the |an )?order|order now|buy|purchase|checkout|check out)\b/,/\b(?:order (?:placed|confirmed)|purchase completed?)\b/],
  [/\b(?:delete|erase|remove|discard)\b/,/\b(?:deleted|removed|discarded|erased)\b/],
  [/\b(?:publish|post)\b/,/\b(?:published|posted)\b/],
  [/\bsubmit\b/,/\bsubmitted\b/],
  [/\bshare\b/,/\bshared\b/],
  [/\bsave\b/,/\bsaved\b/],
  [/\bapply\b/,/\bapplied\b/],
  [/\bcreate\b/,/\bcreated\b/],
  [/\barchive\b/,/\barchived\b/],
  [/\bapprove\b/,/\bapproved\b/],
  [/\b(?:ship|dispatch)\b/,/\b(?:shipped|dispatched)\b/],
  [/\bresolve\b/,/\bresolved\b/],
  [/\bupdate\b/,/\bupdated\b/],
]
const verb=s=>verbs.find(([pattern])=>pattern.test(s))
const messageRequest=/^(?:(?:please|can you|could you|would you) )*(?:dm|text|message|e-?mail|reply to|forward)\b/
const status=/\bmark\b.*?\b(?:as )?([a-z]+)$/i
const requested=goal=>normalize(goal)
  .replace(/"[^"]*"|“[^”]*”/g,'')
  .replace(/\b(?:do not|don't|never|without)\s+[^.,;]+/g,'')

function writeFor({action,focused,commit,changing},goal) {
  const row=activate(action,focused)
  const name=controls.has(row?.type)?normalize(row.name):''
  const explicit=/^(?:save|apply|create|submit|send|post|remove|delete|publish|archive|mark|resolve|ship|update|approve)\b/.test(name)
  if(!commit && !(name && (changing || explicit))) return
  const kind=verb(name)??(action.keys==='enter'?(messageRequest.test(goal)?verb('send'):verb(goal)):undefined)
  const mark=name.match(status)?.[1]
  const proof=mark?new RegExp('\\b'+mark+'\\b'):kind?.[1]
  return {name,kind,proof}
}

// Removal is also observable without a toast when exactly one uniquely named
// control disappears from a stable list and every other peer remains.
function removed({view,write},after) {
  if(!/^remove .+/.test(write.name) || view.title!==after.title) return false
  const collect=v=>v.rows.filter(r=>controls.has(r.type) && !r.cut && /^remove /i.test(r.name))
    .map(r=>normalize(r.name)).sort()
  const pre=collect(view),post=collect(after)
  return pre.length>=2 && pre.includes(write.name) && new Set(pre).size===pre.length &&
    JSON.stringify(pre.filter(s=>s!==write.name))===JSON.stringify(post)
}
function freshLabels(before,after) {
  const old=new Set(before.rows.filter(r=>r.type==='Text').map(r=>normalize(r.name)))
  return after.rows.filter(r=>r.type==='Text' && !old.has(normalize(r.name)))
}
const words=s=>s.match(/[\p{L}\p{N}]+(?:[-._@/][\p{L}\p{N}]+)*/gu)??[]
const neutral=/^(?:your|the|was|is|has|have|been|successfully|marked|as|message|changes|settings|preferences)$/
function confirmed(entry,v,goal) {
  if(!full(entry.view) || !full(v)) return false
  const labels=freshLabels(entry.view,v)
  if(labels.some(r=>r.cut || negative.test(r.name))) return false
  if(removed(entry,v)) return true
  const {proof,name}=entry.write
  if(!proof) return false
  const known=new Set(words(goal+' '+name))
  // Do not let a generic receipt mask a second receipt for another target.
  // A name in a message body is never evidence of its destination.
  const receipts=labels.filter(r=>proof.test(normalize(r.name)))
  return receipts.length>0 && receipts.every(r=>{
    const s=normalize(r.name).replace(/[.!]$/,'')
    const match=proof.exec(s)
    if(!match || /[?]|\b(?:if|when|until|will|should|before|after|previously|last|history|searches|drafts|ready|be)\b/.test(s)) return false
    // The subject must also belong to this operation. "Draft saved" after
    // sending and "Someone else deleted" after removing a user are unrelated.
    if(words(s.slice(0,match.index)).some(w=>!neutral.test(w) && !known.has(w))) return false
    const suffix=s.slice(match.index+match[0].length).trim().replace(/^for /,'')
    if(!suffix || suffix==='successfully') return true
    if(entry.write.kind===verb('send')) {
      const recipient=requestedMessage(goal)?.name
      return !!recipient && suffix==='to '+recipient
    }
    const parts=words(suffix)
    if(!parts.length || !parts.every(w=>known.has(w))) return false
    // A creation summary can reorder independent form values.
    return match[0]==='created' || goal.includes(suffix)
  })
}
function remainingItem(goal,view) {
  const match=/\b(?:except(?: for)?|keep only)\s+(?:the\s+)?(?:["“]([^"”]+)["”]|([^.,;!?]+))/i.exec(goal)
  if(!match) return true
  const remaining=view.rows.filter(r=>controls.has(r.type) && /^remove /i.test(r.name))
  return remaining.length===1 && !remaining[0].cut && normalize(remaining[0].name)==='remove '+(match[1]??match[2]).trim()
}
function alreadySatisfied(v,goal) {
  const boxes=v.rows.filter(r=>r.type==='CheckBox' && goal.includes(normalize(r.name)))
  if(boxes.length!==1) return false
  const [box]=boxes
  const name=normalize(box.name)
  const g=goal.replace(/[.!?]$/,'').replace(/^please /,'').replace(/"/g,'')
  return ['On','Off'].includes(box.toggle) && [
    'turn '+box.toggle.toLowerCase()+' '+name,'turn '+name+' '+box.toggle.toLowerCase(),
    (box.toggle==='On'?'enable ':'disable ')+name
  ].includes(g)
}

// A changed field can be an unrelated user edit or delayed UI validation.
// Never silently put an old value back. A wizard step may legitimately hide
// the field. Only compare values actually read from the app on the same page.
function conflictingFill(fills,after) {
  return after.rows.some(field=>{
    const prior=fills.get(field.key)
    if(!prior || prior.title!==after.title) return false
    return field.observed ? field.value!==prior.text || field.long : prior.observed
  })
}

export function createRecovery(rawGoal) {
  const goal=normalize(rawGoal),intent=requested(rawGoal)
  const seen=new Set(),writes=[],fills=new Map()
  let last,failed=false
  const refuse=(code,reason,uncertainWrite=false)=>({ok:false,code,reason,uncertainWrite})
  const unresolved=()=>refuse('unverified-write','An action ran without a clear confirmation. Inspect the result before any further input. Do not repeat the action.',true)
  return {
    get hasWrite(){return writes.length>0},
    failed(step){
      failed=true
      if(step) seen.add(fingerprint(step))
    },
    before(step) {
      if(last?.write && !confirmed(last,step.view,goal)) return unresolved()
      if(conflictingFill(fills,step.view))
        return refuse('changed-field','A field read back differently after input. Inspect it before making any changes.')
      const write=writeFor(step,intent)
      if(write && !full(step.view)) return refuse('partial-target','The target list is incomplete. Inspect the window before committing.')
      if(write && writes.some(w=>!write.name || w.name===write.name || w.kind===write.kind &&
        !(w.name.startsWith('remove ') && write.name.startsWith('remove '))))
        return refuse('repeat-write','A matching action already ran. Inspect its result without repeating it.')
      if(seen.has(fingerprint(step)))
        return refuse('cycle','The same action returned to the same controls. Inspect the app before continuing.')
      return ok
    },
    record(step) {
      seen.add(fingerprint(step))
      const write=writeFor(step,intent)
      if(write) {
        writes.push(write)
        // A confirmed submission may clear the form.
        fills.clear()
      }
      if(step.action.op==='fill') fills.set(step.action.row.key,
        {title:step.view.title,text:step.action.text,observed:step.action.row.observed})
      last={...step,write}
      failed=false
      return ok
    },
    done(view) {
      if(last?.write && !confirmed(last,view,goal)) return unresolved()
      if(!full(view) || !view.rows.length)
        return refuse('partial-result','The final view is incomplete. Inspect the result.')
      if(failed) return refuse('failed-input','The last attempted input failed. Inspect the app before reporting success.')
      if(!last) return alreadySatisfied(view,goal)?ok:refuse('no-evidence','No action ran and the requested state is unverified.')
      const required=messageRequest.test(intent)?verb('send'):verb(intent)
      if(required && !writes.some(w=>w.kind===required ||
          (required===verb('create') && w.kind===verb('save')) ||
          (required===verb('resolve') && w.proof?.test('resolved')) ||
          (required===verb('ship') && w.proof?.test('shipped'))))
        return refuse('missing-write','The requested change has no matching submission. Inspect the remaining steps.')
      if(writes.some(w=>w.name.startsWith('remove ')) && !remainingItem(goal,view))
        return refuse('unverified-remainder','The remaining items do not match the requested exception. Inspect the list.')
      if(last.write) return ok
      const {action,view:prior}=last
      if(freshLabels(prior,view).some(r=>negative.test(r.name)))
        return refuse('negative-result','The application reported a problem or is still working.')
      if(action.op==='fill') {
        const field=view.rows.find(r=>r.key===action.row.key)
        if(!field?.observed || field.long || field.value!==action.text)
          return refuse('unverified-field','The app did not confirm the value of the field.')
      } else if(activate(action,last.focused)?.type==='CheckBox') {
        const box=activate(action,last.focused)
        const current=view.rows.find(r=>r.key===box.key)
        if(!['On','Off'].includes(box.toggle) || current?.toggle!==(box.toggle==='On'?'Off':'On'))
          return refuse('unverified-switch','The switch did not visibly change to the requested state.')
      } else if(JSON.stringify(observe(prior))===JSON.stringify(observe(view))) {
        return refuse('no-change','No result was visible beyond focus or selection of a window.')
      }
      if(conflictingFill(fills,view))
        return refuse('changed-field','An earlier field changed before completion. Inspect the result.')
      return ok
    }
  }
}
