import { mac, paths, localPath } from './platform.mjs'

const max = 2147483647
const id = {type:'integer',minimum:1,maximum:max}
const command = {type:'string',minLength:1,maxLength:8192}
const branch = {type:'array',minItems:1,maxItems:32,items:command}
export const planSchema = {
  type:'object',additionalProperties:false,required:['window','steps'],
  description:'Batch locally. Use latest window frame for coordinates. Examples ["until Preview","click match","see"], ["rows X Y1,Y2 ctrl+slash 100","shot"], ["menus X Y1 LABEL|Y2 LABEL","shot"]. Use multi for a file group, peek before one more transition, png for a requested file + preview. Failed guards stop input. Before ctrl+a, ctrl+x, delete, ctrl+backspace or close keys add "title <exact window title>" (again after tab/close/open keys). See references/plan.md.',
  properties:{
    window:id,frame:id,
    steps:{...branch,items:{anyOf:[command,{
      type:'object',additionalProperties:false,required:['if','then'],
      properties:{if:{...command,pattern:'^((ui|ocr|until) .+|state ready)$'},then:branch,else:branch}
    }]}}
  }
}

function fields(obj,allowed) {
  if (!obj || typeof obj !== 'object' || Array.isArray(obj) ||
      Object.keys(obj).some(k=>!allowed.includes(k))) throw Error('Invalid plan fields.')
}

function integer(n,low=-2147483648,high=max) {
  if (typeof n==='string' && /^-?\d+$/.test(n)) n=Number(n)
  if (!Number.isInteger(n) || n<low || n>high) throw Error('Invalid plan integer or range.')
  return n
}

function requireId(n) {
  if (!Number.isInteger(n) || n<1 || n>max) throw Error('Expected a positive observed ID.')
  return n
}

function words(line) {
  if (typeof line!=='string' || !line.length || line.length>8192 ||
      /[\x00-\x1f\x7f-\x9f\u2028\u2029\ud800-\udfff]/u.test(line))
    throw Error('Expected one non-empty plan command per string.')
  const i=line.indexOf(' ')
  if (i===0 || i===line.length-1) throw Error('Invalid plan command spacing.')
  return i<0 ? [line,''] : [line.slice(0,i),line.slice(i+1)]
}

// Keep key validation aligned with Input.Chord. Preflight even the unchosen branch.
const namedKeys=new Set(('backspace back tab enter return esc escape space pageup pgup pagedown pgdn end home '+
  'arrowleft left arrowup up arrowright right arrowdown down insert ins delete del menu apps multiply add subtract '+
  'decimal divide semicolon plus equal comma minus period slash backtick openbracket backslash closebracket quote').split(' '))
