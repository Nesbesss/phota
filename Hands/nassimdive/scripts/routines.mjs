import {lstatSync,mkdirSync,readdirSync,readFileSync,writeFileSync} from 'node:fs'
import {homedir} from 'node:os'
import {join,win32} from 'node:path'
import {fileURLToPath} from 'node:url'
import {setTimeout as pause} from 'node:timers/promises'
import {compileObjective,executeObjective} from './objective.mjs'

const builtins=fileURLToPath(new URL('../routines/',import.meta.url))
const profile=()=>join(process.env.USERPROFILE || homedir(),'.nassimdive')
const users=()=>join(profile(),'routines')
const namePattern='^[a-zA-Z][a-zA-Z0-9_-]*(?:\\.[a-zA-Z0-9_-]+)*$'
const nameRE=new RegExp(namePattern)
const device=/^(?:con|prn|aux|nul|com[0-9]|lpt[0-9])(?:\.|$)/i
const parameter=/^[A-Za-z][A-Za-z0-9_]{0,31}$/
const placeholder=/{{([A-Za-z][A-Za-z0-9_]{0,31})}}/g
const braces=/{{|}}/
const literal=(s,max=4000)=>typeof s==='string' && s.length>0 && s.length<=max &&
  !/[\x00-\x1f\x7f-\x9f\u2028\u2029\ud800-\udfff]/u.test(s)
const record=o=>o!==null && typeof o==='object' && !Array.isArray(o) &&
  [null,Object.prototype].includes(Object.getPrototypeOf(o))
