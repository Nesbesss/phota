// Read-only. A point is a suggestion for the operator on this JPEG only.
import {readVision} from './vision.mjs'
const root='http://127.0.0.1:8090'
// A complete, raw UIA observation can answer exact single-control requests
// without spending a vision pass. Neither source may authorize input.
const types=new Map([
  ['Button','button'],['RadioButton','radio button'],['CheckBox','checkbox'],
  ['MenuItem','menu item'],['Slider','slider'],['Hyperlink','link'],['Edit','input field'],
  ['TabItem','tab'],['ComboBox','dropdown'],['Spinner','spinner'],['SplitButton','split button']
])
const obstacles=new Set([...types.keys(),'ListItem','TreeItem','DataItem','HeaderItem','ScrollBar','Thumb','Custom'])
const normal=s=>typeof s==='string'?s.trim().toLowerCase():''
const valid=b=>b&&[b.x,b.y,b.w,b.h].every(Number.isFinite)&&b.w>0&&b.h>0
const fits=(b,a)=>valid(b)&&b.x>=a.x&&b.y>=a.y&&b.x+b.w<=a.x+a.w&&b.y+b.h<=a.y+a.h
const unavailable=(r,a)=>r.enabled!==true||r.offscreen||r.isOffscreen||r.hidden||r.visible===false||
  r.isVisible===false||r.isPassword||r.password||r.truncated||r.cut||r.stale||r.changed||!fits(r.bounds,a)
