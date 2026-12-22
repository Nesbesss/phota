import {chord} from './plan.mjs'
import {compactControls} from './sequences.mjs'
import {setTimeout as pause} from 'node:timers/promises'
import {createHash} from 'node:crypto'
import {decide} from './decide.mjs'

const id={type:'integer',minimum:1,maximum:2147483647}
const label={type:'string',minLength:1,maxLength:180}
const bool={type:'boolean'}
const role={...label,maxLength:40,pattern:'^[A-Za-z]+$'}
const text={type:'string',minLength:1,maxLength:4000}
const question={...label,maxLength:320}
const region={type:'array',minItems:4,maxItems:4,items:{type:'integer',minimum:0,maximum:4096},
  description:'[x,y,width,height] in the original client image. Never desktop coordinates.'}
const object=(properties,required=[])=>({type:'object',additionalProperties:false,properties,required})
const visual={visual:{anyOf:[question,{type:'array',minItems:1,maxItems:8,items:question}]},region,hard:bool}
const ui={ui:label,type:role,enabled:bool,focused:bool,on:bool,selected:bool,selection:label,value:{...text,minLength:0}}
const expectSchema={description:'A string requires the entire enabled UI name. For a partial informational result on a snapshot, use {text:"phrase"} to check one containing visible label. Never use it for authorization. Other checks include filled, chosen, exact OCR and visual questions.',
  anyOf:[label,object(ui,['ui']),object({filled:{const:true,type:'boolean'}},['filled']),
    object({text:label},['text']),
    object({chosen:{const:true,type:'boolean'}},['chosen']),
    object({ocr:question,region},['ocr']),object(visual,['visual']),
    object({ui:label,...visual},['ui','visual'])]}
const branchSchema=object({click:label,type:role,when:object(visual,['visual'])},['click'])
const stepSchema=object({
  click:label,fill:{...label,description:'Exact field name. Type defaults to Edit or may be ComboBox for a writable field.'},
  text,replace:bool,enter:bool,toggle:label,on:bool,wait:label,
  choose:{...label,description:'Exact native menu item. Requires from and type ComboBox or Button on a snapshot.'},from:label,
  key:label,target:label,type:role,expect:expectSchema,when:object(visual,['visual']),fallback:branchSchema,
  ms:{type:'integer',minimum:100,maximum:20000}
})
stepSchema.description='One action and expect per step. Use wait or expect alone to observe. Fallback is an alternative named click before any input, never a retry. Optional target binds a shortcut to a focused control.'
const compactStep={type:'array',minItems:2,maxItems:3,
  items:{anyOf:[text,bool,object({text:label},['text'])]},
  description:'["fill" or "replace",field,value], ["toggle",checkbox,boolean], ["radio",name], ["choose",combo,option] verify state. ["button",name,exactResultName or {"text":"phrase"}] requires a result.'}
export const objectiveSchema={
  ...object({window:id,frame:id,goal:{...label,maxLength:500},
    inspectAfter:{...bool,description:'Snapshot only. Request named controls after success. Failed named checks already return a safe inspection when available.'},
    ms:{type:'integer',minimum:200,maximum:60000,description:'Total deadline, default 12000 ms or 1000 ms per step if longer.'},
    steps:{type:'array',minItems:1,maxItems:32,items:{anyOf:[stepSchema,compactStep]}}},['goal','window','frame','steps']),
  description:'Group predictable steps on one inspected client. Example steps [["fill","City","Amman"],["button","Preview","Preview ready"]].'
}

const int=(v,min,max)=>Number.isInteger(v) && v>=min && v<=max
const literal=(s,max,empty=false)=>typeof s==='string' && (empty || s.length>0) && s.length<=max &&
  !/[\x00-\x1f\x7f-\x9f\u2028\u2029\ud800-\udfff]/u.test(s)
const name=(s,max=180)=>literal(s,max) && s.trim()===s
const normalize=s=>s.trim().replace(/\s+/gu,' ')
const phrase=s=>typeof s==='string' && s.length<=180 && name(normalize(s))
const has=(obj,key)=>Object.hasOwn(obj,key)
const shape=(o,keys)=>o!==null && typeof o==='object' && !Array.isArray(o) &&
  [null,Object.prototype].includes(Object.getPrototypeOf(o)) &&
  Object.keys(o).every(k=>keys.includes(k) && o[k]!==undefined)
