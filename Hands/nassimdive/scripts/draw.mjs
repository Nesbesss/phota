// Draw commands are compiled before the first input. Coordinates always refer
// to the delivered full client view, even when the last feedback was a crop.
const vector=n=>({type:'array',minItems:n,maxItems:n,items:{type:'integer',minimum:0,maximum:4096}})
export const drawSchema={
  type:'object',additionalProperties:false,required:['window','frame','canvas','tool','shapes'],
  properties:{
    window:{type:'integer',minimum:1},frame:{type:'integer',minimum:1},
    canvas:{...vector(4),description:'[left,top,width,height] inside the visible artwork, in full live shot pixels.'},
    tool:{type:'string',enum:['lasso','brush'],description:'Already selected. Lasso requires Enter to close, Alt+Backspace to fill and Ctrl+D to deselect. Brush uses one continuous drag per stroke.'},
    colorAt:{...vector(2),description:'Optional [x,y] of a confirmed inline six-digit RGB editor outside the canvas.'},
    shapes:{type:'array',minItems:1,maxItems:32,items:{type:'string',minLength:1,maxLength:1600},
      description:'polygon COLOR x,y x,y x,y ... or ellipse COLOR cx,cy rx,ry with lasso. stroke COLOR x,y x,y ... with brush. COLOR is current or RRGGBB with colorAt.'},
    feedback:{type:'string',enum:['crop','summary','full'],description:'Default crop returns only the changed area. Summary suppresses its image. A failure returns the full view.'},
    verify:{type:'string',minLength:1,maxLength:320,description:'Optional yes/no question for the local model on the settled changed area. A miss requires inspection.'},
    background:{type:'boolean',description:'Return a job immediately so you can plan. Collect with command collect, session and job before more input.'}
  }
}
const pair=(x,y)=>({x,y})
const vectorOK=(a,n)=>Array.isArray(a) && a.length===n && a.every(v=>Number.isInteger(v)&&v>=0&&v<=4096)
function coordinates(s) {
  if (!/^\d{1,4},\d{1,4}$/.test(s)) throw Error('Use integer x,y pairs.')
  return pair(...s.split(',').map(Number))
}

export function compileDrawing(spec,shot) {
  if (!shot || !spec || typeof spec!=='object' || Object.keys(spec).some(k=>!Object.hasOwn(drawSchema.properties,k)))
    throw Error('Pass a drawing for an attached live view using only documented fields.')
  const {window,frame,canvas,tool,colorAt,shapes,feedback='crop',verify,background=false}=spec
  if (window!==shot.window || frame!==shot.frame) throw Error('Stale drawing or wrong window. Inspect the full live view.')
  if (!['lasso','brush'].includes(tool) || !['summary','full','crop'].includes(feedback) || typeof background!=='boolean')
    throw Error('Invalid tool, feedback or background mode.')
  if (verify!==undefined && (typeof verify!=='string' || !verify.trim() || verify.length>320 || /[\x00-\x1f]/.test(verify)))
    throw Error('Specify a short visual yes/no question.')
  if (!vectorOK(canvas,4)) throw Error('Provide a canvas [x,y,width,height].')
  const [x,y,w,h]=canvas
  if (w<4 || h<4 || x+w>shot.width || y+h>shot.height) throw Error('Canvas must fit the full live view.')
  const inside=p=>p.x>=x && p.y>=y && p.x<x+w && p.y<y+h
  if (colorAt!==undefined && (!vectorOK(colorAt,2) || colorAt[0]>=shot.width || colorAt[1]>=shot.height || inside(pair(...colorAt))))
    throw Error('Select a visible inline RGB field outside the canvas.')
  if (!Array.isArray(shapes) || !shapes.length || shapes.length>32) throw Error('Use 1–32 shapes.')
  let vertices=0, duration=0, prior, colors=0
  const paths=shapes.map((line,index)=>{
    if (typeof line!=='string' || line.length>1600 || /[\r\n]/.test(line)) throw Error('Provide one shape per string.')
    const [kind,raw,...args]=line.trim().split(/\s+/)
    if (tool==='brush' ? kind!=='stroke' : !['polygon','ellipse'].includes(kind))
      throw Error('Shape incompatible with selected tool at shape '+(index+1)+'.')
    if (raw!=='current' && (!colorAt || !/^#?[a-fA-F0-9]{6}$/.test(raw??'')))
      throw Error('Use current or a six-digit hex color with a confirmed colorAt field.')
    let points=args.map(coordinates)
    if (kind==='ellipse') {
      if (points.length!==2 || Math.min(points[1].x,points[1].y)<2) throw Error('Ellipse needs center and positive radii of at least two pixels.')
      const [c,r]=points
      const count=Math.min(32,Math.max(8,Math.ceil(Math.sqrt(Math.max(r.x,r.y)))*4))
      points=Array.from({length:count},(_,i)=>{
        const a=2*Math.PI*i/count
        return pair(Math.round(c.x+r.x*Math.cos(a)),Math.round(c.y+r.y*Math.sin(a)))
      }).filter((p,i,a)=>!i || p.x!==a[i-1].x || p.y!==a[i-1].y)
    }
    if (tool==='lasso' && points.length>1 && points.at(-1).x===points[0].x && points.at(-1).y===points[0].y) points.pop()
    if (points.length<(tool==='brush'?2:3) || points.length>128 || !points.every(inside))
      throw Error('Invalid point count or a point outside the canvas at shape '+(index+1)+'.')
    const color=raw==='current' ? undefined : raw.replace('#','').toUpperCase()
    const path={points}
    if (color && color!==prior) {path.color=prior=color;colors++;duration+=100}
    let area=0
    for (let i=0;i<points.length;i++) {
      const p=points[i],q=points[(i+1)%points.length]
      if (i+1<points.length && p.x===q.x && p.y===q.y) throw Error('Repeated adjacent point.')
      area+=p.x*q.y-p.y*q.x
      if (tool==='brush' && i+1<points.length) duration+=Math.ceil(Math.hypot(q.x-p.x,q.y-p.y)/6)*8
    }
    if (tool==='lasso') {
      if (Math.abs(area)<6) throw Error('Degenerate or very small polygon. Zoom in.')
      duration+=points.length*16+150
    }
    vertices+=points.length
    return path
  })
  if (vertices>512 || duration>16000) throw Error('Split the drawing into shorter passes.')
  const action={op:'draw',window,liveFrame:frame,canvas:{x,y,w,h},tool,paths,
    ...(colorAt && {field:pair(...colorAt)}),crop:feedback==='crop'||!!verify}
  return {action,feedback,verify,background,vertices,colors}
}
