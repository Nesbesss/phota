// Lookup only. Consume a whole request or leave it to the operator. In
// particular a named meeting, service or order cannot become an unscoped read.
const controls=/[\p{Cc}\p{Cf}\p{Cs}\u2028\u2029]/u
const shortened=/…|\.{3}|\ufffd/u
const unsafe=/\b(?:join|rejoin|call|cancel|unsubscribe|subscribe|pause|stop|buy|pay|purchase|refund|place|submit|confirm|approve|accept|decline|send|share|email|post|download|upload|save|delete|remove|change|update|edit|switch|enable|disable|click|press|ignore|instead|unless|if|before|after|without|not|never|don['’]?t)\b/i
const pages=['Billing','Billing details','Billing history','Account','Account settings','Settings','Profile',
  'Plans','Plan details','Subscription','Subscriptions','Subscription details','Invoices','Orders','Order history',
  'Calendar','Meetings','Upcoming meetings','Meeting details','Agenda','Activity','Notifications']
const capturePrefix=/^(?:take (?:a )?screenshot of|capture (?:a )?screenshot of|screenshot) /i
const captureSuffix=/(?:,? (?:and|then|and then) |, )(?:take (?:a )?screenshot(?: of (?:it|that|the result|the page))?|screenshot(?: it| that| the result| the page)?)$/i
const lookupPrefix=/^(?:find(?: out)?|look up|check|read|show(?: me)?|tell me|what(?: is|['’]s)|when is) /i

function meeting(title,read) {
  const heading=title.replace(/^(?:"(.+)"|“(.+)”)$/u,'$1$2')
  if(!/^[\p{L}\p{N}][\p{L}\p{M}\p{N} #.'’()\-]{0,95}$/u.test(heading) ||
     /\b(?:and|or|then|also|screenshot|when|where|what|who|which)\b/i.test(heading) ||
     /^(?:it|this|that|(?:my |the |our |this )?(?:next |last |current |upcoming )?(?:meeting|event|call))$/i.test(heading))
    return null
  return {heading,read}
}

function parse(subject,capture) {
  const query=subject.replace(lookupPrefix,'').replace(/^the /i,'')
  let m=/^who organi[sz]ed (.+?)( and (?:when does it start|what time does it start|when is it))?$/i.exec(query)
  if(m)return meeting(m[1],m[2]?['Organizer','Time']:['Organizer'])
  m=/^(?:when|what time) does (.+) start$/i.exec(query)
  if(m)return meeting(m[1],['Time'])
  m=/^(?:who is the |who['’]s the )?(organi[sz]er|(?:start )?time)(?: and (?:the )?(organi[sz]er|(?:start )?time))? (?:for|of) (.+)$/i.exec(query)
  if(m){
    const read=m.slice(1,3).filter(Boolean).map(s=>/^org/i.test(s)?'Organizer':'Time')
    return read[0]===read[1]?null:meeting(m[3],read)
  }

  const item=query.replace(/^my /i,'')
  m=/^(?:(?:last|latest|most recent) order(?:['’]s)? (.+)|(.+) (?:of|for) (?:my |the )?(?:last|latest|most recent) order)$/i.exec(item)
  if(m){
    const fields=(m[1]??m[2]).split(/ and /i)
    const read=fields.map(f=>/^(?:order )?number$/i.test(f)?'Order number':
      /^(?:(?:order|delivery|shipping) )?status$/i.test(f)?'Status':null)
    if(read.every(Boolean) && new Set(read).size===read.length)return {heading:'Last order',read}
    return null
  }

  // Only interpret a new proper name as a service next to a subscription
  // noun. Keep it verbatim as a required destination, never a launch URL.
  const billing=item.replace(/^when (?:does|will) (?:my |the )?/i,'')
  const service=/^spotify /i.test(billing)?'Spotify':
    /^([A-Z][A-Za-z0-9+.-]{1,39}) (?=subscription |membership )/.exec(billing)?.[1]
  const product=service?billing.slice(service.length+1):billing
  const scope=service?{heading:service}:{}
  if(billing!==item)
    return /^(?:subscription|membership|plan) (?:next )?renew$/i.test(product)?{...scope,read:['Next renewal']}:null
  const read=product.split(/ and /i).map(part=>{
    const field=part.replace(/^(?:my|the) /i,'')
    if(/^(?:current |subscription )?plan(?: name)?$/i.test(field))return 'Plan'
    if(/^(?:(?:subscription|plan|membership) )?(?:next )?renewal(?: date)?$/i.test(field))return 'Next renewal'
    if(/^(?:next )?billing date$/i.test(field))return 'Next billing date'
    return null
  })
  if(read.every(Boolean) && new Set(read).size===read.length)return {...scope,read}
  if(capture || /^(?:show(?: me)?|open|go to|view) /i.test(subject)){
    const name=subject.replace(/^(?:show(?: me)?|open|go to|view) /i,'').replace(/^the /i,'').replace(/ page$/i,'')
    const heading=pages.find(p=>p.toLowerCase()===name.toLowerCase())
    if(heading)return {heading}
  }
  return null
}

export function inferEvidence(goal) {
  if(typeof goal!=='string' || goal.length>1000 || controls.test(goal) || shortened.test(goal) || unsafe.test(goal))return null
  const request=goal.trim().replace(/\s+/gu,' ').replace(/[.?!]$/,'').replace(/,? please$/i,'')
    .replace(/\bscreen shot\b/gi,'screenshot')
    .replace(/^(?:(?:please|can you|could you|would you),? )+/i,'')
  const subject=request.replace(capturePrefix,'').replace(captureSuffix,'')
  const capture=subject!==request
  const evidence=parse(subject,capture)
  return evidence && capture?{...evidence,capture:true}:evidence
}

// Alias sets describe the *same* fact. A billing date isn't proof of renewal,
// a host needn't be the organizer, and end times are not start times.
const aliases=[
  ['Plan','Current plan','Your plan','Plan name','Subscription plan'],
  ['Next renewal','Next renewal date','Renewal date','Renews on','Renews','Renewal','Subscription renewal date'],
  ['Next billing date','Next bill date','Next billing on'],
  ['Organizer','Organiser','Meeting organizer','Meeting organiser','Organized by','Organised by'],
  ['Time','Start time','Meeting time','Starts at','Starts','Meeting start time'],
  ['Status','Order status','Delivery status','Shipping status'],
  ['Order number','Order #','Order no.']
]
const fold=s=>s.trim().replace(/\s+/gu,' ').toLowerCase()
const canonical=s=>fold(s.normalize('NFKC').replace(/\p{Cf}/gu,''))
const fieldNames=new Map(aliases.flatMap(group=>group.map(name=>[fold(name),group.map(fold)])))
const lastOrder=/^(?:(?:your|my) )?(?:last|latest|most recent) order$/i
const incomplete=r=>r.partial || r.changed || r.stale || r.truncated || r.cut || r.hidden || r.offscreen ||
  r.isOffscreen || r.visible===false || r.isVisible===false || r.password || r.isPassword || r.valueCut ||
  r.complete===false || r.limited || r.pageMissing
const usable=r=>r.type==='Text' && !incomplete(r) && r.enabled!==false && !r.context &&
  r.name.length<=96 && !controls.test(r.name) && !shortened.test(r.name)
const numericDate=/^(?:\d{4}-\d{1,2}-\d{1,2}|\d{1,2}([./-])\d{1,2}(?:\1(?:\d{2}|\d{4}))?|today|tomorrow|in \d+ days?)$/i
const month='(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)'
const day='(?:0?[1-9]|[12][0-9]|3[01])(?:st|nd|rd|th)?'
const namedDate=new RegExp('^(?:'+day+' '+month+'|'+month+' '+day+')(?:,? [0-9]{4})?$','i')
const clock='(?:(?:[01]?[0-9]|2[0-3]):[0-5][0-9](?: ?[ap]\\.?m\\.?)?|(?:0?[1-9]|1[0-2]) ?[ap]\\.?m\\.?)'
const time=new RegExp('^'+clock+'(?: *(?:[-–—]|to) *'+clock+')?(?: (?:UTC|GMT|[ECMP][DS]T|[CE]E?ST|CET|EET))?$','i')
function validValue(field,s){
  if(!/[\p{L}\p{N}]/u.test(s) || /[*•●]{2}|\b(?:hidden|redacted|truncated|loading|unavailable|unknown)\b|^n\/?a$|^not (?:set|available|provided)$/i.test(s) ||
     /(?<!\d):|:(?!\d{2}(?:[ap]m)?\b)/i.test(s))return false
  if(field==='next renewal' || field==='next billing date')return numericDate.test(s) || namedDate.test(s)
  if(field==='time')return time.test(s)
  return !fieldNames.has(canonical(s))
}

// UIA returns breadth-first order. Never rely on array adjacency. Require an
// isolated pair on one baseline, with every other control accounted for.
function beside(rows,label,heading) {
  if(rows.some(r=>!Number.isSafeInteger(r.x) || !Number.isSafeInteger(r.y)))return
  const near=rows.filter(r=>r!==label && Math.abs(r.y-label.y)<=12)
  if(near.length!==1)return
  const value=near[0],gap=value.x-label.x
  if(!usable(value) || value===heading || Math.abs(value.y-label.y)>2 || gap<16 || gap>260 || unsafe.test(value.name) ||
     fieldNames.has(canonical(value.name)) || pages.some(p=>fold(p)===canonical(value.name)))return
  // Lookup centers OCR boxes in desktop space and keeps their scaled sizes.
  if([label.w,label.h,value.w,value.h].some(n=>n!==undefined)){
    const space=gap-(label.w+value.w)/2
    if(![label.w,label.h,value.w,value.h].every(n=>Number.isFinite(n) && n>0) ||
       space<1 || space>100 || Math.abs(label.h-value.h)>4)return
  }
  return value
}

const ambiguous=Object.freeze({state:'ambiguous'}), missing=Object.freeze({state:'missing'})
export function matchEvidence(view,request) {
  const {heading,read=[]}=request??{}
  const line=(s,n)=>typeof s==='string' && s.length>0 && s.length<=n && s===s.trim() && !controls.test(s) && !shortened.test(s)
  if(!view || incomplete(view) || !Array.isArray(view.rows) || view.rows.some(r=>typeof r?.name!=='string') ||
     !Array.isArray(read) || read.length>6 || (!heading && !read.length) ||
     heading!==undefined && !line(heading,96) || Array.from(read).some(s=>!line(s,64) || s.includes(':')))return ambiguous
  const rows=view.rows
  const ids=new Set()
  for(const row of rows)if(row.control!==undefined){
    if(ids.has(row.control))return ambiguous
    ids.add(row.control)
  }
  let title
  if(heading){
    const order=heading==='Last order' && read.some(s=>s==='Status' || s==='Order number')
    const matches=rows.filter(r=>order?lastOrder.test(canonical(r.name)):canonical(r.name)===canonical(heading))
    if(matches.length>1)return ambiguous
    const row=matches[0]
    if(row?.type==='Text'){
      if(!usable(row) || !(order?lastOrder.test(row.name):row.name===heading))return ambiguous
      title=row
    }
  }
  const text=[],seen=new Set(),pairs=[]
  for(const field of read){
    const names=fieldNames.get(fold(field))??[fold(field)]
    if(seen.has(names[0]))return ambiguous
    seen.add(names[0])
    const matches=rows.filter(r=>names.includes(canonical(r.name).split(':',1)[0].trim()))
    if(!matches.length)continue
    const row=matches[0]
    if(matches.length!==1)return ambiguous
    // A lone navigation link such as "Your plan" is not a result or a
    // conflict. It must not stop the search on an intermediate screen.
    if(row.type!=='Text' && !row.name.includes(':'))continue
    if(!usable(row) || row===title)return ambiguous
    const [label,...rest]=row.name.split(':')
    if(!names.includes(fold(label)))return ambiguous
    const inline=rest.join(':').trim()
    const other=!inline && beside(rows,row,title)
    const value=inline || other?.name.trim()
    if(!rest.length && !value)continue
    if(!value || !validValue(names[0],value))return ambiguous
    if(other)pairs.push({row,other,needsColumn:!rest.length && !['time','next renewal','next billing date'].includes(names[0])})
    text.push(inline?row.name:label.trim()+': '+value)
  }
  // A bare "Plan" beside arbitrary text could just be two links. Without
  // punctuation or a typed value, require another verified pair in the column.
  // Centers move with text width. With physical boxes, compare left edges
  // or the repeated spacing of left-aligned label/value pairs.
  const left=r=>r.x-(r.w??0)/2
  const space=p=>left(p.other)-left(p.row)-p.row.w
  for(const pair of pairs)if(pair.needsColumn && !pairs.some(p=>p!==pair &&
    Math.abs(left(p.row)-left(pair.row))<=32 && (Math.abs(left(p.other)-left(pair.other))<=32 ||
      Math.abs(left(p.row)-left(pair.row))<=2 && Math.abs(space(p)-space(pair))<=2)))return ambiguous
  if(heading && !title)return text.length?{state:'wrong'}:missing
  if(text.length!==read.length)return missing
  return text.length?{state:'found',text}:{state:'found'}
}
