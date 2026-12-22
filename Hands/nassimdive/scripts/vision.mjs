import {execFile,spawn} from 'node:child_process'
import {fileURLToPath} from 'node:url'

const helper=fileURLToPath(new URL('./NassimdiveVision.exe',import.meta.url))
const dimension=n=>Number.isInteger(n) && n>=16 && n<=4096
const maxBytes=7_000_000 // Capture.cs JPEG limit
const maxReply=1024*1024

// Send at most one JPEG at a time. Both the child instance and the sequence
// number must match before accepting a reply. Never reuse a cancelled pipe.
const queue=new Set()
const unsupported=Symbol('legacy helper')
let worker,sequence=0,legacy=false

function stop(w,value=null){
  if(!w || w!==worker)return
  worker=null
  clearTimeout(w.idle)
  w.child.kill()
  w.job?.finish(value)
  pump()
}

export function closeVision(){
  for(const job of queue)job.finish(null)
  queue.clear()
  stop(worker)
}

function send(w){
  const {id,width,height,jpeg,mode}=w.job
  const header=Buffer.allocUnsafe(20)
  for(const [i,n] of [id,width,height,jpeg.length,mode].entries())header.writeUInt32LE(n,4*i)
  w.child.stdin.write(header)
  w.child.stdin.write(jpeg)
}

function receive(w,chunk){
  if(w!==worker)return
  if(!w.job || w.buf.length+chunk.length>maxReply+8)return stop(w)
  w.buf=w.buf.length?Buffer.concat([w.buf,chunk]):chunk
  if(!w.ready){
    if(w.buf.length<4)return
    if(w.buf.length!==4 || w.buf.toString('latin1')!=='SV01')return stop(w)
    w.ready=true
    w.buf=Buffer.alloc(0)
    return send(w)
  }
  if(w.buf.length<8)return
  const size=w.buf.readUInt32LE(4)
  if(w.buf.readUInt32LE(0)!==w.job.id || size>maxReply || w.buf.length>size+8)return stop(w)
  if(w.buf.length<size+8)return
  w.job.finish(size?w.buf.toString('utf8',8):null)
  w.job=null
  w.buf=Buffer.alloc(0)
  if(queue.size)return pump()
  w.idle=setTimeout(()=>stop(w),10_000).unref()
  for(const handle of w.handles)handle.unref()
}

function start(){
  const child=spawn(helper,['--worker'],{windowsHide:true,stdio:['pipe','pipe','ignore']})
  const w={child,handles:[child,child.stdin,child.stdout],buf:Buffer.alloc(0)}
  for(const handle of w.handles)handle.on('error',()=>stop(w))
  child.stdout.on('data',chunk=>receive(w,chunk))
  child.once('close',code=>{
    if(w!==worker)return
    // Pre-worker builds reject --worker with exit 1, without reading a JPEG.
    if(code===1 && !w.ready && !w.buf.length)legacy=true
    stop(w,legacy?unsupported:null)
  })
  return w
}

function pump(){
  if(worker?.job || !queue.size)return
  const job=queue.values().next().value
  queue.delete(job)
  if(legacy){job.finish(unsupported);return pump()}
  try{
    const w=worker??=start()
    clearTimeout(w.idle)
    w.job=job
    for(const handle of w.handles)handle.ref()
    if(w.ready)send(w)
  }catch{
    if(worker)stop(worker)
    else{job.finish(null);pump()}
  }
}

function recognize(jpeg,width,height,mode,signal,timeout){
  if(queue.size>=16)return null
  return new Promise(resolve=>{
    sequence=(sequence+1)>>>0 || 1
    const job={jpeg,width,height,mode,id:sequence,finish(value){
      clearTimeout(timer)
      signal?.removeEventListener('abort',cancel)
      resolve(value)
    }}
    const cancel=()=>{
      if(worker?.job===job)stop(worker)
      else if(queue.delete(job))job.finish(null)
    }
    const timer=setTimeout(cancel,timeout)
    signal?.addEventListener('abort',cancel,{once:true})
    queue.add(job)
    pump()
  })
}

// Accept the controller's shot only. Goal, heading and read never influence
// recognition. Returned lines are untrusted text, with no control identities.
export async function readVision({shot,signal,ms=5000,spread=false,nativePixels=false,oneShot=false}={}){
  if(process.platform!=='win32' || signal?.aborted || !Number.isFinite(ms) || ms<1)return null
  const end=performance.now()+Math.min(ms,30_000)
  const {data,width,height}=shot??{}
  if(!dimension(width) || !dimension(height) || typeof data!=='string' ||
     data.length>4*Math.ceil(maxBytes/3) || !data.startsWith('/9j/'))return null
  const jpeg=Buffer.from(data,'base64')
  if(jpeg.length<32 || jpeg.length>maxBytes || jpeg.readUInt16BE(jpeg.length-2)!==0xffd9 ||
     jpeg.toString('base64')!==data)return null
  const timeout=Math.floor(end-performance.now())
  if(timeout<1)return null
  try{
    const mode=spread?(nativePixels?2:1):0
    let json=oneShot||legacy?unsupported:await recognize(jpeg,width,height,mode,signal,timeout)
    if(json===unsupported){
      const timeout=Math.floor(end-performance.now())
      if(timeout<1 || signal?.aborted)return null
      json=await new Promise((resolve,reject)=>{
      const child=execFile(helper,[String(width),String(height),String(jpeg.length),...(spread?[nativePixels?'native-spread':'spread']:[])],
        {windowsHide:true,signal,timeout,maxBuffer:maxReply,encoding:'utf8'},
        (error,out)=>error?reject(error):resolve(out))
      // A timeout or abort can close the pipe during the JPEG write.
      child.stdin.on('error',reject)
      child.stdin.end(jpeg)
      })
    }
    if(!json || signal?.aborted || performance.now()>=end)return null
    const {rows,language}=JSON.parse(json)
    if(!Array.isArray(rows) || !rows.length || rows.length>200 ||
       !rows.every(({type,name,x,y,w,h,spread:value})=>(!spread||Number.isInteger(value)&&value>=0&&value<=255)&&type==='Text' && typeof name==='string' && name.trim() &&
         [x,y,w,h].every(Number.isInteger) && x>=0 && y>=0 && w>0 && h>0 &&
         x+w<=width && y+h<=height))return null
    return {rows,language,source:'windows-ocr'}
  }catch{return null}
}