const flags=(o,keys)=>keys.every(k=>!has(o,k) || typeof o[k]==='boolean')
const typed=o=>!has(o,'type') || (name(o.type,40) && /^[A-Za-z]+$/.test(o.type))
function requireThat(value,message='Unexpected fields or invalid values.') {
  if(!value) throw Error(message)
}
function validateRegion(v,shot) {
  if(has(v,'region')) {
    const r=v.region
    requireThat(Array.isArray(r) && r.length===4 && Array.from(r).every((n,i)=>int(n,i<2?0:1,4096)) &&
      r[0]+r[2]<=shot.width && r[1]+r[3]<=shot.height,'Crop must fit the observed client image.')
  }
}
function visualCheck(v,shot) {
  requireThat(shape(v,Object.keys(visual)) && flags(v,['hard']))
  const qs=Array.isArray(v.visual)?v.visual:[v.visual]
  requireThat(int(qs.length,1,8) && Array.from(qs).every(q=>name(q,320)),'Use 1–8 visual questions.')
  validateRegion(v,shot)
  return {...v,visual:qs}
}
function condition(e,step,shot) {
  if(typeof e==='string') e={ui:e}
  requireThat(e!==null && typeof e==='object','Each action requires an expect postcondition.')
  if(has(e,'text')) {
    requireThat(shape(e,['text']) && phrase(e.text),'Use one nonempty phrase in expect.text only.')
    return {text:normalize(e.text)}
  }
  if(has(e,'filled')) {
    requireThat(shape(e,['filled']) && e.filled===true && step.fill && !step.enter,
      'Use filled:true only with a fill without Enter.')
    return {ui:step.fill,type:step.type,value:step.text}
  }
  if(has(e,'chosen')) {
    requireThat(shape(e,['chosen']) && e.chosen===true && step.choose && step.type==='ComboBox',
      'Use chosen:true only with an exact ComboBox choice.')
    return {ui:step.from,type:'ComboBox',selection:step.choose}
  }
  if(has(e,'visual')) {
    if(!has(e,'ui')) return visualCheck(e,shot)
    requireThat(name(e.ui),'Use an exact accessible label before a visual alternative.')
    const {ui,...check}=e
    return {ui,...visualCheck(check,shot)}
  }
  if(has(e,'ocr')) {
    requireThat(shape(e,['ocr','region']) && name(e.ocr,320),'Use one exact OCR line.')
    validateRegion(e,shot)
    return e
  }
  requireThat(shape(e,Object.keys(ui)) && name(e.ui) && typed(e) && flags(e,['enabled','focused','on','selected']) &&
    (!has(e,'value') || literal(e.value,4000,true)) && (!has(e,'selection') || name(e.selection)),
    'Use an exact UI name and valid state predicates.')
  if(has(e,'value')) {
    requireThat(!has(e,'type') || ['Edit','ComboBox'].includes(e.type),'Value comparison requires an Edit or ComboBox.')
    e.type??='Edit'
  }
  return e
}
const fields={
  click:['type','when','fallback'],fill:['text','replace','enter','type'],toggle:['on','type'],
  key:['target','type'],wait:['type'],choose:['from','type'],check:[]
}
// A short step is only syntax. It still passes through all the ordinary
// validation, target binding, batching and postcondition checks below.
function expandCompact(step) {
  const [op,name,arg]=step
  requireThat(step.length===(op==='radio'?2:3),'Check the compact step length. Buttons require a result.')
  switch(op) {
    case 'fill': case 'replace':
      return {fill:name,text:arg,...(op==='replace' && {replace:true}),expect:{filled:true}}
    case 'toggle': return {toggle:name,type:'CheckBox',on:arg,expect:{ui:name,type:'CheckBox',on:arg}}
    case 'radio': return {click:name,type:'RadioButton',expect:{ui:name,type:'RadioButton',selected:true}}
    case 'choose': return {from:name,type:'ComboBox',choose:arg,expect:{chosen:true}}
    case 'button':
      requireThat(typeof arg==='string' || (shape(arg,['text']) && has(arg,'text')),
        'Supply an exact result name or {text:"phrase"} for the button.')
      return {click:name,type:'Button',expect:arg}
    default: throw Error('Unknown compact step. Use fill, replace, toggle, radio, choose or button.')
  }
}
function compileStep(s,shot) {
  if(Array.isArray(s)) s=expandCompact(s)
  requireThat(shape(s,Object.keys(stepSchema.properties)))
  const op=['click','fill','toggle','key','wait','choose'].find(k=>has(s,k))??'check'
  requireThat(shape(s,['expect','ms',...(op==='check'?[]:[op]),...fields[op]]) && typed(s) &&
    (op==='check' || name(s[op])) && flags(s,['replace','enter','on']) && (!has(s,'ms') || int(s.ms,100,20000)))
  if(op==='wait') {
    requireThat(!has(s,'expect'),'A wait is already a check. Use expect alone for a state predicate.')
    s.expect={ui:s.wait,...(s.type && {type:s.type})}
  }
  if(op==='key') {
    chord(s.key,true)
    requireThat(!has(s,'target')? !s.type : name(s.target),'Use an exact focused target for a guarded shortcut.')
  }
  if(op==='fill') {
    s.type??='Edit'
    requireThat(['Edit','ComboBox'].includes(s.type),'Fill requires an Edit or editable ComboBox.')
    requireThat(literal(s.text,4000),'Use 1–4000 characters without line breaks or control codes.')
  }
  if(op==='toggle') requireThat(has(s,'on'),'A toggle requires a boolean on state.')
  if(op==='choose') requireThat(name(s.from) && ['ComboBox','Button'].includes(s.type),
    'A native choice requires the exact control name in from and type ComboBox or Button.')
  const e=condition(s.expect,s,shot)
  if(op==='toggle' && e.ui===s.toggle && has(e,'on'))
    requireThat(e.on===s.on,'A toggle cannot request and verify opposite states.')
  if(op==='choose' && s.type==='ComboBox' && e.ui===s.from && has(e,'selection'))
    requireThat(e.selection===s.choose,'The expected selection must match the requested option.')
  if(s.when) s.when=visualCheck(s.when,shot)
  else requireThat(!has(s,'when'))
  if(has(s,'fallback')) {
    const f=s.fallback
    requireThat(shape(f,Object.keys(branchSchema.properties)) && name(f.click) && typed(f) &&
      f.click.toLowerCase()!==s.click.toLowerCase() && !!s.when===has(f,'when'),
      'Fallback needs a distinct named click. Supply both visual conditions or neither.')
    if(s.when) {
      f.when=visualCheck(f.when,shot)
      requireThat(JSON.stringify(s.when.region)===JSON.stringify(f.when.region) && !!s.when.hard===!!f.when.hard &&
        s.when.visual.length+f.when.visual.length<=8,'Branch questions must share a crop and fit one batch.')
    }
  }
  // Treat an explicit equality on this field just like its filled shorthand.
  // Extra predicates (e.g. focus) still need their own bound observation.
  const sameField=op==='fill' && !s.enter && e.type===s.type && has(e,'value') &&
    e.ui.toLowerCase()===s.fill.toLowerCase()
  const filled=sameField && e.value===s.text && Object.keys(e).every(k=>['ui','type','value'].includes(k))
  const quickMismatch=op==='click' && s.ms===undefined && typeof s.expect==='string'
  return {...s,op,sameField,filled,expect:e,...(quickMismatch && {quickMismatch:true}),ms:s.ms??(e.visual || s.when?7000:3000)}
}

