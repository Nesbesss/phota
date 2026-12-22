// Advisory selectors only. Callers must verify each label against the live UI.
import {lstatSync,mkdirSync,readFileSync,renameSync,unlinkSync,writeFileSync} from 'node:fs'
import {homedir} from 'node:os'
import {dirname,join} from 'node:path'
import {randomUUID} from 'node:crypto'

const maxBytes=98_304
const norm=s=>s.normalize('NFKC').trim().replace(/\s+/gu,' ').toLowerCase()
const sensitive=/p[a@]ss[\s_-]*(?:w[o0]?rd|wd|code|phrase)|secret|credential|token|(?:api|private|access)[\s_-]*key|bearer|authorization|(?:^|[^\p{L}])(?:pwd|pin|otp|2fa|cvv|cvc|mfa|recovery code|verification code)\b/iu
const opaque=/\b(?:sk[-_]|gh[pousr]_|github_pat_|AKIA|xox[baprs]-|eyJ)[\w.-]{6,}|[\w-]{32,}|(?:\d[ -]?){13,}|[^\s@]+@[^\s@]+/i
function safe(s){
  if(typeof s!=='string' || s.length>120 || !s.trim() || /[\p{Cc}\p{Cf}\p{Cs}]/u.test(s))return false
  const normalized=norm(s)
  return normalized.length<=120 && !/[\\/=]/.test(normalized) && !sensitive.test(normalized) && !opaque.test(normalized)
}

function cleanTitle(title){
  if(typeof title!=='string' || title.length>4096)return ''
  const label=title.normalize('NFKC')
    .replace(/(?:\b(?:https?|ftp):\/\/|\bwww\.)\S+/gi,' ')
    .replace(/\b(?:\d{4}[-/]\d{1,2}[-/]\d{1,2}T?|\d{1,2}[-/]\d{1,2}[-/]\d{4})/gi,' ')
    .replace(/\b\d{1,2}:\d{2}(?::\d{2}(?:\.\d+)?)?(?:\s?[ap]m|Z|[+-]\d\d:\d\d)?\b/gi,' ')
    .replace(/[(\[]\s*(?:\d+\+?(?:\s+(?:unread|new))?)?\s*[)\]]/gi,' ')
    .replace(/^\s*\d+\+?\s+(?:new|unread)\b/i,' ')
    .replace(/\s+/gu,' ').trim()
    .replace(/^(?:[-–—|·•]\s*)+|(?:\s*[-–—|·•])+$/gu,'')
    .replace(/([-–—|·•])(?: [-–—|·•])+/gu,'$1')
  return safe(label)?label:''
}

// Controls can change between scans (menus, focus, pagination). An unsafe or
// missing title disables caching instead of pooling unrelated anonymous screens.
export function screenKey(title,controls=[]){
  return norm(cleanTitle(title))
}

const interactive=new Set(['button','splitbutton','hyperlink','link','menuitem','menu','tabitem','tab',
  'checkbox','radiobutton','radio','switch','togglebutton','edit','textbox','searchbox','combobox',
  'listitem','treeitem','dataitem','slider','spinner','scrollbar','headeritem','option'])
function compact(rows){
  const result=[]
  if(Array.isArray(rows))for(const row of rows){
    if(!row || row.password || row.isPassword || row.IsPassword || row.sensitive || row.isSensitive ||
      row.protected || row.isProtected || row.passwordChar || row.type && !safe(row.type))continue
    const role=row.role??row.type
    if(!safe(role) || !interactive.has(norm(role).replace(/[\s_-]/g,'')) || !safe(row.name))continue
    result.push({name:row.name,role})
    if(result.length===80)break
  }
  return result
}

const limit=(n,max)=>Number.isInteger(n)?Math.min(max,Math.max(0,n)):max
function touch(map,key,item,capacity){
  map.delete(key)
  map.set(key,item)
  if(map.size>capacity)map.delete(map.keys().next().value)
}
const aliasId=(requested,role)=>safe(requested) && (role==='' || safe(role))?norm(requested)+'\0'+norm(role):null
const pending=new Set()
function flushPending(){
  for(const flush of pending)flush()
}

