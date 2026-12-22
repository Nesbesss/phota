import {chord,decision,destructiveKey,titleHint} from './plan.mjs'

const label={type:'string',minLength:1,maxLength:180}
const question={...label,maxLength:320}
export const flowSchema={
  type:'object',additionalProperties:false,required:['window','frame','steps'],
  description:'Live single-window workflow. Reacquire one exact enabled accessible name at each step. Never repeat input on failure.',
  properties:{
    window:{type:'integer',minimum:1},frame:{type:'integer',minimum:1},
    ms:{type:'integer',minimum:200,maximum:20000,description:'Total wait budget. Default 12000 ms.'},
    steps:{type:'array',minItems:1,maxItems:16,items:{type:'object',additionalProperties:false,properties:{
      click:label,wait:label,fill:label,text:{type:'string',minLength:1,maxLength:4000},
      replace:{type:'boolean'},enter:{type:'boolean'},toggle:label,on:{type:'boolean'},
      key:{...label,description:'Single shortcut, first step only.'},check:question,when:question
    },description:'Choose one of click, wait, fill with text, toggle with on, first key, or visual check. Optional when adds a visual condition before an exact target.'}}
  }
}
const fields={click:['when'],wait:['when'],fill:['text','replace','enter','when'],toggle:['on','when'],key:[],check:[]}
const valid=(s,max)=>typeof s==='string' && s.trim()===s && s.length>0 && s.length<=max && !/[\x00-\x1f\x7f-\x9f\ud800-\udfff]/u.test(s)
export function compileFlow(spec,shot) {
  if (!spec || typeof spec!=='object' || Object.keys(spec).some(k=>!Object.hasOwn(flowSchema.properties,k)) ||
      !shot || spec.window!==shot.window || spec.frame!==shot.frame) throw Error('Use the latest live window and frame.')
  const {steps,ms=12000}=spec
  if (!Number.isInteger(ms) || ms<200 || ms>20000 || !Array.isArray(steps) || !steps.length || steps.length>16)
    throw Error('Use 1–16 steps with a deadline of 200–20000 ms.')
  return {...spec,ms,steps:steps.map((step,i)=>{
    const op=Object.keys(fields).find(k=>Object.hasOwn(step??{},k))
    if (!op || !valid(step[op],op==='check'?320:180) || Object.keys(step).some(k=>k!==op && !fields[op].includes(k)) ||
        (step.when!==undefined && !valid(step.when,320)) ||
        (op==='toggle' && typeof step.on!=='boolean') || (op==='key' && i!==0) ||
        (op==='fill' && (!valid(step.text,4000) || ['replace','enter'].some(k=>step[k]!==undefined && typeof step[k]!=='boolean'))))
      throw Error('Invalid workflow step '+(i+1)+'. Check the action, options and exact name.')
    if (op==='key') {
      chord(step.key,true)
      if (destructiveKey(step.key)) throw Error(titleHint(step.key))
    }
    return {...step,op}
  })}
}

// Scans and visual checks can be repeated before input. Never retry a press,
// submission, or partially completed field. Feedback omits field contents.
export async function executeFlow(spec,{feed,send,sync,stopped}) {
  const {window,frame,steps,ms}=spec
  const start=performance.now(),until=start+ms
  const flow={steps:[],inputs:0}
  const out={flow,completed:0}
  const remaining=()=>{
    if(stopped()) throw Error('Control stopped.')
    const left=Math.floor(until-performance.now())
    if (left<1) throw Error('Workflow deadline reached.')
    return left
  }
  async function issue(action,revision) {
    remaining()
    const r=await send({...action,window},revision,until)
    if (r.error || r.skipped || r.stopped || r.completed!==1 || r.foreground!==window)
      throw Error(r.error || r.skipped || r.stopped || 'Unexpected focus or incomplete action.')
    if (action.op!=='until') flow.inputs++
    return r
  }
  async function visual(question) {
    feed.ask(question)
    while (remaining()) {
      if (!await feed.wait(()=>feed.error || feed.answer?.match===true,until))
        throw Error('No visual match before the deadline.')
      if (feed.error) throw Error(feed.error)
      const observed=feed.answer?.frame
      await sync()
      if (observed && feed.answer?.frame===observed) return observed
    }
  }
  async function locate(title,required) {
    for (;;) {
      if (remaining()<50) throw Error('Timed out resolving a control.')
      const revision=feed.latest.frame
      if (required && required!==revision) throw Error('View changed after visual check.')
      const guard={op:'until',window,title,ms:Math.min(5000,remaining())}
      const r=await issue(guard,revision)
      const {reason,control}=decision(guard,r)
      if (reason) throw Error(reason)
      await sync()
      if (revision===feed.latest.frame) return {revision,control,item:r.results[0].controls[0]}
      if (required) throw Error('View changed while finding the requested control.')
    }
  }
  try {
    await sync()
    if (feed.latest.frame!==frame) throw Error('Stale workflow frame.')
    for (const [index,step] of steps.entries()) {
      flow.attempting=index+1
      const {op}=step
      const summary={op}
      remaining()
      if (op==='key') await issue({op,keys:step.key},frame)
      else if (op==='check') summary.matchedFrame=await visual(step.check)
      else {
        const observed=step.when ? await visual(step.when) : undefined
        const {revision,control,item}=await locate(step[op],observed)
        const click=()=>issue({op:'click',control,...(op==='fill' && {editOnly:true})},revision)
        if(op==='click') await click()
        if(op==='fill') {
          if (item.type!=='Edit') throw Error('Expected an editable field.')
          await click()
          const fieldInput=async action=>{
            await sync()
            await issue({...action,control},feed.latest.frame)
          }
          if(step.replace) await fieldInput({op:'key',keys:'ctrl+a'})
          await fieldInput({op:'text',text:step.text})
          if(step.enter) await fieldInput({op:'key',keys:'enter'})
        }
        if(op==='toggle') {
          if(!['On','Off'].includes(item.toggle)) throw Error('Control has no definite toggle state.')
          const desired=step.on?'On':'Off'
          if(item.toggle===desired) summary.alreadySet=true
          else {
            await click()
            const end=Math.min(until,performance.now()+1600)
            while ((await locate(step.toggle)).item.toggle!==desired) {
              if(performance.now()>=end) throw Error('Could not confirm toggle state.')
              await feed.wait(()=>false,performance.now()+40)
            }
          }
          summary.toggle=desired
        }
      }
      flow.steps.push(summary)
      delete flow.attempting
      out.completed++
    }
    if(!['check','wait','toggle'].includes(steps.at(-1).op))
      await sync(Math.min(600,remaining()))
  } catch(e) { out.error=e.message }
  flow.ms=Math.round(performance.now()-start)
  return out
}