export function chord(arg,withKey=false) {
  const parts=arg.toLowerCase().split('+')
  if (withKey) {
    const key=parts.pop()
    if (!namedKeys.has(key) && !/^(?:[a-z0-9;=,.\x60\/\[\]\\'-]|f(?:[1-9]|1\d|2[0-4])|numpad\d)$/.test(key))
      throw Error('Invalid plan key.')
  }
  const mods=parts.map(m=>m==='control'?'ctrl':mac?({command:'cmd',meta:'cmd',option:'alt',opt:'alt'}[m]??m):m)
  if (new Set(mods).size!==mods.length || mods.some(m=>!['ctrl','alt','shift',...(mac?['cmd']:[])].includes(m)))
    throw Error('Invalid or repeated modifier.')
  return arg
}

// Keys that can wipe a selection, delete an item or close a document. They run
// only after an exact window title check, rechecked natively before the press.
// Tab, close and file-open keys can change the document while keeping input in
// the same window, so they end the current title check.
// Command does on a Mac what Control does on Windows, so both count as ctrl here.
function keyParts(keys) {
  const names={control:'ctrl',...(mac && {cmd:'ctrl',command:'ctrl',meta:'ctrl',option:'alt',opt:'alt'})}
  const all=String(keys).toLowerCase().split('+'),last=all.pop()
  const parts=[...new Set(all.map(m=>names[m]??m)),last]
  let key=parts.pop()
  key={del:'delete',back:'backspace',pgup:'pageup',pgdn:'pagedown',left:'arrowleft',right:'arrowright'}[key]??key
  return {mods:parts.sort().join('+'),key}
}
export function destructiveKey(keys) {
  const {mods,key}=keyParts(keys)
  return key==='delete' || (key==='backspace' && mods.includes('ctrl')) ||
    (mods==='ctrl' && ['a','x','w','f4',...(mac?['q']:[])].includes(key)) || (mods==='alt' && key==='f4') ||
    (mac && key==='backspace' && mods.includes('alt')) ||
    (mods==='ctrl+shift' && key==='w')
}
export function changesDocument(keys) {
  const {mods,key}=keyParts(keys)
  return (mods==='ctrl' && (/^[1-9]$/.test(key) || ['tab','pageup','pagedown','n','t','o','w','f4',...(mac?['q','[',']','openbracket','closebracket','arrowleft','arrowright']:[])].includes(key))) ||
    (mods==='ctrl+shift' && ['tab','pageup','pagedown','n','t','w'].includes(key)) ||
    (mods==='alt' && ['f4','arrowleft','arrowright'].includes(key))
}
export const titleHint=keys=>keys+' can wipe, delete or close the wrong document. Check the exact window title first: '+
  'in a plan add "title <exact window title>" before it (again after any tab, close or file-open key); '+
  'in run pass "title" on the key. Keys sent to an observed control ID are exempt.'

function picker(arg) {
  const [head,...paths]=arg.split('|')
  let [keys,title]=words(head)
  const options={}
  if (/^\d+$/.test(keys)) {
    options.settle=integer(keys,50,750)
    ;[keys,title]=words(title)
  }
  const absolute=s=>mac?localPath(s):/^[a-z]:[\\/]/i.test(s)
  // Accept absolute files across folders, or a shared folder and bare names.
  // Both forms pass through the controller's existence and duplicate checks.
  if (paths.length && paths.every(absolute)) return {keys,title,files:paths,...options}
  const [dir,...names]=paths
  if (!absolute(dir) || /[<>:"*?\x00-\x1f]/.test(dir.slice(2)) ||
      !names.length || names.length>10 || names.some(n=>!n || /[\\/<>:"*?]|[. ]$/.test(n)))
    throw Error('Use picker [settle] ctrl+o Open|absolute file|absolute file or Open|folder|name|name.')
  return {keys,title,files:names.map(n=>paths.join(dir,n)),...options}
}

function parse(line,ctx) {
  const [cmd,arg]=words(line)
  const {window,frame,match,previous,lastShot}=ctx
  const p=arg ? arg.split(' ') : []
  const action=(op,props)=>({op,window,...props})
  const arity=(...counts)=>{
    if (!counts.includes(p.length) || p.includes('')) throw Error('Wrong arguments for '+cmd+'.')
  }
  const label=()=>{
    if (!arg.trim()) throw Error('Missing argument for '+cmd+'.')
    return arg
  }
  const control=n=>{
    // Placeholder only during validation. Bound to a live ID at dispatch.
    if (n==='match' && match) { ctx.bind=true; return max }
    return integer(n,1)
  }
  const point=(x,y)=>{
    if (frame===undefined) return {x:integer(x,-100000,100000),y:integer(y,-100000,100000)}
    if (lastShot && frame!==lastShot.frame) throw Error('Stale screenshot. Use the latest frame.')
    const width=lastShot ? requireId(lastShot.width) : 4096
    const height=lastShot ? requireId(lastShot.height) : 4096
    x=integer(x); y=integer(y)
    if (x<0 || x>=width || y<0 || y>=height)
      throw Error('Use image pixels in frame '+frame+' (X 0–'+(width-1)+', Y 0–'+(height-1)+').')
    return {frame,x,y}
  }
  // Expand into the standard operations so every press still goes through
  // frame mapping, window hit testing, keyboard focus and cancellation checks.
  const column=(x,ys,ms,emit)=>{
    if (!frame || lastShot?.window!==window)
      throw Error('Use the latest frame of this window for '+cmd+'.')
    if (ys.length<2 || ys.length>32) throw Error('Choose at least two rows within the 32-action budget.')
    const settle=ms===undefined ? undefined : integer(ms,0,750)
    const seen=new Set()
    return ys.flatMap((y,i)=>{
      const at=point(x,y)
      if (seen.has(at.y)) throw Error('Duplicate row. Use distinct Y coordinates.')
      seen.add(at.y)
      const actions=emit(at,i)
      if (settle!==undefined) actions.push(action('wait',{settle}))
      return actions
    })
  }
  const modifiers=n=>n===undefined ? {} : {modifiers:chord(n)}
  const size=n=>n===undefined ? {} : {max:integer(n)}
  switch (cmd) {
    case 'state': arity(0); return action(cmd)
    case 'focus': {
      arity(0,2)
      if (!p.length) return action(cmd)
      if (!frame || lastShot?.window!==window) throw Error('Use the latest window frame to focus at a point.')
      return action(cmd,point(...p))
    }
    // A bare wait only needs the name to appear. A tab and its document
    // often share a title, so uniqueness is required only for match steps.
    case 'until': return action(cmd,{title:label(),any:true})
    case 'ready': arity(0,1); return action('wait',arg?{settle:integer(arg)}:{})
    case 'title':
      if (label().trim()!==arg || arg.length>512) throw Error('Use title with the exact window title.')
      return action('state',{title:arg})
    case 'key': return action('key',{keys:chord(arg,true)})
    case 'text': return action('text',{text:label()})
    case 'fill': {
      const [id,text]=words(arg)
      if (!text) throw Error('Fill needs an observed Edit control and text.')
      const target=control(id)
      return [action('click',{control:target,editOnly:true}),action('text',{control:target,text})]
    }
    case 'click':
      if (p.length===1) return action('click',{control:control(arg)})
      // fall through
    case 'right': case 'double':
      arity(2,3)
      return action('click',{...point(...p),...modifiers(p[2]),...(cmd==='double'?{count:2}:cmd==='right'?{button:'right'}:{})})
    case 'move': arity(2); return action('move',point(...p))
    case 'scroll': arity(3); return action('scroll',{...point(...p),dy:integer(p[2])})
    case 'drag': {
      arity(4,5)
      const to=point(p[2],p[3])
      return action('drag',{...point(...p),toX:to.x,toY:to.y,...(p.length===5 ? {ms:integer(p[4])}:{})})
    }
    case 'menu': {
      const title=p.slice(2).join(' ')
      if (!title.trim()) throw Error('Use menu X Y exact label.')
      return action('menu',{...point(...p),title})
    }
    case 'select': {
      arity(2)
      return column(p[0],p[1].split(','),undefined,(at,i)=>
        [action('click',{...at,...(i===0 ? {} : {modifiers:'ctrl'})})])
    }
    case 'rows': {
      arity(3,4)
      const keys=chord(p[2],true)
      return column(p[0],p[1].split(','),p[3],at=>[action('click',at),action('key',{keys})])
    }
    case 'menus': {
      const [x,items]=words(arg)
      const entries=items.split('|')
      const settle=entries.at(-1).startsWith('ready ') ? words(entries.pop())[1] : undefined
      const pairs=entries.map(words)
      if (pairs.some(([,title])=>!title || title.trim()!==title))
        throw Error('Use menus X Y Label|Y Other label with an optional final |ready MS.')
      return column(x,pairs.map(([y])=>y),settle,(at,i)=>[action('menu',{...at,title:pairs[i][1]})])
    }
    case 'picker': return action('picker',picker(arg))
    case 'multi': return action('picker',{...picker(arg),multi:true})
    case 'dialog': return action('wait',{title:label()})
    case 'accept': case 'dismiss': case 'viewDialog':
      arity(0)
      if (previous!=='dialog') throw Error(cmd+' requires an immediately preceding dialog wait.')
      return cmd==='viewDialog' ? {op:'shot',window:0,crop:'client'} :
        {op:'key',window:0,keys:cmd==='accept'?'enter':'esc'}
    case 'ui': case 'ocr':
      return action(cmd,{...(cmd==='ocr'?{crop:'client'}:{}),...(arg?{title:label()}:{})})
    case 'peek': arity(0,1); return action('peek',arg?{max:integer(arg,128,1440)}:{})
    case 'shot': arity(0,1); return action('shot',{crop:'client',...size(p[0])})
    case 'see': arity(0,1); return action('see',arg?{ms:integer(arg,150,5000)}:{})
    case 'png': arity(0); return action('shot',{crop:'client',png:true})
    case 'remember':
      arity(2,3)
      if (p.length===3 && !frame) throw Error('Remembering a point requires a frame.')
      return action('remember',{target:p[0],...(p.length===2 ? {control:control(p[1])} : point(p[1],p[2]))})
    case 'use': arity(1,2); return action('use',{target:p[0],...modifiers(p[1])})
    case 'observe': {
      if (!arg || arg==='status') return action('observe',{mode:'status'})
      if (arg==='stop') return {op:'observe',mode:'stop'}
      if (p[0]!=='start') throw Error('Use observe start, observe or observe stop.')
      arity(1,2,5,6)
      const params={mode:'start'}
      if (p.length===2 || p.length===6) params.interval=integer(p[1])
      if (p.length>=5) {
        const [x,y,w,h]=p.slice(-4)
        Object.assign(params,{x:integer(x,-100000,100000),y:integer(y,-100000,100000),w:integer(w),h:integer(h)})
      }
      return action('observe',params)
    }
    case 'check':
      arity(1)
      return action('observe',{mode:'check',version:integer(arg,1)})
    case 'wait':
      arity(0,1,2,3)
      return action('observe',{mode:'wait',...Object.fromEntries(p.map((n,i)=>[['after','settle','ms'][i],integer(n)]))})
    default: throw Error('Unknown plan command. See references/plan.md.')
  }
}

function steps(lines) {
  if (!Array.isArray(lines) || !lines.length || lines.length>32) throw Error('Expected 1 to 32 plan steps.')
  return lines
}

// Compile straight-line segments ending at each decision. The accepted branch
// and any following unconditional commands share the next controller dispatch.
export function compile(plan,validate,lastShot) {
  fields(plan,['window','frame','steps'])
  const window=requireId(plan.window)
  const frame=Object.hasOwn(plan,'frame') ? requireId(plan.frame) : undefined
  if (JSON.stringify(plan).length>240000) throw Error('Plan too large.')
  const blocks=[]
  let total=0,refreshed=false,peeked=false,observing,needsObserver=false,titled
  function block(lines,canMatch,guard,otherwise=false) {
    const actions=[]
    let bind=0,previous
    for (const [i,line] of lines.entries()) {
      const [cmd]=words(line)
      if (cmd==='focus' && line!=='focus' && (total || i || otherwise))
        throw Error('Use point focus only at the beginning of a plan.')
      if (previous==='dialog' && !['accept','dismiss','viewDialog'].includes(cmd))
        throw Error('Follow a dialog with accept, dismiss or viewDialog.')
      if (['accept','dismiss'].includes(previous) && cmd!=='ready')
        throw Error('Check ready before continuing after a dialog.')
      if (cmd==='peek') {
        if (peeked || otherwise || (!guard && i===lines.length-1))
          throw Error('Use peek once before a later command, outside else. Use shot for the final view.')
        peeked=true
      }
      const ctx={window,frame,lastShot,previous,match:i===0 && canMatch}
      const next=[].concat(parse(line,ctx))
      // UI scans clear the controller's ID table. A numeric ID from the
      // preceding observation can no longer be a live target after a scan.
      if (refreshed && !ctx.bind && next.some(a=>a.control!==undefined))
        throw Error('UI scan replaced control IDs. Use match after an exact condition or a remembered target.')
      if (!otherwise && (cmd==='ui' || cmd==='until')) refreshed=true
      if (otherwise && !['state','ui','ocr','shot'].includes(cmd) && !(cmd==='observe' && next[0].mode==='status'))
        throw Error('Else may only observe using state, ui, ocr, observe or shot.')
      if (ctx.bind) bind=next.length
      if (!otherwise) {
        if (cmd==='title') titled=next[0].title
        for (const a of next) if (a.op==='key' && destructiveKey(a.keys)) {
          if (titled===undefined) throw Error(titleHint(a.keys))
          a.title=titled
        }
        if ((cmd==='key' && changesDocument(next[0].keys)) || ['picker','multi','accept','dismiss'].includes(cmd))
          titled=undefined
      }
      // wait and check read an observer that may have been started by an
      // earlier request. Confirm it before any input instead of failing
      // halfway through the plan.
      if (cmd==='observe' && next[0].mode==='start') observing=true
      if (cmd==='observe' && next[0].mode==='stop') observing=false
      if ((cmd==='wait' || cmd==='check') && observing===false)
        throw Error('This plan stops its observer before '+cmd+'. Add observe start again, or use ready MS for a plain pause.')
      if ((cmd==='wait' || cmd==='check') && observing===undefined) needsObserver=true
      actions.push(...next)
      previous=cmd
    }
    if (guard) {
      if (['dialog','accept','dismiss'].includes(previous)) throw Error('Return to the parent with ready before a condition.')
      if (guard.op==='ui' || guard.op==='until') refreshed=true
      actions.push(guard)
    }
    if ((total+=actions.length)>32) throw Error('Plan exceeds 32 actions including conditions and both branches.')
    validate(actions,false)
    return {actions,bind,guard}
  }

  let lines=[],canMatch=false
  const requested=steps(plan.steps)
  for (let i=0;i<requested.length;i++) {
    let step=requested[i]
    const next=requested[i+1]
    // Short forms compile to the same guards. Never treat a substring UI
    // search as an exact match or interpolate a screen string as a command.
    if (typeof step==='string' && typeof next==='string') {
      if (step==='shot' && next==='png' && i===requested.length-2) continue
      if ((step.startsWith('until ') && /^(click match$|fill match |remember [^ ]+ match$)/.test(next)) ||
          (step==='state ready' && !next.startsWith('state ready'))) {
        step={if:step,then:[next]}
        i++
      }
    }
    if (typeof step==='string') { lines.push(step); continue }
    fields(step,['if','then','else'])
    if (blocks.length>=4) throw Error('At most four conditions per plan.')
    const [op,title]=words(step.if)
    if ((op==='state' ? title!=='ready' : !['ui','ocr','until'].includes(op)) || !title.trim() || title!==title.trim() ||
        (op!=='ocr' && title.length>180))
      throw Error('Use ui or until with an exact name, ocr with one exact line, or state ready.')
    const guard=parse(op==='state'?'state':step.if,{window})
    delete guard.any
    if (op==='ui') guard.exact=true
    if (op==='ocr') guard.uncovered=true
    const segment=block(lines,canMatch,guard)
    if (Object.hasOwn(step,'else')) segment.otherwise=block(steps(step.else),false,null,true)
    blocks.push(segment)
    lines=[...steps(step.then)]
    canMatch=op==='ui' || op==='until'
  }
  blocks.push(block(lines,canMatch))
  if (needsObserver) blocks.observer={op:'observe',window,mode:'status'}
  return blocks
}

export function decision(guard,response) {
  const item=response.results?.at(-1)
  if (guard.op==='state') {
    if (response.foreground===guard.window && item?.window===guard.window && item.active===true &&
        item.enabled===true && item.minimized===false && item.popup===null) return {}
    return {reason:'Window is not ready.'}
  }
  const ui=guard.op!=='ocr'
  const candidates=ui ? item?.controls : item?.lines
  const key=ui ? 'name' : 'text'
  if (response.foreground!==guard.window || item?.partial!==false ||
      (ui && item.window!==guard.window) || !Array.isArray(candidates) ||
      candidates.some(c=>typeof c?.[key]!=='string' || c.truncated))
    return {reason:'Incomplete observation or focus change.'}
  const exact=candidates.filter(c=>c[key].toLowerCase()===guard.title.toLowerCase())
  if (!exact.length && guard.op!=='until') return {miss:true,reason:'No exact match.'}
  const found=exact[0]
  if (exact.length!==1 || (ui && (candidates.length!==1 || found.enabled!==true || !Number.isInteger(found.control) ||
      found.control<1 || found.control>max))) return {reason:'Ambiguous, disabled or invalid target.'}
  return {control:ui ? found.control : undefined}
}

export async function runPlan(plan,{validate,send,lastShot,blocks=compile(plan,validate,lastShot)}) {
  const out={completed:0}
  let control
  async function dispatch({actions,bind,guard}) {
    if (bind) {
      requireId(control)
      actions=actions.map((a,i)=>i<bind ? {...a,control} : a)
      validate(actions,false)
    }
    const response=await send(actions)
    const {completed,results,...meta}=response
    if (out.completed && meta.rejected) delete meta.rejected
    Object.assign(out,meta)
    if (Array.isArray(results)) (out.results??=[]).push(...results)
    const validCount=Number.isInteger(completed) && completed>=0 && completed<=actions.length
    if (validCount) out.completed+=completed
    if ('stopped' in meta || 'error' in meta || 'skipped' in meta) return
    if (!validCount || completed!==actions.length || (results!==undefined && !Array.isArray(results))) {
      out.error='Incomplete controller response. Inspect before continuing.'
      return
    }
    // An earlier observation cannot stand in for a missing final guard.
    if (guard) {
      const rows=actions.reduce((n,a)=>n+(a.op==='picker' ? a.files.length :
        Number(['wait','state','observe','remember','ui','ocr','until','menu'].includes(a.op))),0)
      if (results?.length!==rows || meta.shot) {
        out.error='Missing or unexpected observation. Remaining input skipped.'
        return
      }
    }
    return response
  }

  try {
    if (blocks.observer) {
      // Status on a window with no observer is an error before any input.
      const response=await send([blocks.observer])
      const {completed,results,...meta}=response
      if ('stopped' in meta || 'error' in meta || 'skipped' in meta || results?.[0]?.active!==true) {
        Object.assign(out,meta)
        if (!('stopped' in meta)) out.error=(meta.error ? meta.error+' ' : '')+
          'Plan wait and check need an active observer. Use ready MS for a plain pause, or add observe start before them. No plan input was sent.'
        return out
      }
    }
    for (const segment of blocks) {
      const response=await dispatch(segment)
      if (!response || !segment.guard) break
      const result=decision(segment.guard,response)
      if (result.reason) {
        if (result.miss && segment.otherwise && !await dispatch(segment.otherwise)) break
        out.skipped=result.reason+' Remaining input skipped.'
        break
      }
      control=result.control
    }
  } catch (err) {
    out.error=err?.message || 'Plan interrupted. Inspect before continuing.'
  }
  return out
}
