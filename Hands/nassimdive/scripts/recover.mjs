// Read-only proposals for hybrid navigation. The caller must re-evaluate the
// proposal against a fresh view, bind the exact control and verify the result.
import {canonical,excluded,places} from './navigate.mjs'
import {busy} from './task.mjs'

// createView flattens the page. Order, focus and proximity do not establish
// which dialog owns a button. Require one recognizable message, one matching
// escape and no competing prompt or unexplained actions.
const cookies={
  message:/^(?:cookies|optional cookies|cookie (?:banner|consent|notice|preferences|settings|choices)|privacy (?:&|and) cookies|cookies (?:&|and) privacy|your cookie choices|(?:we|this (?:web)?site|we and our partners) uses? (?:(?:essential|optional) )?cookies\b.*)[.!?]?$/i,
  exit:new Set(['reject all','decline all','reject cookies','decline cookies','reject all cookies','decline all cookies',
    'reject optional cookies','decline optional cookies','reject all optional cookies','decline all optional cookies',
    'reject non-essential cookies','decline non-essential cookies','reject nonessential cookies',
    'reject optional','decline optional','decline all optional','reject all optional',
    'necessary only','essential only','only necessary','only essential','necessary cookies only','essential cookies only',
    'only necessary cookies','only essential cookies','use necessary cookies only','use essential cookies only',
    'use only essential cookies','use only necessary cookies','continue without accepting']),
  other:new Set(['accept','accept all','accept cookies','accept all cookies','accept optional cookies',
    'allow all','allow all cookies','manage cookies','manage options','manage preferences','cookie settings',
    'cookie policy','customize','customise'])
}
const promotion={
  message:/^(?:(?:special|exclusive|limited[- ]time|promotional|welcome) offer|promotion|(?:sign up for|subscribe to|join|get) (?:our |the )?(?:weekly )?newsletter|newsletter sign[- ]?up|(?:get|save) \d{1,2}%(?: off)?(?: (?:your|on your) first order)?|try premium(?: for free)?)[.!?]?$/i,
  exit:new Set(['no thanks','no, thanks','not now','dismiss','dismiss offer','dismiss promotion','skip offer']),
  other:new Set(['subscribe','sign up','get offer','claim offer','view offer','try premium','upgrade','upgrade now'])
}
const info={
  message:/^(?:what['’]s new|new features|(?:welcome|product|guided|quick|feature) tour|take a (?:quick )?tour|quick tip|tip of the day|new feature announcement)[.!?]?$/i,
  exit:new Set(['dismiss','dismiss dialog','dismiss tip','dismiss announcement','skip tour','not now','no thanks','no, thanks']),
  other:new Set(['take a tour','start tour','show me','view changes','see what’s new',"see what's new"])
}
const dialogs=[cookies,promotion,info]
const exits=new Set(dialogs.flatMap(d=>[...d.exit]))
const common=new Set(['back','learn more','privacy policy'])
const privilege=/\b(?:admin(?:istrator)?|user account control|security|permissions?|access request|request(?:s|ing)? access|wants to|allow|make changes|grant|clipboard|camera|microphone|location|(?:enable|show|send) notifications)\b/i
const credentials=/\b(?:passwords?|passcode|passkey|pin|otp|sign[- ]?in|log[- ]?in|authentication|authenticate|verification|verify|authori[sz](?:e|ation)|approve|two[- ]factor|one[- ]time code)\b/i
const caution=/\b(?:agree|terms|confirm(?:ation)?|are you sure|unsaved|save changes|discard|delete|leave|join meeting|invitations?|requests?|cancel|payment|checkout|pay|install|download|warning|error|failed|denied|try again)\b/i
const protectedPrompt=s=>privilege.test(s) && !cookies.other.has(s) || credentials.test(s) || caution.test(s)
const names=a=>Array.isArray(a) && Array.from(a).every(s=>typeof s==='string' && s.trim())

export function recovery({view,history=[],goal,heading,read=[],scrolls=0,visited=[],stuck=false}={}){
  if(!view || view.complete!==true || excluded(view) || view.limited || view.pageMissing || view.popup ||
     !Array.isArray(view.rows) || !view.rows.length || !names(history) || !names(visited) ||
     history.some(n=>!places.has(n.toLowerCase())) || new Set(history.map(canonical)).size!==history.length ||
     !Number.isSafeInteger(scrolls) || scrolls<0 || typeof stuck!=='boolean' ||
     !names(read) || heading!==undefined && !names([heading]) || typeof goal!=='string' || !goal.trim())return null

  const text=[],actions=[],ids=new Set(),labels=new Set()
  if(typeof (view.title??'')!=='string' || protectedPrompt(canonical(view.title??'')))return null
  for(const r of view.rows){
    if(typeof r?.name!=='string' || !r.name.trim() || /[\p{Cc}\p{Cf}]/u.test(r.name) ||
       excluded(r) || r.toggle!==undefined || !Number.isSafeInteger(r.control) || r.control<1 || ids.has(r.control))return null
    ids.add(r.control)
    const key=canonical(r.name)
    if(protectedPrompt(key) || (exits.has(key) || places.has(key) || key==='back') && labels.has(key))return null
    labels.add(key)
    if(r.type==='Text')text.push(r.name)
    else if(['Button','Hyperlink','TabItem'].includes(r.type))actions.push(r)
    else if(r.type!=='Edit' || !/^search(?: this site)?$/i.test(r.name) ||
            r.focused || r.long || !r.observed || r.value!=='')return null
  }
  if(busy(view,{rows:[]}))return null
  const prompts=dialogs.filter(d=>text.some(s=>d.message.test(s)))
  // A generic privacy title alone does not identify a cookie choice.
  if(!prompts.includes(cookies) && text.some(s=>/^we value your privacy[.!]?$/i.test(s)) &&
     actions.some(r=>cookies.exit.has(r.name.toLowerCase()) && /\bcookies\b/i.test(r.name)))prompts.push(cookies)
  const dialog=prompts[0]
  const candidates=actions.filter(r=>exits.has(canonical(r.name)))
  const used=new Set(visited.map(canonical))
  const available=r=>r.enabled===true && r.selected!==true && !used.has(canonical(r.name))
  if(prompts.length>1 || actions.some(r=>{
    const name=r.name.toLowerCase()
    return !places.has(name) && !common.has(name) && !dialog?.other.has(name) && !dialog?.exit.has(name)
  }))return null
  if(dialog){
    const r=candidates[0]
    if(candidates.length!==1 || r.type!=='Button' || !available(r) || !dialog.exit.has(r.name.toLowerCase()) ||
       [...used].some(n=>dialog.exit.has(n)) || dialog===cookies && /\bcookies?\b/i.test(goal))return null
    return {op:'dismiss',name:r.name}
  }
  if(!stuck || !heading && !read.length || !text.length)return null

  // Preserve any evidence of the requested record. Never back out from under
  // a visible heading or partial readout and combine values across records.
  const headings=heading?text.filter(s=>canonical(s)===canonical(heading)):[]
  const values=read.map(label=>text.filter(s=>s.includes(':') && canonical(s.split(':',1)[0])===canonical(label)))
  if(headings.length>1 || values.some(rows=>rows.length>1) ||
     headings.length && !read.length || read.length && values.every(rows=>rows.length))return null
  const partial=headings.length || values.some(rows=>rows.length)
  const back=actions.find(r=>r.name.toLowerCase()==='back')
  if(back && !partial){
    return history.length && available(back) && ['Button','Hyperlink'].includes(back.type)
      ? {op:'back',name:back.name} : null
  }
  // A sparse page can be a canvas awaiting visual inspection. Do not burn a
  // wheel action on a handful of headings or an unnamed control.
  if(scrolls>=2 || view.lookup?.blank?.length)return null
  const page=view.lookup?.page
  const fullPage=page && page.h>0 && view.rows.some(r=>r.type==='Text' && r.y>=page.y+page.h*0.9)
  if(!partial && !fullPage && text.length<8 &&
     !text.some(s=>/\b(?:scroll|below|more results)\b/i.test(s)))return null
  return {op:'scroll',amount:-3}
}
