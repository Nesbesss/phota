// Advisory only. The host supplies a verified app/origin and confirmed transitions.
// Every suggestion still goes through workflow policy, fresh scan and dispatch checks.
import {createHmac,randomBytes} from 'node:crypto'
import {closeSync,lstatSync,mkdirSync,openSync,readFileSync,realpathSync,renameSync,unlinkSync,writeFileSync} from 'node:fs'
import {homedir} from 'node:os'
import {dirname,isAbsolute,join,relative} from 'node:path'
import {navigationLabel} from './web-surface.mjs'

const canonical=s=>typeof s==='string'?s.normalize('NFKC').toLowerCase().trim().replace(/\s+/gu,' '):''
const clean=(s,max)=>typeof s==='string' && s.length<=max && !!s.trim() && !/[\p{Cc}\p{Cf}]/u.test(s)
const digest=(key,...parts)=>createHmac('sha256',key).update(JSON.stringify(parts)).digest('hex')
const navigationTypes=new Set(['button','hyperlink','link','menuitem','tabitem','tab','splitbutton'])
const common=new Set(['home','dashboard','menu','main menu','navigation menu','profile menu','account menu'])
const media=new Set(['create','select files','choose files','select from computer','select files from computer'])
const routes={
  video:new Set([...media,'upload videos','upload video','youtube studio','channel content']),
  reel:new Set([...media,'new reel','create reel','create a reel','reel','reels']),
  post:new Set([...media,'new post','create post','create a post']),
  meeting:new Set(['calendar','my calendar','meetings','my meetings','upcoming meetings','meeting details','agenda','today']),
  settings:new Set(['settings','account settings','settings & privacy','preferences','profile','account','notifications']),
  projects:new Set(['projects','all projects','my projects']),
  issues:new Set(['issues','labels','milestones','pull requests','releases','code','discussions','wiki','actions']),
  packages:new Set(['versions','release history','dependencies','dependents','readme','files','download files','project description']),
  docs:new Set(['documentation','docs','references','guides','library reference','tutorial','web apis']),
  browse:new Set(['show','ask','images','news','videos','new','past','jobs'])
}

// Distinguish destinations on an otherwise identical home page. The signature
// binds only the indices of matching rules, never free text from the request.
const webIntents=[
  ['packages',[/\bversions?\b/,/\brelease history\b/,/\bdependenc(?:y|ies)\b/,/\bdependents?\b/,
    /\breadme\b/,/\bdownload files\b/,/\bproject description\b/,/\bpackages?\b/]],
  ['issues',[/\bissues?\b/,/\blabels?\b/,/\bmilestones?\b/,/\bpull requests?\b/,/\breleases?\b/,
    /\bdiscussions?\b/,/\bwiki\b/,/\b(?:repository|repo) tabs?\b/,/\b(?:github|repository|repo) actions\b/]],
  ['docs',[/\b(?:docs?|documentation)\b/,/\breferences?\b/,/\blibrary reference\b/,/\bguides?\b/,
    /\btutorials?\b/,/\bapis?\b/]],
  ['browse',[/\bshow hn\b|\bhacker news\b.*\bshow\b/,/\bask hn\b|\bhacker news\b.*\bask\b/,
    /\bimages\b/,/\bnews\b/,/\bvideos\b/,/\bpast\b/,/\bjobs\b/,
    /^new$|\b(?:open|visit|click|view|go to) (?:the )?new\b/]]
]
const webLabels=new Set(webIntents.flatMap(([route])=>[...routes[route]]))
const navigationVerb=/\b(?:open|visit|click|select|go to|switch to|navigate to) (?:(?:the|its) )?$/