const only=(o,keys)=>record(o) && Object.keys(o).every(k=>keys.includes(k) && o[k]!==undefined)
const has=(o,k)=>Object.hasOwn(o,k)
const fileInfo=path=>lstatSync(path,{throwIfNoEntry:false})
const id=n=>Number.isSafeInteger(n) && n>0 && n<=2147483647
function requireThat(ok,message='Invalid routine definition.') {if(!ok) throw Error(message)}
function checkName(name) {
  requireThat(literal(name,64) && nameRE.test(name) && !device.test(name),'Use a short, literal routine name such as discord.send.')
}
function titleRule(title) {
  if(typeof title==='string') title={contains:title}
  requireThat(only(title,['exact','contains']) && Object.keys(title).length===1,'Set one exact or containing window title.')
  const value=title.exact??title.contains
  requireThat(literal(value,180) && value===value.trim() && !braces.test(value),'Use a literal app window title rule.')
  return {title:value,exact:has(title,'exact')}
}
function localFile(value) {
  const error='Use an existing, absolute local file path without links.'
  requireThat(literal(value,1000) && /^[a-z]:[\\/]/i.test(value) && !/[:*?"<>|]/.test(value.slice(2)),error)
  const parts=value.slice(3).split(/[\\/]/)
  requireThat(parts.every(p=>p && !/[. ]$/.test(p) && !device.test(p)),error)
  let path=value.slice(0,3).replace('/','\\')
  try {
    for(const [i,part] of parts.entries()) {
      path=win32.join(path,part)
      const stat=fileInfo(path)
      requireThat(stat && !stat.isSymbolicLink() && (i+1===parts.length?stat.isFile():stat.isDirectory()),error)
    }
  } catch {throw Error(error)}
  return path
}
function stringValue(value,spec) {
  requireThat(literal(value),'Use 1–4000 characters without line breaks or control characters.')
  if(spec.format==='url') {
    let url
    try {url=new URL(value)} catch {}
    requireThat(/^https?:\/\//i.test(value) && !/[\s\\]/u.test(value) && url?.hostname &&
      !url.username && !url.password,'Use an absolute HTTP or HTTPS URL without credentials.')
  }
  return value
}
function parameters(specs,params,sample) {
  requireThat(record(specs) && Object.keys(specs).length<=32 && only(params,Object.keys(specs)),
    'Use only the declared routine parameters.')
  const types=Object.create(null),values=Object.create(null)
  for(const [key,raw] of Object.entries(specs)) {
    const spec=typeof raw==='string'?{type:raw}:raw
    requireThat(parameter.test(key) && !has(Object.prototype,key) && only(spec,['type','optional','format']) &&
      ['string','path'].includes(spec.type) && (!has(spec,'optional') || typeof spec.optional==='boolean') &&
      (!has(spec,'format') || (spec.type==='string' && spec.format==='url')),'Use named string or path parameters and optional booleans.')
    types[key]=spec
    if(sample) {
      if(!spec.optional || sample==='all') values[key]=spec.type==='path'?'C:\\sample\\'+key+'.txt':'sample_'+key
    } else if(!has(params,key)) {
      requireThat(spec.optional,'Missing routine parameter '+key+'.')
    } else values[key]=spec.type==='path'?localFile(params[key]):stringValue(params[key],spec)
  }
  return {types,values}
}

// Replace individual string leaves once. A supplied string is never parsed as
// a template, JSON, a chord, a branch or an instruction to the executor.
function substitute(node,types,values,field='',depth=0) {
  requireThat(depth<=10,'Routine nesting is too deep.')
  if(typeof node==='string' && braces.test(node)) {
    requireThat((['text','fill','expect','ui'].includes(field) || (field==='click' && depth===1)) &&
      !braces.test(node.replace(placeholder,'')),
      'Placeholders are limited to text, fill, click, expect and ui strings.')
    return node.replace(placeholder,(_,key)=>{
      requireThat(has(types,key),'Unknown routine parameter.')
      requireThat(!types[key].optional || (field==='text' && depth===1),'Optional values cannot select or verify a destination.')
      return values[key]??''
    })
  }
  if(Array.isArray(node)) return node.map(x=>substitute(x,types,values,'',depth+1))
  if(record(node)) return Object.fromEntries(Object.entries(node).map(([k,v])=>[k,substitute(v,types,values,k,depth+1)]))
  return node
}
function dropPaths(template,types,values) {
  const refs=Array.isArray(template)?template:[template]
  requireThat(refs.length>0 && refs.length<=10,'Use 1–10 file parameters.')
  const files=[]
  for(const ref of refs) {
    const key=typeof ref==='string' && /^{{([a-zA-Z][a-zA-Z0-9_]{0,31})}}$/.exec(ref)?.[1]
    requireThat(key && types[key]?.type==='path','Each files entry must be one path parameter such as {{file}}.')
    if(has(values,key)) files.push(values[key])
  }
  requireThat(new Set(files.map(f=>f.toLowerCase())).size===files.length,'Duplicate routine file.')
  return files
}
function named(e) {
  return e?.ui && !e.visual && e.enabled!==false
}
function focusedEdit(e) {
  return named(e) && e.type==='Edit' && e.focused===true
}
function discordDestination(chat,server,username) {
  const channel=chat.startsWith('#'),dm=chat.startsWith('@')
  requireThat(!/^[@#](?:\s|$)/.test(chat) && (!channel || !chat.includes('|')),
    'Use an exact @name, group name or #channel without a server suffix.')
  requireThat(channel ? literal(server,180) && server.trim()===server : server===undefined,
    'Provide the exact server for a Discord #channel. Omit server for direct and group messages.')
  requireThat(dm ? literal(username,180) && username.trim()===username : username===undefined,
    'Provide the exact username only for a Discord @name direct message.')
  const result=channel?chat.slice(1)+', Text Channel, '+server:
    dm?chat.slice(1)+', User, '+username:chat+', Group Message'
  requireThat(literal(result,180) && result.trim()===result && !braces.test(result),
    'Use a literal Discord result name of at most 180 characters.')
  return {title:chat+(channel?' | '+server:'')+' - Discord',result}
}
function checkSubmissions(steps,destination) {
  for(const [i,s] of steps.entries()) {
    const key=s.key?.toLowerCase()
    const submit=s.enter || /(?:^|\+)(?:enter|return)$/.test(key)
    const activate=/(?:^|\+)(?:enter|return|space)$/.test(key) && s.type!=='Edit' && s.target
    const send=[s.click,s.fallback?.click,s.toggle,s.choose,s.from,activate].find(x=>x && /\b(?:send|submit|post|publish|confirm|purchase|pay|delete)\b/i.test(x))
    if(!submit && !send) continue
    const previous=steps[i-1],prior=previous?.expect
    const bound=destination && i>=destination.after ? destination : undefined
    // Only the switcher's Enter can finish navigation. The actual send still
    // goes through the focused editor and recipient guards below. Once a
    // query matches, Discord moves UI focus from the switcher input to the
    // selected result row, so Enter targets that exact focused row. Discord
    // then leaves the composer unfocused, so the next step clicks that exact
    // Edit. Its focused, empty state is the destination check, and the title
    // is confirmed before any paste or typing.
    if(!bound && destination?.result && i+2===destination.after && key==='enter' && !send &&
       s.type==='ListItem') {
      const focus=steps[i-2]?.expect,click=steps[i+1]
      requireThat(named(focus) && focus.type==='ComboBox' && focus.focused===true &&
        previous.type==='ComboBox' && previous.fill===focus.ui && !previous.enter &&
        named(prior) && prior.type==='ListItem' && prior.selected===true && prior.ui===destination.result &&
        s.target===destination.result &&
        named(s.expect) && s.expect.type==='Edit' && s.expect.ui===destination.editor &&
        Object.keys(s.expect).every(k=>['ui','type'].includes(k)) &&
        click?.op==='click' && click.click===destination.editor && click.type==='Edit' && !click.when && !click.fallback &&
        focusedEdit(click.expect) && click.expect.ui===destination.editor && click.expect.value==='' &&
        destination.editor==='Message '+previous.text,
        'Verify the focused switcher, selected destination result and empty focused message Edit.')
      prior.exactName=true
      s.exactTarget=true
      continue
    }
    const message=send && /\b(?:send|submit|post|publish)\b/i.test(send)
    if(submit || message) {
      const pasted=bound?.attachment && previous?.key==='ctrl+v' && previous.target===bound.editor &&
        prior.ui===bound.attachment && prior.type==='Button'
      const editor=pasted?bound.editor:focusedEdit(prior) && prior.ui
      requireThat(editor && (!bound || editor===bound.editor),
        'Verify the exact focused destination Edit immediately before submission.')
      if(message) {
        requireThat(s.click && /^(?:send|send message|submit|post|publish)$/i.test(s.click) &&
          (!s.type || s.type==='Button') && /^(?:message|reply to|chat with)\s+\S/i.test(editor),
          'Send needs one literal button and a recipient-labelled focused message Edit.')
        s.type='Button'
      } else {
        requireThat((s.enter?s.fill:s.target)===editor && (!s.type || s.type==='Edit'),
          'Enter must target the verified focused Edit.')
        if(key) s.type='Edit'
      }
      // Private dispatch metadata, never accepted as an objective step field.
      s.recipient=editor
    } else requireThat(bound || (named(prior) && !previous.filled && !previous.choose &&
      prior.ui.toLowerCase()!==send.toLowerCase()),'Verify the destination before a consequential action.')
    if(key) requireThat(s.target,'Submission keys require an exact focused target.')
    if(send) requireThat(!s.fallback && !s.when && steps.slice(i+1).every(t=>['wait','check'].includes(t.op)),
      'A consequential action must be an unconditional final input.')
  }
}

// Validate every branch before starting a helper. Compile again against the
// actual image dimensions before dispatching even the first objective step.
const preflight={window:1,frame:1,width:4096,height:4096}
function prepare(def,params,sample) {
  requireThat(only(def,['name','app','title','params','steps','draft','ms','destination','receipt','openFile']) &&
    JSON.stringify(def).length<=100000 && (!has(def,'draft') || typeof def.draft==='boolean') &&
    Array.isArray(def.steps) && def.steps.length>0 && def.steps.length<=32)
  checkName(def.name)
  requireThat(typeof def.app==='string' && /^[a-z0-9_][a-z0-9_. +()-]{0,119}$/i.test(def.app) &&
    !/[. ]$|\.exe | --/i.test(def.app),'Use an executable name without paths or arguments.')
  const rule=titleRule(def.title)
  const {types,values}=parameters(def.params,params,sample)
  // Exercise the server channel and group branches during definition preflight.
  if(def.name==='discord.send' && sample==='all') {
    values.chat='#sample_chat'
    delete values.username
  }
  const steps=[],drops=new Map(),edits=new Set()
  let destination,receipt,file
  if(has(def,'destination')) {
    const d=def.destination
    requireThat(only(d,['after','titleParam']) && id(d.after) && d.after<def.steps.length &&
      typeof d.titleParam==='string' && types[d.titleParam]?.type==='string' && !types[d.titleParam].optional,
      'A destination needs a prior UI check and a required title parameter.')
    const check=def.steps[d.after-1]?.expect
    requireThat(focusedEdit(check) && typeof check.ui==='string' && check.ui.includes('{{'+d.titleParam+'}}') &&
      literal(values[d.titleParam],180) && values[d.titleParam].trim()===values[d.titleParam],
      'Verify the destination name in an exact focused Edit check.')
    destination={title:values[d.titleParam],editor:substitute(check,types,values).ui}
    if(def.name==='discord.send') {
      requireThat(d.titleParam==='chat' && !has(types,'result'),'Discord derives the switcher result from chat.')
      Object.assign(destination,discordDestination(values.chat,values.server,values.username))
      requireThat(destination.editor==='Message '+values.chat,'Verify the exact Discord message editor.')
      types.result={type:'string'}
      values.result=destination.result
    }
  }
  if(has(def,'openFile')) {
    requireThat(def.name==='notepad.write' && def.app.toLowerCase()==='notepad' &&
      typeof def.openFile==='string' && types[def.openFile]?.type==='path' && !types[def.openFile].optional,
      'The guarded Open picker is reserved for the Notepad draft.')
    file=values[def.openFile]
    requireThat(/\.txt$/i.test(file) && (sample || fileInfo(file)?.size===0),'Use an existing empty .txt file for Notepad.')
  }
  for(let i=0;i<def.steps.length;i++) {
    const raw=def.steps[i]
    requireThat(record(raw),'Use an objective step or a files and paste pair.')
    if(has(raw,'files')) {
      const paste=def.steps[++i]
      requireThat(only(raw,['files']) && only(paste,['paste','target','expect','ms']) && paste.paste===true &&
        (typeof paste.target==='string' || (only(paste.target,['ui']) && typeof paste.target.ui==='string')),
        'Follow files immediately with paste:true and an exact focused Edit target.')
      const files=dropPaths(raw.files,types,values)
      const p=substitute(paste,types,values)
      const target=typeof p.target==='string'?p.target:p.target.ui
      if(typeof paste.target==='object' && braces.test(paste.target.ui))
        requireThat(edits.has(paste.target.ui),'Verify a parameterized paste target as an Edit in expect.ui first.')
      // Check the same attachment indicator even on the omitted-file path.
      // A pre-existing upload in an empty composer must never be sent.
      if(has(def,'receipt')) {
        requireThat(destination?.after && !destination.attachment && files.length<=1 &&
          named(p.expect) && p.expect.type==='Button' && !braces.test(paste.expect.ui),
          'A message attachment needs a single file and a literal attachment button check after paste.')
        destination.attachment=p.expect.ui
        destination.files=files.length
        if(files.length) destination.filename=win32.basename(files[0])
      }
      if(!files.length) continue
      drops.set(steps.length,files)
      steps.push({key:'ctrl+v',target,type:'Edit',expect:has(p,'expect')?p.expect:{ui:target,type:'Edit',focused:true},
        ...(has(p,'ms') && {ms:p.ms})})
      continue
    }
    // A key target is a literal name. The one exception is Discord's derived
    // switcher result, written {ui:"{{result}}"} and checked again in
    // checkSubmissions as the exact selected row before navigation.
    if(typeof raw.key==='string' && record(raw.target))
      requireThat(def.name==='discord.send' && only(raw.target,['ui']) && raw.target.ui==='{{result}}' &&
        has(values,'result'),'Use a literal key target.')
    const step=substitute(raw,types,values)
    if(typeof raw.key==='string' && record(raw.target)) step.target=step.target.ui
    if(typeof raw.fill==='string' && braces.test(raw.fill))
      requireThat((raw.type??'Edit')==='Edit' && edits.has(raw.fill),'Verify a parameterized fill target as an Edit in expect.ui first.')
    // A parameterized click may only focus an Edit already verified by name,
    // which is the same click a fill makes before typing.
    if(typeof raw.click==='string' && braces.test(raw.click))
      requireThat(raw.type==='Edit' && edits.has(raw.click) && !has(raw,'when') && !has(raw,'fallback'),
        'Verify a parameterized click target as an Edit in expect.ui first.')
    if(typeof step.key==='string') {
      const parts=step.key.toLowerCase().split('+'),key=parts.pop()
      requireThat(!(key==='v' && parts.some(p=>p==='ctrl' || p==='control')) &&
        !(['insert','ins'].includes(key) && parts.includes('shift')),
        'Use a guarded file drop and paste pair instead of a clipboard shortcut.')
    }
    steps.push(step)
    if(named(raw.expect) && raw.expect.type==='Edit') edits.add(raw.expect.ui)
    if(destination && def.destination.after===i+1) destination.after=steps.length
  }
  if(destination) requireThat(destination.after && destination.after<steps.length,'Check a destination before acting on it.')
  if(has(def,'receipt')) {
    const last=steps.at(-1)
    requireThat(only(def.receipt,['text']) && typeof def.receipt.text==='string' && destination &&
      last?.fill && last.enter===true && def.receipt.text===def.steps.at(-1).text &&
      steps.slice(destination.after,-1).every(s=>!s.enter && !/(?:^|\+)(?:enter|return)$/i.test(s.key)),
      'A message receipt requires a destination and the final submitted text.')
    receipt=last.text
  }
  const spec={goal:'Run '+def.name,steps,...(has(def,'ms') && {ms:def.ms})}
  const compiled=compileObjective({...spec,window:1,frame:1},preflight)
  checkSubmissions(compiled.steps,destination)
  return {name:def.name,app:def.app,draft:def.draft===true,rule,spec,drops,destination,receipt,file}
}
export function validateRoutine(def) {
  prepare(def,{},'all')
  if(Object.values(def.params).some(x=>x?.optional)) prepare(def,{},'required')
  return structuredClone(def)
}
export function compileRoutine(def,params={}) {
  return prepare(validateRoutine(def),params)
}

function directory(path,create=false) {
  if(create && !fileInfo(path)) mkdirSync(path,{mode:0o700})
  const info=fileInfo(path)
  requireThat(!info || (info.isDirectory() && !info.isSymbolicLink()),'Expected a local routine directory.')
  return !!info
}
function readDefinition(dir,name) {
  const path=join(dir,name+'.json'),stat=fileInfo(path)
  if(!stat) return
  requireThat(stat.isFile() && !stat.isSymbolicLink() && stat.size<=400000,'Invalid routine file.')
  let def
  try {def=JSON.parse(readFileSync(path,'utf8').replace(/^\uFEFF/,''))}
  catch {throw Error('Cannot read routine JSON.')}
  requireThat(def?.name===name,'Routine file name does not match its definition.')
  return def
}
function loadRoutine(name) {
  checkName(name)
  const builtin=readDefinition(builtins,name)
  if(builtin) return builtin
  const def=directory(profile()) && directory(users()) && readDefinition(users(),name)
  requireThat(def,'Unknown routine. Use routine with list:true.')
  return def
}
export function listRoutines() {
  const routines=[],invalid=[],seen=new Set()
  for(const dir of [builtins,users()]) {
    if((dir!==builtins && !directory(profile())) || !directory(dir)) continue
    for(const entry of readdirSync(dir).sort()) {
      if(!entry.endsWith('.json')) continue
      const name=entry.slice(0,-5)
      try {
        checkName(name)
        if(seen.has(name.toLowerCase())) continue
        const def=validateRoutine(readDefinition(dir,name))
        routines.push({name,app:def.app,params:def.params,...(def.draft && {draft:true})})
        seen.add(name.toLowerCase())
      } catch {invalid.push(entry)}
    }
  }
  return {routines,...(invalid.length && {invalid})}
}
export function saveRoutine(input) {
  const def=validateRoutine(input)
  requireThat(!fileInfo(join(builtins,def.name+'.json')),'A built-in routine cannot be replaced.')
  directory(profile(),true)
  directory(users(),true)
  try {writeFileSync(join(users(),def.name+'.json'),JSON.stringify(def,null,2)+'\n',{flag:'wx',mode:0o600})}
  catch(e) {throw Error(e.code==='EEXIST'?'Routine already exists. Choose a new name.':'Could not store the routine.')}
  return {saved:def.name}
}
export function routineRequest(args) {
  requireThat(record(args) && args.command==='routine')
  if(has(args,'list')) {
    requireThat(args.list===true && only(args,['command','list']),'Use routine with list:true only.')
    return {result:listRoutines()}
  }
  if(has(args,'save')) {
    requireThat(only(args,['command','save']),'Use routine with save only.')
    return {result:saveRoutine(args.save)}
  }
  requireThat(only(args,['command','name','params','finish']) && (!has(args,'finish') || typeof args.finish==='boolean'),
    'Use routine with name, params and optional finish only.')
  return {plan:compileRoutine(loadRoutine(args.name),args.params)}
}

export const routineFields={
  list:{type:'boolean',const:true,description:'Routine only. List names and parameters without starting a session.'},
  name:{type:'string',pattern:namePattern,maxLength:64,description:'Routine only. Run a saved workflow in a new guarded session. Finish defaults to true.'},
  params:{type:'object',maxProperties:32,additionalProperties:{type:'string'},
    description:'Routine string values or existing absolute local file paths. Omit optional values.'},
  save:{type:'object',required:['name','app','title','params','steps'],
    description:'Routine only. Save a new definition. Use a literal app, title {contains:"..."} or {exact:"..."}, params {key:{type:"string" or "path",optional:true}}, and objective steps. Use {{key}} only in text, fill, expect or ui. Verify an Edit before a dynamic fill. Pair {files:"{{file}}"} with {paste:true,target:"focused Edit"}. Before Enter verify the same focused Edit. Send requires a focused recipient-labelled message Edit and a button in that composer.'}
}

function namesOnly(sample) {
  if(!Array.isArray(sample?.controls)) return
  const controls=[]
  for(const c of sample.controls.slice(0,80)) {
    const type=c?.type??c?.t,name=c?.name??c?.n
    if(!c?.cut && !c?.truncated && literal(name,180) && literal(type,40) && /^[A-Za-z]+$/.test(type) &&
       !c.isPassword && !c.offscreen && type!=='Window') controls.push({type,name})
  }
  if(controls.length) return {controls,readOnly:true,...(sample.partial===true && {partial:true})}
}
function preview(sample) {
  if(sample?.readOnly!==true || !sample.data || !id(sample.width) || !id(sample.height) ||
      Math.max(sample.width,sample.height)>560) return
  const {width,height,region,data}=sample
  return {width,height,region,data,readOnly:true}
}

// The driver is supplied only by Controller. No request can supply native
// commands, a session token, a screenshot, or callbacks. All ordinary input
// still goes through the objective executor and its native control guards.
export async function executeRoutine(plan,{wire,send,vision,signal}) {
  const {app,rule,destination,drops,receipt,file}=plan
  const objective={steps:[],inputs:0,checks:0},out={completed:0,objective}
  let window,pid,token,binding,compiled,stopped,phase='open',enterSent=false,ticket
  let end=Infinity
  const stoppedNow=()=>signal.aborted || !!stopped
  function budget(until=end) {
    requireThat(!stoppedNow(),'Routine interrupted. Do not repeat input.')
    const left=Math.min(20000,Math.floor(until-performance.now()))
    requireThat(left>0,'Routine deadline reached. Inspect before continuing.')
    return left
  }
  async function request(action) {
    requireThat(!stoppedNow(),'Routine interrupted. Do not repeat input.')
    const r=await wire(action)
    // The picker confirms Enter before waiting for the parent to settle.
    // Keep this receipt separate from verified steps, even on a partial reply.
    if(action.op==='picker' && Array.isArray(r?.results) &&
       r.results.some(row=>row?.window===window && row.submitted===1))
      out.picker={window,submitted:1}
    if(r?.stopped) stopped=r.stopped
    requireThat(!stoppedNow(),'Routine interrupted. Do not repeat input.')
    requireThat(r?.completed===1 && !r.error && !r.skipped && (!window || r.foreground===window),
      r?.error || r?.skipped || 'Incomplete routine operation or unexpected foreground window.')
    return r
  }
  async function probe(mode,fields={}) {
    const r=await request({op:'objective',window,token,mode,...fields})
    requireThat(r.results?.length===1 && r.results[0]?.window===window,'Missing guarded routine observation.')
    objective.checks++
    return r.results[0]
  }
  async function bind(shot,document) {
    phase='bind'
    requireThat(shot?.window===window && id(shot.frame) && id(shot.width) && id(shot.height) && shot.data,
      'A fresh app client shot is required.')
    compiled=compileObjective({...plan.spec,window,frame:shot.frame},shot)
    checkSubmissions(compiled.steps,destination)
    token=undefined
    binding=await request({op:'objective',mode:'bind',window,frame:shot.frame,routine:{pid,...rule,file:document}})
    const b=binding.results?.[0]
    requireThat(binding.results?.length===1 && b?.window===window && b.pid===pid && id(b.token),
      'Routine window binding changed.')
    token=b.token
  }
  function complete(op) {
    objective.steps.push(op)
    out.completed++
  }
  async function diagnostics() {
    if(!token || stoppedNow()) return
    // A covered or changed client cannot supply safe diagnostics. Preserve
    // the original error and never fall back to the initial full screenshot.
    try {out.preview??=preview(await probe('crop',{diagnostic:true}))} catch {}
    try {out.names??=namesOnly(await probe('names'))} catch {}
  }
  async function waitForReceipt(until) {
    phase=receipt?'receipt':'save'
    for(;;) {
      budget(until)
      if(receipt) {
        const r=await probe('receipt')
        requireThat(typeof r.verified==='boolean','Missing message verification.')
        if(r.verified) return
      } else {
        const current=fileInfo(file)
        requireThat(current?.isFile() && !current.isSymbolicLink(),'The requested file changed during save.')
        if(current.size>0) return
      }
      await pause(Math.min(75,budget(until)),undefined,{signal})
    }
  }
  try {
    const opened=await request({op:'open',app,...rule})
    window=opened.shot?.window
    const matches=opened.results?.filter(row=>row?.window===window && id(row.pid))
    const match=matches?.[0]
    requireThat(id(window) && opened.foreground===window && matches?.length===1 && !match.popup &&
      typeof match.title==='string' && (rule.exact?match.title.toLowerCase()===rule.title.toLowerCase():
        match.title.toLowerCase().includes(rule.title.toLowerCase())),'Expected one matching foreground app window.')
    pid=match.pid
    await bind(opened.shot)
    if(file) {
      // The existing guarded picker verifies an owned Open dialog and the
      // literal path in its File name Edit before pressing Enter once.
      phase='openFile'
      requireThat(localFile(file)===file && fileInfo(file)?.size===0,'Expected an empty local text file.')
      await request({op:'picker',window,token,budget:5000,keys:'ctrl+o',title:'Open',files:[file]})
      requireThat(out.picker,'File selection was not confirmed.')
      await bind((await request({op:'shot',window,crop:'client'})).shot,file)
    }

    // Only a verified destination splits the objective. In particular, never
    // separate a paste from the preceding or following visual evidence.
    const {steps}=compiled
    const cuts=destination?[destination.after,steps.length]:[steps.length]
    end=performance.now()+compiled.ms
    let start=0
    for(const stop of cuts) {
      budget()
      const pending=[...drops].filter(([i])=>i>=start && i<stop),published=new Set()
      const final=stop===steps.length
      const group={...compiled,steps:steps.slice(start,stop),ms:Math.floor(end-performance.now())}
      let baseline=false
      enterSent=false
      phase='objective'
      const r=await executeObjective(group,{
        signal,vision,
        probe:async fields=>{
          if(fields.mode==='bind') return binding
          const result=await wire({op:'objective',...fields})
          // Preserve any outstanding visual proof across a read-only
          // destination check. It still has to pass native confirmation.
          if(fields.mode==='confirm' && result.results?.[0]?.current===true) ticket=fields.ticket
          return result
        },
        send:async(action,guard)=>{
          requireThat(action.window===window && guard.token===token,'Unexpected routine binding.')
          if(ticket && !guard.ticket) guard={...guard,ticket}
          const guarded=()=>({token,ticket:guard.ticket,budget:budget(guard.until)})
          if(action.op==='key' && action.keys==='ctrl+v') {
            const [index,files]=pending.shift()??[]
            requireThat(files && id(action.control),'File paste must have one focused Edit target.')
            const clip=await request({op:'clipfiles',files,window,control:action.control,...guarded()})
            requireThat(clip.results?.[0]?.window===window && clip.results[0].files===files.length,
              'File clipboard was not confirmed. No paste sent.')
            published.add(index)
            ticket=undefined
            return wire({...action,fileDrop:true,...guarded()})
          }
          if(action.op==='objectiveChoice') {
            const result=await wire({...action,...guarded()})
            if(result.choiceInputs) ticket=undefined
            return result
          }
          if(final && receipt && action.op==='key' && action.keys==='enter') {
            requireThat(!baseline && id(action.control) && guard.value===receipt,'Cannot verify the outgoing text.')
            budget(guard.until)
            requireThat((await probe('baseline',{text:receipt})).verified===true,'Missing message baseline.')
            baseline=true
          }
          if(file && action.op==='key' && action.keys==='ctrl+s') {
            const edit=steps.at(-2)
            requireThat(edit?.filled && edit.fill===steps.at(-1).target && fileInfo(file)?.size===0,
              'The file or editor changed before save.')
            guard={...guard,value:edit.text}
          }
          budget(guard.until)
          const sent=await send(action,guard)
          if(sent?.completed===1) ticket=undefined
          if(action.op==='key' && action.keys==='enter' && sent?.completed===1) enterSent=true
          return sent
        }
      })
      objective.inputs+=r.objective.inputs
      objective.checks+=r.objective.checks-(start?1:0)
      if(r.stopped) stopped=r.stopped
      const verifyDestination=destination?.after===stop
      const post=verifyDestination || (final && (receipt || file))
      for(let i=0;i<group.steps.length;i++) {
        if(published.has(start+i)) complete('files')
        if(i>=r.completed) break
        if(!r.error && post && i===group.steps.length-1) break
        complete(drops.has(start+i)?'paste':group.steps[i].op)
      }
      if(r.error || stopped || r.completed!==group.steps.length) {
        const failed=r.objective.failed??{}
        phase=failed.phase??phase
        objective.failed={step:out.completed+1,phase,inputs:failed.inputs??0,
          ...(failed.attemptedInput && {attemptedInput:failed.attemptedInput}),
          ...(failed.enterSent && {enterSent:true})}
        out.preview=preview(r.preview)
        out.names=namesOnly(r.inspection)
        throw Error(r.error || 'Incomplete routine objective.')
      }
      if(verifyDestination) {
        phase='destination'
        budget()
        const {title,attachment,files,filename}=destination
        requireThat((await probe('destination',{title,attachment,files,filename,
          ...(attachment && {editor:steps.at(-1).fill})})).verified===true,
          'The destination title was not confirmed.')
      }
      if(final && (receipt || file)) {
        requireThat(!receipt || (baseline && enterSent),'Message delivery is unconfirmed.')
        await waitForReceipt(Math.min(end,performance.now()+3000))
      }
      if(post) complete(group.steps.at(-1).op)
      start=stop
    }
  } catch(e) {
    out.error=e.message
    objective.failed??={step:out.completed+1,phase,...(enterSent && {enterSent:true})}
    await diagnostics()
  }
  if(stoppedNow()) {
    delete out.preview
    delete out.names
    out.stopped=stopped??'cancelled'
    out.error='Routine interrupted. Do not resume or repeat input.'
  }
  return out
}
