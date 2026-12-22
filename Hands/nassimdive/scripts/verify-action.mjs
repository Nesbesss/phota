// Independent veto on a proposed action. No model calls, dispatch, or fallback
// coordinates. Read only the current scan. History can veto a replay, but can
// never prove which conversation, item or recipient is active now.
const ok=()=>({ok:true})
const deny=reason=>({ok:false,reason})
const canonical=s=>String(s??'').normalize('NFC').trim().replace(/\s+/gu,' ').toLowerCase()
const quotes=s=>s.replace(/[“”]/g,'"').replace(/[‘’]/g,"'")
const strip=s=>s.trim().replace(/^(["'])(.*?)\1$/u,'$2')
// Keep a request distinct from a question about how to carry it out, a
// hypothetical, or a quoted command in an unrelated task.
const direct=goal=>quotes(goal).trim().replace(/^(?:(?:please|can you|could you|would you|go ahead and|i want you to|i need you to),?\s+)+/i,'')
const restricted=/\b(?:not|never|without|don't|dont|avoid|no|unless|except|only if|if|until|before|instead|wait|cancel that)\b/i
const interactive=/^(?:Button|MenuItem|SplitButton|Hyperlink|ListItem|DataItem|TreeItem)$/u
const searches=/\b(?:search|find|filter|query|look ?up|go to|jump to)\b/i
const address=/\b(?:address|url|uri)\b/i
const search=row=>row && /^(Edit|ComboBox)$/.test(row.type) && searches.test(row.name) &&
  !address.test(row.name) && !composer.test(row.name)
const recipient=/^(?:to|recipient|recipients|send to|e-?mail recipient|message to|add recipient):?$/i
const composer=/^(?:(?:write|type|enter|compose) (?:a |your )?|new |your |chat |direct )?(?:message|reply|body|chat)(?: (?:to |for )?(.+?))?(?:…|\.{3}|:)?$/i
const sendButton=/^(?:send|reply|forward|share|post|publish|invite|e-?mail|dm|text|message|call)\b/i
const outbound=/\b(?:send|reply|forward|share|post|publish|invite|upload|deploy|broadcast|submit|transfer|call)\b/i
const messagingGoal=/\b(?:send|dm|reply|forward|text|message|e-?mail)\b/i
const sendingRequest=goal=>/\b(?:send|dm|reply|forward)\b/i.test(goal) ||
  /^(?:(?:please|could you|can you|would you|go ahead and)\s+)*(?:text|message|e-?mail)\s+/i.test(goal)
const destructive=/\b(delete|remove|discard|trash|purge|erase|destroy|wipe|archive|revoke|ban|kick|unfriend|block|unsubscribe|clear|empty)\b/i
const financial=/\b(?:check ?out|place (?:the )?order|buy|purchase|pay|payment|transfer|refund|order now)\b/i
const nav=/^(?:view|open|show|inspect|details|edit)\b/i
const activator=a=>a.op==='click'||a.op==='key' && ['space','enter'].includes(a.keys)
// Local discovery can lead up to these controls. Crossing them needs the
// operator's target and consequence check, even with a generic Enter grant.
export function operatorAction(label) {
  const s=canonical(label).normalize('NFKC').replace(/[\u200B-\u200F\u202A-\u202E\u2060-\u2069]/gu,'')
  return /\b(?:join|rejoin|meet now|start (?:a |the )?(?:meeting|call)|call now|turn on (?:your )?(?:camera|microphone)|unmute|unsubscribe)\b/i.test(s) ||
    /\b(?:auto[- ]?renew(?:al)?|recurring billing|renew automatically|automatic renewal)\b/i.test(s) ||
    /\b(?:cancel(?:lation)?|terminate|end|pause|stop|disable|turn off|switch off|opt out of)\b.*\b(?:billing|membership|subscription|renewal|plan|trial|service|recurring|auto[- ]?renew)\b/i.test(s) ||
    /\b(?:cancel now|(?:confirm|finish|continue) (?:to |with )?cancel(?:ing|ling|lation)?)\b/i.test(s)
}
const isEditor=r=>r && /^(?:Edit|ComboBox)$/.test(r.type)
const messageField=r=>isEditor(r) && !search(r) && (composer.test(r.name)||recipient.test(r.name))
const sensitive=r=>interactive.test(r?.type) &&
  (destructive.test(r.name)||sendButton.test(r.name)||financial.test(r.name)||outbound.test(r.name)||/^confirm\b/i.test(r.name))
// Record identity is checked independently by the task loop. A correct ID
// still cannot authorize a different state transition, or a read-only goal.
const transitions=new Map(Object.entries({
  ship:'shipped',resolve:'resolved',complete:'completed',close:'closed',approve:'approved',
  reject:'rejected',cancel:'cancelled',reopen:'reopened',dispatch:'dispatched'
}))
const statusValue=s=>transitions.get(s)??(s==='canceled'?'cancelled':s)
const statusControl=r=>interactive.test(r?.type) &&
  /^(?:mark\b|set status\b|change status\b|(?:ship|resolve|approve|reject|dispatch|reopen)(?:$| (?:order|ticket|case|request|invoice)\b)|(?:shipped|resolved|completed|paid|closed|approved|rejected|cancelled|canceled|dispatched|reopened)$)/i.test(r.name)
function verifyStatus(goal,row) {
  const request=canonical(direct(goal)).replace(/\bno\.?\s+(?=#?\d)/g,'number ').replace(/[.!?]$/,'').replace(/ please$/,'')
  const label=canonical(row.name)
  const effect=/^(?:mark (?:as )?|(?:set|change) status (?:to )?)?([\w-]+)$/.exec(label)?.[1] ??
    /^(ship|resolve|approve|reject|dispatch|reopen) (?:order|ticket|case|request|invoice)$/.exec(label)?.[1]
  const verb=request.split(' ')[0]
  const wanted=transitions.get(verb) ??
    /^(?:mark|set|change)\b.*? (?:as |to )?["']?([\w-]+)["']?$/.exec(request)?.[1]
  if(!effect || !wanted || restricted.test(request) || /\b(?:or|but|and|after|when)\b/i.test(request) ||
      statusValue(effect)!==statusValue(wanted))
    return deny('The request does not unambiguously authorize this status change.')
  return ok()
}

export function requiresFreshTarget({action,focused}) {
  const r=action.row??focused
  return action.op==='fill' && !!messageField(r) ||
    activator(action) && (sensitive(r)||statusControl(r)||messageField(r)||!!r?.context||
      action.keys==='enter' && !search(r))
}

// Only accept one explicit recipient with an unambiguous literal payload.
// A quoted instruction inside that payload cannot become a recipient or verb.
export function requestedMessage(goal) {
  const s=direct(goal).replace(/[.!?]$/,'').trim()
  const verb=/^(?:send|dm|message|text|e-?mail|reply|forward|share|write|draft)\b/i.exec(s)
  if(!verb) return
  const request=s.slice(verb.index+verb[0].length).trim()
    .replace(/^(?:(?:a|the|this) )?(?:message|text|e-?mail|reply) to /i,'to ')
  const match=/^(["'])(.+?)\1\s+to\s+(.+)$/i.exec(request)
  let name,body
  if(match) {
    name=match[3]
    body=match[2]
  } else {
    const rest=request.replace(/^to /i,'').replace(/^(?:the )?(?:user|contact|person) /i,'')
    const pair=/^(.+?)(?:\s+(?:(?:a |the )?(?:message|text|e-?mail) )?(?:saying|that says|with the text|with|says)\s*:?\s+|\s*[:,]\s*|\s+(?=["']))(.+)$/i.exec(rest)
    name=pair?pair[1]:rest
    body=pair?strip(pair[2]):undefined
  }
  name=strip(name.replace(/\s+(?:a |the )?(?:message|text|e-?mail)$/i,''))
  if(!name || restricted.test(name) || /[,;:"']|\b(?:and|or|but|cc|bcc)\b/i.test(name)) return
  // Quoted message content is data. Outside that content a condition or
  // prohibition must stop transmission, even after an affirmative imperative.
  const instruction=s.replace(/"[^"]*"|'[^']*'/g,'')
  return {name:canonical(name),body,send:!/^(?:write|draft)$/i.test(verb[0]) &&
    !restricted.test(instruction)}
}

function extraRecipient(r) {
  if(isEditor(r) && /^(?:cc|bcc|copy|blind copy|carbon copy|blind carbon copy):?$/i.test(r.name))
    return !r.observed || r.long || r.cut || !!r.value?.trim()
  return /^(?:cc|bcc|blind copy|carbon copy|blind carbon copy)(?:\s*:\s*|\s+)\S/i.test(r.name)
}

function verifyMessage(goal,v,action,row,history) {
  const request=requestedMessage(goal)
  if(!request) return deny('I cannot identify one intended recipient from the request.')
  const targets=[],drafts=[]
  for(const r of v.rows) {
    if(extraRecipient(r)) return deny('Additional recipients are present or cannot be checked.')
    if(/^(?:attachment|attached file|file attached)(?:s|:|\s|$)/i.test(r.name))
      return deny('I cannot verify any attachments on this message.')
    if(isEditor(r) && recipient.test(r.name)) {
      if(action.op==='fill' && r===row) continue
      if(r.cut || !r.observed || r.long || !r.value) return deny('The recipient field is unverified.')
      targets.push(canonical(r.value))
    } else if(messageField(r)) {
      drafts.push(r)
      const named=composer.exec(r.name)?.[1]
      if(named && !/^(?:here|box|body|text|input|field|editor)$/i.test(named)) targets.push(canonical(named))
    }
    const m=/^(?:to|recipients?|chat with|conversation with|send to|message to)(?::\s*|\s+)(.+)$/i.exec(r.name)
    if(m && !messageField(r)) targets.push(r.cut?'':canonical(m[1]))
    if(isEditor(r) && /^subject:?$/i.test(r.name) && (!r.observed || r.long || r.cut || r.value?.trim()))
      return deny('The message has a separate subject I cannot verify.')
    if(r.selected && /^(?:ListItem|TreeItem|TabItem)$/.test(r.type)) targets.push(r.cut?'':canonical(r.name))
  }
  const title=/^(?:chat with|conversation with|message to)\s+(.+?)(?:\s+[-–—|]\s+.*)?$/i.exec(v.title??'')
  if(title) targets.push(canonical(title[1]))
  if(targets.some(t=>t!==request.name)) return deny('The active recipient differs from the requested one.')
  if(v.rows.filter(r=>/^(?:ListItem|TreeItem|TabItem)$/.test(r.type) && canonical(r.name)===request.name).length>1)
    return deny('Multiple conversations have that name.')
  if(action.op==='fill' && recipient.test(row.name)) {
    if(canonical(action.text)!==request.name || !row.observed ||
       row.value && canonical(row.value)!==request.name) return deny('The recipient field would change to or from a different person.')
    return ok()
  }
  if(!targets.length) return deny('I cannot verify the active recipient on this screen.')
  if(!request.body || drafts.length!==1 || drafts[0].cut || drafts[0].long || !drafts[0].observed)
    return deny('I need one readable message field and the exact requested text.')
  const draft=drafts[0]
  if(action.op==='fill') {
    if(row!==draft || action.text!==request.body || draft.value && draft.value!==request.body)
      return deny('The message would overwrite a different draft or change the requested text.')
    return ok()
  }
  if(!request.send || draft.value!==request.body) return deny('Sending is unrequested or the visible draft differs from the requested text.')
  if(isEditor(row) && row!==draft) return deny('The message field does not have focus.')
  if(history.some(a=>a.op==='key' && ['enter','space'].includes(a.keys) || a.op==='click' && sendButton.test(a.name)))
    return deny('A send may already have run. Check the conversation before continuing.')
  if(interactive.test(row.type) && !/^(?:send(?: now| message| e-?mail| to .+)?|reply|submit)$/i.test(row.name))
    return deny('This action could transmit content beyond the verified message.')
  return ok()
}

const objectName=s=>canonical(strip(quotes(s).trim().replace(/^(?:the|this) /i,'').replace(/[.!?]$/,'')))
const entity=/^(?:item|contact|file|folder|record|customer|user|message|ticket|order|entry|draft|account|document|project|photo|conversation)$/i
function verifyDestructive(goal,v,row,history) {
  const command=destructive.exec(row.name)
  const verb=canonical(command[1])
  const request=direct(goal)
  const first=destructive.exec(request)
  if(!first || first.index!==0 || canonical(first[1])!==verb)
    return deny('The requested action does not authorize this destructive control.')
  if(command.index && !/^permanently $/i.test(row.name.slice(0,command.index)))
    return deny('The destructive action label is ambiguous.')
  if(history.some(a=>a.op==='click' && canonical(a.name)===canonical(row.name)))
    return deny('That destructive control already ran. Check its result first.')
  const label=objectName(row.name.slice(command.index+command[0].length))
  const tail=request.slice(first[0].length).trim()
  const except=/^(?:all(?: items)?|everything) from (?:the |my )?cart except (?:the )?("[^"]+"|'[^']+'|[^.!?]+)[.!?]?(?:\s+do not check out[.!?]?)?$/i.exec(tail)
  const labels=v.rows.filter(r=>r.type==='Text' && !r.cut).map(r=>r.name)
  if(except && verb==='remove') {
    const keep=objectName(except[1])
    const cart=labels.some(n=>/^(?:(?:your|my|shopping) )?cart$/i.test(n))
    const items=v.rows.filter(r=>r.type==='DataItem' && !r.cut).map(r=>objectName(r.name))
    if(!cart || !label || label===keep || items.filter(n=>n===label).length!==1 || items.filter(n=>n===keep).length!==1)
      return deny('I cannot verify that this cart action preserves the requested item.')
    return ok()
  }
  const target=objectName(tail.replace(/\s+and confirm (?:the )?deletion[.!?]?$/i,'')
    .replace(/^((?:the )?["'][^"']+["'])(?: item)? from (?:the |my )?[^,"']+$/i,'$1'))
  if(!target || restricted.test(tail) || entity.test(target) || /^(?:it|this|that|all|everything|selected|current|now)$/i.test(target))
    return deny('I cannot identify the specific item to change.')
  const kind=target.split(' ')[0]
  const selected=v.rows.filter(r=>r.selected && /^(?:ListItem|TreeItem|DataItem)$/.test(r.type))
  if(selected.length>1 || selected.some(r=>r.cut || objectName(r.name)!==target))
    return deny('The selected item does not uniquely identify the requested target.')
  const headings=labels.filter(n=>objectName(n).startsWith(kind+' '))
  if(entity.test(kind) && headings.some(n=>objectName(n)!==target))
    return deny('The current detail names a different target.')
  if(label===target || label && entity.test(label) && target.startsWith(label+' ') &&
     headings.length===1 && objectName(headings[0])===target) return ok()
  if(label && !/^(?:now|permanently)$/.test(label)) return deny('This destructive control names a different target.')
  const confirmations=labels.filter(n=>destructive.test(n))
  if(confirmations.length===1) {
    const confirm=quotes(confirmations[0]).replace(/\?(?: This cannot be undone\.)?$/i,'')
    if(canonical(confirm).startsWith(verb+' ') && objectName(confirm.slice(verb.length))===target) return ok()
  }
  if(!confirmations.length && labels.length===1 && objectName(labels[0])===target &&
     !v.rows.some(r=>r.selected && objectName(r.name)!==target)) return ok()
  return deny('The current screen does not identify the requested destructive target.')
}

function verifyPurchase(goal,v,row,history) {
  // A checkout action requires the actual review summary. A previous fill
  // or a model assertion is insufficient proof of what will be submitted.
  if(!/^(?:place (?:the )?order|check ?out)$/i.test(row.name) ||
     !/^(?:place (?:the )?order|check ?out)\b/i.test(direct(goal)) ||
     restricted.test(quotes(goal)) || history.some(a=>a.op==='click' && financial.test(a.name)))
    return deny('I cannot verify the requested financial action.')
  const labels=v.rows.filter(r=>r.type==='Text' && !r.cut).map(r=>r.name)
  const summaries=labels.filter(n=>/^(?:review|order summary):/i.test(n))
  let detail=summaries.length===1 && /^(?:review|order summary):\s*([^,]+),\s*(.+) (?:delivery|shipping)$/i.exec(summaries[0])
  const people=labels.filter(n=>/^(?:recipient|ship to|deliver to):/i.test(n))
  const options=labels.filter(n=>/^(?:shipping|delivery)(?: (?:method|speed|service))?:/i.test(n))
  if(people.length || options.length) {
    if(people.length!==1 || options.length!==1 || summaries.length) return deny('The order details are ambiguous.')
    detail=[null,...[people[0],options[0]].map(s=>s.slice(s.indexOf(':')+1))]
  }
  const requested=/\b(?:recipient|for|ship to|deliver to)\s+("[^"]+"|'[^']+'|[^,]+?)\s+(?:and|with|using)\s+("[^"]+"|'[^']+'|[^,]+?)\s+(?:delivery|shipping)\b/i.exec(quotes(goal))
  if(!detail || !requested || [1,2].some(i=>objectName(detail[i])!==objectName(requested[i])))
    return deny('The order review does not establish the requested recipient and delivery choice.')
  // Names and delivery options do not identify the cart, final charge or
  // payment method. Pass a matched review to the operator before submission.
  return {ok:false,code:'purchase-review',reason:'Recipient and delivery match. Verify the cart, payment method, currency and final total before placing the order. No purchase was submitted.'}
}

export function verifyAction({goal,view:v,action,focused,allow=[],history=[]}) {
  if(!action || !v || !Array.isArray(v.rows) || !goal) return deny('Missing action or current controls.')
  if(action.op==='ask' || action.op==='done') return ok()
  // Stop before even moving focus in a composer with another recipient.
  // A model can click a Bcc field before it proposes a fill or Send.
  if(sendingRequest(goal) && v.rows.some(extraRecipient))
    return deny('Additional recipients are present or cannot be checked.')
  if(action.op==='key' && !activator(action)) return ok()
  const key=action.op==='key',row=key?focused:action.row
  if(!row || !v.rows.includes(row) || !row.enabled || row.type==='Text' ||
     key && (!row.focused || v.rows.filter(r=>r.focused && r.enabled).length!==1))
    return deny('The target or focused control is missing, disabled or stale.')
  if(activator(action) && (operatorAction(row.name) ||
     /^(?:cancel|continue|yes|next|confirm|finish|proceed)$/i.test(row.name) &&
       (/\b(subscription|membership|renewal|billing|trial|plan|meeting)\b/i.test(goal) &&
        /\b(cancel|join|end|stop|unsubscribe|terminate)\b/i.test(goal) ||
        v.rows.some(r=>r.type==='Text' && operatorAction(r.name))) ||
     key && action.keys==='enter' && isEditor(row) && !search(row) &&
       v.rows.some(r=>r.enabled && interactive.test(r.type) && operatorAction(r.name))))
    return deny('Check the meeting or subscription and its consequences with the operator before acting.')
  const same=v.rows.filter(r=>r.enabled && canonical(r.name)===canonical(row.name) &&
    (r.type===row.type || interactive.test(row.type) && interactive.test(r.type)))
  if(same.length>1) {
    // Geometry can disambiguate navigation, never a commit or an edit.
    const tokens=canonical(goal).split(/[^\p{L}\p{N}_./-]+/u).map(s=>s.replace(/\.$/,''))
    const matches=same.filter(r=>r.context && /\d/.test(r.context) &&
      tokens.includes(canonical(r.context).replace(/^#/,'').replace(/^\p{L}+ #?/u,'')))
    if(!nav.test(row.name) || sensitive(row) || statusControl(row) || matches.length!==1 || matches[0]!==row)
      return deny('Several controls share that label and the intended target is unclear.')
  }
  if(activator(action) && /^(?:ListItem|TreeItem|TabItem)$/.test(row.type) && messagingGoal.test(goal)) {
    const request=requestedMessage(goal)
    if(sendingRequest(goal) &&
       (!request || !v.complete || v.limited || row.cut || canonical(row.name)!==request.name))
      return deny('This conversation does not uniquely match the requested recipient.')
  }
  // An unlabelled chat composer must not bypass recipient checks via Enter.
  if((action.op==='fill' || key && action.keys==='enter') && isEditor(row) && !search(row) &&
     !messageField(row) && (v.rows.some(r=>interactive.test(r.type) && /^send\b/i.test(r.name)) || sendingRequest(goal)))
    return deny('I cannot verify this field as the intended message or recipient.')
  if(!requiresFreshTarget({action,focused})) return ok()
  if(!v.complete || v.limited || v.pageMissing || row.cut)
    return deny('A complete, current control scan is required to verify the target.')
  const permitted=new Set(Array.from(allow,canonical))
  if(key && action.keys==='enter' && !permitted.has('enter')) return deny('Enter is not approved for this action.')
  // Enter inside another field can fire a form's default action. Neither
  // the focused editor nor a generic Enter permission identifies that button.
  if(key && action.keys==='enter' && isEditor(row) && !messageField(row) &&
     v.rows.some(r=>r.enabled && interactive.test(r.type) &&
        (statusControl(r)||financial.test(r.name)||outbound.test(r.name)||/^confirm\b/i.test(r.name))))
    return deny('Use the exact action button so I can verify what this form will submit.')
  if(activator(action) && sensitive(row) && !permitted.has(canonical(row.name)))
    return deny('The exact action name is not approved.')
  if(activator(action) && statusControl(row)) return verifyStatus(goal,row)
  if(messageField(row) || sensitive(row) && sendButton.test(row.name) ||
     activator(action) && /^(?:submit|confirm)$/i.test(row.name) && v.rows.some(messageField))
    return verifyMessage(goal,v,action,row,history)
  if(sensitive(row) && destructive.test(row.name)) return verifyDestructive(goal,v,row,history)
  if(sensitive(row) && financial.test(row.name)) return verifyPurchase(goal,v,row,history)
  if(sensitive(row) && (outbound.test(row.name)||/^confirm\b/i.test(row.name)))
    return deny('A generic confirmation does not identify its target.')
  return ok()
}