// A form group ends at a submission, navigation, wait or independent outcome.
// Only the original, uniquely bound field can satisfy these checks.
function formTarget(s,trackChoices=false) {
  if(s.filled) return {ui:s.fill,type:s.type}
  if(trackChoices && s.op==='choose' && s.type==='ComboBox' &&
     s.expect.ui===s.from && s.expect.type===s.type && s.expect.selection===s.choose)
    return {ui:s.from,type:s.type}
  if(s.op==='toggle' && s.expect.ui===s.toggle && s.expect.type===s.type && s.expect.on===s.on &&
     Object.keys(s.expect).every(k=>['ui','type','on'].includes(k))) return {ui:s.toggle,type:s.type}
}

// Compile a private copy of the entire request, including paths that might not
// execute. No screen text, provider output or late mutation can add actions.
export function compileObjective(input,shot) {
  requireThat(shape(input,Object.keys(objectiveSchema.properties)) && JSON.stringify(input).length<=100000,
    'Invalid objective fields or size.')
  const spec=structuredClone(input)
  requireThat(shot && int(spec.window,1,id.maximum) && int(spec.frame,1,id.maximum) &&
    spec.window===shot.window && spec.frame===shot.frame,'Use the latest delivered image or control inspection of this window.')
  requireThat(name(spec.goal,500) && flags(spec,['inspectAfter']) && Array.isArray(spec.steps) && int(spec.steps.length,1,32) &&
    (!has(spec,'ms') || int(spec.ms,200,60000)),'Use a goal, 1–32 steps and 200–60000 ms.')
  const steps=Array.from(spec.steps,(s,i)=>{
    try { return compileStep(structuredClone(s),shot) }
    catch(e) {throw Error('Objective step '+(i+1)+'. '+e.message)}
  })
  if(shot.namesOnly) requireThat(steps.every(s=>!s.when && !s.expect.visual && !s.expect.ocr &&
    (s.op!=='key' || s.target)),
    'A control inspection supports named steps and targeted keys only. Use a client shot for visual checks or general shortcuts.')
  return {window:spec.window,frame:spec.frame,ms:spec.ms??Math.max(12000,steps.length*1000),steps,
    ...(shot.namesOnly && {namesOnly:true}),...(spec.inspectAfter && {inspectAfter:true})}
}

function validInspection(r,window,pid,frame,allowWhitespace=false) {
  return shape(r,['window','pid','frame','controls']) && r.window===window && r.pid===pid &&
    int(r.frame,1600000001,id.maximum) && r.frame!==frame &&
    Array.isArray(r.controls) && int(r.controls.length,1,80) && Array.from(r.controls).every(c=>
      shape(c,['type','name','enabled','focused','selected','toggle']) &&
      (allowWhitespace?phrase(c.name):name(c.name)) &&
      has(c,'type') && typed(c) && flags(c,['enabled','focused','selected']) &&
      (!has(c,'toggle') || ['On','Off','Indeterminate'].includes(c.toggle)))
}

// The host may explicitly authorize one exact crop and question set. A tool
// caller has no such capability. A missing approval or key stays local.
export async function verifyObjectiveCrop(request,approveCrop,provider=decide) {
  const {image,questions,signal,timeoutMs,window,pid,region,hard}=request
  const unavailable={answers:questions.map(()=>null),source:'none'}
  if(signal.aborted) return unavailable
  let allowCloud=false
  if(hard && region && approveCrop) {
    const sha256=createHash('sha256').update(Buffer.from(image,'base64')).digest('hex')
    try {
      allowCloud=approveCrop(Object.freeze({window,pid,sha256,
        region:Object.freeze([...region]),questions:Object.freeze([...questions])}))===true
    } catch { /* A failed policy check cannot grant permission. */ }
  }
  if(signal.aborted) return unavailable
  try {
    const result=await provider({image,questions,signal,timeoutMs,allowCloud})
    if(signal.aborted || !['local','cloud','mixed'].includes(result?.source) ||
      (result.source!=='local' && !allowCloud)) return unavailable
    const answers=result.answers
    if(!Array.isArray(answers) || answers.length!==questions.length ||
      Array.from(answers).some(x=>x!==null && typeof x!=='boolean')) return unavailable
    // The decision adapter reports the first abstention as a batch error.
    // Preserve an earlier exact answer only for an explicit per-item null.
    // A branch or a single compound predicate still needs every answer.
    if(result.error && (!answers.includes(null) ||
      !['low-confidence','missing-confidence','unknown'].includes(result.error))) return unavailable
    return {answers:[...answers],source:result.source}
  } catch { return unavailable }
}

