const names = {
  look:'window title pid max limit', inspect:'title limit', controls:'title', read:'title language limit max', view:'title max',
  center:'display window w h title', fill:'window fields', replace:'window control text',
  clickWatch:'window control x y frame watchControl output crop ms settle pad max language limit title',
  keyWatch:'window control keys watchControl output crop ms settle pad max language limit title'
}
export const sequences=Object.keys(names)
const interactive=new Set(['Button','CheckBox','ComboBox','Edit','Hyperlink','ListItem','MenuItem',
  'RadioButton','Slider','Spinner','TabItem','TreeItem','DataItem','HeaderItem','SplitButton',
  'Document','Custom','Thumb','ScrollBar'])

// UIA uses physical desktop pixels. Clip to the actual client capture, then
// round the two edges outwards using the delivered JPEG's independent scales.
function imageBounds(c,{bounds:r,width,height}) {
  if(!r || !(r.w>0 && r.h>0 && width>0 && height>0)) return
  const left=x=>(x-r.x)*width/r.w,top=y=>(y-r.y)*height/r.h
  const b=c.bounds
  if(!b) {
    // Pre-bounds helpers only knew centers. Never invent an extent.
    const x=Math.floor(left(c.x)),y=Math.floor(top(c.y))
    if(x>=0 && x<width && y>=0 && y<height) return {p:[x,y]}
    return
  }
  if(!(b.w>0 && b.h>0)) return
  const x=Math.max(0,Math.floor(left(b.x))),y=Math.max(0,Math.floor(top(b.y)))
  const w=Math.min(width,Math.ceil(left(b.x+b.w)))-x,h=Math.min(height,Math.ceil(top(b.y+b.h)))-y
  if(w>0 && h>0) return {b:[x,y,w,h]}
}

