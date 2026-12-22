// The local process never signs in to a model or changes a T3 thread.
// T3 supplies a live shortlist. Its host agent owns the single permitted handoff.
export const routingSchema = {
  type:'object',additionalProperties:false,required:['workload','current','available'],
  properties:{
    workload:{type:'string',enum:['direct','routine','complex','decision','creative','creative-high'],
      description:'Use creative for drawing and timeline editing, creative-high for complex compositing or detailed visual judgment.'},
    current:{type:'string'},
    currentEffort:{type:'string'},
    currentProviderInstanceId:{type:'string'},
    available:{type:'array',maxItems:80,items:{
      type:'object',additionalProperties:false,required:['driverKind','providerInstanceId','model'],
      properties:{driverKind:{type:'string'},providerInstanceId:{type:'string'},model:{type:'string'},
        efforts:{type:'array',items:{type:'string'},description:'Live reasoningEffort values. Required for a new creative operator.'}}
    }}
  }
}

const model='gpt-6.3-astra',driverKind='codex'
export function route(routing, busy=false) {
  const {workload,current,available}=routing??{}
  if (!routingSchema.properties.workload.enum.includes(workload) || !current ||
      typeof current!=='string' || !Array.isArray(available) || available.length>80)
    throw Error('Route needs workload, current model and the live T3 shortlist.')
  const here = reason => ({mode:'current',model:current,reason})
  if (workload==='direct') return here('Finish locally without a model handoff.')
  if (busy || workload==='decision') return here('The running operator keeps ownership and makes the decision.')
  const creative=workload==='creative'||workload==='creative-high'
  const effort=creative?(workload==='creative'?'medium':'high'):'low'
  if (model===current && (routing.currentEffort===effort || creative && routing.currentEffort==='high' ||
      !creative && !routing.currentEffort))
    return here('Already on Astra. No handoff needed.')
  const choices=available.filter(c=>c?.driverKind===driverKind && c.model===model &&
    typeof c.providerInstanceId==='string' && c.providerInstanceId.trim() &&
    (!creative && c.efforts===undefined || Array.isArray(c.efforts) && c.efforts.includes(effort)))
  const choice=choices.find(c=>c.providerInstanceId===routing.currentProviderInstanceId)??choices[0]
  if (!choice) return {mode:'unavailable',model,reason:'No eligible Astra '+effort+' provider on the supplied shortlist.'}
  return {mode:'operator',target:{
    driverKind,providerInstanceId:choice.providerInstanceId,model,options:{reasoningEffort:effort}
  },instruction:'Only the selected operator may start Nassimdive. Do not route again. Stop and report a user interruption.'}
}