// Return the requested predicate, never a field's contents or the recognized
// screen text. The operator already has the questions and the original plan.
function summary(e) {
  if(!e) return undefined
  if(e.visual) return {ui:e.ui,visual:e.visual.length,region:e.region}
  if(e.ocr) return {ocr:true,region:e.region}
  const {value,selection,...result}=e
  return {...result,...(value!==undefined && {valueMatches:true}),...(selection!==undefined && {selectionMatches:true})}
}
// A state the control does not report yet is a miss, not a failure. Web
// lists (Discord's quick switcher) can expose a new row a moment before its
// selection state. The objective keeps checking until its deadline and then
// names the missing state in objective.missingState.
function matches(item,e,missing) {
  if(!item || item.enabled!==(e.enabled??true)) return false
  if(e.exactName && item.name!==e.ui) return false
  if(has(e,'focused') && item.focused!==e.focused) return false
  for(const [key,field,expected] of [['on','toggle',e.on?'On':'Off'],['selected','selected',e.selected],
    ['selection','selectionMatches',true],['value','valueMatches',true]]) {
    if(!has(e,key)) continue
    if(item[field]===undefined || item[field]===null) {
      missing?.(key)
      return false
    }
    if(item[field]!==expected) return false
  }
  return true
}

// Guarded driver methods are private to the controller. Tests can provide an
// in-memory driver, but tool arguments cannot supply callbacks or a backend.
export async function executeObjective(spec,{probe,send,signal,vision,live=false}) {
  const {window,frame,steps}=spec
  const started=performance.now(),end=started+spec.ms
  const objective={steps:[],inputs:0,checks:0,retries:0}
  const out={completed:0,objective}
  let until=end,token,pid,ticket,focusControl,step,index=0,phase='bind',checking,stopped
  let stepStart=0,enterSent=false,attemptedInput,miss,trackChoices=false,lookAhead=false,textCount=false
  function remaining() {
    if(signal.aborted || stopped) throw Error('Objective stopped.')
    const left=Math.floor(until-performance.now())
    if(left<1) throw Error('Objective deadline reached. Inspect before continuing.')
    return left
  }
  function response(r,input=false) {
    if(r?.stopped) stopped=r.stopped
    if(input && r?.completed===1) objective.inputs++
    if(stopped || signal.aborted) throw Error('Objective stopped.')
    if(r?.error || r?.skipped || r?.completed!==1 || r?.foreground!==window)
      throw Error(r?.error || r?.skipped || 'Unexpected focus change or incomplete operation.')
    if(!input && (r.results?.length!==1 || r.results[0]?.window!==window))
      throw Error('Missing guarded observation.')
    return r.results?.[0]
  }
  async function observe(mode,fields={}) {
    remaining()
    const r=response(await probe({mode,window,token,...fields}))
    objective.checks++
    remaining()
    return r
  }
  async function retry(ms=40) {
    objective.retries++
    await pause(Math.min(ms,remaining()),undefined,{signal})
    remaining()
  }
  async function scan(e,control,recheck=false) {
    const ahead=lookAhead && phase==='expect' && e===step.expect && !control && !recheck &&
      !e.visual && !e.ocr ? followingTargets(e) : undefined
    const r=recheck?await observe('recheck',{control,role:e.type}):
      control?await observe('control',{control,value:e.value,selection:e.selection}):
      await observe('scan',{title:e.ui,role:e.type,value:e.value,selection:e.selection,...(ahead && {ahead})})
    miss=undefined
    if(r.partial===true && r.changed===true) return {changed:true}
    const items=r.controls
    if(r.partial!==false || !Array.isArray(items) || items.some(c=>c?.truncated ||
       typeof c?.name!=='string' || c.name.toLowerCase()!==e.ui.toLowerCase() ||
       (e.type && c.type!==e.type) || typeof c.enabled!=='boolean' || !int(c.control,1,id.maximum)))
      throw Error('Incomplete or inconsistent UI observation.')
    if(items.length>1) throw Error('Ambiguous control name. Specify a unique name and type.')
    if(control && items[0]?.control!==control) throw Error('Form control identity changed. Inspect before continuing.')
    if(items[0]) focusControl=items[0].control
    // Read-only context for an operator after a complete miss. Never pass
    // these names to matching, branching or input, even if only one fits.
    if(!items.length && !control && !has(e,'value') && !has(e,'selection') && !e.visual &&
       e.ui.length>=3 && Array.isArray(r.related) && int(r.related.length,1,3) &&
       r.related.every(v=>shape(v,['type','name']) && name(v.name,96) &&
         ['Button','Hyperlink','Text','TreeItem','TabItem','ListItem'].includes(v.type) &&
         v.name.length>e.ui.length && v.name.toLowerCase().includes(e.ui.toLowerCase())))
      miss={predicate:e,related:r.related.map(({type,name})=>({type,name}))}
    return {item:items[0],ahead,targets:r.ahead}
  }
  async function find(e,alternative,control) {
    checking=e
    let mismatch
    for(;;) {
      const {item,changed,ahead,targets}=await scan(e,control)
      if(matches(item,e,key=>{objective.missingState=key})) {
        // Reuse only a complete observation that actually passed. The native
        // helper will re-read each bound identity and guard each real press.
        if(ahead && targets!==undefined) {
          if(ahead.length>1 || targets?.[0]?.type==='Button') {
            bindTargets(index+1,ahead,targets)
            if(ahead.length>1) through=index+1+ahead.length
            else objective.resolvedAhead=(objective.resolvedAhead??0)+1
          }
        }
        return {item}
      }
      // An exact string is never a substring check. If a different,
      // containing Text label persists after the last click, surface the
      // mismatch early. Explicit step deadlines and waits keep polling.
      const hint=!live && phase==='expect' && index===steps.length-1 && step.quickMismatch &&
        e===step.expect && miss?.predicate===e && miss.related.length===1 && miss.related[0]
      if(hint?.type==='Text') {
        if(mismatch?.name!==hint.name) mismatch={name:hint.name,since:performance.now()}
        else if(performance.now()-mismatch.since>=350)
          throw Error('A longer label contains the phrase, but the exact name is missing. Check the result before any further input. Use expect.text for informational phrases.')
      } else mismatch=undefined
      // A disabled or ambiguous primary must never authorize a different
      // press. Only a complete exact miss can select a named alternative.
      if(!changed && !item && alternative) {
        const other=await scan(alternative)
        if(matches(other.item,alternative)) return {item:other.item,alternate:true}
      }
      await retry(changed?20:40)
    }
  }
  const bindings=new Map()
  let through=0
  function fieldsAt(start) {
    const fields=[]
    // The native helper binds at most 16 targets per scan. A longer form
    // binds in consecutive groups as the objective reaches each one.
    for(let i=start;i<steps.length && fields.length<16;i++) {
      const field=formTarget(steps[i],trackChoices)
      if(!field) break
      fields.push(field)
    }
    return fields
  }
  function followingTargets(e) {
    const next=steps[index+1]
    if(!next || next.when || next.fallback) return
    if((next.op==='click' && (!next.type || next.type==='Button')) ||
       (next.op==='choose' && next.type==='Button')) {
      const ui=next.click??next.from
      if(ui!==e.ui) return [{ui,type:next.type}]
      return
    }
    const fields=fieldsAt(index+1)
    if(fields.length>1) return fields
  }
  function bindTargets(start,fields,items) {
    requireThat(Array.isArray(items) && items.length===fields.length,'Incomplete form binding.')
    for(const [offset,field] of fields.entries()) {
      const c=items[offset]
      requireThat(int(c?.control,1,id.maximum) && typeof c.name==='string' &&
        typeof c.type==='string' && !c.truncated && c.enabled!==false &&
        c.name.toLowerCase()===field.ui.toLowerCase() && (!field.type || c.type===field.type),
        'Inconsistent form binding.')
      bindings.set(start+offset,c.control)
    }
    if(fields.length>1) objective.boundFields=(objective.boundFields??0)+fields.length
  }
  async function prepareForm() {
    if(index<through) return
    const fields=fieldsAt(index)
    through=index+fields.length
    if(fields.length<2) return
    phase='target'
    checking=fields[0]
    const r=await observe('form',{fields})
    // Missing or initially disabled fields may appear in response to an
    // earlier action. Revert to fresh per-step searches in that case.
    if(r.available===false) return
    requireThat(r.available===true,'Incomplete form binding.')
    bindTargets(index,fields,r.fields)
  }
  async function recognize(e) {
    for(;;) {
      const r=await observe('ocr',{title:e.ocr,region:e.region})
      if(r.partial!==false || !Number.isInteger(r.count) || r.count<0 || r.count>1)
        throw Error('Ambiguous or incomplete OCR result.')
      if(r.count===1) {
        requireThat(int(r.ticket,1,id.maximum),'Missing OCR observation ticket.')
        const current=await observe('confirm',{ticket:r.ticket})
        if(current.current===true) {ticket=r.ticket;return}
      }
      await retry(100)
    }
  }
  // Adjacent read-only checks of the same pixels can share one provider
  // request. Never look past an action, a UIA-first check, a different
  // region or a change in permission. Branch answers stay in their own batch.
  let shared
  function extraChecks(e,questions) {
    const checks=[]
    if(phase!=='expect' || e.ui || e!==step.expect) return checks
    for(let i=index+1;i<steps.length;i++) {
      const s=steps[i],next=s.expect
      if(s.op!=='check' || !next.visual || next.ui || !!next.hard!==!!e.hard ||
          questions.length+next.visual.length>8 ||
          JSON.stringify(next.region)!==JSON.stringify(e.region)) break
      checks.push(next)
      questions.push(...next.visual)
    }
    return checks
  }
  async function picture(e,f) {
    const questions=[...e.visual,...(f?.visual??[])]
    const following=extraChecks(e,questions)
    let after,attempts=0
    if(shared?.checks[0]===e && shared.ticket===ticket) {
      const previous=shared
      shared=undefined
      if((await observe('confirm',{ticket})).current===true) {
        objective.sharedChecks=(objective.sharedChecks??0)+1
        const now=previous.answers.splice(0,e.visual.length)
        if(now.some(x=>typeof x!=='boolean')) throw Error('Visual verification unavailable or uncertain.')
        if(now.every(Boolean)) {
          previous.checks.shift()
          if(previous.checks.length) shared=previous
          return false
        }
        // A negative answer may become true during a transition. Wait for
        // actual pixel changes before spending another inference request.
        after=ticket
        attempts=1
      }
    }
    shared=undefined
    for(;;) {
      const crop=await observe('crop',{region:e.region,after})
      if(crop.unchanged===true && after) {await retry(100);continue}
      requireThat(crop.data && crop.readOnly===true && int(crop.ticket,1,id.maximum),'Missing verified visual crop.')
      if(++attempts>4) throw Error('Visual state did not stabilize.')
      after=crop.ticket
      objective.batches=(objective.batches??0)+1
      objective.questions=(objective.questions??0)+questions.length
      const answer=await vision({image:crop.data,questions,signal,timeoutMs:remaining(),
        window,pid,region:e.region,hard:e.hard===true})
      remaining()
      if(['local','cloud','mixed'].includes(answer?.source))
        (objective.sources??={})[answer.source]=(objective.sources?.[answer.source]??0)+1
      if(!Array.isArray(answer?.answers) || answer.answers.length!==questions.length ||
        Array.from(answer.answers).some((x,i)=>typeof x!=='boolean' &&
          !(following.length && i>=e.visual.length && x===null)))
        throw Error('Visual verification unavailable or uncertain.')
      const current=await observe('confirm',{ticket:after})
      if(current.current!==true) {await retry(20);continue}
      const yes=answer.answers.slice(0,e.visual.length).every(Boolean)
      const alternate=!!f && answer.answers.slice(e.visual.length).every(Boolean)
      if(yes && alternate) throw Error('Both visual alternatives matched.')
      if(yes || alternate) {
        ticket=after
        if(following.length) shared={ticket,checks:following,answers:answer.answers.slice(e.visual.length)}
        return alternate
      }
      await retry(100)
    }
  }
  // The count-only probe cannot mint a target or a reusable inspection.
  // Older helpers still require the complete, fresh names-only inspection.
  let lastInspection=frame,textSequence=0
  async function checkText(e) {
    const wanted=e.text.toLowerCase()
    for(;;) {
      if(textCount) {
        const r=await observe('text',{title:e.text})
        requireThat(r.pid===pid && r.sequence===++textSequence &&
          (r.partial===true && r.changed===true && shape(r,['window','pid','sequence','partial','changed']) ||
           r.partial===false && int(r.count,0,2) && shape(r,['window','pid','sequence','partial','count'])),
          'Incomplete or inconsistent text observation.')
        if(r.partial) {await retry(20);continue}
        requireThat(r.count<=1,'Ambiguous visible text. Use a more specific phrase or exact name.')
        if(r.count===1) return
        await retry()
        continue
      }
      const r=await observe('inspect')
      requireThat(validInspection(r,window,pid,frame,true) && r.frame!==lastInspection,
        'Incomplete or inconsistent text observation.')
      lastInspection=r.frame
      const matches=r.controls.filter(c=>c.type!=='Window' && normalize(c.name).toLowerCase().includes(wanted))
      requireThat(matches.length<=1,'Ambiguous visible text. Use a more specific phrase or exact name.')
      if(matches.length===1) return
      await retry()
    }
  }
  async function verify(e) {
    phase='expect'
    checking=e
    // Only the operator can explicitly give an alternative for an inaccessible
    // result label. A disabled, partial or ambiguous UIA result is not a miss.
    if(e.visual && e.ui) {
      let grace=objective.inputs>stepStart
      for(;;) {
        const {item,changed}=await scan(e)
        if(changed) {await retry(20);continue}
        // UIA can trail a delivered press by a frame. Give the exact name
        // one more chance before requesting a model for a transient miss.
        if(!item && grace && remaining()>250) {grace=false;await retry(30);continue}
        if(!item) break
        if(item.enabled) return
        return find({ui:e.ui})
      }
    }
    if(e.visual) return picture(e)
    if(e.ocr) return recognize(e)
    if(e.text) return checkText(e)
    return find(e)
  }
  async function input(a,extra={}) {
    const guarded=a.control && checking?.ui && !step.when && !step.fallback && !ticket &&
      (a.op==='click' || (step.op==='fill' && (a.op==='text' || ['ctrl+home','ctrl+shift+end'].includes(a.keys))))
    for(let n=0;;n++) {
      phase='input'
      remaining()
      const enter=a.op==='key' && /(?:^|\+)(?:enter|return)$/i.test(a.keys)
      const recipient=step.recipient && (enter || step.op==='click') ? step.recipient : undefined
      const r=await send({...a,window},{token,ticket,until,...extra,...(recipient && {recipient})})
      // Delivery and the resulting foreground are independent. Record the
      // packet before response() can fail on focus, cancellation or timeout.
      if(enter && r?.completed===1) enterSent=true
      if(r?.attempted===true && r.completed!==1)
        attemptedInput=enter?'enter':a.op
      // A native, single-use proof of no dispatched button/key/text packet is
      // required. Error strings, partial counts and planner fields cannot opt in.
      if(guarded && n<2 && r?.completed===0 && r.foreground===window && !r.stopped && !signal.aborted &&
         !r.rejected && !r.skipped && !Object.hasOwn(r,'attempted') &&
         r.error && ['redraw','hover'].includes(r.undispatched)) {
        phase='recheck'
        await retry(n?105:65)
        const {item}=await scan(checking,a.control,true)
        requireThat(item?.enabled===true && (a.op==='click' || item.focused===true) &&
          (extra.toggleBefore===undefined || extra.toggleBefore===item.toggle),
          'The original live control is no longer in the required state.')
        objective.revalidated=(objective.revalidated??0)+1
        if(r.undispatched==='hover') objective.hoverChanges=(objective.hoverChanges??0)+1
        continue
      }
      response(r,true)
      ticket=undefined
      remaining()
      return
    }
  }
  async function act(s,ready) {
    const {op}=s
    if(op==='check' || op==='wait') return
    phase='target'
    if(op==='key') {
      const item=s.target && (await find({ui:s.target,type:s.type,focused:true,...(s.exactTarget && {exactName:true})})).item
      return input({op,keys:s.key,...(item && {control:item.control})})
    }
    if(op==='choose') {
      const target={ui:s.from,type:s.type}
      const {item}=await find(target,undefined,bindings.get(index))
      phase='input'
      remaining()
      const r=await send({op:'objectiveChoice',window,control:item.control,title:s.choose,role:s.type},
        {token,ticket,until})
      if(int(r?.choiceInputs,0,2)) objective.inputs+=r.choiceInputs
      const result=response(r)
      requireThat(result.chosen===true && (r.choiceInputs===2 ||
        (s.type==='ComboBox' && r.choiceInputs===0 && result.already===true)),
        'Native selection incomplete. Inspect the menu and original control.')
      if(r.choiceInputs===0)(objective.alreadySet??=[]).push(index+1)
      else ticket=undefined
      remaining()
      if(s.type==='ComboBox') {
        const same=s.expect.ui===s.from && s.expect.type===s.type && s.expect.selection===s.choose
        if(trackChoices) {
          phase='expect'
          await find(same?s.expect:{...target,selection:s.choose},undefined,item.control)
          if(same) return true
        } else if(!same) await verify({...target,selection:s.choose})
      }
      return
    }
    const alt=s.fallback && {ui:s.fallback.click,type:s.fallback.type}
    let target={ui:s[op],type:s.type},alternate=false
    if(s.when) {
      phase='when'
      checking=s.when
      alternate=await picture(s.when,s.fallback?.when)
      if(alternate) target=alt
      phase='target'
    }
    checking=target
    const binding=bindings.get(index)
    // A preceding expect may already have resolved the next named button.
    // Consume that exact identity once. Native code resolves it again and
    // checks name, owner, visibility, enabled state and hit before the press.
    const found=ready?{item:ready}:await find(target,s.when?undefined:alt,binding)
    if(ready) {
      focusControl=ready.control
      objective.resolvedAhead=(objective.resolvedAhead??0)+1
    }
    if(alternate || found.alternate) (objective.fallbacks??=[]).push(index+1)
    const {item}=found,{control}=item
    if(op==='toggle') {
      const desired=s.on?'On':'Off'
      if(!['On','Off'].includes(item.toggle)) throw Error('Expected a definite toggle state.')
      if(item.toggle!==desired) await input({op:'click',control},{toggleBefore:item.toggle})
      else {
        (objective.alreadySet??=[]).push(index+1)
        if(formTarget(s)) return true
      }
      // A redraw may replace a single toggle with another bearing the same
      // name. Only the control we acted on can prove the requested change.
      const own=s.expect.ui===s.toggle && s.expect.on===s.on
      phase='expect'
      await find(own?s.expect:{...target,on:s.on},undefined,control)
      if(own) return true
      return
    }
    if(op==='fill' && s.replace && s.filled && !s.enter) {
      // "Set this field to X" is idempotent. A field that already holds the
      // exact text receives no click, selection or typing at all.
      phase='beforeFill'
      const initial=await observe('initial',{control,value:s.text})
      requireThat(typeof initial.valueMatches==='boolean','Cannot establish the original field value.')
      if(initial.valueMatches) {
        (objective.alreadySet??=[]).push(index+1)
        return true
      }
    }
    let exact=op==='fill' && !s.replace && (s.enter || (s.sameField && s.expect.value===s.text))
    let same=false,replace=s.replace
    if(exact) {
      phase='beforeFill'
      const initial=await observe('initial',{control,value:s.text})
      requireThat(typeof initial.empty==='boolean' && typeof initial.valueMatches==='boolean' &&
        !(initial.empty && initial.valueMatches),'Cannot establish the original field value.')
      same=initial.valueMatches
      if(!same && !initial.empty && s.filled && !s.enter) {
        // filled:true already states the whole final value, so other text in
        // the field has to go. Replace it instead of failing the objective.
        // A fill that presses Enter still refuses to overwrite, so a draft
        // the user typed is never submitted or discarded.
        replace=true
        exact=false
        ;(objective.replaced??=[]).push(index+1)
      } else requireThat(same || initial.empty,'Field already contains different text. Inspect it before using replace:true.')
      if(same) {
        (objective.alreadySet??=[]).push(index+1)
        if(s.filled) return true
      }
    }
    if(!same || s.enter || (s.expect.focused===true && !item.focused))
      await input({op:'click',control,...(op==='fill' && {editOnly:true})},exact?{value:same?s.text:''}:{})
    if(op!=='fill') return
    if(replace) {
      // Some classic Windows Edit controls ignore Ctrl+A. Select the entire
      // value using the same guarded range as the snapshot replace sequence.
      await input({op:'key',keys:'ctrl+home',control})
      await input({op:'key',keys:'ctrl+shift+end',control})
    }
    if(!same) await input({op:'text',text:s.text,control},exact?{value:''}:{})
    if(s.enter || s.filled) {
      phase=s.enter?'beforeEnter':'expect'
      checking={...target,focused:true,value:s.text}
      for(;;) {
        const field=await observe('field',{control,value:s.text})
        if(field.focused!==true) throw Error('Edit lost focus during verification.')
        if(field.valueMatches===true) break
        await retry(25)
      }
      if(s.filled) return true
      await input({op:'key',keys:'enter',control},{value:s.text})
    }
    if(s.sameField) {
      phase='expect'
      await find(s.expect,undefined,control)
      return true
    }
  }
  try {
    const bound=await observe('bind',{frame,...(spec.namesOnly && {namesOnly:true})})
    requireThat(int(bound.token,1,id.maximum) && int(bound.pid,1,id.maximum),'Invalid window binding.')
    ;({token,pid}=bound)
    trackChoices=bound.trackChoices===true
    textCount=bound.textCount===true
    lookAhead=bound.ahead===true && bound.forms===true
    let ready
    for([index,step] of steps.entries()) {
      until=Math.min(end,performance.now()+step.ms)
      stepStart=objective.inputs
      enterSent=false
      attemptedInput=undefined
      miss=undefined
      checking=undefined
      focusControl=undefined
      if(bound.forms===true) await prepareForm()
      const proved=await act(step,ready)
      const result=proved===true ? undefined : await verify(step.expect)
      const next=steps[index+1]
      ready=next?.op==='click' && !next.when && !next.fallback && result?.item?.enabled===true &&
        next.click===step.expect.ui && next.type===step.expect.type ? result.item : undefined
      remaining()
      objective.steps.push(step.op)
      out.completed++
    }
  } catch(e) {
    out.error=e.message
    objective.failed={step:index+1,phase,expect:summary(checking??step?.expect),inputs:objective.inputs-stepStart,
      ...(enterSent && {enterSent:true}),...(attemptedInput && {attemptedInput})}
  }
  if(!live && (spec.inspectAfter || objective.failed) && token && !stopped && !signal.aborted) {
    // This is a distinct observation, never a retry or an alternative success
    // condition. Do not return a new token on ambiguous input delivery.
    const eligible=!objective.failed || (['target','expect'].includes(phase) && (checking?.ui || checking?.text) &&
      !checking.visual && !has(checking,'value') && !has(checking,'selection') && !attemptedInput)
    if(eligible && performance.now()<end) {
      try {
        const r=response(await probe({mode:'inspect',window,token}))
        objective.checks++
        if(performance.now()<end && validInspection(r,window,pid,frame) && r.frame!==lastInspection) {
          // Validate the complete native observation *before* shortening it.
          // The new frame is valid for names only, never a coordinate or key
          // without an independently resolved, focused target.
          out.inspection=objective.failed
            ? {window,pid,frame:r.frame,...compactControls(r.controls)}
            : r
          if(miss && checking===miss.predicate && objective.failed) {
            const confirmed=miss.related.filter(v=>r.controls.some(c=>c.name===v.name && c.type===v.type))
            if(confirmed.length) objective.failed.related=confirmed
          }
        }
      } catch { /* The original step outcome is independent of inspection. */ }
    }
    if(!out.inspection) out.inspectionSkipped=true
  }
  // If no safe names-only view was available, preserve the original diagnostic
  // path. A crop never supplies a frame or overrides the original error.
  if(objective.failed && !out.inspection && !spec.inspectAfter && token && !stopped && !signal.aborted) {
    try {
      const r=response(await probe({mode:'crop',window,token,diagnostic:true,
        region:checking?.region,control:focusControl}))
      if(r.readOnly===true && r.data) {
        const {width,height,region,data}=r
        out.preview={width,height,region,data,readOnly:true}
        if(miss && checking===miss.predicate && (phase==='expect' || phase==='target'))
          objective.failed.related=miss.related
      }
    } catch { /* A lost or covered client is unsafe to capture. */ }
  }
  if(signal.aborted || stopped) {
    delete out.preview
    delete out.inspection
    delete out.inspectionSkipped
    if(objective.failed) delete objective.failed.related
    out.stopped=stopped??'cancelled'
    out.error='Objective interrupted. Do not resume or repeat input.'
  }
  objective.ms=Math.round(performance.now()-started)
  return out
}