// Presentation only. Never use these shortened names or deduplicated rows as
// evidence for a check, target, branch or press. No raw IDs or values escape.
export function compactControls(rows,{shot,limit=48,partial=false}={}) {
  const unique=new Map(),labels=new Set()
  for(const c of rows) {
    if(!c || typeof c.name!=='string' || !c.name.trim() || c.isPassword || c.offscreen ||
        (shot && c.enabled!==true) || !interactive.has(c.type) && (shot || c.type!=='Text')) continue
    const pos=shot && imageBounds(c,shot)
    if(shot && !pos) continue
    const key=c.name.toLowerCase(),id=c.type+'\0'+key
    if(c.type!=='Text') labels.add(key)
    const previous=unique.get(id)
    const count=(previous?.count??0)+1
    if(previous && !c.focused) previous.count=count
    else unique.set(id,{c,pos,key,count})
  }
  const entries=[...unique.values()].filter(v=>v.c.type!=='Text' || !labels.has(v.key))
  // Preserve traversal order within each group. Keep focused fields even when
  // a long list of buttons occurs first in the accessibility tree.
  const rank=c=>c.focused?0:c.type==='Text'?2:1
  entries.sort((a,b)=>rank(a.c)-rank(b.c))
  const controls=entries.slice(0,Math.min(limit,64)).map(({c,pos,count})=>{
    const clean=c.name.replace(/[\x00-\x1f\x7f-\x9f\u2028\u2029\ud800-\udfff]/gu,' ').trim()
    const cut=c.truncated || clean!==c.name || clean.length>96
    const n=cut?clean.slice(0,96).replace(/[\ud800-\udbff]$/,'')+'…':clean
    return {t:c.type,n,...pos,...(cut && {cut:1}),...(count>1 && {d:count}),
      ...(c.enabled===false && {e:0}),...(c.focused && {f:1}),
      ...(typeof c.selected==='boolean' && {s:+c.selected}),
      ...(c.toggle && {on:c.toggle==='On'?1:c.toggle==='Off'?0:'?'})}
  })
  return {controls,...((partial || entries.length>controls.length) && {partial:true})}
}
const pick=(a,keys)=>Object.fromEntries(keys.split(' ').filter(k=>k in a).map(k=>[k,a[k]]))
function only(a,allowed) {
  if (!a || typeof a!=='object' || Array.isArray(a)) throw Error('Invalid sequence item.')
  for(const key of Object.keys(a)) if(!allowed.split(' ').includes(key)) throw Error('Unexpected sequence field: '+key)
}
function titleOf(a) {
  if (typeof a.title!=='string'||!a.title.trim()) throw Error('Give a specific window title.')
  return a.title
}
function expand(a,displays) {
  // Native window state changes never apply positioning fields. Reject them
  // before dispatch, even if the supplied monitor happens to exist.
  if(a?.op==='place' && ['restore','maximize','minimize'].includes(a.mode) &&
     ['display','x','y','w','h'].some(k=>k in a))
    throw Error('Use place '+a.mode+' with window only. To move it, use a separate place with mode bounds, the selected display and x,y,w,h.')
  // A display on a placement makes x,y offsets inside its work area.
  // Resolve here so the native layer still receives validated physical pixels.
  if(a?.op==='place' && a.display!==undefined) {
    const {display,...bounds}=a
    const area=displays?.find(d=>d.display===display)?.work
    if(!area || (a.mode??'bounds')!=='bounds' ||
       ![a.x,a.y,a.w,a.h].every(Number.isSafeInteger) || a.x<0 || a.y<0 ||
       a.x+a.w>area.w || a.y+a.h>area.h)
      throw Error('Use bounds and offsets that fit inside the selected display work area.')
    return [{...bounds,x:area.x+a.x,y:area.y+a.y}]
  }
  if(a?.op==='shot' && a.output==='shot') {
    const {output,...shot}=a
    return [shot]
  }
  if(a?.op!=='sequence') return [a]
  if(!sequences.includes(a.name)) throw Error('Unknown sequence. Choose '+sequences.join(', '))
  only(a,'op name '+names[a.name])
  const window=a.window
  if(a.name==='look') return [{op:'look',max:1024,...pick(a,names.look)}]
  if(a.name==='controls') return [{op:'windows',title:titleOf(a),exact:true},{op:'controls',window:0}]
  if (['inspect','read','view'].includes(a.name)) {
    const lookup={op:'windows',title:titleOf(a)}
    if(a.name==='inspect') return [lookup,{op:'ui',window:0,...pick(a,'limit')}]
    return [lookup,{op:a.name==='read'?'ocr':'shot',window:0,crop:'client',...pick(a,'language limit max')}]
  }
  if(a.name==='center') {
    const area=displays?.find(d=>d.display===a.display)?.work
    if(!area) throw Error('Choose a display from the active session.')
    if(a.w>area.w || a.h>area.h) throw Error('The requested size exceeds the display work area.')
    if(window!==undefined && a.title!==undefined) throw Error('Choose a window ID or title.')
    const select=window===undefined?[{op:'windows',title:titleOf(a),exact:true}]:[]
    const box={window:window??0,x:area.x+Math.floor((area.w-a.w)/2),y:area.y+Math.floor((area.h-a.h)/2),w:a.w,h:a.h}
    return [...select,{op:'place',...box},{op:'wait',...box,ms:1000}]
  }
  if(!Number.isInteger(window)||window<1) throw Error('Use an observed positive window ID for this sequence.')
  if(a.name==='fill'||a.name==='replace') {
    const fields=a.name==='fill'?a.fields:[pick(a,'control text')]
    if(!Array.isArray(fields)||fields.length<1||fields.length>10) throw Error('Fill accepts 1 to 10 fields.')
    const seen=new Set()
    return fields.flatMap(f=>{
      only(f,'control text')
      if(!Number.isInteger(f.control)||f.control<=0||seen.has(f.control)) throw Error('Use distinct observed edit control IDs.')
      seen.add(f.control)
      const target={window,control:f.control}
      const steps=[{op:'click',...target,editOnly:true}]
      // Classic Windows edit controls often ignore Ctrl+A.
      if(a.name==='replace') steps.push({op:'key',...target,keys:'ctrl+home'},
        {op:'key',...target,keys:'ctrl+shift+end'})
      steps.push({op:'text',...target,text:f.text})
      return steps
    })
  }
  const act=a.name==='clickWatch'?{op:'click',window,...pick(a,'control x y frame')}:
    {op:'key',window,...pick(a,'control keys')}
  // Mark just before input to exclude changes since the last model response.
  const scope=a.watchControl===undefined ? {crop:'client'} : {control:a.watchControl}
  return [{op:'mark',window,...scope},act,{op:'watch',...pick(a,'output crop ms settle pad max language limit title')}]
}
export function expandBatch(actions,displays) {
  if(!Array.isArray(actions)||actions.length>32) throw Error('Expected a batch of up to 32 actions.')
  return actions.flatMap(a=>expand(a,displays))
}