// Extract only an intent from a closed vocabulary. No goal tokens, including
// unquoted names and dates, are copied into the record or used as target names.
function template(goal){
  if(!clean(goal,3000))return
  const request=canonical(goal)
    .replace(/"[^"]*"|“[^”]*”|‘[^’]*’|(?<!\w)'[^']*'(?!\w)|`[^`]*`/gu,(quoted,i,text)=>{
      const label=quoted.slice(1,-1)
      return webLabels.has(label) && navigationVerb.test(text.slice(0,i))?label:' '
    })
    .replace(/(?:[a-z]:[\\/]|\\\\|\/)[^"]*?\.(?:mp4|mov|mkv|avi|webm|m4v)\b/g,' ')
    .replace(/(?:https?:\/\/|[a-z]:[\\/]|\\\\|\/)[^\s]*/g,' ')
  if(/\b(?:never|not|don['’]?t|no|read[- ]?only|inspect only|avoid|without|delete|erase|remove|destroy|wipe|purge|trash|discard|passwords?|passcodes?|payments?|pay|buy|purchase|checkout)\b/.test(request))return
  const intent=request.split(/\b(?:caption|description|title)\b/)[0]
  if(/\bjoin\b/.test(intent))return 'meeting'
  if(/\b(?:upload|post|share|publish|create)\b/.test(intent)){
    if(/\breels?\b/.test(intent))return 'reel'
    if(/\b(?:videos?|youtube|upload)\b/.test(intent))return 'video'
    if(/\b(?:instagram|post)\b/.test(intent))return 'post'
  }
  if(/\b(?:calendar|meetings?)\b/.test(intent))return 'meeting'
  if(/\b(?:settings|preferences|notifications)\b/.test(intent))return 'settings'
  if(!/\b(?:create|upload|post|share|publish|submit|save|send|commit|edit|update|modify|change|rename|add|fill|type|enter|forms?|sign in|log in|login|merge|close|reopen)\b/.test(request)){
    for(const [route,rules] of webIntents){
      const destinations=rules.flatMap((rule,i)=>rule.test(request)?[i]:[])
      if(destinations.length)return [route,destinations]
    }
  }
  if(/\bprojects?\b/.test(intent))return 'projects'
}

function origin(url){
  if(!clean(url,8192) || !/^https?:\/\//i.test(url) || /[\\\s]/.test(url))return
  const parsed=new URL(url)
  if(!parsed.username && !parsed.password)return parsed.origin
}

function scopeOf(scope,surface){
  const web=typeof scope==='string' && /^https?:\/\//i.test(scope)
  const app=typeof scope==='string'?(web?undefined:scope):scope?.app
  const url=web?scope:scope?.origin??scope?.url
  if(app!==undefined && !clean(app,256))return
  const site=url===undefined?undefined:origin(url)
  if(!site && (url!==undefined || !app || surface.isWeb || surface.url || surface.origin))return
  if(scope?.url && origin(scope.url)!==site || surface.url && origin(surface.url)!==site ||
    surface.origin && origin(surface.origin)!==site)return
  if(app && surface.app && canonical(app)!==canonical(surface.app))return
  return [canonical(app),site]
}

const unsafe=s=>s.untrustedContent || s.stale || s.changed || s.truncated || s.partial || s.cut ||
  s.hidden || s.offscreen || s.isOffscreen || s.visible===false || s.isVisible===false || s.password || s.isPassword
const idOf=r=>r.id??r.control
const validId=id=>Number.isSafeInteger(id) && id>=0 || clean(id,64) && /^[\w.-]+$/.test(id)
const visited=(history,row,name)=>history && [...history].some(h=>
  h===idOf(row) || h?.id===idOf(row) || navigationLabel(canonical(typeof h==='string'?h:h?.name??h?.action).replace(/^click /,''))===name)

// Bind the ordered layout and choice states, never a scan-local ID, input
// value, focus state, screenshot or OCR. Only allowlisted names leave the scan.
function screen(key,{scope,goal,surface:s,history,visited:seen}){
  const rows=s?.rows??s?.controls
  if(!Array.isArray(rows) || !rows.length || rows.length>200 || unsafe(s) || s.active===false ||
    s.displayReset || s.minimized || s.complete===false || s.limited || s.pageMissing || s.pageBounds?.missing ||
    s.nativeFileDialog || s.fileDialog || s.className==='#32770' ||
    s.hasPassword || s.captcha || s.requiresLogin)return
  const omitted=s.omittedCount??0
  if(!Number.isSafeInteger(omitted) || omitted<0 ||
    s.totalActionable!==undefined && s.totalActionable!==rows.length+omitted ||
    omitted && (!clean(s.fullLayoutHash,128) || !/^[0-9a-f]{64}$/.test(s.fullLayoutHash)))return
  const task=template(goal),scopeKey=scopeOf(scope,s)
  if(!task || !scopeKey)return
  const allowed=routes[Array.isArray(task)?task[0]:task]
  const names=new Set(),ids=new Set(),choices=new Map(),layout=[]
  for(const r of rows){
    if(!r || unsafe(r) || /password/i.test(r.inputType??r.type))return
    const id=idOf(r),type=canonical(r.type??r.role)
    if(id!=null && ids.has(id))return
    ids.add(id)
    const raw=r.name || r.label || r.ariaLabel || ''
    const label=canonical(raw),isIcon=!!(r.isIcon || r.icon)
    const b=r.bounds
    layout.push([type,r.fillable || /^(edit|textbox|textarea|combobox|input|searchbox)$/.test(type)?null:label,
      r.enabled,r.disabled,r.x,r.y,b?.x,b?.y,b?.w,b?.h,r.toggle,r.selected,isIcon,r.iconGlyph??r.icon])
    const name=navigationLabel(label)
    if(!allowed.has(name) && !common.has(name))continue
    if(names.has(name))return
    names.add(name)
    if(!validId(id) || !navigationTypes.has(type) || !clean(raw,96) || r.enabled!==true || r.disabled || r.routeBlocked ||
      r.actionable===false || r.coordinateOnly || r.context || r.fillable || r.toggle!==undefined ||
      r.selected || r.visited || visited(history,r,name) || visited(seen??s.visited,r,name) ||
      /🗑/u.test(String(r.iconGlyph??r.icon)))continue
    choices.set(name,{id,targetType:type,isIcon})
  }
  const signature=digest(key,'screen-v1',scopeKey,task,s.screenKey,s.screenId,s.title,s.modal,s.modalName,
    s.modalDetected,s.width,s.height,layout,...(omitted?[omitted,s.fullLayoutHash]:[]))
  return {signature,choices}
}

const info=path=>lstatSync(path,{throwIfNoEntry:false})
const privateToUser=s=>process.platform==='win32' || s.uid===process.getuid() && !(s.mode&0o077)
function directory(dir,create){
  if(!isAbsolute(dir) || /^[\\/]{2}/.test(dir))return false
  let parent=dir
  while(!info(parent)){
    if(!create || dirname(parent)===parent)return false
    parent=dirname(parent)
  }
  if(relative(parent,realpathSync(parent)))return false
  if(parent!==dir)mkdirSync(dir,{recursive:true,mode:0o700})
  const stat=info(dir)
  return stat.isDirectory() && privateToUser(stat) && !relative(dir,realpathSync(dir))
}
function read(path,max){
  const stat=info(path)
  if(!stat)return
  if(!stat.isFile() || stat.nlink!==1 || !privateToUser(stat) || stat.size>max)throw Error('Invalid workflow memory')
  return readFileSync(path)
}
function replace(path,data){
  const temp=path+'.'+randomBytes(12).toString('hex')+'.tmp'
  const file=openSync(temp,'wx',0o600)
  try{
    try{writeFileSync(file,data)}finally{closeSync(file)}
    renameSync(temp,path)
  }catch(error){
    try{unlinkSync(temp)}catch{}
    throw error
  }
}

/**
 * Synchronous, per-controller cache. Load once so recall never touches disk.
 * recordOutcome({scope,goal,outcome,steps:[{surface,action,changed,source?}]})
 * accepts the pre-action surface and a host-confirmed change for each step.
 * A single step may also be passed inline. Use invalidate with its original
 * pre-action surface immediately on failed dispatch or escalation.
 */
export function createWorkflowMemory({dir=join(process.env.LOCALAPPDATA??homedir(),'Nassimdive','workflow-memory'),maxEntries=200}={}){
  if(!Number.isSafeInteger(maxEntries) || maxEntries<1 || maxEntries>10000)throw RangeError('Invalid maxEntries')
  const path=join(dir,'workflow-memory.json'),secret=join(dir,'workflow-memory.key')
  let key=randomBytes(32),records=new Map(),hits=0,misses=0,evictions=0
  try{
    if(directory(dir,false)){
      const stored=read(secret,32)
      if(stored?.length===32){
        key=stored
        const raw=read(path,4*1024*1024)
        if(raw){
          const {entries,mac}=JSON.parse(raw)
          if(Array.isArray(entries) && digest(key,'records-v1',entries)===mac)
            records=new Map(entries.slice(-maxEntries))
        }
      }
    }
  }catch{} // Missing, corrupt or inaccessible storage is a cold cache.

  function save(){
    try{
      if(!directory(dir,true))return
      const stored=read(secret,32)
      if(!stored)writeFileSync(secret,key,{flag:'wx',mode:0o600})
      else if(!stored.equals(key))return
      const entries=[...records]
      replace(path,JSON.stringify({entries,mac:digest(key,'records-v1',entries)}))
    }catch{} // Memory must never interrupt a workflow.
  }
  function inspect(input){
    try{return screen(key,input)}catch{return undefined}
  }
  function evict(signature){
    if(!records.delete(signature))return false
    evictions++
    return true
  }
  function invalidate(input){
    if(!evict(inspect(input)?.signature))return false
    save()
    return true
  }
  function recallStep(input){
    const current=inspect(input),entry=records.get(current?.signature)
    const match=entry && current.choices.get(entry.targetName)
    if(!match || match.targetType!==entry.targetType || match.isIcon!==entry.isIcon || entry.op!=='click'){
      misses++
      return null
    }
    hits++
    return {action:{op:'click',id:match.id},confidence:entry.hits/(entry.hits+1+entry.failures),source:'workflow-memory'}
  }
  const failed=s=>!s || s.error || s.escalate || s.escalation || s.stopped || s.skipped || s.uncertain ||
    s.ok===false || s.sent===false || s.verified===false || s.complete===false || s.success===false ||
    s.outcome!==undefined && s.outcome!=='done'
  function recordOutcome(input){
    if(!input)return 0
    const {scope,goal,outcome,steps=[input]}=input
    if(!Array.isArray(steps) || steps.length>256)return 0
    const done=outcome==='done' && !failed(input) && !steps.some(failed)
    const learned=new Map(),blocked=new Set()
    for(const step of steps){
      const {surface,action,changed,source}=step??{}
      if(action?.op!=='click' || Object.keys(action).length!==2)continue
      const current=inspect({scope,goal,surface})
      if(!current)continue
      const {signature,choices}=current
      const choice=[...choices].find(([,r])=>r.id===action.id)
      if(!choice)continue
      const [targetName,{targetType,isIcon}]=choice
      const escalated=step.escalate || step.escalation || step.outcome==='escalate' ||
        step===steps.at(-1) && (outcome==='escalate' || input.escalation)
      if(changed===false || escalated || source==='workflow-memory' && failed(step)){
        if(!records.has(signature) || records.get(signature).targetName===targetName)blocked.add(signature)
        learned.delete(signature)
        continue
      }
      if(!done || changed!==true || blocked.has(signature))continue
      const prior=learned.get(signature)??records.get(signature)
      if(prior && prior.targetName!==targetName){
        blocked.add(signature)
        learned.delete(signature)
        continue
      }
      learned.set(signature,{op:'click',targetName,targetType,isIcon,hits:(prior?.hits??0)+1,failures:0})
    }
    let dirty=false
    for(const id of blocked)if(evict(id))dirty=true
    for(const [id,entry] of learned){
      records.delete(id)
      records.set(id,entry)
      if(records.size>maxEntries)evict(records.keys().next().value)
    }
    if(dirty || learned.size)save()
    return learned.size
  }
  return {recallStep,recordOutcome,invalidate,stats:()=>({hits,misses,evictions,entries:records.size,estimatedMsSaved:hits*500})}
}