export function createPlaybook({path=process.env.NASSIMDIVE_PLAYBOOK_PATH ||
  join(process.env.LOCALAPPDATA || homedir(),'Nassimdive','playbook-cache.json'),maxKeys=200,maxAliases=40}={}){
  maxKeys=limit(maxKeys,200)
  maxAliases=limit(maxAliases,40)
  const screens=new Map()
  let loaded=false,dirty=false,timer,hits=0,misses=0,writes=0

  function load(){
    if(loaded)return
    loaded=true
    try{
      const info=lstatSync(path,{throwIfNoEntry:false})
      if(!info?.isFile() || info.size>maxBytes)return
      const data=JSON.parse(readFileSync(path,'utf8'))
      if(data?.version!==1 || !Array.isArray(data.screens))return
      for(const entry of data.screens){
        if(!safe(entry?.key) || !Array.isArray(entry.aliases))continue
        const aliases=new Map()
        for(const a of entry.aliases){
          const id=aliasId(a?.requested,a?.role)
          if(!id || !safe(a.name) || !Number.isSafeInteger(a.hits) || a.hits<0)continue
          touch(aliases,id,{requested:norm(a.requested),name:a.name,role:a.role,hits:a.hits},maxAliases)
        }
        const title=cleanTitle(entry.title), controls=compact(entry.controls)
        if(title || controls.length || aliases.size)touch(screens,entry.key,{title,controls,aliases},maxKeys)
      }
    }catch{} // Missing, inaccessible or corrupt caches are cold starts.
  }

  // Keep most recently used screens first in the byte budget, then restore
  // oldest-first insertion order for the next session's LRU.
  function serialize(){
    const header='{"version":1,"screens":['
    let bytes=header.length+2
    const rows=[]
    for(const [key,{title,controls,aliases}] of [...screens].reverse()){
      const row=JSON.stringify({key,title,controls,aliases:[...aliases.values()]})
      bytes+=Buffer.byteLength(row)+(rows.length?1:0)
      if(bytes>maxBytes)break
      rows.push(row)
    }
    return header+rows.reverse().join(',')+']}'
  }

  function flush(){
    clearTimeout(timer)
    timer=undefined
    pending.delete(flush)
    if(!pending.size)process.removeListener('exit',flushPending)
    if(!dirty)return
    let tmp
    try{
      const info=lstatSync(path,{throwIfNoEntry:false})
      if(info && (!info.isFile() || !(info.mode&0o222)))return
      const dir=dirname(path)
      mkdirSync(dir,{recursive:true,mode:0o700})
      tmp=join(dir,'.playbook-'+randomUUID()+'.tmp')
      writeFileSync(tmp,serialize(),{flag:'wx',mode:0o600})
      renameSync(tmp,path)
      dirty=false
      writes++
    }catch{
      if(tmp)try{unlinkSync(tmp)}catch{}
    }
  }
  function changed(){
    dirty=true
    if(timer)return timer.refresh()
    if(!pending.size)process.once('exit',flushPending)
    pending.add(flush)
    timer=setTimeout(flush,150).unref()
  }
  function update(key,screen){
    touch(screens,key,screen,maxKeys)
    changed()
  }
  function lookupAlias(key,requested,role=''){
    load()
    const screen=screens.get(key), id=aliasId(requested,role)
    const alias=screen?.aliases.get(id)
    if(!alias){misses++;return null}
    hits++
    alias.hits=Math.min(Number.MAX_SAFE_INTEGER,alias.hits+1)
    touch(screen.aliases,id,alias,maxAliases)
    update(key,screen)
    return {name:alias.name,role:alias.role,hits:alias.hits}
  }
  function recordAlias(key,requested,actualName,role=''){
    const id=aliasId(requested,role)
    if(!maxKeys || !maxAliases || !safe(key) || !id || !safe(actualName))return
    load()
    const screen=screens.get(key)??{title:'',controls:[],aliases:new Map()}
    const prior=screen.aliases.get(id)
    touch(screen.aliases,id,{requested:norm(requested),name:actualName,role,
      hits:prior?.name===actualName?prior.hits:0},maxAliases)
    update(key,screen)
  }
  function evictAlias(key,requested,role=''){
    load()
    const screen=screens.get(key)
    if(!screen?.aliases.delete(aliasId(requested,role)))return
    if(!screen.aliases.size && !screen.title && !screen.controls.length)screens.delete(key)
    changed()
  }
  function recordScreen(key,title,controls){
    if(!maxKeys || !safe(key))return
    load()
    update(key,{title:cleanTitle(title),controls:compact(controls),aliases:screens.get(key)?.aliases??new Map()})
  }
  function getHints(key){
    load()
    const screen=screens.get(key)
    if(!screen)return null
    if(screens.size>1)update(key,screen)
    return {title:screen.title,controls:screen.controls.map(c=>({...c})),
      aliases:Array.from(screen.aliases.values(),a=>({...a}))}
  }
  function stats(){
    load()
    let aliases=0
    for(const screen of screens.values())aliases+=screen.aliases.size
    return {keys:screens.size,aliases,hits,misses,writes}
  }
  return {lookupAlias,recordAlias,evictAlias,recordScreen,getHints,flush,stats}
}

export const defaultPlaybook=createPlaybook()
