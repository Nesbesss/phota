// Hints for verified read-only lookups. The caller owns scope verification,
// the pre-input scan and all action/result checks, including on a cache hit.
import {createHmac,randomBytes,timingSafeEqual} from 'node:crypto'
import {lstat,mkdir,open,realpath,rename,unlink} from 'node:fs/promises'
import {homedir} from 'node:os'
import {dirname,isAbsolute,join,relative} from 'node:path'
import {canonical,excluded,places} from './navigate.mjs'

const ttl=7*86400000, capacity=256, maxBytes=48*1024
const helpPlace=/^(?:(?:help|support)(?: cent(?:er|re))?|help & support|faqs?|documentation)$/
const line=(s,n)=>typeof s==='string' && s.length>0 && s.length<=n && s.trim()===s && !/[\x00-\x1f\x7f]/u.test(s)
const requireValid=ok=>{if(!ok)throw Error('Unavailable route memory.')}

function lookup({scope,goal,heading,read}){
  // The host may serialize a compound scope using separators. Treat it as
  // opaque, never parse it or trim it for matching.
  requireValid(typeof scope==='string' && scope.trim() && scope.length<=8192 && line(goal,1000))
  if(heading!==undefined)requireValid(line(heading,96) && !heading.includes('"'))
  if(read!==undefined)requireValid(Array.isArray(read) && read.length>0 && read.length<=6 &&
    Array.from(read).every(s=>line(s,64) && !/[:"]/.test(s)) && new Set(read.map(canonical)).size===read.length)
  return JSON.stringify([scope,goal,heading,read])
}

// Only names in the current scan can be returned. Ignore scan-local IDs, field
// values and ephemeral focus. Bind all ordered labels, roles, positions and
// choice states, including disabled controls and non-navigation rows.
function screen(view,history,goal){
  requireValid(line(view.title,4096) && !excluded(view) && !view.limited && !view.pageMissing &&
    (view.complete===undefined || view.complete===true) && Array.isArray(view.rows) &&
    view.rows.length>0 && view.rows.length<=100 && Array.isArray(history) && history.length<6)
  const visited=new Set(),names=new Set(),controls=new Set(),choices=[],layout=[]
  for(const name of history){
    requireValid(line(name,96) && places.has(name.toLowerCase()) && !visited.has(canonical(name)))
    visited.add(canonical(name))
  }
  const helpOnly=!history.length && /^(?:please\s+)?how (?:do i|can i|to)\b/i.test(goal)
  for(const r of view.rows){
    const {type,name,control,enabled,x,y,toggle,selected}=r
    requireValid(!excluded(r) && line(name,96) && line(type,48) && typeof enabled==='boolean' &&
      Number.isSafeInteger(control) && control>0 && !controls.has(control) &&
      (x===undefined && y===undefined || Number.isSafeInteger(x) && Number.isSafeInteger(y)) &&
      (toggle===undefined || typeof toggle==='string') && (selected===undefined || typeof selected==='boolean'))
    controls.add(control)
    layout.push([type,name,enabled,x,y,toggle,selected,r.fillable,r.long,r.observed])
    const key=canonical(name)
    if(!places.has(key))continue
    requireValid(!names.has(key))
    names.add(key)
    if(!places.has(name.toLowerCase()) || visited.has(key) || !enabled || toggle!==undefined ||
       selected===true || !['Button','Hyperlink','TabItem'].includes(type) ||
       type==='TabItem' && selected!==false || helpOnly && !helpPlace.test(key))continue
    choices.push({op:type==='TabItem'?'tab':'browse',name})
  }
  requireValid(choices.length)
  return {layout:JSON.stringify([history,view.title,layout,choices]),choices}
}

function snapshots(entries,goal){
  requireValid(Array.isArray(entries) && entries.length>0 && entries.length<=6)
  const pages=Array.from(entries,({view,history,step})=>{
    const {layout,choices}=screen(view,history,goal)
    const choice=choices.find(s=>s.name===step.name && s.op===step.op)
    requireValid(choice && Object.keys(step).length===2 && Object.hasOwn(step,'name') && Object.hasOwn(step,'op'))
    return {layout,choice}
  })
  requireValid(new Set(pages.map(p=>p.layout)).size===pages.length)
  return pages
}

// Windows inherits the user's LocalAppData ACL. On POSIX also require private
// permissions. Reject redirected directories and linked or oversized files.
const privateToUser=s=>process.platform==='win32' || s.uid===process.getuid() && !(s.mode&0o077)
async function localDirectory(dir,create){
  requireValid(isAbsolute(dir) && !/^[\\/]{2}/.test(dir))
  if(create){
    // Resolve the nearest existing ancestor before creating any descendants.
    let parent=dir
    while(!await lstat(parent).catch(e=>{if(e.code!=='ENOENT')throw e})){
      requireValid(dirname(parent)!==parent)
      parent=dirname(parent)
    }
    requireValid(!relative(parent,await realpath(parent)))
    if(parent!==dir)await mkdir(dir,{recursive:true,mode:0o700})
  }
  const info=await lstat(dir)
  requireValid(info.isDirectory() && privateToUser(info) && !relative(dir,await realpath(dir)))
}
async function readLocal(path,max){
  const info=await lstat(path).catch(e=>{if(e.code!=='ENOENT')throw e})
  if(!info)return
  requireValid(info.isFile() && info.nlink===1 && privateToUser(info) && info.size>0 && info.size<=max)
  const file=await open(path,'r')
  try{
    const stat=await file.stat()
    requireValid(stat.dev===info.dev && stat.ino===info.ino && stat.size===info.size)
    const data=Buffer.alloc(info.size+1)
    requireValid((await file.read(data)).bytesRead===info.size)
    return data.subarray(0,info.size)
  }finally{await file.close()}
}
async function writeNew(path,data){
  const file=await open(path,'wx',0o600)
  try{await file.writeFile(data)}finally{await file.close()}
}
const mac=(key,data)=>createHmac('sha256',key).update(data).digest()
const digest=(key,...parts)=>mac(key,JSON.stringify(parts)).toString('hex')
const hex=s=>typeof s==='string' && /^[0-9a-f]{64}$/.test(s)

async function load(dir,create){
  await localDirectory(dir,create)
  const path=join(dir,'routes-v1.bin'),secret=join(dir,'routes-v1.key')
  const raw=await readLocal(path,maxBytes)
  let key=await readLocal(secret,32)
  if(!key && create && !raw){
    key=randomBytes(32)
    await writeNew(secret,key)
  }
  requireValid(key?.length===32)
  const records=new Map()
  if(raw){
    const body=raw.subarray(32)
    requireValid(raw.length>32 && timingSafeEqual(raw.subarray(0,32),mac(key,body)))
    const entries=JSON.parse(body)
    requireValid(Array.isArray(entries) && entries.length<=capacity)
    const now=Date.now(),seen=new Set()
    for(const entry of entries){
      requireValid(Array.isArray(entry) && entry.length===3)
      const [id,choice,at]=entry
      requireValid(hex(id) && hex(choice) && !seen.has(id) && Number.isSafeInteger(at) && at>0)
      seen.add(id)
      if(at<=now && now-at<ttl)records.set(id,[id,choice,at])
    }
  }
  return {path,key,records}
}
async function save({path,key,records}){
  const body=Buffer.from(JSON.stringify([...records.values()].slice(-capacity)))
  const temp=path+'.'+randomBytes(12).toString('hex')+'.tmp'
  const file=await open(temp,'wx',0o600)
  try{
    try{await file.writeFile(Buffer.concat([mac(key,body),body]))}finally{await file.close()}
    await rename(temp,path)
  }catch(e){
    await unlink(temp).catch(()=>{})
    throw e
  }
}

// Serialize read/modify/rename across instances in the controller. Always
// reauthenticate from disk, even for repeated lookups in the same process.
let writer=Promise.resolve()
function change(fn){
  writer=writer.then(fn).catch(()=>{})
  return writer
}
export function createRouteMemory(options={}){
  let context,dir,goal
  try{
    goal=options.goal
    dir=options.dir===undefined ? (process.env.LOCALAPPDATA ? join(process.env.LOCALAPPDATA,'Nassimdive','routes') :
      join(homedir(),'.nassimdive','routes')) : options.dir
    context=lookup(options)
  }catch{}
  const identify=(key,layout)=>digest(key,'route-v1',context,layout)
  const choiceId=(key,id,s)=>digest(key,'choice-v1',id,s.op,s.name)
  return {
    async recall(view,history){
      if(!context)return null
      try{
        await writer
        const {key,records}=await load(dir,false)
        const {layout,choices}=screen(view,history,goal)
        const id=identify(key,layout),record=records.get(id)
        return record && choices.find(s=>choiceId(key,id,s)===record[1]) || null
      }catch{return null}
    },
    async remember(entries){
      if(!context)return
      let pages
      try{pages=snapshots(entries,goal)}catch{return}
      return change(async()=>{
        const store=await load(dir,true),{records,key}=store
        const now=Date.now()
        for(const {layout,choice} of pages){
          const id=identify(key,layout)
          records.delete(id)
          records.set(id,[id,choiceId(key,id,choice),now])
        }
        await save(store)
      })
    },
    async forget(view,history){
      if(!context)return
      let layout
      try{layout=screen(view,history,goal).layout}catch{return}
      return change(async()=>{
        const store=await load(dir,false)
        if(store.records.delete(identify(store.key,layout)))await save(store)
      })
    }
  }
}