// Work in frame pixels. UIA rectangles are in desktop coordinates, including
// negative monitor origins. Keep the original control for state checks.
const cx=b=>b.x+b.w/2, cy=b=>b.y+b.h/2
const dy=(a,b)=>Math.abs(cy(a)-cy(b))
const intersects=(a,b)=>a.x<b.x+b.w&&b.x<a.x+a.w&&a.y<b.y+b.h&&b.y<a.y+a.h
const contains=(b,x,y)=>b.x<=x&&x<b.x+b.w&&b.y<=y&&y<b.y+b.h
const miss=(reason='ambiguous')=>({status:'no_point',reason})
const point=b=>({status:'unverified',x:Math.floor(cx(b)),y:Math.floor(cy(b))})
const median=values=>values.sort((a,b)=>a-b)[Math.floor(values.length/2)]
const clean=s=>normal(s).normalize('NFC').replace(/(\p{L})\u2019(?=\p{L})/gu,"$1'").replace(/["“”‘’]/gu,'').replace(/(?:^|\s)'([^']+)'(?=\s|$)/g,' $1')
  .replace(/,\s+/g,' ').replace(/\s+/g,' ').trim()
const amount=/\s+[$€£¥]\s*\d+(?:[.,]\d+)*$/u
const actionName=b=>b.n.replace(amount,'')
function frameControls(shot,ui){
  const {bounds:a,width,height}=shot,sx=width/a.w,sy=height/a.h
  return ui.controls.filter(c=>c&&valid(c.bounds)).map(c=>{
    const {x,y,w,h}=c.bounds
    return {x:(x-a.x)*sx,y:(y-a.y)*sy,w:w*sx,h:h*sy,n:clean(c.name),type:c.type,c}
  })
}
function usable(shot,ui){
  return valid(shot?.bounds)&&Number.isInteger(shot.width)&&shot.width>0&&Number.isInteger(shot.height)&&shot.height>0&&
    Number.isInteger(shot.window)&&shot.window>0&&ui?.window===shot.window&&!ui.changed&&!ui.stale&&
    typeof ui.partial==='boolean'&&Array.isArray(ui.controls)
}
function blocked(b,shot,controls){
  if(b.c&&unavailable(b.c,shot.bounds)||b.w<2||b.h<2||!fits(b,{x:0,y:0,w:shot.width,h:shot.height}))return 'unavailable'
  if(controls.some(t=>t!==b&&!t.c.offscreen&&intersects(t,b)&&
    (obstacles.has(t.type)||t.type==='Text'&&t.n!==b.n)))return 'overlap'
}
function checked(b,shot,controls){
  const reason=blocked(b,shot,controls)
  return reason?miss(reason):point(b)
}

// Resolve the action against observed captions. Internal punctuation (file
// extensions, times, reference numbers) is significant. An unrecognized
// qualifier must never silently weaken the request.
function parse(goal,names){
  let g=clean(goal).replace(/[?.!]$/,'').replace(/^(?:(?:please|where is|find|locate|show me|show|point to|the) )+/,'')
  const reverse=g.match(/^(?:in |on )?(?:the )?row (?:for|with) (.+?) (?:locate|find|show|point to) (?:the )?(.+)$/)
    ??g.match(/^(.+?) (?:—|–|-) (.+? button)$/)
  if(reverse)g=reverse[2]+' for '+reverse[1]
  const captions=[...new Set(names)].filter(Boolean).sort((a,b)=>b.length-a.length)
  const prefix=s=>captions.find(n=>s.startsWith(n+' '))
  const nested=g.replace(/^(?:open|press|click|use|select|choose|pick) (?:the )?/,'')
  const inner=nested!==g&&prefix(nested)
  if(inner&&/^(?: button)? (?:for|on|in|beside|next to|under) /.test(nested.slice(inner.length)))g=nested
  else if(!prefix(g))g=nested
  const action=prefix(g)
  if(!action)return
  return {action,rest:g.slice(action.length).trim()}
}
const glue=new Set('a an the button row for in on of with from to under at by next beside alongside near labelled labeled named called set item entry list card column section copy'.split(' '))
function terms(rest,labels){
  const names=[...new Set(labels.map(l=>l.n))].filter(Boolean).sort((a,b)=>b.length-a.length)
  const top=Math.min(...labels.map(cy))
  const nouns=new Set(labels.filter(l=>l.type==='Heading'||cy(l)<top+3*l.h)
    .flatMap(l=>l.n.split(' ')).filter(w=>w.endsWith('s')).map(w=>w.slice(0,-1)))
  // A qualifier can itself contain a preposition, so match full captions first.
  const fields=[]
  while(rest){
    const name=names.find(n=>rest===n||rest.startsWith(n+' '))
    if(name){
      fields.push(name)
      rest=rest.slice(name.length).trim()
    }else{
      const [word,next]=rest.split(' ')
      if(!next&&/^(?:for|with|from|to|under|at|by|next|beside|alongside|near|named|called)$/.test(word))return
      if(!glue.has(word)&&!nouns.has(word)&&!(fields.length&&next==='to'&&/^[a-z]+$/.test(word)&&!negative.test(word)))return
      rest=rest.slice(word.length).trim()
    }
  }
  return fields.length?fields:undefined
}
function clusters(items,key,tolerance){
  const groups=[]
  for(const b of [...items].sort((a,b)=>key(a)-key(b))){
    const last=groups.at(-1)
    if(last&&key(b)-key(last[0])<=tolerance)last.push(b)
    else groups.push([b])
  }
  return groups
}
function aligned(l,b){
  const overlap=Math.min(l.y+l.h,b.y+b.h)-Math.max(l.y,b.y)
  return overlap>=.65*Math.min(l.h,b.h)&&dy(l,b)<=.4*Math.max(l.h,b.h)&&
    Math.max(l.h,b.h)<=2.2*Math.min(l.h,b.h)
}

// Each repeated action column and baseline defines a possible slot, including
// holes. Missing or disabled buttons must not break a tie between records.
function grid(actions,labels,variable){
  const h=median(actions.map(b=>b.h)),w=median(actions.map(b=>b.w))
  const cols=clusters(actions,cx,Math.max(5,w*.15)).map(g=>median(g.map(cx)))
  const rows=clusters(actions,cy,Math.max(4,h*.35)).map(g=>median(g.map(cy)))
  const pitch=cols.length>1?(cols.at(-1)-cols[0])/(cols.length-1):0
  const gaps=rows.slice(1).map((y,i)=>y-rows[i])
  const stride=median(gaps)
  // Reject sparse Cartesian products and inconsistent control sizes.
  if(pitch&&rows.length<2||cols.length*rows.length>actions.length*2||actions.some(b=>b.h>h*1.5||b.h<h*.65))return
  if(gaps.some(g=>g<h)||cols.some((x,i)=>Math.abs(x-cols[0]-pitch*i)>pitch*.08))return
  const slots=rows.flatMap(y=>cols.map((x,i)=>({x,y,i,buttons:actions.filter(b=>
    Math.abs(cx(b)-x)<=Math.max(5,w*.15)&&Math.abs(cy(b)-y)<=Math.max(4,h*.35))})))
  const sameX=(a,b)=>Math.abs(a.x-b.x)<=Math.max(4,a.h*.3)
  const sameY=(a,b)=>dy(a,b)<=Math.max(4,a.h*.3)
  // Match the ordinal of a repeated field across cards. Nearest-center
  // alone can steal the right-hand control of the preceding card.
  function column(l){
    for(const get of [b=>b.x,cx]){
      const indices=cols.map((_,i)=>i).filter(i=>cols.every((_,j)=>labels.some(t=>
        sameY(l,t)&&Math.abs(get(t)-get(l)-(j-i)*pitch)<=Math.max(5,pitch*.035))))
      if(indices.length!==1)continue
      const [i]=indices
      // A missing outer action column must not shift the entire grid.
      if(labels.some(t=>sameY(l,t)&&[-1,cols.length].some(j=>
        Math.abs(get(t)-get(l)-(j-i)*pitch)<=Math.max(5,pitch*.035))))return
      if(Math.abs(cx(l)-cols[i])<pitch)return i
    }
  }
  function bind(l){
    const y=cy(l),inColumn=labels.filter(t=>sameX(l,t))
    if(variable&&y<rows[0]-h){
      const matches=slots.filter(s=>Math.abs(s.x-cx(l))<Math.max(6,w*.25))
      if(matches.length)return {slots:matches,header:true}
    }
    const i=pitch&&!variable?column(l):0
    if(i==null)return
    const lane=slots.filter(s=>variable||s.i===i)
    // A pair of stacked fields can flank a centered row action.
    const inline=lane.filter(s=>{
      const b={y:s.y-h/2,h}
      if(aligned(l,b))return true
      // A single button centered between two labels is a tie. Require
      // repeated evidence for a stacked layout.
      return (variable||pitch&&rows.length>1)&&Math.abs(y-s.y)<=1.25*l.h&&inColumn.some(t=>t!==l&&
        (cy(t)-s.y)*(y-s.y)<0&&Math.abs((cy(t)+y)/2-s.y)<=.28*l.h)
    })
    if(inline.length)return {slots:inline}
    if(!stride)return
    if(pitch&&!variable){
      // An above-card field needs the same offset in another row. A
      // nonrepeating heading above the first card scopes the entire lane.
      const below=lane.filter(s=>s.y>y&&s.y-y<stride*.85)
      if(below.length===1&&lane.some(s=>s!==below[0]&&inColumn.some(t=>
        Math.abs(cy(t)-y-(s.y-below[0].y))<=Math.max(5,l.h*.3))))return {slots:below}
      if(y<rows[0]-h&&inColumn.every(t=>t===l||dy(l,t)>h))return {slots:lane,header:true}
    }else if(!pitch){
      // Section headings repeat at an inset distinct from the row labels.
      const headings=inColumn.filter(t=>!rows.some(r=>Math.abs(cy(t)-r)<h*.5))
      const next=Math.min(...headings.filter(t=>cy(t)>y).map(cy))
      if(headings.length>=2&&labels.some(t=>t.x>l.x+5&&t.x-l.x<2*l.h&&
        rows.some(r=>Math.abs(cy(t)-r)<h*.5)))return {slots:lane.filter(s=>s.y>y&&s.y<next),header:true}
    }
  }
  return {slots,bind,pitch,variable}
}

function similar(actions,ink){
  return actions.filter(t=>t!==ink&&Math.abs(t.w-ink.w)<=Math.max(5,ink.w*.25)&&
    Math.abs(t.h-ink.h)<=Math.max(4,ink.h*.3))
}
function opticalCheck(b,lines,shot,controls,peers){
  if(b.x<=1||b.y<=1||b.x+b.w>=shot.width-1||b.y+b.h>=shot.height-1)return miss('unavailable')
  if(peers.length<2||!peers.some(t=>
    Math.abs(cx(t)-cx(b))<=Math.max(6,b.w*.2)&&dy(t,b)>b.h||
    Math.abs(cx(t)-cx(b))>b.w&&dy(t,b)<b.h*.35)||
    !(b.spread>=Math.max(55,.78*median(peers.map(p=>p.spread)))))return miss('unavailable')
  if(lines.some(t=>t!==b&&intersects(t,b)))return miss('overlap')
  const hits=controls.filter(t=>!t.c.offscreen&&obstacles.has(t.type)&&intersects(t,b))
  if(hits.length>1)return miss('overlap')
  if(hits.length){
    const [hit]=hits
    if(hit.type!=='Button'||hit.n!==b.n||!contains(hit,cx(b),cy(b)))return miss('overlap')
    const reason=blocked(hit,shot,controls)
    return reason?miss(reason):point(b)
  }
  if(controls.some(t=>t.type==='Button'&&actionName(t)===actionName(b)))return miss('unavailable')
  return point(b)
}
function selectItem(g,shot,controls,lines){
  const items=controls.filter(t=>t.type==='ListItem')
  let request=g.replace(/^(?:please )?select (?:the )?/,'').replace(/ in (?:the )?list$/,'')
  // A record type can precede an identifier. Accept it when an observed
  // heading supplies the plural or the full item title also matches.
  const kind=request.match(/\b([a-z]+) (?=[a-z]+[-#]\d+\b)/)?.[1]
  if(kind&&[...controls,...(lines??[])].some(t=>t.n.split(' ').includes(kind+'s')))
    request=request.replace(kind+' ','')
  if(items.length){
    const matches=items.filter(t=>{
      const words=t.n.split(' ')
      if(!words[0])return false
      const id=words.find(w=>/^[a-z]+[-#]\d+$/.test(w))
      if(request===t.n||request===id)return true
      if(!id||!request.endsWith(' '+id))return false
      const title=words.filter(w=>w!==id).join(' ')
      return title&&(request===title+' '+id||kind&&request===title+' '+kind+' '+id)
    })
    if(matches.length!==1)return miss()
    const item=matches[0]
    // An incomplete tree cannot establish uniqueness. Independently read
    // the visible label in the same JPEG and require spatial agreement.
    if(lines){
      const ink=lines.filter(t=>intersects(t,item)).sort((a,b)=>a.y-b.y||a.x-b.x)
      if(!ink.length||ink.some((t,i)=>!(t.spread>=55)||!fits(t,item)||ink.slice(0,i).some(u=>intersects(u,t)))||
         ink.map(t=>t.n).join(' ')!==item.n)return miss()
      // A list item may display an ID and title on separate lines. The ID
      // must be unique across the image, even when the title is repeated.
      const id=item.n.split(' ').find(w=>/^[a-z]+[-#]\d+$/.test(w))
      if(id ? lines.flatMap(t=>t.n.split(' ')).filter(w=>w===id).length!==1 :
        ink.length!==1||lines.filter(t=>t.n===item.n).length!==1)return miss()
    }
    return checked(item,shot,controls)
  }
  if(!lines)return
  // With no list semantics, require a unique literal identifier in a
  // repeated column of similarly formatted identifiers.
  const ids=lines.filter(t=>/^[a-z]+[-#]\d+$/.test(t.n)&&request.split(' ').includes(t.n))
  if(ids.length!==1||request!==ids[0].n)return miss()
  const [id]=ids
  const peers=lines.filter(t=>t!==id&&t.n.replace(/\d+/g,'#')===id.n.replace(/\d+/g,'#')&&Math.abs(t.x-id.x)<5)
  return opticalCheck(id,lines,shot,controls,peers)
}
const weekdays='monday tuesday wednesday thursday friday saturday sunday'.split(' ')
const fold=s=>s.normalize('NFD').replace(/\p{M}/gu,'')
const accent=s=>/\p{M}/u.test(s.normalize('NFD'))
const marks=s=>s.normalize('NFD').replace(/\p{M}/gu,'*')
const grammar=new Set('that who which whose is currently now still marked titled exactly reads version'.split(' '))

// Match complete cells before interpreting connecting words. Header names
// can describe fields, but never count as evidence for selecting a row.
function tableTerms(rest,headers,rows,optical){
  const names=[...new Set(rows.flat().map(t=>t.n))].filter(Boolean).sort((a,b)=>b.length-a.length)
  const heading=headers.map(t=>t.n)
  const kinds=new Set(heading[0].split(' '))
  // Only accept record nouns supported by a corresponding column.
  if(heading.includes('subject')&&heading.includes('sender'))kinds.add('message')
  if(heading.includes('duration'))kinds.add('recording')
  if(kinds.has('file'))kinds.add('drawing')
  const fields=[],columns=new Map()
  let uncertain=false,requireAccent=false,pending
  const strict=/\b(?:exactly|accent|spelled|literal)\b/.test(rest)
  rest=rest.replace(/\b(\w+) at (\d\d?:\d\d)\b/g,(s,day,time)=>
    weekdays.includes(day)?day.slice(0,3)+' '+time:s)
  while(rest){
    const starts=n=>rest===n||rest.startsWith(n+' ')||rest.startsWith(n+"'s ")
    let name=names.find(starts)
    if(!name&&optical&&!strict){
      // A mark can be misread or dropped. Keep the entire base spelling
      // and require an independent exact cell if the mark was lost.
      const alternatives=names.filter(n=>{
        const part=rest.slice(0,n.length)
        return starts(part)&&accent(part)&&fold(part)===fold(n)&&(!accent(n)||marks(n)===marks(part))
      })
      if(alternatives.length===1){
        if(uncertain||names.some(n=>n!==alternatives[0]&&fold(n)===fold(alternatives[0])))return
        name=alternatives[0]
        uncertain=true
      }
    }
    if(name){
      if(fields.includes(name))return
      if(pending!==undefined){
        columns.set(pending,name)
        pending=undefined
      }
      fields.push(name)
      rest=rest.slice(name.length).replace(/^'s /,'').trim()
      continue
    }
    const word=rest.split(' ',1)[0]
    const header=heading.find(starts)
    if(header||word==='lasting'&&heading.includes('duration')){
      // Bind each qualifier to its actual column. A bag of matching cell
      // values cannot distinguish "Owner Tom Region West" from its inverse.
      const index=heading.indexOf(header??'duration')
      if(pending!==undefined||columns.has(index))return
      // The primary heading may be a noun after a literal title ("the
      // Atlas file marked Ready"). Keep the title bound to that column.
      const afterTitle=index===0&&fields.length&&rows.some(row=>row[0].n===fields.at(-1))&&
        /^(?:$| (?:still|now|currently|marked|that|which|who|whose|from|in|by|at|with|lasting)\b)/.test(rest.slice(header.length))
      if(afterTitle||header===rest&&fields.length)columns.set(index,fields.at(-1))
      else pending=index
    }else if(word==='accent'&&fields.length&&rest===word)requireAccent=true
    else if(!glue.has(word)&&!grammar.has(word)&&!kinds.has(word))return
    else if(rest===word&&!kinds.has(word)&&!['row','button','item','entry'].includes(word))return
    rest=rest.slice((header??word).length).trim()
  }
  if(pending!==undefined||!fields.length||uncertain&&fields.length===1&&!accent(fields[0]))return
  if(requireAccent&&!fields.some(accent))return
  return {fields,columns}
}

// A headed table has independent evidence for record boundaries, even
// when a status cell repeats the caption of the requested action.
function tablePoint(q,goal,shot,ui,controls,lines){
  const source=lines??controls.filter(t=>t.type==='HeaderItem')
  const heads=source.filter(t=>/^actions?$/.test(t.n))
  if(heads.length!==1)return
  const [head]=heads
  const headers=source.filter(t=>t.x<head.x&&dy(t,head)<head.h*.4).sort((a,b)=>a.x-b.x)
  if(headers.length<2)return
  if(new Set(headers.map(t=>t.n)).size!==headers.length||
    headers.some(t=>!t.n||/(?:…|\.{3})$/u.test(t.n)))return miss('unavailable')
  const texts=lines??controls.filter(t=>t.type==='Text')
  const buttons=lines??controls.filter(t=>t.type==='Button')
  const column=t=>Math.abs(cx(t)-cx(head))<=Math.max(6,head.w*.25)&&t.y>=head.y+head.h
  const actions=buttons.filter(t=>column(t)&&t.n===q.action)
  if(!actions.length&&!buttons.some(column))return
  if(actions.length<2)return miss()
  if(!lines&&[head,...headers].some(t=>unavailable(t.c,shot.bounds)))return miss()
  const primary=texts.filter(t=>t.y>=head.y+head.h&&Math.abs(t.x-headers[0].x)<=Math.max(5,t.h*.4))
  if(primary.length!==actions.length)return miss()
  const rows=[]
  if(actions.some(b=>primary.filter(t=>aligned(t,b)).length!==1))return miss()
  for(const anchor of primary){
    if(actions.filter(t=>aligned(anchor,t)).length!==1)return miss()
    const cells=[]
    for(const h of headers){
      const matches=texts.filter(t=>aligned(t,anchor)&&Math.abs(t.x-h.x)<=Math.max(5,t.h*2))
      if(matches.length!==1||!matches[0].n)return miss()
      cells.push(matches[0])
    }
    if(new Set(cells).size!==cells.length||cells.some(t=>/(?:…|\.{3})$/u.test(t.n)))return miss()
    rows.push(cells)
  }
  const {fields,columns}=tableTerms(q.rest,headers,rows,!!lines)??{}
  if(!fields)return miss('unavailable')
  const matches=rows.filter(row=>fields.includes(row[0].n)&&fields.every(n=>row.some(t=>t.n===n)))
  if(matches.length!==1)return miss()
  const [row]=matches
  for(const [i,value] of columns)if(row[i].n!==value)return miss()
  if(fields.some(n=>row.filter(t=>t.n===n).length!==1))return miss()
  const b=actions.find(t=>aligned(row[0],t))
  if(!wholeQuotes(goal,[b,...row.filter(t=>fields.includes(t.n))]))return miss()
  const nativeLabels=ui.controls.filter(c=>c?.type==='Text'&&fields.includes(clean(c.name)))
  if(nativeLabels.some(c=>unavailable(c,shot.bounds)))return miss('unavailable')
  if(texts.some(t=>fields.includes(t.n)&&!rows.some(cells=>cells.includes(t))))return miss()
  if(controls.some(t=>{
    if(t.type!=='Text')return false
    const prefix=t.n.replace(/\s*(?:\u2026|\.{3})$/u,'')
    return prefix&&(t.c?.truncated||prefix!==t.n)&&fields.some(n=>n.startsWith(prefix))
  }))return miss()
  if(row.some(t=>intersects(t,b)))return miss()
  if(row.some(l=>texts.some(t=>t!==l&&!t.c?.offscreen&&intersects(t,l))))return miss('overlap')
  if(lines){
    const native=controls.filter(t=>t.type==='Button'&&t.n===q.action)
    if(native.some(t=>actions.filter(a=>contains(t,cx(a),cy(a))).length!==1))return miss()
    if(controls.some(t=>t.type==='Text'&&fields.includes(t.n)&&
      !row.some(l=>l.n===t.n&&contains(t,cx(l),cy(l)))))return miss()
    if(lines.some(t=>t!==b&&t.n===b.n&&aligned(t,b)&&!row.includes(t)))return miss()
    if(controls.some(t=>t.type==='Text'&&!t.c.offscreen&&
      [b,...row].some(l=>intersects(t,l)&&t.n!==l.n)))return miss('overlap')
    if(row.some(t=>!(t.spread>=55)||t.x<=1||t.y<=1||t.x+t.w>=shot.width-1||t.y+t.h>=shot.height-1||
      controls.some(c=>obstacles.has(c.type)&&intersects(c,t))))return miss()
    return opticalCheck(b,lines,shot,controls,similar(actions,b))
  }
  // A list item is a container only if its accessible name reproduces
  // all cells in order and its bounds enclose just this record.
  const parents=controls.filter(t=>t.type==='ListItem'&&intersects(t,b))
  if(parents.length>1)return miss()
  const [parent]=parents
  if(parent&&(parent.n!==row.map(t=>t.n).join(' ')||unavailable(parent.c,shot.bounds)||
    ![...row,b].every(t=>fits(t.c.bounds,parent.c.bounds))||
    actions.filter(t=>intersects(t,parent)).length!==1))return miss()
  if(controls.some(t=>t!==b&&t.type==='Button'&&t.n===b.n&&aligned(t,b)))return miss()
  const others=controls.filter(t=>t!==parent)
  if(row.some(t=>blocked(t,shot,others)))return miss('overlap')
  return checked(b,shot,others)
}

// A quote denotes a *whole* cell, including punctuation. Parse the request
// before looking at the grid. Unsupported clauses must never be discarded.
// Preserve the compact table matcher for unquoted and specialized requests.
const reserved=/[\x01\x02]/
const quoted=/"([^"\n]+)"|“([^“”\n]+)”|‘([^‘’\n]+)’|(?:^|(?<=\s))'([^'\n]+)'(?=[\s.,;!?]|$)/gu
const negative=/\b(?:except|avoid|not|don't|do not|without|either|or|instead|never|before|after|if|unless|unlike|skip|ignore)\b/u
// The general caption parser removes punctuation used as a clause separator.
// Check quoted values again against the actual chosen cells so that "A, B"
// cannot resolve to "A B" or to separate A and B captions.
const literal=s=>normal(s).normalize('NFC').replace(/(\p{L})\u2019(?=\p{L})/gu,"$1'").replace(/\s+/g,' ')
function wholeQuotes(goal,cells){
  for(const [,a,b,c,d] of normal(goal).matchAll(quoted)){
    const value=literal(a??b??c??d)
    if(!cells.some(t=>literal(t.c?.name??t.name)===value))return false
  }
  return true
}
function recordQuery(goal){
  if(typeof goal!=='string'||goal.length>1500||reserved.test(goal))return
  const values=[]
  let g=normal(goal).replace(quoted,(_,a,b,c,d)=>{
    values.push(clean(a??b??c??d))
    return '\x01'
  }).replace(/\s+/g,' ').replace(/^(?:please )+/,'').replace(/[.!?]$/,'')
  if(!values.length||values.length>3||values.some(s=>!s))return
  if(/["“”]/u.test(g)||negative.test(g))return
  // Normalize "find ... and press ..." and "press ... for ..." into
  // separate action and record clauses. Never interpret a quoted value as
  // another instruction.
  const reverse=/^(?:find|locate|look for|on|in) (.+?)(?: and |[.,;] )(?:click|press|choose|select|pick|use|locate) (?:the )?(.+?)(?: button)?(?: on (?:its|that) (?:card|row))?$/.exec(g)
  const forward=/^(?:(?:click|press|pick|choose|use|select|locate|find|show me) )?(?:the )?(.+?)(?: button)? (?:on|for|beside|next to) (.+)$/.exec(g)
  if(!reverse&&!forward)return
  const action=clean(reverse?reverse[2]:forward[1])
  if(!action||action.includes('\x01')||action.length>120)return
  let body=(reverse?reverse[1]:forward[2]).replace(/^(?:the |a |an )/,'').replace(/^row (?:for|with) /,'')
  // A short qualifier can follow a title in parentheses. It still needs
  // its own exact visible cell in this same record.
  const aside=/ \(([\p{L} ]{1,36}): ([^()]*)\)$/u.exec(body)
  if(aside){
    const value=aside[2]==='\x01'?aside[2]:clean(aside[2])
    if(!value||value!=='\x01'&&value.includes('\x01'))return
    if(value!=='\x01')values.push(value)
    body=body.slice(0,aside.index)+' with '+aside[1]+' \x01'
  }
  body=body.replace(/[.,;]? (?:(?:and|i (?:need|want|mean)|specifically|particularly|only) )?(?:the )?(?:one |entry |row )?(?:with|whose|where|having|listed under|that has|by) /g,'\x02')
  const [subject,...filters]=body.split('\x02')
  const qualified=filters.map(term=>term==='\x01'?'':/^([\p{L}][\p{L} -]{0,35}?) (?:(?:is|equals|reads|set to) )?\x01$/u.exec(term)?.[1])
  if(qualified.some(n=>n===undefined)||new Set(qualified).size!==qualified.length)return
  // A visible page heading may narrow the area, but does not count as
  // one of the requested cells.
  const title=/^(?:([\p{L}][\p{L}-]*) )?\x01(?: ([\p{L}][\p{L}-]*))?(?: (?:in|under|from) (?:the )?(.+))?$/u.exec(subject)
  let scope
  if(title){
    if(title[1]&&title[2])return
    if(title[3])scope=title[3]==='\x01'?values.splice(1,1)[0]:clean(title[3])
  }else if(!filters.length||!qualified.every(Boolean)||!/^[\p{L}][\p{L}-]*$/u.test(subject))return
  const noun=title?(title[1]??title[2]):subject
  if(noun&&/^(?:and|from|in|under|with|new|old|other|last|most|next|previous|current|first|second|third|fourth|top|bottom|left|right|selected|original|latest|newest|oldest|earliest|archived|deleted|hidden|active|inactive|enabled|disabled)$/.test(noun))return
  if(values.length!==qualified.length+Number(!!title)||new Set(values).size!==values.length)return
  if(scope&&scope.includes('\x01'))return
  const columns=title?[null,...qualified]:qualified
  const plain=!reverse&&!scope&&!filters.length&&!title?.[1]&&!title?.[2]
  return {goal,action,scope,plain,noun,fields:values.map((name,i)=>({name,column:columns[i]}))}
}

// Unquoted row requests are useful when the caller already has accessible
// text. Use only *complete reported captions*. A title that also parses as
// two separate captions is ambiguous, even if one interpretation looks better.
function literalRecord(q,controls,lines){
  const part=/^(?:button )?(?:(?:on|in) (?:the )?row (?:for|with)|for|beside|next to|on) (?:the )?(.+)$/.exec(q.rest)
  if(!part||part[1].length>1500)return
  const text=part[1]
  const labels=lines??controls.filter(t=>t.type==='Text')
  const names=new Set(labels.map(t=>t.n).filter(n=>n&&n!==q.action&&!reserved.test(n)))
  const pairs=[]
  if(names.has(text))pairs.push([text])
  for(const title of names){
    if(!text.startsWith(title+' '))continue
    const after=text.slice(title.length+1)
    const other=/^(?:by|with|beside|next to) (.+)$/.exec(after)?.[1]
    if(other&&names.has(other)&&other!==title)pairs.push([title,other])
  }
  if(pairs.length>1)return miss()
  if(!pairs.length)return
  const [pair]=pairs
  if(pair.length===1&&!controls.some(t=>t.type==='ListItem'&&t.n===text))return
  return {action:q.action,fields:pair.map((name,i)=>({name,column:i?'':null}))}
}

// Windows OCR sometimes breaks a hyphenated identifier into adjacent
// fragments. Rejoin only touching fragments separated by a visible hyphen.
// Never guess a digit or silently repair a different character.
function joinedLines(lines){
  const compact=s=>s.replace(/(?<=[\p{L}\d]) *- *(?=[\p{L}\d])/gu,'-')
  const source=lines.map(t=>({...t,n:compact(t.n),name:compact(t.name??'')}))
  const used=new Set(),merged=[]
  for(const t of source){
    if(used.has(t)||!t.n.endsWith('-'))continue
    const opts=source.filter(u=>u!==t&&!used.has(u)&&u.x>=t.x+t.w-1&&u.x<=t.x+t.w+.35*t.h&&
      dy(t,u)<=.25*Math.min(t.h,u.h)&&/^[\p{L}\d]/u.test(u.n))
    if(opts.length!==1)continue
    const [u]=opts,y=Math.min(t.y,u.y)
    used.add(t)
    used.add(u)
    merged.push({...t,n:t.n+u.n,name:t.name+u.name,y,w:u.x+u.w-t.x,h:Math.max(u.y+u.h,t.y+t.h)-y,spread:Math.min(t.spread,u.spread)})
  }
  return [...source.filter(t=>!used.has(t)),...merged]
}

// Infer repeated record slots from complete columns of actions. A control
// cannot win by being closer than a competing column. Its label must recur
// at the same *offset* in other records, including neighboring card lanes.
function repeatedSlots(actions,labels){
  // Two native buttons can form a complete pair of rows. OCR still needs
  // a third matching caption to establish its contrast and size baseline.
  if(actions.length<2||actions.length>100||actions.length===2&&!actions.every(t=>t.c))return
  const h=median(actions.map(t=>t.h)),w=median(actions.map(t=>t.w))
  const columns=clusters(actions,cx,Math.max(5,w*.15)),bands=clusters(actions,cy,Math.max(4,h*.35))
  if(columns.length*bands.length!==actions.length||bands.length<2||
    actions.some(t=>t.h>h*1.5||t.h<h*.65||t.w>w*1.5||t.w<w*.65)||
    columns.some(column=>bands.some(row=>column.filter(t=>row.includes(t)).length!==1)))return
  const y=bands.map(row=>median(row.map(cy)))
  const pitch=median(y.slice(1).map((v,i)=>v-y[i]))
  if(pitch<1.35*h||y.some((v,i)=>Math.abs(v-y[0]-pitch*i)>pitch*.10))return
  const xs=columns.map(column=>median(column.map(cx)))
  const gap=xs.length>1?Math.min(...xs.slice(1).map((v,i)=>v-xs[i])):Infinity
  if(gap<w)return
  function owner(label,candidates=actions){
    const matches=actions.filter(t=>{
      if(Math.abs(cx(t)-cx(label))>=gap||dy(label,t)>pitch*.4||intersects(t,label))return false
      const dx=label.x-cx(t),offset=cy(label)-cy(t),tol=Math.max(4,label.h*.4)
      // A field missed by OCR in an unrelated record is harmless only
      // after the preceding columns have excluded that record. Every
      // candidate must still have exactly one cell in this lane.
      let support=0
      for(const peer of actions){
        const peers=labels.filter(u=>Math.abs(u.x-cx(peer)-dx)<=tol&&Math.abs(cy(u)-cy(peer)-offset)<=tol)
        if(peers.length>1||!peers.length&&candidates.includes(peer))return false
        if(peers.length)support++
      }
      return support>=actions.length*.75
    })
    return matches.length===1?matches[0]:undefined
  }
  return {owner,top:y[0],pitch}
}
function recordPoint(query,shot,ui,controls,lines){
  const {action,fields,scope}=query
  const native=controls.filter(t=>t.type==='Button'&&t.n===action)
  const optical=lines&&joinedLines(lines)
  const actions=optical?optical.filter(t=>t.n===action):native
  if(!actions.length||query.plain&&!controls.some(t=>t.type==='ListItem'&&t.n===fields[0].name))return
  const labels=optical?optical.filter(t=>t.n!==action):controls.filter(t=>t.type==='Text'||t.type==='Heading')
  const values=fields.map(f=>f.name)
  if(ui.controls.some(c=>c?.type==='Button'&&clean(c.name)===action&&!valid(c.bounds)||
    c?.type==='Text'&&values.includes(clean(c.name))&&unavailable(c,shot.bounds)))return miss('unavailable')
  if(lines&&native.some(t=>actions.filter(u=>contains(t,cx(u),cy(u))).length!==1))return miss()
  if(lines&&native.length&&!ui.partial)return miss()
  const layout=repeatedSlots(actions,labels)
  if(!layout)return miss()
  const {owner,top,pitch}=layout
  // A header, if present, binds an explicitly named qualifier to that
  // column. Exclude row numbers, and reject malformed or repeated headings.
  if(ui.controls.some(c=>c?.type==='HeaderItem'&&!valid(c.bounds)))return miss('unavailable')
  let headers=controls.filter(t=>t.type==='HeaderItem'&&cy(t)<top)
  if(!headers.length){
    const upper=labels.filter(t=>cy(t)<top-.45*pitch&&cy(t)>top-1.6*pitch)
    const aboveColumn=h=>labels.some(t=>Math.abs(cy(t)-top)<pitch*.35&&Math.abs(t.x-h.x)<=Math.max(5,t.h*.4)&&owner(t))
    const groups=clusters(upper,cy,4).filter(group=>group.length>=2&&(
      group.some(t=>fields.some(f=>f.column===t.n)||/^actions?$/.test(t.n))||group.filter(aboveColumn).length>=2))
    if(groups.length>1)return miss()
    if(groups.length===1)headers=groups[0]
  }
  if(headers.some(t=>!t.n||/(?:…|\.{3})$/u.test(t.n)||(t.c?unavailable(t.c,shot.bounds):!(t.spread>=55)))||
    new Set(headers.map(t=>t.n)).size!==headers.length)return miss('unavailable')
  const data=headers.filter(t=>!/^#|^actions?$/.test(t.n)).sort((a,b)=>a.x-b.x)
  const actionHead=headers.find(t=>/^actions?$/.test(t.n))
  // Repeated status text is not an action just because its caption matches.
  if(actionHead&&actions.some(t=>Math.abs(cx(t)-cx(actionHead))>Math.max(actionHead.w,t.w)))return miss()
  if(query.noun&&data.length&&query.noun!==data[0].n&&!/^(?:row|card|item|record|entry|one)$/.test(query.noun))return miss('unavailable')
  const evidence=optical?[...labels,...controls.filter(t=>t.type==='Text')]:labels
  if(evidence.some(t=>{
    const prefix=t.n.replace(/\s*(?:…|\.{3})$/u,'')
    return prefix&&(t.c?.truncated||prefix!==t.n)&&values.some(n=>n.startsWith(prefix))
  }))return miss('unavailable')
  // On headerless lists a title and a single literal subtitle can still
  // identify a unique record. Two unnamed columns cannot establish which
  // value belongs to which requested attribute. Never silently swap them.
  const unnamed=fields.filter(f=>f.column&&!data.some(t=>t.n===f.column))
  if(unnamed.length>1)return miss()
  let options=actions
  const groups=[]
  for(const field of fields){
    const found=labels.filter(t=>t.n===field.name)
    if(!found.length||found.length>actions.length)return miss('unavailable')
    const head=field.column===null?data[0]:data.find(t=>t.n===field.column)
    // A named table may have a secondary caption stacked under its title.
    // Only that distinct lane can lack a header. Never reinterpret a value
    // under a different visible column as the requested field.
    if(field.column&&!head&&data.length&&
      (actionHead||!groups.length||fields[0].column!==null))return miss('unavailable')
    if(head&&found.some(t=>Math.abs(t.x-head.x)>Math.max(6,t.h*.8)))return miss()
    if(lines&&controls.some(t=>t.type==='Text'&&t.n===field.name&&
      found.filter(u=>contains(t,cx(u),cy(u))).length!==1))return miss()
    const mapped=found.map(t=>({t,b:owner(t,options)}))
    if(mapped.some(m=>!m.b)||new Set(mapped.map(m=>m.b)).size!==mapped.length)return miss()
    const [base]=mapped
    if(mapped.some(({t,b})=>{
      const tol=Math.max(5,Math.min(t.h,base.t.h)*.55)
      return Math.abs(t.x-cx(b)-(base.t.x-cx(base.b)))>tol||
             Math.abs(cy(t)-cy(b)-(cy(base.t)-cy(base.b)))>tol
    }))return miss()
    options=options.filter(b=>mapped.some(m=>m.b===b))
    groups.push(mapped)
  }
  if(options.length!==1)return miss()
  const [b]=options,cells=groups.map(group=>group.find(m=>m.b===b).t)
  const [first,...rest]=cells
  const left=Math.min(...actions.map(cx))+first.x-cx(b)
  let heading
  if(scope){
    const matches=labels.filter(t=>t.n===scope&&cy(t)<top-.4*pitch&&t.x>=left-6*t.h&&t.x<cx(b))
    if(matches.length!==1||blocked(matches[0],shot,controls)||!matches[0].c&&!(matches[0].spread>=55))return miss('unavailable')
    heading=matches[0]
  }
  if(query.goal&&!wholeQuotes(query.goal,heading?[...cells,heading]:cells))return miss('unavailable')
  if(data.length&&unnamed.length){
    const sub=cells[fields.indexOf(unnamed[0])]
    if(Math.abs(sub.x-first.x)>Math.max(5,first.h*.5)||sub.y<first.y+first.h)return miss()
  }
  if(!fields[0].column&&rest.some(t=>t.x<first.x-first.h||Math.abs(t.x-first.x)<first.h&&t.y<first.y))return miss()
  if(cells.some(l=>labels.some(t=>t!==l&&!t.c?.offscreen&&intersects(t,l))))return miss('overlap')
  // A full native row often has its own accessible ListItem. Ignore that
  // obstacle only when it carries this row's exact visible name and bounds.
  const parents=controls.filter(t=>t.type==='ListItem'&&intersects(t,b))
  if(parents.length>1)return miss('overlap')
  const [parent]=parents
  if(parent){
    if(lines||unavailable(parent.c,shot.bounds)||!parent.n||
      ![...cells,b].every(t=>fits(t.c.bounds,parent.c.bounds))||
      actions.filter(t=>intersects(t,parent)).length!==1)return miss('overlap')
    const enclosed=labels.filter(t=>fits(t,parent)).sort((a,b)=>a.x-b.x||a.y-b.y)
    const title=enclosed.filter(t=>t.n===parent.n)
    if(title.length===1){
      if(fields[0].column?owner(title[0])!==b:parent.n!==first.n)return miss('overlap')
    }else if(data.length<2||enclosed.length!==data.length||parent.n!==enclosed.map(t=>t.n).join(' ')||
      enclosed.some((t,i)=>!t.n||unavailable(t.c,shot.bounds)||Math.abs(t.x-data[i].x)>Math.max(6,t.h*.8)||
        !aligned(t,b)||owner(t)!==b))return miss('overlap')
  }
  const obstacles=controls.filter(t=>t!==parent)
  if(cells.some(t=>blocked(t,shot,obstacles)))return miss('overlap')
  if(!lines)return checked(b,shot,obstacles)
  if(cells.some(t=>!(t.spread>=55)||t.x<=1||t.y<=1||t.x+t.w>=shot.width-1||t.y+t.h>=shot.height-1))return miss()
  return opticalCheck(b,optical,shot,controls,similar(actions,b))
}
function repeatedRequest(goal,buttons){
  return (recordQuery(goal)||/\b(?:button (?:on|in|beside|for)|row (?:for|with)|for)\b/.test(normal(goal)))&&
    buttons.some(t=>t.n&&buttons.some(u=>t!==u&&t.n===u.n&&Math.abs(t.x-u.x)<6&&dy(t,u)>t.h))
}
function resolve(shot,goal,ui,lines){
  const controls=frameControls(shot,ui)
  const g=clean(goal).replace(/[?.!]$/,'')
  const buttons=lines??controls.filter(t=>t.type==='Button')
  const names=buttons.map(actionName)
  if(/["“”‘]/u.test(normal(goal).replace(quoted,'')))return miss('unavailable')
  const record=recordQuery(goal)
  if(record){
    const result=recordPoint(record,shot,ui,controls,lines)
    if(result)return result
  }
  if(/^(?:please )?select /.test(g)&&!names.includes('select')){
    if(ui.controls.some(c=>c?.type==='ListItem'&&!valid(c.bounds)))return miss('unavailable')
    return selectItem(g,shot,controls,lines)
  }
  const q=parse(goal,names)
  if(!q){
    // A well-formed repeated column with no requested action gives us an
    // explicit refusal. A model must not supply an arbitrary replacement.
    if(repeatedRequest(goal,buttons))return miss('unavailable')
    return
  }
  if(ui.controls.some(c=>c?.type==='Button'&&clean(c.name).replace(amount,'')===q.action&&!valid(c.bounds)))return miss('unavailable')
  const literal=!record&&!/["“”‘’]/.test(goal)&&literalRecord(q,controls,lines)
  if(literal?.status)return literal
  if(literal&&controls.some(t=>t.type==='ListItem'&&t.n===literal.fields[0].name)){
    const result=recordPoint(literal,shot,ui,controls,lines)
    if(result)return result
  }
  const table=tablePoint(q,goal,shot,ui,controls,lines)
  if(table)return table
  if(literal){
    const result=recordPoint(literal,shot,ui,controls,lines)
    if(result)return result
  }
  const recognized=buttons.filter(t=>actionName(t)===q.action)
  const nativeButtons=controls.filter(t=>t.type==='Button'&&actionName(t)===q.action)
  let actions=recognized
  if(lines&&nativeButtons.length>=recognized.length&&recognized.every(t=>
    nativeButtons.some(b=>b.n===t.n&&contains(b,cx(t),cy(t))))){
    // Preserve gaps revealed by UIA while comparing text to text, not
    // to a padded button rectangle.
    const h=median(recognized.map(t=>t.h))
    actions=nativeButtons.map(b=>({...b,y:cy(b)-h/2,h}))
  }
  if(lines&&actions.length<2)return miss('unavailable')
  const labels=lines?lines.filter(t=>!recognized.includes(t)):controls.filter(t=>t.type==='Text'||t.type==='Heading')
  // With no row context a lone caption plus an unmatched suffix is
  // not a row request. Preserve the exact-label API's undefined result.
  if(!lines&&!labels.length&&actions.length===1)return
  const fields=terms(q.rest,labels)
  if(!fields)return miss('unavailable')
  const variable=actions.some(t=>t.n!==q.action)
  // A partial accessibility tree may contain just one row from a full
  // optical column. Require every accessible caption to agree uniquely.
  if(lines&&nativeButtons.length&&actions===recognized&&(!ui.partial||
     nativeButtons.some(b=>recognized.filter(t=>b.n===t.n&&contains(b,cx(t),cy(t))).length!==1)))return miss('unavailable')
  const layout=grid(actions,labels,variable)
  if(!layout)return miss()
  let options=layout.slots,hasRow=false
  const bindings=[]
  for(const field of fields){
    const matches=labels.filter(t=>t.n===field)
    const native=ui.controls.filter(c=>c?.type==='Text'&&clean(c.name)===field)
    if(native.some(c=>unavailable(c,shot.bounds)))return miss('unavailable')
    if(lines&&native.length>matches.length)return miss()
    if(lines&&native.some(c=>matches.filter(t=>contains(c.bounds,
      shot.bounds.x+cx(t)*shot.bounds.w/shot.width,shot.bounds.y+cy(t)*shot.bounds.h/shot.height)).length!==1))return miss()
    const evidence=lines?[...labels,...controls.filter(t=>t.type==='Text')]:labels
    if(evidence.some(t=>{
      const prefix=t.n.replace(/\s*(?:…|\.{3})$/u,'')
      return prefix&&(prefix!==t.n||t.c?.truncated)&&field.startsWith(prefix)
    }))return miss()
    const mapped=matches.map(t=>({t,...layout.bind(t)}))
    if(mapped.some(m=>!m.slots?.length)||mapped.some(m=>!!m.header!==!!mapped[0].header))return miss()
    if(!mapped[0].header)hasRow=true
    options=options.filter(s=>mapped.some(m=>m.slots.includes(s)))
    bindings.push(mapped)
  }
  if(!hasRow||options.length!==1||options[0].buttons.length!==1)return miss()
  const [slot]=options,[b]=slot.buttons
  const picked=[b]
  for(const mapped of bindings){
    const linked=mapped.filter(m=>m.slots.includes(slot))
    if(linked.length!==1)return miss()
    const [{t,header}]=linked
    picked.push(t)
    if(lines&&(t.x<=1||t.y<=1||t.x+t.w>=shot.width-1||t.y+t.h>=shot.height-1))return miss('unavailable')
    if(header)continue
    if(intersects(t,b))return miss('overlap')
    if(layout.pitch&&!variable&&labels.some(other=>other!==t&&
      Math.abs(t.x-other.x)<Math.min(t.w,other.w)*.5&&dy(t,other)<Math.min(t.h,other.h)*.8))return miss()
    if(t.c&&controls.some(c=>c!==t&&!c.c.offscreen&&obstacles.has(c.type)&&intersects(c,t)))return miss('overlap')
    if(!layout.pitch||variable){
      // Require reciprocal isolation in the anchor column. A second
      // baseline inside a tall control is unsafe without a stacked pair.
      for(const other of labels){
        if(other===t||other.c?.offscreen||!other.n||dy(other,b)>b.h/2)continue
        const stacked=variable&&Math.abs((cy(other)+cy(t))/2-cy(b))<=.28*t.h&&dy(other,t)>=t.h
        if(Math.abs(other.x-t.x)<Math.min(t.w,other.w)*.5&&!stacked)return miss()
        if(!stacked&&(actions.length<2||dy(t,other)>.45*Math.min(t.h,other.h)))return miss()
      }
    }
  }
  if(!wholeQuotes(goal,picked))return miss('unavailable')
  if(!lines)return checked(b,shot,controls)
  const ink=b.c?recognized.find(t=>t.n===b.n&&contains(b,cx(t),cy(t))):b
  if(!ink)return miss('unavailable')
  return opticalCheck(ink,lines,shot,controls,similar(recognized,ink))
}
export function exactPoint(shot,goal,ui){
  const g=normal(goal)
  if(!g||!usable(shot,ui)||ui.partial)return
  if(reserved.test(goal))return {source:'labels',frame:shot.frame,ms:0,...miss('unavailable')}
  const matches=ui.controls.filter(c=>{
    const n=normal(c?.name)
    return n&&types.has(c.type)&&(n===g||n+' '+types.get(c.type)===g)
  })
  let result
  if(matches.length){
    const controls=frameControls(shot,ui)
    const b=controls.find(t=>t.c===matches[0])
    result=matches.length>1?miss():b?checked(b,shot,controls):miss('unavailable')
  }else result=resolve(shot,goal,ui)
  if(result)return {source:'labels',frame:shot.frame,ms:0,...result}
}
// Bound injected readers too, even if they ignore cancellation.
async function bounded(cancel,ms,work){
  const deadline=new AbortController()
  const signal=AbortSignal.any([cancel,deadline.signal])
  signal.throwIfAborted()
  const timer=setTimeout(()=>deadline.abort(),ms)
  let stop
  try{
    const aborted=new Promise((_,reject)=>{
      stop=()=>reject(signal.reason)
      signal.addEventListener('abort',stop,{once:true})
    })
    const result=await Promise.race([aborted,work(signal)])
    signal.throwIfAborted()
    return result
  }finally{
    clearTimeout(timer)
    signal.removeEventListener('abort',stop)
  }
}
export async function locateHint(shot,goal,cancel,ui,request=fetch,recognize=readVision){
  const start=performance.now()
  const reply=fields=>({frame:shot.frame,ms:Math.round(performance.now()-start),...fields})
  if(cancel.aborted)return reply({status:'cancelled'})
  if(reserved.test(goal))return reply({source:'labels',...miss('unavailable')})
  if(ui!=null&&!usable(shot,ui))return reply({source:'labels',status:'unavailable'})
  const label=exactPoint(shot,goal,ui)
  if(label)return label
  if(usable(shot,ui)&&/\S\s+\S/.test(normal(goal))){
    const partialList=ui.partial&&/^(?:please )?select /.test(clean(goal))&&ui.controls.some(c=>c?.type==='ListItem')
    if(partialList){
      const item=resolve(shot,goal,ui)
      if(item?.status==='no_point')return reply({source:'labels',...item})
    }
    if(recognize){
      let result
      // Avoid resampling small numeric tags on already full-resolution
      // screenshots. One recognition pass only, with the same deadline.
      const nativePixels=Math.min(shot.width,shot.height)>=600&&
        !!recordQuery(goal)?.fields.some(f=>f.column&&/^[\p{L}#-]{0,3}\d{3,}$/u.test(f.name))
      try{result=await bounded(cancel,650,signal=>recognize({shot,signal,ms:650,spread:true,nativePixels}))}catch{}
      if(cancel.aborted)return reply({status:'cancelled'})
      if(Array.isArray(result?.rows)&&result.rows.length&&result.rows.length<=200&&result.rows.every(valid)){
        const answer=resolve(shot,goal,ui,result.rows.map(t=>({...t,n:clean(t.name)})))
        if(answer)return reply({source:'ocr',...answer})
      }
    }
    // A partial tree can veto a fallback, but it cannot supply a point.
    // In particular a failed reader must not turn a disabled or duplicated
    // row in that tree into a model-selected button.
    if(partialList||ui.partial&&repeatedRequest(goal,frameControls(shot,ui).filter(t=>t.type==='Button'))){
      return reply({source:'labels',...miss('unavailable')})
    }
  }
  const hint=await locateOnFrame(shot,goal,cancel,request)
  return {...hint,source:'vision',ms:Math.round(performance.now()-start)}
}

export async function locateOnFrame(shot,goal,cancel,request=fetch) {
  const at=performance.now()
  const reply=fields=>({frame:shot.frame,ms:Math.round(performance.now()-at),...fields})
  if(reserved.test(goal))return reply(cancel.aborted?{status:'cancelled'}:miss('unavailable'))
  let signal
  try {
    return await bounded(cancel,3500,async active=>{
      signal=active
      signal.throwIfAborted()
      const opts={signal,redirect:'error'}
      const props=await request(root+'/props',opts)
      if(!props.ok || !/(?:^|[\\/])Fara1\.5-9B-Q4_K_M\.gguf$/i.test((await props.json()).model_path))
        return reply({status:'unavailable'})
      signal.throwIfAborted()
      const content=[
        {type:'image_url',image_url:{url:'data:image/jpeg;base64,'+shot.data}},
        {type:'text',text:'Locate the center of the requested UI element in this screenshot. Return x,y with both coordinates normalized to 0-1000. Origin is top left, x increases right and y increases downward. If absent, ambiguous or covered, return none. Target: '+goal}
      ]
      const r=await request(root+'/v1/chat/completions',{...opts,method:'POST',
        headers:{'content-type':'application/json'},body:JSON.stringify({
          model:'nassimdive-task',messages:[{role:'user',content}],temperature:0,max_tokens:16,
          grammar:'root ::= "none" | [0-9]{1,4} "," [0-9]{1,4}',chat_template_kwargs:{enable_thinking:false}
        })})
      if(!r.ok) return reply({status:'unavailable'})
      const choice=(await r.json()).choices?.[0]
      signal.throwIfAborted()
      const m=/^(\d{1,4}),(\d{1,4})$/.exec(choice?.message?.content?.trim())
      if(choice?.finish_reason!=='stop' || !m || +m[1]>1000 || +m[2]>1000)
        return reply({status:'no_point'})
      const pixel=(v,n)=>Math.min(n-1,Math.round(v*n/1000))
      return reply({status:'unverified',x:pixel(+m[1],shot.width),y:pixel(+m[2],shot.height)})
    })
  } catch {
    return reply({status:cancel.aborted?'cancelled':signal?.aborted?'timeout':'unavailable'})
  }
}
