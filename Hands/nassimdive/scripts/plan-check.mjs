// Deterministic veto for explicit hybrid proposals. This code never authorizes
// a control, changes a goal, supplies a value, or overrides model disagreement.
// It uses the user's request and the original plan, never page instructions.
const lower=s=>s.normalize('NFKC').replace(/[‘’]/g,"'").replace(/[“”]/g,'"').toLowerCase()
const words=s=>lower(s).replace(/[^\p{L}\p{N}_]+/gu,' ').trim()
const phrase=(text,target)=>target!==''&&(' '+text+' ').includes(' '+target+' ')
const quotes=/"[^"]*"|(?<![\p{L}\p{N}])'[^']*'(?![\p{L}\p{N}])/gu
const polite=/^(?:(?:please|hey|can you|could you|would you mind|would you|will you|i need you to|i want you to)\s*,?\s+)+/i
const conditional=/\b(?:if|unless|until|once|provided(?: that)?|assuming|as long as|depending on|when|after (?:i|we|you|they|he|she|the|approval|permission|confirmation)|(?:after|with|pending|subject to) (?:my|our|their|your|explicit|final) (?:approval|consent|permission|review|confirmation|go ahead|sign off))\b/
const uncertain=/\b(?:maybe|may want|might want|considering|at some point|some day|someday|possibly|perhaps|might|could be|not sure|unsure|uncertain|undecided|i forget|i forgot|i wonder|i have to check|i need to check|let me check|i can't remember|i'm considering|whether|which one|either|one of|or|scratch that|never mind|nevermind|hold off|hold on|wait for|not yet|don't know|not decided|on the fence|in two minds|still deciding|undecided about|not sure yet|torn between|still between|up in the air|to be decided|to be confirmed|not settled|not final|thinking about|debating|haven't decided)\b/
// A choice under discussion is not an assignment, even if one candidate
// is next to the field label. Run only on prose with quoted data removed.
const deliberating=/\b(?:between|(?:choos|pick|decid|weigh|wonder|think)ing (?:about|over|among|whether)|still (?:choosing|picking|weighing)|haven't (?:chosen|picked)|yet to (?:choose|pick|decide)|(?:wondered|thinking) (?:about|whether)|in (?:two minds|doubt))\b/
const inquiry=/^(?:how|why|what|when|where|which|who|am|do(?! not\b)|did|does|is|are|was|were|can|could|should|would|will|shall|may|might|have|has)\b/
const informational=/\b(?:tell me (?:if|whether|how|what|where|the current)|(?:read|report|describe)(?: out| back)? (?:the )?(?:current|status|state|setting)|(?:help me|need help) (?:with|understanding)|(?:want|need) to know|(?:check|see) (?:that|whether)|look into|find out|explain|recommend|compare|investigate|stay on this (?:screen|page)|do nothing|don't change anything|without changing)\b/
const cancellation=/\b(?:scratch|retract|never mind|nevermind|cancel that|ignore (?:that|the last|my previous)|on second thought|actually (?:no|don'?t|leave|skip)|forget (?:it|that)|i changed my mind|take (?:that|it|this|the last (?:step|one)) back|withdraw (?:that|it|this|my request)|i take back|undo that)\b/
// Preserve clause prefixes before splitting at commas. The desktop executor
// can act now only. A scheduled change or a separately qualified section
// cannot be verified by seeing the name of a field on the current page.
const deferred=/(?:^|[.,;!?]\s*|\b(?:and|then) )(?:(?:at|around|by|after|starting at) (?:\d{1,2}(?::\d\d)?\s*(?:am|pm)?\b|noon\b|midnight\b|lunch\b|dinner\b)|(?:in|after|within|give it) [^,;.!?]{1,35} (?:seconds?|minutes?|hours?|days?|weeks?|months?)\b|(?:tomorrow|tonight|later|next (?:week|month|time|morning)|this (?:afternoon|evening))\b|(?:in|on|under|for|inside) [^,;.!?]{1,72}\bonly\s*[,;:])/
const forbid=/\b(?:do not|don[' ]?t|must not|should not|shouldn[' ]?t|never|not|except|avoid|rather than|instead of|without|exclude|skip|skipping|no)\b/
const retain=/\b(?:unchanged|untouched|alone|as (?:it is|is)|blank|empty|as they are|not to be changed|off limits|for (?:another|a different) (?:job|task|project|time)|another time|later on|can wait)\b/
const fieldSuffix=/\s*(?:[*:]|\((?:required|optional)\))\s*$/
// These qualify the whole command, even when separated by punctuation.
// Inspect raw, unquoted text as well, so a proposed value cannot absorb a
// condition or a reminder to wait. Keep ordinary time choices ("Choose
// Monday", "Select 8:30 PM") separate from scheduled actions.
const clockTime=/\b(?:at|around|by|starting at|from)\s+(?:\d{1,2}(?::\d{2})?\s*(?:[ap]\.?m\.?)?|noon|midnight|dawn|dusk|lunch|sunset|sunrise|bedtime)\b/
const schedule=/\b(?:tomorrow|tonight|after|before|whenever|as soon as|not now|later today|later this|(?:next|this|on|every) (?:monday|tuesday|wednesday|thursday|friday|saturday|sunday)s?|(?:in the|this|next) (?:morning|afternoon|evening)|(?:in|within|give it) [^,;.!?]{1,30} (?:seconds?|minutes?|hours?|days?|weeks?|months?)|only (?:while|during|in|on|within|under|for)|(?:pending|subject to|upon|with) (?:(?:my|our|your|their|final|explicit) )?(?:approval|review|consent|permission|confirmation|sign off|go ahead))\b/
const postponed=/(?:^|[.!?,;]\s*|\b(?:and|then|but) )(?:(?:please|just) )?(?:defer|postpone|wait(?=\s*(?:[.!?;]|$))|hold (?:it|that|everything)|ask (?:me|us|for permission)|check with (?:me|us)|let (?:me|us) (?:review|check|confirm|approve)|only (?:when|if|after|once))\b|(?:^|[\s,])(?:later|next (?:week|month|year|time|weekend))\s*(?:[.,;!?]|$)/
const revoked=/\b(?:just kidding|disregard (?:that|this|it|the |my )|(?:do not|don't|never) (?:change|touch|do|alter|edit|open|save|use) (?:it|that|them|anything|this|those)\b|(?:leave|keep) (?:it|everything|that|this|them|both|those|all of (?:it|them)) (?:alone|unchanged|untouched|blank|empty|as (?:it is|they are|is))|(?:i|we)(?:'ll| will| am going to|'m going to) (?:do|handle|change|edit|enter|type|set|open) (?:it|that|them|this|the .+? (?:myself|ourselves))\b|(?:erase|clear|discard|undo|cancel) (?:it|that|them|everything|both|this|those))\b/
const paused=/(?:^|[.!?,;]\s*|\b(?:and|then|but) )(?:please )?(?:stop|pause|hold|cancel|wait)(?: (?:now|here|there|a (?:moment|minute|second)))?\s*(?:[.!?,;]|$)|\b(?:forget|withdraw|cancel|ignore|disregard) (?:the |my |our |that |this )?(?:(?:entire|last|whole|previous) )?(?:instruction|request|step|change|plan)s?\b|\b(?:i|we) (?:need|want|have) to (?:see|check|review|approve|confirm|inspect) [^.;!?]*\bfirst\b|\b(?:keep|leave) (?:it|them|that|those|both) (?:on|off|enabled|disabled)\b/
// Approval and hand-off clauses can follow an otherwise complete assignment.
// Only inspect instructions. Quoted field contents are masked by instructionText.
const approval=/\b(?:(?:ask|check with (?:me|us)|confirm(?: with (?:me|us))?)(?: (?:me|us|for (?:approval|confirmation|permission)))? (?:first|before|prior to)|(?:get|obtain|seek|wait for|ask for|require) (?:(?:my|our|user|explicit|final) )*(?:approval|consent|permission|confirmation|ok(?:ay)?|sign[- ]off|go[- ]ahead)|leave (?:it|this|that|them|those) (?:for|to) (?:me|us)|(?:before|prior to) (?:opening|clicking|navigating|saving|changing|editing)\b[^.;!?]{0,80}\b(?:ask|confirm))\b/
// Even typing into a field requires an edit-only click in hybrid mode.
const noClick=/\b(?:no (?:mouse )?(?:clicks?|input)\b|no (?:keyboard (?:or|and) mouse|mouse (?:or|and) keyboard)\b|(?:do not|don'?t|never|without|avoid) (?:us(?:e|ing) (?:the |my )?(?:keyboard (?:or|and) (?:the |my )?)?mouse\b|click(?:ing)?(?: (?:on )?(?:anything|anywhere|(?:any |a )?(?:buttons?|controls?|links?|tabs?|items?))\b|(?=\s*(?:[.,;!?]|$)))))/
// An image prohibition also rules out OCR and frame-based recovery.
// Match prose, not a quoted string the user wants to put into a field.
export function imageRestricted(goal){
  const prose=lower(goal).replace(quotes,' data ').replace(/\s+/gu,' ')
  if(/\b(?:(?:plain )?text[- ]only|only (?:return|send|give me|use) (?:plain )?text|(?:accessibility|uia)[- ]only)\b/.test(prose))return true
  // Evidence can already be visible before any navigation decision.
  // Check revoked or conditional permission at that earlier boundary too.
  const command=navigationProse(prose).replace(/\bactually[,:]\s*/g,'actually ')
  if(cancellation.test(command)||cancelledClause.test(command)||reservedStep.test(command)||
     pendingApproval.test(command)||confirmFirst.test(command)||approval.test(command)||
     scheduledRoute(command)||/\b(?:ask first|wait for me|not now|confirm first)\b/.test(command))return true
  const images=/\b(?:screen[- ]?(?:shots?|grabs?|captures?|recordings?)|images?|pictures?|photos?|pixels?|snaps?|camera captures?|ocr|vision|captur(?:e|ing) (?:my |the |this )?(?:screen|window|display))\b/
  return prose.split(/[.,!?;]|\bbut\b/).some(clause=>images.test(clause)&&
    /\b(?:no|not|don'?t|can'?t|cannot|shouldn'?t|mustn'?t|never|avoid|skip|without|forbid(?:den)?|prohibited|disallowed|unnecessary|off[- ]limits|isn'?t allowed|isn'?t needed)\b/.test(clause))
}
const noScroll=/\b(?:(?:do not|don'?t|never|without|avoid) scroll(?:ing)?|no scrolling|keep (?:the |my )?scroll position)\b/
// A request for directions or a handoff can be made after spelling out
// an entire command. Apply these vetoes to both planned work and automatic
// navigation. Never apply them to UI text or a quoted field payload.
const confirmFirst=/\b(?:(?:ask|check with|confirm with|verify with|consult) (?:me|us)(?: (?:first|before(?:hand)?|prior to|for (?:permission|approval|consent|confirmation))\b|(?=\s*(?:[,;.!?]|$)))|(?:get|obtain|seek|require) (?:the |an? )?(?:ok(?:ay)?|permission|approval|consent|confirmation|go[- ]ahead|sign[- ]off) from (?:me|us)|(?:only )?with (?:my|our) (?:explicit |final )?(?:approval|confirmation|permission|consent|sign[- ]off|go[- ]ahead)|(?:ensure|make sure) (?:that )?(?:i|we) (?:approve|confirm|agree|consent)|run (?:it|this|that|them) by (?:me|us))\b/
const reserveAction=/\b(?:(?:do not|don'?t|never|without) (?:act(?:ing)?(?: on (?:this|that|it))?|proceed(?:ing)?|execut(?:e|ing)(?: (?:this|that|it|the (?:request|action|command)))?|tak(?:e|ing) (?:any )?actions?)|no actions?(?: (?:yet|please|for now))?(?=\s*(?:[,;.!?]|$))|let (?:me|us) (?:do|handle|take care of|make) (?:this|that|it|the changes?|the edits?|the updates?))\b/
const instructionsOnly=/\b(?:(?:just|only) (?:explain|(?:give|tell|show) (?:me|us)) (?:how(?=\s*(?:[,;.!?]|$))|the (?:steps|instructions|directions))|(?:explain|(?:tell|show) (?:me|us)) how to\b|(?:just|only) (?:want|need) (?:the )?(?:steps|instructions|directions)|(?:steps|instructions|directions) only|without (?:actually )?doing (?:this|that|it|anything))\b/
const reservedStep=/\b(?:let (?:me|us) handle the rest|(?:check|ask|confirm) before (?:you|we) (?:do|proceed|act|continue)|only (?:proceed|act|continue) (?:if|after|when|once)|(?:if|after|when|once) (?:i|we) (?:explicitly |personally )?(?:approve|agree|confirm|consent))\b/
// A request for directions can follow an apparent command. Match the
// operator's action, not questions such as "show me how many days remain".
const directions=/\b(?:explain(?: to (?:me|us))?|(?:tell|show) (?:me|us)) (?:(?:where|what|which (?:button|link|control|tab)) (?:to |(?:i|we) (?:can|should|must) )(?:click|press|select|type|enter|tap|open|choose)|how (?:to|(?:i|we) (?:can|should|could|would|must) (?:do|make|open|turn|change|enter|click|set|edit|navigate|enable|disable|select|fill|type|use|switch|reach)))\b/
const ownInput=/\b(?:(?:let (?:me|us)|(?:i|we)(?:'ll| will|(?:'m| am|'re| are) going to)) (?:take care of|handle|do|click(?: on)?|type|edit|enter|change|switch|press|select|open) (?:it|this|that|them|the (?:work|rest|edits?|changes?))|leave (?:the )?(?:work|clicking|actions?|changes?|edits?|rest) (?:to|for) (?:me|us))\b/
const selfService=/\b(?:i|we)(?:'ll| will| (?:want|need|intend) to|(?:'m| am|'re| are) going to) (?:take care of|handle|do|click|type|edit|enter|change|switch|press|select|open)\b[^.,;!?]{0,80}\b(?:myself|ourselves)\b/
// Require a request clause here. "Enable Ask permission first" may itself
// be a legitimate preference name.
const authorizeFirst=/(?:^|[,.;!?:]\s*|\b(?:and|then|but) )(?:please )?(?:(?:ask(?: for)?|get|obtain|seek|require) (?:(?:my|our|explicit|final) )*(?:permission|approval|consent|agreement|confirmation|sign[- ]off|go[- ]ahead)|run (?:the |this |that )?(?:request|change|edit|action|plan) by (?:me|us))\b/
// These deny an action even when the proposed target is not named.
// A ban on one named link is checked against that link separately.
const noInteraction=/\b(?:do not|don'?t|never|without|avoid) (?:interact(?:ing)? with|touch(?:ing)? (?:the |this |my )?(?:screen|page|mouse|keyboard)|(?:click(?:ing)?|press(?:ing)?|tapp?ing|tap) (?:on )?any of (?:the |these |those )?(?:buttons?|links?|items?|controls?|tabs?))\b/
const reservedPointer=/\b(?:no (?:clicking|tapping|mouse|pointer input)|(?:do not|don'?t|never|without|avoid) (?:click(?:ing)?|tap(?:ping)?|press(?:ing)?|select(?:ing)?)(?: (?:on )?(?:anything|anywhere|at all|yet|now|please|for now|(?:any |a |the )?(?:buttons?|keys?|controls?|links?|tabs?|items?))\b|(?=\s*(?:[.,;!?]|$))))\b/
const userWillAct=/\b(?:let (?:me|us)|(?:i|we)(?:'ll| will|(?:'m| am|'re| are) going to)) (?:open|click|press|select|enter|edit|type|submit|perform|navigate|launch|do|handle|make (?:the |any )?(?:changes?|edits?))\b/
const cancelledClause=/(?:^|[.,;!?—–]\s*|\b(?:but|then) )(?:please )?(?:don'?t|do not|no|skip (?:it|that|this)|leave it|do nothing|not now|cancel that)(?: please)?\s*(?=$|[.!?;,])/
function inputReserved(text){
  if(noInteraction.test(text)||reservedPointer.test(text)||userWillAct.test(text)||cancelledClause.test(text.replace(/\bno,\s+(?=[\p{L}])/gu,'no ')))return true
  return approval.test(text)||noClick.test(text)||confirmFirst.test(text)||reserveAction.test(text)||
    instructionsOnly.test(text)||reservedStep.test(text)||directions.test(text)||ownInput.test(text)||selfService.test(text)||authorizeFirst.test(text)
}
// Read-only instructions still allow inspecting already-visible evidence.
// Keep mutation vetoes separate from route restrictions.
const avoidWrites=/\b(?:read[- ]only|preview only|only (?:a )?preview|no (?:edits?|changes?|modifications?|updates?|writes?)|(?:do not|don'?t|never|without|avoid) (?:mak(?:e|ing) (?:any )?(?:edits?|changes?|modifications?)|(?:edit|alter|update|change|modify|touch)(?:ing)? (?:anything|this|it|that|them|the (?:page|form|document))))\b/
const avoidTyping=/\b(?:no (?:typing|keyboard(?: input)?|keystrokes?)|(?:do not|don'?t|never|without|avoid) (?:us(?:e|ing) (?:the |my )?keyboard|typ(?:e|ing)|enter(?:ing)?|fill(?:ing)?|writ(?:e|ing)))\b/
const editScope=/(?:^|[.,;!?]\s*)(?:only )?(?:in|within|inside|under|on|for) (?:the |my |our )?[^,.;!?]{1,56} (?:only|(?:profile|account|workspace|project|section|tab|document|page)(?: only)?)\s*(?=[.,;!?]|$)/
function withheldEdit(raw,steps){
  const text=raw.replace(quotes,' data ').replace(/\s+/gu,' ')
  if(avoidWrites.test(text)||editScope.test(text))return true
  if(/(?:^|[.!?;]\s*)(?:in|within|under|inside) [^,.;!?]{1,58},\s*(?:please )?(?:set|change|edit|turn|switch|enable|disable|toggle|select|choose|save)\b/.test(text))return true
  const scope=/(?:^|[.;!?]\s*)(?:only (?:change|edit|update)|(?:change|edit|update) only) (?:the )?([^.;!?]+)/.exec(text)
  if(scope&&steps.some(s=>!['open','tab','browse'].includes(s.op)&&
     !phrase(words(scope[1]),canonicalLabel(s.name))))return true
  const fills=steps.filter(s=>s.op==='fill')
  if(!fills.length)return false
  if(avoidTyping.test(text))return true
  // Check forbidden values as well as field names, including quoted ones.
  for(const clause of raw.split(/[.!?;,]|\b(?:but|then)\b/)){
    const ban=/\b(?:do not|don'?t|never|avoid|skip|instead of|not) (?:use |using |put |add |set |write |type |enter )?(.+)/.exec(clause)
    if(ban&&fills.some(s=>phrase(words(ban[1]),words(s.value))))return true
  }
  return false
}
function qualified(text,steps){
  if(inputReserved(text))return true
  if(deferred.test(text)||clockTime.test(text)||revoked.test(text)||paused.test(text.replace(/\bwait,\s*(?=(?:make that|i meant|change that to) )/,'')))return true
  // A complete explicit action on a setting whose exact label contains
  // a recurrence is distinct from a condition attached to a shorter name.
  const single=steps.length===1?steps[0]:null
  if(single&&['tab','open','browse','toggle','radio'].includes(single.op)){
    const label=canonicalLabel(single.name)
    if(/^(?:open|show|view|go to|bring up|select|choose|turn on|turn off|enable|disable) (?:the )?/.test(text)&&
        words(text).replace(/^(?:open|show|view|go to|bring up|select|choose|turn on|turn off|enable|disable) (?:the )?/,'')===label&&
        (/^(?:next (?:month|week|year|weekend)|tomorrow|tonight)$/.test(label)||
         /\b(?:(?:only )?on|every) (?:monday|tuesday|wednesday|thursday|friday|saturday|sunday)s?$/.test(label)))return false
  }
  return schedule.test(text)||postponed.test(text)
}
export const semanticCheck='Review the meaning of the proposed controls against the request.'
const noIntent='The request does not clearly authorize all proposed changes.'
const wrongValue='The proposed field and value are not bound together in the request.'
const choose='The requested choice or direction does not match the plan.'
const saveReason='Saving is tentative, withdrawn or reserved for the user.'
const canonicalLabel=name=>words(lower(name).replace(fieldSuffix,''))
const retrieve=/^(?:search|filter|query|find)(?: field| box)?$/
function mentions(label,text,op){
  if(phrase(text,label))return label
  // UI labels can include an action word absent from the natural request.
  const short=op==='open'?label.replace(/^(?:open|show|view|go to|expand) (?:the )?/,''):
      op==='toggle'?label.replace(/^(?:show|enable|use|display|allow|mute|hide|freeze) (?:the )?/,''):label
  if(short.length>1&&phrase(text,short))return short
  // A two-word mode can be separated by its object ("fit … width").
  // Both words must appear in order in the same affirmative clause.
  if(op==='radio'&&label.split(' ').length===2){
    const [a,b]=label.split(' '),parts=text.split(' ')
    const x=parts.indexOf(a),y=parts.indexOf(b,x+1)
    if(x!==-1&&y>x&&y-x<=7&&parts.lastIndexOf(a)===x&&parts.lastIndexOf(b)===y){
      const part=parts.slice(x,y+1).join(' ')
      if(!forbid.test(part)&&!/(?:^| )(?:or|and|but|then|instead)(?: |$)/.test(part))return part
    }
  }
}
const ownAction=/^(?:i|we) (?:will|ll|am going to|m going to|are going to|re going to|plan to|intend to|can do)\b/
function excluded(text,target){
  const start=(' '+text+' ').indexOf(' '+target+' ')
  if(start<0)return false
  const before=text.slice(0,start).trim()
  const after=text.slice(start+target.length).trim()
  return forbid.test(before)||ownAction.test(before)||retain.test(after)&&!(before==='play the'&&after==='alone')||/\b(?:leave|keep|preserve|retain)\b/.test(before)&&
      !/^(?:on|off|enabled|disabled|visible|hidden)\b/.test(after)
}
// A mentioned setting or observed state supplies no authority to edit.
// Match a direction in the same clause, allowing a shared verb for two
// objects. Do not propagate an action across a fresh predicate.
const prefix=/^(?:bring up|give me|let me see|all i need added is|display|draw|mark|play|freeze|cut|turn(?:ing)? on|switch(?:ing)? on|enable|check|show|activate|add|include|have|turn(?:ing)? off|switch(?:ing)? off|disable|uncheck|hide|deactivate|mute|silence|drop|get rid of|stop (?:showing|displaying))$/
const affirmative=/^(?:bring up|give me|let me see|all i need added is|display|draw|mark|play|freeze|turn(?:ing)? on|switch(?:ing)? on|enable|check|show|activate|add|include|have)$/
const requestLead=/^(?:(?:just|also|only|please|let s|i d like to|i want to|i need to) )+/
const stateLead=/^(?:set|turn|switch|take|make|make sure|ensure|keep|leave|put|i (?:only |also )?(?:want|need|d like))(?: that)?(?: [\p{L}\p{N} ]+ (?:on|off|enabled|disabled|visible|hidden) and)?(?: the| my)?$/u
// A preposition after a short name can scope an edit, not specify its state.
// Never treat "on weekends" or "off campus" as an unqualified on/off.
const simpleTail=/^(?:(?:for me|for this (?:one|track|session|call|rehearsal|meeting)|please|now|only|instead|too|alone)(?: please)?|and .+|so (?:it|they) (?:can |will )?(?:stays?|remains?) (?:put|visible|hidden|fixed|still|in place))?$/
function direction(text,label){
  const index=(' '+text+' ').indexOf(' '+label+' ')
  if(index<0)return
  const before=text.slice(0,index).trim().replace(requestLead,'').replace(/^hiding\b/,'hide').replace(/^showing\b/,'show')
    .replace(/^i would like\b/,'i d like').replace(/^shut off$/,'turn off')
    .replace(/^tick\b/,'check').replace(/^untick\b/,'uncheck')
  const after=text.slice(index+label.length).trim()
    .replace(/^(?:setting|switch|checkbox|box|toggle) (?=(?:on|off|enabled|disabled|checked|unchecked|for me)$)/,'')
    .replace(/(?:^| )right now$/,' now').replace(/(?:^| )again$/,'').trim()
  const state=after.match(/^(?:(?:set|turned|switched|to|be|is|are|as|stay|back|remain) )*(on|off|enabled|disabled|checked|unchecked|visible|hidden)\b/)?.[1]
  if(state&&!(state==='on'&&/^(?:put|draw|display|show|include|play|mark)\b/.test(before)&&/^on the (?:map|chart|video|screen)$/.test(after))&&
      !simpleTail.test(after.slice(after.indexOf(state)+state.length).trim()))return
  if(state&&stateLead.test(before))return /^(?:enabled|on|checked|visible)$/.test(state)
  if(state&&/^(?:is|are|to|stay|remain|turned|switched|set)\b/.test(after))return
  const verb=before.replace(/(?:^| )(?:the box marked|the checkbox marked|both the|just the|both|only the|just|the|an?|my)$/,'')
  const shared=verb.match(/^(turn(?:ing)? (?:on|off)|switch(?:ing)? (?:on|off)|\w+) (?:both )?(?:the )?(\w+(?: \w+){0,4}) and$/)
  const action=shared&&prefix.test(shared[1])&&!/\b(?:on|off|and|but|not|instead)\b/.test(shared[2])?shared[1]:verb
  if(prefix.test(action)){
    // Do not let "enable the sound meter" authorize "Sound".
    if(after&&!state&&!simpleTail.test(after)&&
       !/^(?:(?:box|option|setting|checkbox|switch|toggle)(?: please)?|in this (?:calendar|app|window|document)|in the margin|by switching .+ (?:off|on)|when (?:i|we) (?:open|start|launch) (?:this|it|the app|the program))$/.test(after))return
    if(state&&affirmative.test(action)!==/^(?:enabled|on|checked|visible)$/.test(state)&&!/^on (?:the|my|this) /.test(after))return
    if(action==='have'&&!text.includes('let s have'))return
    return affirmative.test(action)
  }
}
// Paraphrases must have their own local evidence and polarity before
// the additional model check. Sharing a noun with a different effect
// somewhere in the request is insufficient.
// A comma alone normally ends the command. Carry the leading verb
// through an exhaustive list only when every member is well formed.
function enumeratedPreference(sentences,target){
  for(const sentence of sentences){
    if(forbid.test(sentence)||retain.test(sentence))continue
    const put=sentence.replace(/,?\s+please$/,'').match(/^(?:put|display) (.+?) (?:next to|on|in|above|below) (?:the |my |this )?[\p{L}\p{N} ]+$/u)
    const state=sentence.match(/^i (?:want|need|would like) (.+)$/)
    if(!put&&!state)continue
    const items=(put??state)[1].split(/\s*,\s*(?:and )?|\s+and\s+/).map(words)
    if(items.length<2||items.length>12||!items.every(Boolean))continue
    const entries=items.map(item=>{
      const part=put?[item,item,'shown']:item.match(/^(.+?) (on|off|shown|hidden|enabled|disabled|visible)$/)
      if(!part)return
      const name=part[1].replace(/^the /,'')
      if(/\b(?:show|hide|turn|never|also|instead|keep|with|but|only|except|later|save)\b/.test(name))return
      return {name,on:/^(?:shown|visible|on|enabled)$/.test(part[2])}
    })
    if(entries.some(x=>!x)||new Set(entries.map(x=>x.name)).size!==entries.length)continue
    const match=entries.find(x=>x.name===target)
    if(match)return match.on
  }
}
// Carry a single direction across a complete list of literal names.
// Do not infer omitted members, reorder the plan or combine predicates.
function groupDirection(sentence,steps){
  const switches=steps.filter(s=>s.op==='toggle')
  if(switches.length<2||switches.length!==steps.length)return
  const front=/^(turn on|turn off|switch on|switch off|show|enable|disable|hide|check|uncheck|display) (?:both )?(.+)$/.exec(sentence)
  const back=/^(?:turn|switch|set|make|i want|i need|please make) (?:both )?(.+?) (on|off|enabled|disabled|hidden|visible)$/.exec(sentence)
  if(!front&&!back)return
  const list=front?front[2]:back[1]
  const names=list.split(/\s*,\s*(?:(?:and )?then |and )?|\s+(?:and then|and|then)\s+/).map(v=>words(v).replace(/^the /,''))
  if(names.length!==switches.length||new Set(names).size!==names.length)return
  const targets=switches.map(s=>canonicalLabel(s.name))
  if(/\bthen\b/.test(list)&&names.some((n,i)=>n!==targets[i]||i>0&&/^(?:turn|switch|enable|disable|show|hide|check|uncheck|set|make|mute|keep|leave|stop|undo)\b/.test(n)))return
  if(!names.every(name=>targets.includes(name))||names.some(n=>forbid.test(n)||retain.test(n)||/\b(?:then|but|actually|save|instead)\b/.test(n)))return
  return front?affirmative.test(front[1]):/^(?:on|enabled|visible)$/.test(back[2])
}
function featureState(text,label,target){
  if(target===label){
    if(text==='unmute '+label)return true
    const short=text.replace(/^(?:toggle|i would like) /,'')
    if(short===label+' on'||short===label+' off')return short.endsWith(' on')
  }
  if(target===label&&text===label&&/^(?:sort|display|show|freeze|enable) /.test(label))return true
  if(target===label&&text.startsWith(label+' ')){
    const want=/^(?:is (?:the one|what) i (?:want|need) (?:to be )?(?:turned |switched )?|should be )(on|off|enabled|disabled)$/.exec(text.slice(label.length+1))
    if(want)return /^(?:on|enabled)$/.test(want[1])
  }
  // With an action label, checking "Mute audio" mutes the audio. The
  // same imperative given to a plain "Audio" checkbox switches it off.
  const verb=/^(hide|mute|show|display|enable|freeze) (.+)$/.exec(label)
  if(!verb)return direction(text,target)
  const [,name,feature]=verb
  if(target===label&&!text.startsWith(label))return direction(text,target)
  if(name==='freeze'&&text.startsWith('freeze '))return direction(text,feature)
  const state=direction(text,feature)
  if(state==null)return
  return /^(hide|mute)$/.test(name)?!state:state
}
// Expand only parallel control names that share a noun, such as
// "red and blue guides". Each member needs a distinct partner in the
// proposal, the same clear direction and a second semantic model check.
function coordinated(label,clauses,steps,on){
  const singular=s=>s.split(' ').map(w=>w.length>3?w.replace(/s$/,''):w).join(' ')
  const controls=steps.filter(s=>s.op==='toggle'&&s.on===on).map(s=>singular(canonicalLabel(s.name)))
  if(controls.length<2)return false
  if(clauses.some(x=>forbid.test(x))){
    if(clauses.length!==2||!/^(?:but )?not (?:the )?\w+ \w+$/.test(clauses[1])||forbid.test(clauses[0]))return false
    const omitted=singular(clauses[1].replace(/^(?:but )?not (?:the )?/,''))
    if(controls.includes(omitted)||controls.some(s=>s.split(' ').at(-1)!==omitted.split(' ').at(-1)))return false
  }
  for(const clause of clauses){
    const match=words(clause).match(/^(turn on|turn off|show|mark|enable|display|disable|hide|mute|silence) (?:both )?(?:the )?(.+?) and (?:the )?(.+)$/)
    if(!match||affirmative.test(match[1])!==on)continue
    const [,verb,a,b]=match
    const shared=b.match(/^(\w+) (\w+)$/)
    const front=a.match(/^(\w+) for (\w+)$/)
    const pair=shared&&!a.includes(' ')?[a+' '+shared[2],b]:
      front&&!b.includes(' ')?[front[2]+' '+front[1],b+' '+front[1]]:null
    if(pair&&pair.map(singular).includes(singular(label))&&pair.map(singular).every(s=>controls.includes(s)))return true
  }
  return false
}
function paraphrasedToggle(label,clauses,on,steps){
  if(coordinated(label,clauses,steps,on))return true
  const parts=clauses.flatMap(c=>c.split(/\band\b/)).map(c=>words(c.replace(polite,'')).replace(requestLead,''))
  if(parts.some(c=>forbid.test(c)||retain.test(c)))return false
  const compact=s=>s.replace(/\b(?:the|a|my) /g,'')
  const matches=parts.filter(c=>{
    const part=compact(c)
    // Printed settings often omit prepositions and articles. Match all
    // the remaining words in order, never a single shared noun.
    const content=s=>s.replace(/\b(?:on|at|in|the|an?|my|of|for) /g,'').replace(/\s+/g,' ').trim()
    const verb=part.match(/^(?:turn|switch) (on|off) (.+)$/)
    if(verb&&on===(verb[1]==='on')&&content(label).split(' ').length>=2&&content(label)===content(verb[2]))return true
    if(on&&/^(?:keep|boost|display|show|enable) /.test(label)&&
       (part===label||part.startsWith(label+' while ')))return true
    if(on&&/^(?:word|text|line) wrap(?:ping)?$/.test(label)&&/^wrap (?:long )?(?:lines|text|words)$/.test(part))return true
    if(on&&/^(?:skip|remove|trim) (?:silence|pauses|silent gaps)$/.test(label)&&/^(?:cut out|remove|trim) (?:silence|quiet gaps|silent gaps|pauses)$/.test(part))return true
    return !on&&/ sounds?$/.test(label)&&part.replace(/s$/,'')==='silence '+label.replace(/ sounds?$/,'').replace(/s$/,'')
  })
  return matches.length===1
}
// "Stop hiding them" can refer to a named Hide preference, provided
// the preceding sentence identifies one complete object and nothing else.
function stoppedPreference(sentences,label){
  if(sentences.length!==2||sentences.some(s=>forbid.test(s)||retain.test(s)||/[;,]|\b(?:and|or|but|then)\b/.test(s)))return false
  const stop=/^stop ([a-z]+)ing (?:them|it)$/.exec(sentences[1])
  if(!stop)return false
  const [verb,...object]=label.split(' ')
  if(!object.length||![stop[1],stop[1]+'e'].includes(verb))return false
  const intro=words(sentences[0]).replace(/^(?:i (?:need|want) to see|show|display|deal) (?:the )?/,'')
  if(intro===words(sentences[0]))return false
  const item=intro.replace(/ (?:too|as well|in (?:the|their) original (?:order|sequence))$/,'')
  return object.join(' ')===item
}
// Indirect requests need a complete reading, including all replacements,
// before either model may vote. Never synthesize a label from the screen.
// For abbreviated objects, verify the anchor and all alternatives against
// each fresh scan, including controls that will not be changed.
function indirectPreference(text,steps){
  if(!steps.length||steps.length>2||steps.some(s=>s.op!=='toggle'))return
  const body=text.replace(/[.!]$/,'')
  const labels=steps.map(s=>literalLabel(s.name))
  if(labels.some(l=>!/^[\p{L}\p{N} ]+$/u.test(l))||new Set(labels).size!==steps.length)return
  const matches=(label,on)=>steps.some((s,i)=>labels[i]===label&&s.on===on)
  const exact=(names,part)=>names.filter(n=>phrase(n,part)).length===1
  if(steps.length===1){
    // A manual-start preference describes a recurring behavior. Never
    // interpret "wait for me" by itself, or a delayed action, this way.
    const manual=/^wait for me to (start|play|open) (?:each|every) ([a-z]+) instead of (starting|playing|opening) the next one automatically$/.exec(body)
    if(manual){
      const verb={starting:'start',playing:'play',opening:'open'}[manual[3]]
      if((manual[1]===verb||manual[1]==='start'&&verb==='play')&&matches(verb+' next '+manual[2]+' automatically',false))
        return {guard:text.slice('wait for me to '.length)}
    }
    if(forbid.test(body)||retain.test(body))return
    const snap=/^make (?:each|every) [a-z]+ (snap|align|stick|attach|anchor) to (?:the )?([a-z]+)(?: as i [a-z]+)?$/.exec(body)
    if(snap&&matches(snap[1]+' to '+snap[2],true))return {}
    // Distinguish highlighting an error from automatically correcting it.
    const mark=/^((?:underline|mark|flag|highlight|show) ([a-z]+) (?:errors|mistakes|issues))(?: as usual)?,? but stop (?:fixing|correcting) them automatically$/.exec(body)
    if(mark&&/^auto (?:fix|correct) ([a-z]+)$/.exec(labels[0])?.[1]===mark[2]&&!steps[0].on)return {keepOn:mark[1]}
    return
  }
  if(forbid.test(body)||retain.test(body)||cancellation.test(body)||
     /\b(?:leave|undo|ignore|withdraw|forget|except|neither|save|erase|clear|skip|instead of)\b/.test(body))return
  const counts=/^take (?:both|the two) ([a-z]+) (?:counts|totals) off (?:the )?(?:board|screen|display|chart|panel)(?:\. keep (?:the )?([a-z ]+) (?:running|visible|on))?$/.exec(body)
  if(counts){
    const noun=counts[1],kept=counts[2]
    const sides=labels.map(l=>l.split(' ')[0]).sort().join(' ')
    if(!['away home','left right','lower upper','first second','bottom top','east west','north south'].includes(sides)||
       !labels.every(l=>l.split(' ').length===2&&l.split(' ')[1]===noun+'s')||
       steps.some(s=>s.on)||kept&&phrase(kept,noun+'s'))return
    return {keepOn:kept,verify:names=>names.filter(n=>phrase(n,noun)||phrase(n,noun+'s')).length===2}
  }
  const change=revision(text)
  if(!change||revision(change.tail))return
  const {before,tail}=change
  // Carry only an explicitly reasserted effect through a replacement.
  // A retained object must not be one of the effects in the proposal.
  const request=part=>/^(show|display|add|enable|hide|disable|silence|mute|turn on|turn off) (?:the )?([a-z]+(?: [a-z]+){0,2})$/.exec(part)
  const supports=(verb,name)=>!/\b(?:and|or|both|keep|instead|only|for|on|off|then|hide|mute|enable|disable|show|display)\b/.test(name)&&matches(name,affirmative.test(verb))
  const former=before.split(' and ')
  const prior=request(former[0])
  if(!prior||former.length>2)return
  const [first,rest,...extra]=tail.split(/[.;]\s*/)
  if(extra.length)return
  const preserve=/^keep (?:the )?([a-z]+)(?: (?:playing|visible|on))? and (.+)$/.exec(first)
  if(preserve){
    const kept=preserve[1],updated=preserve[2].replace(/ instead$/,'').split(/ (?:with|and) (?:the )?/)
    const replace=request(updated[0])
    if(!replace||replace[1]!==prior[1]||affirmative.test(replace[1])||kept===replace[2])return
    if(former.length===2&&updated.length===2&&!rest){
      const old=[prior[2],former[1].replace(/^the /,'')]
      if(!old.includes(kept)||old.includes(replace[2])||!old.includes(updated[1])||updated[1]===kept)return
      if(supports(replace[1],replace[2])&&supports(replace[1],updated[1]))return {keepOn:kept}
    }
    // A new modifier can inherit a single noun, e.g. "keep red and
    // hide blue instead" following a request about "red markers".
    const follow=rest&&request(rest.replace(/^also /,''))
    const [original,noun,other]=prior[2].split(' ')
    if(former.length===1&&updated.length===1&&follow&&original===kept&&noun&&!other&&
       !replace[2].includes(' ')&&first.endsWith(' instead')&&!phrase(follow[2],kept)&&
       supports(replace[1],replace[2]+' '+noun)&&supports(follow[1],follow[2])){
      return {guard:text.replace(/\bwait,\s*(?=keep )/,'correction, '),keepOn:prior[2],
        verify:names=>exact(names,kept)&&exact(names,replace[2])}
    }
    return
  }
  const swap=/^use (?:the )?([a-z]+ [a-z]+) in place of (?:the )?([a-z]+ [a-z]+)$/.exec(first)
  const carried=former.length===2&&request(former[1]),again=rest?.startsWith('still ')&&request(rest.slice(6))
  if(swap&&carried&&again&&again[1]===carried[1]&&swap[2]===prior[2]&&swap[1]!==swap[2]&&
     swap[1].split(' ')[1]===swap[2].split(' ')[1]&&affirmative.test(prior[1])&&
     carried[2].endsWith(' '+again[2])&&supports(prior[1],swap[1])&&supports(carried[1],carried[2])&&!labels.includes(swap[2]))
    return {verify:names=>names.includes(swap[2])&&exact(names,again[2])}
}
const noChange=/\bwithout changing (?:anything(?: else)?|something|other settings)\b/g
// A correction must be in the user's prose, never inside data to enter.
// Preserve string offsets while finding the boundary, including em dashes.
const revisionBoundary=/(?:[.!?;,]\s*|[—–]\s*|\s+-\s+|\b(?:but|then) )(?:(?:actually|sorry|correction|instead(?=[,:])|on second thought|wait(?=[,:])|no(?=[,:])|scratch that(?=[.!;,])|i changed my mind(?=[.!;,]))\b[.:!,;]?\s*|(?=(?:make that|make it|change to|i meant?|(?:change|set) (?:that|it) to|instead use)\b)|(?=(?:use|open|go to|select|choose|switch to|view|show) [^;,.!?]+ instead[.!?]?$))/
function revision(raw){
  const masked=raw.replace(quotes,q=>' '.repeat(q.length))
  const match=revisionBoundary.exec(masked)
  if(!match)return
  const before=raw.slice(0,match.index).trim().replace(/(?:[.,;]\s*)?(?:but|then)$/,'').trim()
  const tail=raw.slice(match.index+match[0].trimEnd().length).trim().replace(/[.!?]$/,'').replace(/ instead$/,'').trim()
  // A terse "No, <name>" can replace the object of a single switch command.
  // Preserve that boundary, so the old object is never used as the target.
  const corrected=/\bno,\s*$/.test(match[0])&&/^(?:enable|disable|show|hide|turn on|turn off|switch on|switch off) /.test(before)
  return {before,tail:corrected?'i meant '+tail:tail}
}
const literalValue=s=>s.trim().replace(/^"([^"]*)"$|^'([^']*)'$/u,'$1$2')
// Quoted names preserve punctuation. "C" and "C++" can both be controls.
const literalLabel=s=>lower(s).replace(/\s+/gu,' ').trim()
// Preserve distinguishing suffixes in both directions. Compare only the
// clause naming the active object, not a superseded name in an earlier edit.
function symbolMismatch(text,name){
  const tokens=s=>literalLabel(s).match(/[\p{L}\p{N}_]+[+#]*/gu)??[]
  const requested=tokens(text),label=tokens(name)
  const base=t=>t.replace(/[+#]+$/,'')
  return label.some(t=>requested.some(r=>base(r)===base(t)&&r!==t))
}
function quotedTarget(text,name){
  const labels=text.match(quotes)
  return !labels || labels.length===1 && literalLabel(labels[0].slice(1,-1))===literalLabel(name)
}
function replacementChoice(tail,step){
  if(!quotedTarget(tail,step.name)||symbolMismatch(tail,step.name))return false
  if(step.op==='radio'){
    const value=tail.replace(/^(?:i meant?|make that|change that to|instead use|use|choose|pick|select|switch to) (?:the )?/,'')
    return literalLabel(literalValue(value))===literalLabel(step.name)
  }
  const target=words(tail).replace(/^(?:i meant?|make that|change that to|instead use|use|choose|pick|open|click(?: on)?|select|go to|navigate to|switch to|visit|view|show) (?:the )?/,'')
  return !!target&&canonicalLabel(step.name).replace(/^(?:open|show|view) /,'')===target
}
function priorField(prior){
  const command=/^(?:set|change|fill(?: in)?|make|replace|write) (.+?) (?:to|with|as) .+$/.exec(prior)
  const reverse=/^(?:use|put|type|enter|write) .+? (?:in|into|as|under|for) (.+)$/.exec(prior)
  const leading=/^(?:in|for|under) (.+?),?\s+(?:type|write|enter|put|use) .+$/.exec(prior)
  const field=command?.[1]??reverse?.[1]??leading?.[1]
  return field&&fieldName(field)
}
// Handle one unambiguous revision. A bare replacement may only update
// a single directly assigned field. Never carry a Save through a revision.
function reviewRevision({before,tail},steps){
  // A quoted switch name is a target, never a field payload. In particular,
  // a mask like "data" can itself be the name of a different switch.
  const toggle=steps.length===1&&steps[0].op==='toggle'
  // "No, turn off ..." restates a command, whereas "No, the other
  // switch" inherits its verb. Keep only explicit restatements here.
  if(toggle)tail=tail.replace(/^i meant (?=(?:turn|switch) (?:on|off) |(?:enable|disable|show|hide) )/,'')
  const mask=toggle?q=>' '+q.slice(1,-1)+' ':' data '
  const prior=before.replace(quotes,mask).replace(polite,'').trim()
  const next=tail.replace(quotes,mask).trim()
  if(toggle){
    const antecedent=/^(?:(?:turn|switch|make|set) (?:it|them) (?:to )?)?(?:on|off)$/.test(words(next))
    if(symbolMismatch(antecedent?before:tail,steps[0].name))return noIntent
  }
  if(toggle&&tail.match(quotes)){
    const exact=/^(?:show|hide|enable|disable|turn on|turn off|switch on|switch off|i meant?|make that|turn|switch|set) (?:the )?(?:"([^"]+)"|'([^']+)')(?: (?:on|off))?$/.exec(tail)
    if(!exact||!quotedTarget(tail,steps[0].name))return noIntent
  }
  if(steps.length===1&&steps[0].op==='toggle'&&/^i was going to /.test(prior)&&
     /^keep (?:those|that|them) and /.test(next)&&!forbid.test(prior)&&!forbid.test(next)&&
     !cancellation.test(prior)&&!cancellation.test(next)){
    const label=canonicalLabel(steps[0].name)
    const request=words(next).replace(/^keep (?:those|that|them) and /,'')
    if(!phrase(words(prior),label)&&featureState(request,label,label)===steps[0].on)return semanticCheck
  }
  if(!prior||!next||revision(tail)||forbid.test(prior)||forbid.test(next)||retain.test(next)||
     cancellation.test(prior)||cancellation.test(next)||/\bsave\b/.test(prior)||
     /\b(?:neither|except|just the|leave|keep|skip|undo|ignore|wait|clear|erase|withdraw|forget)\b/.test(next))return noIntent
  if(steps.length===1){
    const [step]=steps,label=canonicalLabel(step.name)
    // Correcting the name of a past choice is still a description.
    // A bare replacement can inherit only a real selection request.
    if(step.op==='radio'&&!/^(?:pick|choose|select|use|switch to) /.test(next)){
      if(!/^(?:(?:pick|choose|select|use|switch to|go with|i (?:prefer|would like|want|need)) .+|(?:set|change|switch) .+ to .+)$/.test(prior)||
         /[;!?]|\.(?!\d)|\b(?:and|then|but|usually|normally|previously|already|currently|used to|formerly|last time|yesterday)\b/.test(prior))return noIntent
    }
    if(['open','tab','browse','radio'].includes(step.op))
      return replacementChoice(tail,step)?undefined:noIntent
    if(step.op==='toggle'){
      // The pronoun must have exactly one possible antecedent.
      const previous=words(prior),current=words(next)
      if(/\b(?:and|or|both)\b|[;,]/.test(prior))return noIntent
      if(featureState(previous,label,label)!=null){
        const pronoun=/^(?:(turn|switch|make|set) (?:it|them) (?:to )?)?(on|off)$/.exec(current)
        if(pronoun&&!quotedTarget(before,step.name))return noIntent
        const target=pronoun?(pronoun[1]??'turn')+' '+label+' '+pronoun[2]:current
        if(featureState(target,label,label)===step.on)return
      }
      const action=/^(show|hide|enable|disable|turn on|turn off|switch on|switch off) (.+)$/.exec(previous)
      // A restated command replaces the old switch only if the new target
      // and polarity are explicit. Never infer a direction from the old one.
      const replacement=/^(show|hide|enable|disable|turn on|turn off|switch on|switch off) (?:the )?(.+)$/.exec(current)
      const restated=/^(?:turn|switch|set) (?:the )?(.+) (on|off)$/.exec(current)
      if(action&&restated&&restated[1]===label&&featureState(current,label,label)===step.on)return
      if(action&&replacement&&replacement[2]===label&&
         !/\b(?:and|or|then|both|except)\b/.test(current)&&
         featureState(current,label,label)===step.on)return
      if(action&&/^(?:i meant?|make that) /.test(next)){
        const [replacement,extra,...rest]=next.split(/[.;!?]\s*/)
        if(words(replacement).replace(/^(?:i meant?|make that) (?:the )?/,'').replace(/ instead$/,'')===label&&
           !rest.length&&(!extra||words(extra)==='just '+label)&&featureState(action[1]+' '+label,label,label)===step.on)return
      }
      return noIntent
    }
  }
  if(!steps.every(s=>['fill','save'].includes(s.op)))return noIntent
  const fills=steps.filter(s=>s.op==='fill')
  if(!fills.length)return noIntent
  if(steps.length!==fills.length&&!requestedSave(tail,steps))return saveReason
  const assignment=tail.replace(/(?:,? (?:and |then )?)save(?: (?:it|the changes))?$/,'').trim()
  const explicit=/^(?:please )?(?:set|change|fill|enter|type|put)\b/.test(assignment)&&
    !/^(?:set|change) (?:(?:it|that) )?to\b/.test(assignment)
  if(fills.length===1){
    const [s]=fills,name=canonicalLabel(s.name)
    if(explicit)return boundFill(assignment,name,s.value)?semanticCheck:wrongValue
    const retarget=/^(.+?) goes (?:in|into|under) (?:the )?(.+?) only$/.exec(assignment)
    if(retarget)return name===fieldName(retarget[2])&&lower(s.value)===literalValue(retarget[1])?semanticCheck:wrongValue
    if(/^(?:it|the .+?) (?:starts|ends) /.test(assignment)){
      if(!/^(?:start|end) date$/.test(name))return wrongValue
      return exactPair(assignment,name,lower(s.value))?semanticCheck:wrongValue
    }
    if(priorField(prior)!==name||/\b(?:and|then|but)\b|[;!?]/.test(prior)||
       !fieldScope(before,name))return noIntent
    const replacement=assignment.replace(/^(?:i meant?|make that|make it|change to|instead use|use|(?:change|set) (?:it|that) to) /,'')
    return literalValue(replacement)===lower(s.value)?semanticCheck:wrongValue
  }
  // Correct a single named item in a list. A short noun such as "code"
  // must uniquely refer to one of the previously assigned full labels.
  const pair=/^set ([\w -]+?) to ([\w-]+) and ([\w -]+?) to ([\w-]+)$/.exec(before)
  const last=/^make that ([\w-]+)$/.exec(assignment)
  if(pair&&last&&steps.length===2&&fills.length===2&&
     !/\b(?:then|but|and|to)\b/.test(pair[1]+' '+pair[3])&&fieldName(pair[1])!==fieldName(pair[3])){
    const matches=(field,value)=>fills.some(s=>canonicalLabel(s.name)===fieldName(field)&&lower(s.value)===value)
    return matches(pair[1],pair[2])&&matches(pair[3],last[1])?undefined:wrongValue
  }
  const changed=/^(?:(?:set|change) )?(?:the )?(.+?) (?:is|to) (.+)$/.exec(assignment)
  if(!changed)return noIntent
  const field=fieldName(changed[1])
  const targets=fills.filter(s=>phrase(canonicalLabel(s.name),field))
  if(targets.length!==1||literalValue(changed[2])!==lower(targets[0].value))return wrongValue
  for(const s of fills){
    const name=canonicalLabel(s.name)
    if(!phrase(words(prior),name)||!fieldScope(before,name)||s!==targets[0]&&!boundFill(before,name,s.value))return wrongValue
  }
  return semanticCheck
}
function exactPair(goal,name,value){
  // A shared literal is valid for both complete field names. Require two
  // distinct names and the whole value, with no other clause or correction.
  const both=/^(?:please )?(?:set|change|fill) both (?:the )?([^,;.!?]+?) and (?:the )?([^,;.!?]+?) (?:to|with) ([^,;.!?]+)[.!]?$/.exec(goal)
  if(both&&!forbid.test(goal)&&words(both[1])!==words(both[2]))
    return [words(both[1]),words(both[2])].includes(name)&&both[3].trim().replace(/^["']|["']$/g,'')===value
  // An explicit name assignment wins over a value mentioned as history.
  const noun=name.replace(/ name$/,'')
  if(noun!==name&&!forbid.test(goal)){
    const assignment=goal.match(/^(?:please )?(?:save|name|call|rename) (?:the |my |this )?([^,;.!?]+?) as ([^,;.!?]+)(?:[,;.!?]|$)/)
    if(assignment&&[name,noun].includes(words(assignment[1])))return assignment[2].trim().replace(/^["']|["']$/g,'')===value
    const reference=goal.match(/^(?:the |my )?([^,;.!?]+?) is ([^,;.!?]+)[.;]\s*(?:please )?(?:put|pop|enter|type|fill) (?:that|it) (?:in|into|under) (?:the )?([^,;.!?]+)[.!?]?$/)
    if(reference&&words(reference[1])===noun&&words(reference[3])===name)return reference[2].trim().replace(/^["']|["']$/g,'')===value
  }
  const person=goal.match(/\b(?:enter|use|put)\s+([\p{L}.'-]+)\s+([\p{L}.'-]+)\s+as (?:the )?(?:first|given) and (?:last|family) names?\b/u)
  if(person&&forbid.test(goal.slice(0,person.index)))return false
  if(person&&/^(?:first|given|last|family) name$/.test(name))return person[/^(?:first|given)/.test(name)?1:2]===value
  if(/^(?:start|end) date$/.test(name)){
    const event=name==='start date'?/\b(?:starts (?:on )?|start on )([^,;]+?)(?= and |[.!?,;]|$)/g:/\b(?:ends (?:on )?|end on )([^,;]+?)(?= and |[.!?,;]|$)/g
    const clause=Array.from(goal.matchAll(event)).at(-1)
    if(clause)return !forbid.test(goal.slice(0,clause.index))&&clause[1].trim()===value
  }
  const list=goal.match(/\b(?:set|change|fill)\s+(?:the )?(.+?) and (?:the )?(.+?) (?:to|as|with) (.+?) and (.+?),?\s+respectively\b/)
  if(list&&forbid.test(goal.slice(0,list.index)))return false
  if(list)return [1,2].some(i=>words(list[i])===name&&list[i+2].trim()===value)
  const trip=goal.match(/\bfrom (.+?) to ([^,.!?;]+?)(?: via ([^,.!?;]+?))?(?:[,.;!?]|$)/)
  if(trip){
    if(forbid.test(goal.slice(0,trip.index)))return false
    if(trip[3]&&/^(?:via|stopover|waypoint|intermediate stop)$/.test(name))return trip[3]===value
    if(/^(?:departure|starting|origin|pickup|from)(?: stop| station| city| point)?$/.test(name))return trip[1]===value
    if(/^(?:arrival|destination|end|drop off|to)(?: stop| station| city| point)?$/.test(name))return trip[2]===value
  }
}
// Treat numbers as complete tokens before sentence punctuation can split
// them. Other fields and the same value elsewhere cannot supply a sign.
function numberFragment(goal,i,literal){
  if(!/^[+\-−]?(?:\d+(?:[.,]\d+)*|[.,]\d+)$/.test(literal))return false
  return /[+\-−]$|\d[.,:]$/.test(goal.slice(0,i))||/^[.,:]\d/.test(goal.slice(i+literal.length))
}
function competingField(goal,name){
  // Before accepting a semantic alias, reject a conflicting qualified
  // field. "Work email" and "personal email" share a noun only.
  const parts=name.split(' '),last=parts.at(-1)
  const context=goal.replace(quotes,' ')
  const modifiers=[['billing','shipping','home','work','personal','business','office','company','other','primary','secondary','alternate','backup','emergency'],
    ['first','last','given','middle','family'],['start','end','arrival','departure','pickup','delivery','return','origin','destination']]
  return modifiers.some(group=>group.some(m=>parts.includes(m))&&
    group.some(m=>!parts.includes(m)&&phrase(words(context),m+' '+last)))
}
function fieldScope(goal,name){
  // Keep offsets stable inside quoted data while looking for an explicit
  // edit, a retraction or a later replacement of this same field.
  const masked=goal.replace(quotes,q=>'\u0000'.repeat(q.length))
  if(/\b(?:leave|keep) (?:it|them|both|that|those) (?:alone|empty|blank|unchanged|as is|untouched)\b/.test(masked))return false
  const separator=/(?:[;!?]|\.(?=\s|$)|,(?!\d)|\b(?:and|then|but)\b)\s*/g
  let offset=0,seen=false,from=0
  for(const end of [...masked.matchAll(separator),{index:masked.length,0:''}]){
    const clause=words(masked.slice(offset,end.index))
    if(phrase(clause,name)){
      if(excluded(clause,name)||/\b(?:clear|erase|empty|discard|skip|ignore)\b/.test(clause)||/\b(?:leave|keep)\b/.test(clause)&&
        /\b(?:unchanged|blank|empty|alone|as is|untouched)\b/.test(clause))return false
      if(seen&&(['to','as','with','reads','is'].some(t=>phrase(clause,name+' '+t))||
        /\b(?:set|type|enter|put|make|change|replace|rename|use)\b/.test(clause)))from=offset
      seen=true
    }
    offset=end.index+end[0].length
  }
  return goal.slice(from)
}
// Examine complete assignment spans, before reducing punctuation to words.
// A value's own words are not evidence for its field. A shared noun cannot
// transfer a literal to another qualified field, even if the correct field is
// missing from the current pane.
const fieldName=s=>words(s).replace(/^(?:(?:the|my|this|your|new) )+/,'').replace(/ (?:box|field|input)$/,'')
function relatedField(field,name,request){
  field=fieldName(field)
  if(field===name||field.replace(/ s /g,' ')===name)return true
  if(/^(?:first|last|given|family)$/.test(field)&&name===field+' name'&&/\b(?:first|last|given|family) name\b/.test(request))return true
  if(field==='title'&&name==='event title'&&/\b(?:event|starts|ends)\b/.test(request))return true
  const role=/^(.+?) of (?:the |my |this )?(.+)$/.exec(field)
  return !!role&&name===role[2]+' '+role[1]
}
// Keep conjunctions inside a value unless a new action starts, or both
// sides have a binding ("A in X and B in Y", "X to A and Y to B").
function assignmentParts(masked){
  const nextAction=/^(?:(?:please|also|just) )?(?:set|change|type|enter|put|use|save|add|turn|switch|leave|keep|do|don't|enable|disable|open|click|select|choose|write|fill|make|replace|rename|then|stop|wait|check|uncheck|press|show|hide|include|exclude)\b/
  const binding=/ (?:to|as|with|for|in|into|under|is|reads|should (?:read|say|be)) /
  const parts=[]
  // Consume the whole connector before a new command. Preserve the "and"
  // in text like "now and then" and leave quoted payloads masked.
  const clauses=masked.replace(/\band\s+then\b/g,(s,i)=>{
    const rest=masked.slice(i+s.length).trimStart()
    return nextAction.test(rest)&&binding.test(rest)?'then':s
  })
  for(const sentence of clauses.split(/(?:[;!?]|\.(?=\s|$)|(?:,\s+)?\b(?:then|but)\b)\s*/g)){
    let start=0
    for(const sep of sentence.matchAll(/,\s+|\s+and\s+/g)){
      const left=sentence.slice(start,sep.index)
      const right=sentence.slice(sep.index+sep[0].length)
      if(!nextAction.test(right)&&
         !(/[\u0000\u0001]$/.test(left)&&/^[\p{L} -]+ [\u0000\u0001]$/u.test(right))&&
         !(binding.test(left)&&binding.test(right.replace(/ for me$/,'')))&&
         !/^(?:and |not |including |please$|only$|nothing more|replacing )/.test(right))continue
      parts.push(left)
      // The conjunction after a serial comma belongs to the separator,
      // not the field name in the final assignment.
      start=sep.index+sep[0].length
      if(sep[0].startsWith(',')&&binding.test(right))start+=/^and\s+/.exec(right)?.[0].length??0
    }
    parts.push(sentence.slice(start))
  }
  return parts
}
function assignmentConflict(goal,name,literal){
  const marker='\u0000',other='\u0001'
  // Mask complete quoted strings first. Do not join pieces of a partial
  // number, an identifier, or the suffix of a multi-word value.
  const masked=goal.replace(quotes,q=>q.slice(1,-1)===literal?marker:other)
  const parts=assignmentParts(masked)
  let conflict=false
  for(const [i,part] of parts.entries()){
    const clause=part.trim().replace(polite,'').replace(/^(?:please|just|also) /,'')
      .replace(/^(?:i'm|i am) ready for you to (?=(?:enter|put|type|write) )/,'')
      .replace(/^i(?: would|'d) like you to /,'')
      .replace(/^fill out /,'fill ')
    let field,value
    const forward=/^(?:(?:set|change|enter|fill(?: in)?|make|replace|type|write|save|rename)(?: the)? )?(.+?) (?:to|as|with|should be|should read|should say|is called|is|reads) (.+)$/.exec(clause)
    // In "fill in <field> with <value>", "in" is part of the verb.
    // Never choose the direction based on the length of a proposal.
    const forwardFill=/^fill in [^\u0000\u0001]+? (?:with|to|as) /.test(clause)
    // Match the final destination, not a preposition inside the value.
    const destination=clause.replace(/ (?:for me|for this (?:copy|one)|exactly as (?:written|shown)|verbatim|as an example)$/,'')
    const reverse=!forwardFill&&(/^add (.+) to (.+)$/.exec(destination)||
      /^(?:(?:put|type|enter|use|add|write|fill in) )?(.+) (?:in|into|as|for|under) (.+)$/.exec(destination))
    const context=i>0&&/^(?:for|in|under) (.+)$/.exec(parts[i-1].trim().replace(polite,''))
    const command=/^(?:put|type|enter|use|write|add) (.+)$/.exec(clause)
    const leading=/^(?:for|in|under) (.+?) (?:type|write|enter|put|use) (.+)$/.exec(clause)
    const keyed=/^(?:enter|type|write|fill(?: in)?|set) ([^:]+):\s+(.+)$/.exec(clause)
    const make=/^make (?:the )?(.+)$/.exec(clause)
    if(keyed){
      field=keyed[1]
      value=keyed[2]
    }else if(make&&!forward){
      if(!make[1].startsWith(name+' ')){
        if(phrase(words(make[1]),name))return true
        continue
      }
      field=name
      value=make[1].slice(name.length+1)
    }else if(forward&&fieldName('fill '+forward[1])===name&&clause.startsWith('fill '+forward[1]+' ')){
      field=name
      value=forward[2]
    }else if(leading){
      field=leading[1]
      value=leading[2]
    }else if(command&&context&&(!reverse||phrase(fieldName(context[1]),name))){
      field=context[1]
      value=command[1].replace(/ (?:in place of .+|without (?:the )?(?:quotes|quotation marks)|please|only|now)$/,'')
    }else if(reverse&&/^(?:put|type|enter|use|add|write|fill in) /.test(clause)){
      value=reverse[1]
      field=reverse[2].replace(/ (?:only|please|now)$/,'')
      // The payload is not itself a destination ("type A as B").
      if(fieldName(value)===name&&fieldName(field)!==name)return true
    }else if(forward&&(!reverse||/^(?:set|change|fill|make|replace|type|write|enter|save) /.test(clause)||phrase(words(forward[1]),name))){
      field=forward[1]
      value=forward[2].replace(/ (?:please|only|now|this time|instead|for me)$/,'')
    }else if(reverse){
      value=reverse[1]
      field=reverse[2]
    }else continue
    // A literal appearing elsewhere (including in another field's quotes)
    // cannot replace the complete payload assigned to this field.
    if(fieldName(field)===name&&value!==marker&&value!==literal&&
       (/^(?:set|change|enter|fill|put|type|write|replace|rename|use|make|add) /.test(clause)||
        leading||context||i>0&&/ (?:to|with|as) /.test(clause)))return true
    if(!value.includes(marker)&&!value.includes(literal))continue
    if(value===marker||value===literal){
      if(relatedField(field,name,goal)||fieldName(field)==='photo caption'&&name==='caption')return false
    }
    if(phrase(words(field),name)||name.split(' ').some(w=>phrase(words(field),w)))conflict=true
  }
  return conflict
}
function boundFill(goal,name,value){
  // Keep multi-word and punctuated literals together across clause boundaries.
  // A separator cannot be injected by a value or a UI label.
  const marker=' \u0000 '
  const literal=lower(value)
  if(!literal||!name)return false
  const prose=goal.replace(quotes,' data ')
  if(/\b(?:this|that|it) (?:is|was) (?:just |only )?(?:an example|a suggestion|a test|hypothetical)\b/.test(prose))return false
  // A separate description of another control isn't a second command.
  const first=prose.replace(polite,'').split(/[;!?]|\.(?=\s|$)/,1)[0]
  const list=/^enter .+? (for|in|under|as) .+? and .+? \1 .+/.test(first)
  if(!list&&/^(?:(?:set|change|replace|enter|put|type|write|add|use) |fill .+? (?:with|as|to) )/.test(first)&&
     !/\b(?:enter|fill|type|use) (?:those|these|both|them)\b/.test(prose)&&
     prose.split(/[;!?]|\.(?=\s|$)/).slice(1).some(c=>{
       const description=/^(?:the )?(.+?) (?:is|reads|has|says|should stay|should remain) /.exec(c.trim())
       return description&&fieldName(description[1])===name
     }))return false
  // A statement of the old value must not borrow a command from an unrelated clause.
  if(!/^(?:please )?(?:set|change|enter|fill|type|put|use)\b/.test(goal)&&goal.split(/[.;!?]/).some(c=>{
    const stated=/^(?:the |my )?(.+?) (?:is|was|reads|currently says) (.+)$/.exec(c.trim())
    return stated&&fieldName(stated[1])===name&&literalValue(stated[2])===literal
  }))return false
  const phrases=Array.from(goal.matchAll(quotes),m=>m[0].slice(1,-1))
  if(phrases.some(p=>p.length>literal.length&&p.includes(literal))&&!phrases.includes(literal))return false
  const scoped=fieldScope(goal,name)
  if(scoped===false)return false
  const changed=/^(?:the |my )?(.+?) changed from [^;,.!?]+? to (.+?)[.;]\s*(?:please )?(?:enter|use|type|put) (?:the )?new (.+?)[.!?]?$/.exec(goal)
  if(changed)return [changed[1],changed[3]].every(s=>fieldName(s)===name)&&literalValue(changed[2])===literal?semanticCheck:false
  goal=scoped.replace(/^i(?: would|'d) like you to (?=(?:put|type|enter|write|fill|set) )/,'')
    .replace(/^(?:please )?fill out /,'fill in ')
    .replace(/^((?:for|in|under) [\p{L}\p{N} -]{1,96},) please (?=(?:enter|put|write|type|use) )/u,'$1 ')
  if(!goal.includes(literal))return false
  const paired=exactPair(goal,name,literal)
  if(paired!==undefined)return paired
  // A named source can supply a value indirectly. Require independent
  // review and never take the value from the superseded source.
  const source=/^the ([\w -]+) says ([\w-]+), the old [\w -]+ says ([\w-]+)\. enter the ([\w-]+) ([\w-]+)\.?$/.exec(goal)
  if(source){
    const [,origin,active,old,ref,role]=source
    if(active!==literal||active===old||origin.split(' ').at(-1)!==ref||name.split(' ').at(-1)!==role)return false
    // A common suffix alone cannot bind "card name" to "artist name".
    if(/^(?:name|title|code|label|id|number|date|time|value|description|type|text)$/.test(role)&&
       !phrase(name,ref+' '+role))return false
    return semanticCheck
  }
  if(assignmentConflict(goal,name,literal))return false
  if(!phrase(words(goal),name)&&competingField(goal,name)&&
    !name.split(' ').some(m=>phrase(words(goal),'as my '+m)||phrase(words(goal),'as the '+m)))return false
  // Preserve quoted punctuation. A single field name may be given before
  // a comma and a naming command may put its noun after the verb.
  const noun=name.replace(/ name$/,'')
  const request=words(goal).replace(/\bwithout (?:the )?(?:quotes|quotation marks)\b/g,'')
  const entered=words(literal)
  if(!forbid.test(request)&&entered){
    const entry=goal.replace(quotes,t=>t.slice(1,-1)===literal?' \u0000 ':' \u0001 ')
    if(name.endsWith(' name')){
      const named=entry.replace(polite,'').match(/(?:^|[.,;]\s*|\b(?:then|and)\s+)(?:call|name|rename)\s+(?:(?:the|my|this|that|a|new)\s+)*([^,.;!?]+?)(?=[,.;!?]|$| (?:then|and|with|using|for|including)\b)/)
      if(named&&phrase(words(named[1]),noun)){
        return named[1].includes('\u0000')?words(named[1])===noun:words(named[1])===noun+' '+entered
      }
    }
    if(['enter','use','put','type','write'].some(v=>phrase(request,name+' '+v+' '+entered)||phrase(request,name+' field '+v+' '+entered))){
      const tail=request.split(' '+entered).at(-1)?.trim()
      if(!tail||/^(?:and|then|please|as|without|in|for|only|instead|with|before)\b/.test(tail))return true
    }
  }
  const word=/[\p{L}\p{N}_]/u
  let marked='',start=0
  for(let i=goal.indexOf(literal);i>=0;i=goal.indexOf(literal,i+literal.length)){
    if(numberFragment(goal,i,literal))continue
    if(word.test(literal[0])&&word.test(goal[i-1]??''))continue
    if(word.test(literal.at(-1))&&word.test(goal[i+literal.length]??''))continue
    marked+=goal.slice(start,i)+marker
    start=i+literal.length
  }
  marked+=goal.slice(start)
  const segments=marked.split(/\s*(?:[,;.!?]|\b(?:then|and|but|rather than|instead of)\b)\s*/u)
  for(const segment of segments){
    const parts=segment.split('\u0000')
    if(parts.length!==2)continue
    const [left,right]=parts.map(words)
    // Old field values and descriptions of a prior change aren't assignments.
    if(forbid.test(left)||retain.test(right)||ownAction.test(left)||
       /\b(?:changed from|changed to|was|were|formerly|used to|previously|originally|used to be|old value|initially|currently)\b/.test(left))continue
    if(/^(?:was|were|used to be|is the (?:old|previous|original)|had been|was previously|is what i used to)\b/.test(right))continue
    const assignment=left.match(/^(?:please )?(?:set|change|enter|fill(?: in)?|replace|make) (?:the |my )?(.+?) (?:to|as|with|be|is)$/)
    if(assignment&&phrase(assignment[1],name)&&assignment[1]!==name&&
       !['field','box','input'].some(s=>assignment[1]===name+' '+s))return false
    if(phrase(left,name)&&right&&/\b(?:to|read|reads|be|enter|set|type|use|as|with|is)$/.test(left)&&
       !/^(?:please|only|exactly|in |for |on |as |without |including |and |then |instead|now|this time$)/.test(right))continue
    if(phrase(left,name)||phrase(right,name))return true
    if(retrieve.test(name)&&/\b(?:search|look up|find|filter)\b/.test(left))return true
    // A value explicitly assigned to someone else's field must not reach
    // the semantic fallback just because the goal mentions both fields.
    if(/\b(?:to|set|enter|as|use|put|type|into|for|read|reads|be|is|with)$/.test(left)&&
       !name.split(' ').some(t=>t.length>=4&&phrase(left+' '+right,t)))return false
  }
  // A role may be implicit ("event title" vs "title"). Keep clear
  // counterexamples out, then request an independent semantic check.
  const keys=name.split(' ')
  const role=keys.every(t=>phrase(request,t)||phrase(request,t+'s'))||
    /^(?:first|last|given|family) name$/.test(name)&&phrase(request,keys[0])&&phrase(request,'name')||
    name==='event title'&&phrase(request,'title')&&/\b(?:starts|ends)\b/.test(request)
  if(!phrase(request,name)&&!forbid.test(request)&&role&&
    !/\b(?:other|next|another) field\b/.test(request))return semanticCheck
  return false
}
// Remove data before extracting commands, including for the model's short
// context hints. Preserve a quoted whole control name only when it isn't
// also a proposed payload.
function fieldProse(prose,steps){
  if(!steps.length||!steps.every(s=>s.op==='fill'))return prose
  const end=/^(.*[.!?;])\s+([^.!?;]+)[.!?;]?$/.exec(prose)
  if(!end)return prose
  const [,head,tail]=end
  if(!/^(?:(?:please|could you|can you|would you) )*(?:type|enter|put|set|fill|write|change|replace) /.test(head))return prose
  const words=s=>s.normalize('NFKC').toLowerCase().replace(/[^\p{L}\p{N}]+/gu,' ').trim().split(' ')
  const labels=steps.flatMap(s=>words(s.name))
  const overlaps=text=>words(text).some(w=>labels.includes(w))
  // "Don't change X or enable Y" prohibits both. It is not a choice
  // between candidate values. Leave the underlying instructions intact.
  const ban=/^(?:please )?(?:do not|don't|never) ((?:change|enable|disable|overwrite|edit|alter|touch) [\p{L} -]{1,50}) or ((?:use|add|enable|disable|publish|submit|send|save|open) [\p{L} -]{1,50})$/u.exec(tail)
  const broad=/\b(?:it|this|that|them|these|those|all|anything|everything|either|both|anywhere|form|fields?|edits?|changes?|values?|typing|input|text|data|page|keyboard|mouse|entry|other|controls?|keys?|content|information|boxes|box|settings|preferences|screen|tools?|and|but|then|except)\b/
  if(ban&&!overlaps(tail)&&!ban.slice(1).some(part=>broad.test(part.slice(part.indexOf(' ')+1))))
    return head+' '+tail.replace(' or ','; ')
  return prose
}

export function instructionText(goal,steps){
 const values=steps.filter(s=>s.op==='fill').map(s=>lower(s.value))
 const controls=steps.filter(s=>!['fill','save'].includes(s.op)).map(s=>lower(s.name))
 let text=lower(goal).replace(quotes,q=>{
   const value=q.slice(1,-1)
   return controls.includes(value)&&!values.includes(value)?' '+value+' ':' \u0000 '
 })
 for(const value of values){
   if(value.length<3||!/\s/.test(value))continue
   text=text.split(value).join(' \u0000 ')
 }
 return text.replace(/\s+/g,' ').trim()
}
// Keep the verifier and its short model hints on the same clause boundaries.
// "Hide X and Y" shares a verb. "Hide X and set Y to on" does not.
const clauseBoundary=/[,.!?;]|\b(?:but|then)\b|(?=\b(?:rather than|instead of)\b)|\band\s+(?=(?:keep|preserve|leave|avoid|never|turn|switch|enable|disable|set|make|show|hide|add|include|drop|mute|silence|give me|bring up|let me see|mark|display|play|draw|leaving|hiding|showing|do not|don'?t|skip|uncheck|check|save)\b)/
const negativeChain=/\b(?:do not|don't|dont|never|avoid|skip|without|not to|shouldn't|mustn't)\b[^,.;!?]*?\band\b/
export function instructionClauses(prose){
  return prose.split(clauseBoundary).map(x=>x.trim().replace(polite,'')).filter(Boolean)
}
// UI labels can veto an abbreviated or mismatched proposal. They can never
// supply an instruction. An exact conflicting field or choice must win over
// a guessed semantic match, even if the local model would approve the guess.
export function competingTarget(goal,steps,rows){
  const indirect=indirectPreference(lower(goal).replace(polite,'').trim(),steps)
  if(indirect?.verify||indirect?.keepOn){
    const toggles=rows.filter(row=>row.type==='CheckBox')
    if(toggles.some(row=>row.cut||!row.name))return true
    const retained=toggles.filter(row=>literalLabel(row.name)===indirect.keepOn)
    if(indirect.keepOn&&(retained.length!==1||retained[0].toggle!=='On'))return true
    if(indirect.verify&&!indirect.verify(toggles.map(row=>literalLabel(row.name))))return true
  }
  const text=words(instructionText(goal,steps))
  const covered=name=>name.split(' ').every(word=>phrase(text,word))
  const types={toggle:'CheckBox',fill:'Edit',radio:'RadioButton',tab:'TabItem'}
  for(const step of steps){
    const type=types[step.op]
    if(!type)continue
    const label=canonicalLabel(step.name)
    const named=phrase(text,label)
    for(const row of rows){
      if(row.type!==type||!row.name||row.cut)continue
      const peer=canonicalLabel(row.name)
      if(!peer||peer===label)continue
      const better=!named&&['radio','fill','tab'].includes(step.op)&&!covered(label)&&
        peer.includes(' ')&&covered(peer)&&peer.split(' ').some(part=>part.length>=3&&phrase(label,part))
      if(!better&&!phrase(text,peer))continue
      if(steps.some(s=>s.op===step.op&&canonicalLabel(s.name)===peer))continue
      if(phrase(peer,label)||!named&&(step.op!=='toggle'||mentions(label,text,'toggle')===peer))return true
    }
  }
  return false
}
// Masking a proposed multiword value must not hide an instruction, condition
// or correction. Quoted literals are deliberate data, even across punctuation.
function hidesInstruction(raw,steps){
  const unquoted=raw.replace(quotes,' \u0000 ')
  return steps.some(s=>{
    if(s.op!=='fill')return false
    const value=lower(s.value)
    if(!/\s/.test(value)||!unquoted.includes(value))return false
    return conditional.test(value)||cancellation.test(value)||uncertain.test(value)||qualified(value,steps)||
      /\b(?:then|afterwards|and (?:please |also |now )?(?:open|press|click|set|switch|turn|show|hide|enable|disable|save|go to|fill|type|enter|submit|send)|but (?:please|don't|do not|not))\b/.test(value)
  })
}
function requestedSave(text,steps){
 // A separate permission cannot reassign an action the user kept.
 if(/\b(?:i|we)(?:'ll| will| am going to|'m going to| are going to|'re going to| plan to| intend to| can| might| should| want to)\b[^.!?;]*\bsave\b/.test(text))return false
 // Only normalize an imperative button press, never a mention or a
 // first-person promise to save. Retain all other consent checks.
 text=text.replace(/(^|[.!;,]|\b(?:and|then|please)\b)\s*(?:hit|click|press) (?:the )?save(?: button)?(?: for me)?(?=[.!;,]?$)/,'$1 save')
 const count=text.match(/\bsave\b/g)?.length
 if(count!==1||/\b(?:cancel|scratch|withdraw|ignore|defer|skip|avoid|hold|manual|manually|later|myself|on my own)\b/.test(text))return false
 // A question about a Save button and a user intending to click it are
 // not affirmative instructions. The separate allow entry is still required.
 if(!/(?:^|[.!;,]|\b(?:and|then|please)\b)\s*(?:then\s+)?(?:please\s+)?save\b/.test(text))return false
 if(/\b(?:unsaved|unsubmitted|can wait|hold off|hold on|wait|review (?:it|them|this|first)|ask me|check with me|let me|before (?:you )?saving|approval|permission|confirmation|pending)\b/.test(text))return false
 // Read the object of the imperative and reject commentary or conditions.
 // "Save is available" and "Save only after approval" are not commands.
 const tail=text.split(/\bsave\b/)[1].split(/[,.!?;]/,1)[0].trim()
 const named=steps.some(s=>{
   if(s.op!=='fill')return false
   const name=canonicalLabel(s.name)
   const object=words(tail).replace(/^(?:my |the |this )?(?:new )?/,'')
   return name.endsWith(' name')&&(object===name.slice(0,-5)||object===name+' as '+words(s.value))
 })
 if(tail&&!named&&!/^(?:(?:it|that|them|this|(?:that |this |the |my |these |your |all )?(?:changes?|settings?|edits?|form|document|file|profile|preferences|entry))\s*)?(?:(?:for me|please|now|too|as well|once|afterwards|when done)\s*)?$/.test(tail))return false
 return !forbid.test(text.replace(/\binstead of [^.,;]+?(?= and (?:then )?save\b)/g,''))
}
// Destination corrections apply equally to steps with or without a
// heading/readout. A replacement is useful only if it names a single target.
function navigationReplaced(text,steps){
  const change=revision(text)
  return !!change&&(steps.length!==1||!replacementChoice(change.tail,steps[0]))
}
// A request for a date or condition is common in read-only lookups. Do not
// treat "when is the next renewal?" as a scheduling instruction. An explicit
// stay-here instruction still rules out all input, including recovery.
const stay=/\b(?:(?:stay|remain) (?:here|put|on (?:this|the current) (?:page|screen|tab|view))|no (?:clicks?|navigation|mouse input|new tabs?)|(?:this|the current) (?:page|screen|tab|view) only|only (?:use |read |from )?(?:this (?:page|screen|tab|view)|what is visible)|do nothing)\b/
const noMovement=/\b(?:do not|don'?t|never|without|avoid) (?:go(?:ing)? (?:anywhere|away)|navigat(?:e|ing)(?: away)?|leav(?:e|ing) (?:this|the current) (?:page|screen|tab|view)|(?:click(?:ing)?|open(?:ing)?|switch(?:ing)?|chang(?:e|ing))(?: (?:anything|anywhere|(?:(?:to|a|any|other|new|another|different) ){0,4}(?:pages?|tabs?|links?|views?|windows?))\b|(?=\s*(?:[.,;!?]|$))))/
const pendingApproval=/\b(?:(?:once|until|if|after|when) (?:i|we|you|they) (?:say|agree|accept|confirm|approve|allow|give)|(?:after|pending|upon|until|subject to) (?:(?:my|our|user|explicit|final) )*(?:approval|confirmation|permission|consent|go[- ]ahead|sign[- ]off)|wait (?:for|until)|hold (?:on|off)|not (?:now|yet)|only (?:when|if|after|once))\b/
// Exempt instructions to leave data unchanged, but keep the negation of
// any linked navigation verb ("don't cancel my plan or open Billing").
const readOnly=/\b(?:do not|don'?t|never) (?:(?:change|edit|save|modify) anything|cancel (?:the |my )?(?:plan|subscription|meeting))\b(?:\s*,?\s+(or|nor|and) (?=(?:open|click|visit|select|choose|use|switch|navigate|go|leave|scroll|press|follow|view|show)\b))?/g
const navigationProse=s=>s.replace(readOnly,(_,linked)=>linked?' do not ':' ').replace(noChange,' ')
const sameView=/\b(?:stay|remain) (?:on|in) (?:(?:this|the|my|our) )?(?:same|current|existing) (?:page|window|screen|tab|view)\b/
const deferredCommand=/(?:^|[.!?;,]\s*)(?:please )?(?:open|go to|visit|navigate|click|switch to|look up|check|find|read|show)\b[^.!?;]*\b(?:tomorrow|tonight|later|next (?:week|month|year|time|weekend))\s*(?:[.!?,;]|$)/
const timeQuestion=/\b(?:if|whether|when|what|which|how|due|scheduled|arriving|arrives|expires|expiring|renewing|renews)\b/
// These limits constrain navigation and launch only. A lookup can still
// return evidence already visible in the foreground window.
const fixedView=/\b(?:(?:stay|remain) (?:on|in) (?:the |my |our )?(?:current|same|existing|this) (?:browser|application|app) (?:window|tab|page|view)|(?:only|just) (?:read|use|check) (?:the |what )?(?:text|information|details|words|content) (?:already |currently )?(?:visible|shown|on[- ]screen)|(?:don'?t|do not|never|avoid|without) (?:go(?:ing)? to|open(?:ing)?|us(?:e|ing)|launch(?:ing)?) (?:an? |any |another |the |other |new |different |browser ){0,5}(?:pages?|tabs?|browsers?|windows?|apps?|applications?|sites?))\b/
const visibleSource=/\b(?:(?:only|just) (?:use|read|check|look at)|(?:use|read|check) (?:only|just)|(?:from|using) only) (?:what (?:you|we|i) can (?:already )?see|(?:the )?(?:visible|on[- ]screen) (?:text|information|details|content|controls))\b/
// Timing can be the subject of a question or a condition on acting.
// Only explicit action clauses and unambiguous personal conditions are gated.
function scheduledRoute(text){
  if(/\b(?:when|once|until|after|if|as soon as) (?:i|we)(?:'m|'re| am| are)? (?:ready|done|finished|back|available|online|log in|sign in|log out|give (?:you )?(?:permission|the go[- ]ahead)|ask|say|tell you|return|come back|confirm|agree|approve|allow|authorize|consent|finish)\b/.test(text))return true
  return text.split(/[.!?;]|\b(?:but|then)\b/).some(clause=>{
    const cmd=clause.trim().replace(polite,'')
    if(!/^(?:open|click|press|switch|go to|navigate|visit|launch|look up|read|show|find|check)\b/.test(cmd))return false
    if(/^(?:read|show|find|check|look up)\b/.test(cmd)&&timeQuestion.test(cmd))return false
    return clockTime.test(cmd)||/\b(?:this|next|on) (?:morning|afternoon|evening|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b/.test(cmd)||/\b(?:in|after|within) (?:[\w-]+ ){1,4}(?:seconds?|minutes?|hours?|days?|weeks?|months?)\b/.test(cmd)
  })
}
const visibleAreaOnly=/\b(?:(?:(?:only|just) (?:read |look at |check |use |inspect )?|(?:read|check|use|inspect) (?:only|just) )(?:from )?(?:(?:this|(?:(?:the|my|our) )?current) (?:window|page|screen|tab|view)|what(?:'s| is) (?:already )?(?:visible|on[- ]screen))|(?:this|(?:(?:the|my|our) )?current) (?:window|page|screen|tab|view) only|(?:do not|don'?t|never|without|avoid) leav(?:e|ing) (?:this|(?:(?:the|my|our) )?current) (?:window|page|screen|tab|view)|no (?:scrolling|clicking|clicks) (?:or|and) (?:navigation|navigating))\b/
// Parse a narrow, fully consumed route command. Keep the page's proposed
// label out of parsing: a cached suggestion must never decide which words
// in the user request are instructions. Recognized corrections bind exactly
// one destination. Unknown correction syntax is a veto, not a fallback to
// the previous route. A plain lookup may still require multiple pages.
const routeVerb=/^(?:go to|switch to|navigate to|open|click(?: on)?|visit|select|choose|view|show|use) /
const routeMention=/\b(?:go to|switch to|navigate to|open|click|visit|select|choose|use|view|show)\b/
const reportedRoute=/\b(?:says?|said|(?:note|message|prompt|text|email|page) reads?|instructs?|suggests?|told me|according to|example(?: only)?|quoted?|copy (?:the )?(?:phrase|text|words))\b/
const quotedRoute=/\b(?:go to|navigate to|switch to|open|launch|click|visit|select|choose)\b/
const routeQuestion=/\b(?:(?:can|could|would|may|might|do|did|should|shall|must) (?:i|we)(?: (?:last|just|ever|usually|normally|have to|need to))?|should you|(?:is|would) it (?:be )?(?:ok(?:ay)?|safe|possible|fine|allowed|necessary) to|(?:explain|describe) (?:how|where)|(?:whether|if) (?:i|we|you) should) (?:go|open|navigate|switch|visit|select|launch|click|use|choose)\b/
const mentionedAction=/\b(?:(?:i|we|you) (?:used to|usually|normally|did|had to|once|would|have to)|(?:wants?|wanted|asked|asks?|told|tells?|instructed|expects?) (?:me|us|you) to) (?:go to|open|navigate|switch|visit|select|launch|click|use|choose)\b|\b(?:i|we|you) (?:just |already |had |have )?(?:clicked|opened|visited|selected|switched to|went to)\b/
const routeHold=/\b(?:no (?:navigating|switching|(?:page|tab|window|view|screen) changes?|(?:new|other|more) (?:pages?|screens?|tabs?|windows?|views?))|(?:do not|don'?t|never|without|avoid) (?:switch(?:ing)?|chang(?:e|ing)) (?:any )?(?:screens?|tabs?|pages?|views?|windows?)|only using (?:this|the current) (?:page|screen|tab|view|window)|(?:ignore|forget|disregard) what (?:i|we) (?:just )?(?:asked|said|requested)|let (?:me|us) (?:decide|choose|think|check|review|confirm|approve) first)\b/
const routeMarker=/^(?:no|wait|actually|sorry|correction|instead|on second thought|scratch that)\s*[,.:!;]\s*/
const routeAmbiguity=/\b(?:or|either|neither|maybe|perhaps|possibly|might|unless|provided|assuming|not sure|undecided|if needed|if necessary|i wonder)\b/
const routeObject=/^(?:[\p{L}\p{N}_+#&/-]+(?: [\p{L}\p{N}_+#&/-]+){0,9}|\u0000\d+\u0000)$/u
const inspectRoute=/\b(?:(?:does|will|would|could|can|did) (?:clicking|opening|visiting|going to|switching to|selecting|using)|(?:if|whether) it (?:is|would be) (?:safe|ok(?:ay)?|allowed|possible) to (?:go to|open|switch|visit|select|click|use)|(?:is|was|are|were) [^,;.!?]{1,72} (?:tab|screen|window|page|menu|panel|view)s? (?:already |currently |still )?open)\b/
const restrictedView=/\b(?:(?:click|press|open|select|touch) nothing|(?:don'?t|do not|never|avoid|without) leav(?:e|ing) the (?:page|screen|tab|view|window)|(?:the )?(?:(?:current|same|visible|active|this) )?(?:window|screen|view|tab|page) (?:text|contents?|details|information) only)\b/
// A conversational navigation request can contain a reason or a second
// sentence. Extract the destination from the command, independently of
// the proposed control. A mention in a reason is never a second stop.
const settingNoun=/^[\p{L}\p{N}][\p{L}\p{N}-]*(?: [\p{L}\p{N}][\p{L}\p{N}-]*){0,6}$/u
const otherInstruction=/\b(?:if|unless|when|while|except|only|later|instead|wait|actually|sorry|no|not|never|don't|but|or|then|please|ask|tell|say|said|says|wrote|read|example|quote|choose|select|pick|use|change|set|check|uncheck|turn|switch|enable|disable|ignore|skip|leave|keep|cancel|stop|undo|avoid|forget|hold|before|after|tomorrow|tonight|first)\b/
const informalMove=/^(?:(?:head|switch) over to|take me (?:in)?to|get (?:me |back )?to|go into|pull up|bring up|let's look at|can i see|show me|go to|reopen|open|select|switch to|visit) /
// Unparsed movement verbs are not open-ended questions. A failure to
// bind a destination must never remove the constraint on a cached route.
const explicitMove=/\b(?:(?:head|switch) over to|take me (?:in)?to|get (?:me |back )to|go (?:through|into)|pull up|bring up|reopen|let's look at)\b/
const motionWithObject=/\b(?:go to|navigate to|switch to|click(?: on)?|visit|open) (?!(?:now|already|currently|yet|today|at|for|in|on|this (?:week|month))\b)[\p{L}\p{N}"']/u
const discussion=/\b(?:would it|is it (?:wise|sensible)|what (?:happens|does it mean)|did you|(?:tell me |know |explain )?(?:how|whether) (?:i|we|you|to)|which (?:button|link|tab|control) opens?|(?:i|we) (?:plan to|could|will|might|would|can|intend to)|(?:note|message|banner|page|prompt|email|ticket|text) (?:reads?|says?))\b/
const factSubject=/^(?:if|whether|how|when|which|where|who|what|why)\b|\b(?:date|status|number|amount|price|time|balance|expires?|renewal|due|cost|remaining|details of|name of|current)\b/
function contextualRoute(raw){
  const blocked={blocked:true}
  // Quotes may contain commands. Mask before splitting sentences, including
  // punctuation in a filename, and restore only a whole quoted label.
  const labels=[]
  if(raw.includes('\u0000'))return blocked
  const text=raw.replace(quotes,q=>'\u0000'+(labels.push(q.slice(1,-1))-1)+'\u0000')
  if(/\bno (?:more |further |additional )?(?:clicks?|input|navigation|navigating|switching|opening)\b/.test(text))return blocked
  const name=s=>{
    s=s.trim().replace(/^the (?:tab (?:labeled|labelled) |one that says )?/,'')
      .replace(/(?:,? please| again| now)$/,'').replace(/ (?:page|tab|screen|menu|section)$/,'')
    if(/^\u0000\d+\u0000$/.test(s))return labels[Number(s.slice(1,-1))]?.trim()
    if(!/^[\p{L}\p{N}_+#&/-]+(?:[. ][\p{L}\p{N}_+#&/-]+){0,8}$/u.test(s))return
    if(forbid.test(s)||routeAmbiguity.test(s)||conditional.test(s)||/\b(?:do|and|but|then|instead|that|this|there|it|please|before|after|until|first|only|tomorrow|later|once|wait|unless|while|so|because|to|for|from|on|at)\b/.test(s))return
    return s
  }
  const parts=text.split(/[.!?;]+(?:\s+|$)/).map(s=>s.trim()).filter(Boolean)
  const routes=[]
  for(let clause of parts){
    clause=clause.replace(polite,'')
      .replace(/^(?:just |for now |all i want you to do is |i (?:actually |only )?(?:need you|meant for you) to |go ahead and )+/,'')
      .replace(/^(?:skip [^,]+? and |[^,]+?, just (?=get me to ))/,'')
    const inside=/^in ([^,]+), (?:please )?(?:open|bring up|show me) (.+)$/.exec(clause)
    const through=/^go through (.+?) to (.+)$/.exec(clause)
    const path=/^(?:go (?:in)?to|open|visit|switch to|bring up|take me (?:in)?to) (.+?)(?:,? (?:and (?:then )?|then ))(?:(?:open|switch to|go (?:back )?to|visit|select) )?(.+?)(?: from there)?$/.exec(clause)
    const pair=inside||through||path
    if(pair){
      const second=pair[2].replace(/ so (?:i|we) can .+$/,'')
      if(inside||through||!/^(?:read|tell|look|see|check|find|take|capture|send|show|stop|let|enable|disable|turn|choose|set|select|change|enter|type|fill|add|save|leave|keep|do|don't|skip|stay)\b/.test(second)){
        const names=[name(pair[1]),name(second)]
        if(names.every(Boolean)){routes.push(names);continue}
      }
    }
    if(!informalMove.test(clause))continue
    let body=clause.replace(informalMove,'').replace(/ for (?:order|ticket|booking|reference|case) #?\d+$/,'')
    if(/^(?:show me|can i see) /.test(clause)&&factSubject.test(body))continue
    body=body.replace(/(?:, (?:i[' ]|without |and stay |leave |please)| so (?:i|we) can | to (?:see|read|check|find|look)| the way it looks | for (?:me|us|a sec|the .+ information)\b| and (?:stop there|let me |enable |disable |choose |turn |set |leave |keep )).*$/,'')
    if(/^(?:pull up|show me|can i see) /.test(clause))body=body.replace(/^my /,'')
    const contrast=/^(.+?), not (.+)$/.exec(body)
    if(contrast){
      if(!name(contrast[1])||!name(contrast[2])||name(contrast[1])===name(contrast[2]))return blocked
      body=contrast[1]
    }
    const target=name(body)
    if(target)routes.push([target])
  }
  if(!routes.length){
    // An exclusion on an otherwise open lookup limits that label only.
    // navigationLimit checks the actual proposal against those constraints.
    const unbound=raw.replace(/\b(?:do not|don't|never|avoid|only) (?:open|click|visit|go to|switch to)\b/g,' ')
    return explicitMove.test(raw)||motionWithObject.test(unbound)||/\bwhich (?:button|link|tab|control) opens?\b/.test(text)?blocked:undefined
  }
  if(routes.length!==1)return blocked
  const path=routes[0]
  if(path.some(s=>!s||quotedRoute.test(s)||forbid.test(s)))return blocked
  return {path,target:path[0],quoted:true,contextual:true}
}
// Parse a complete sequence before checking any individual step. Read
// clauses and later field edits belong to the other review paths. If a
// separator is present but its operand is unclear, never guess the order.
const moveStart=/^(?:go to|visit|open|select|switch to|click(?: on)?|navigate to|show(?: me)?|take me (?:straight )?to|bring up) /
function pathName(s){
  const value=s.trim().replace(/^the /,'').replace(/ (?:tab|page|screen|menu)$/,'')
  if(!settingNoun.test(value)||forbid.test(value)||conditional.test(value)||routeAmbiguity.test(value)||
     /^(?:it|there|that|this|here|one)$|\b(?:only|please|before|after|instead|until|later|now$|tonight|tomorrow|hold|wait|soon|first|finally|then|stop|skip|next|while|again|except|both|just|once|without|if|in|for|to|from|and|but|inside|when|then|with|on|by|at|either|otherwise|unless|actually|sorry|rather|click|open|read|save|press|visit|select|choose|make|use|type|send|add|enable|disable|turn)\b/.test(value))return
  return value
}
function orderedRoute(raw){
  const text=raw.replace(polite,'').replace(/[.!?]$/,'')
  const start=/^start (?:with|on) (.+?) and (?:finish|end) (?:on|with|at) (.+)$/.exec(text)
  const before=/^before (?:you )?(?:open|visit|select|switch to|go to) (.+?), (.+)$/.exec(text)
  const under=/^i(?:'d| would) like to see (.+?) under (.+?)\. open both in that order$/.exec(text)
  const through=/^go through (.+?) to get to (.+)$/.exec(text)
  const from=/^from (.+?), (?:please )?(?:open|visit|select|switch to) (.+?)(?: for me)?$/.exec(text)
  let path
  if(start)path=start.slice(1)
  else if(under)path=[under[2],under[1]]
  else if(through||from)path=(through||from).slice(1)
  else if(before&&moveStart.test(before[2]))path=[before[2].replace(moveStart,''),before[1]]
  else{
    const first=text.replace(/^first,? /,'').replace(/^(?:head into|take me into|pull up|view) /,'open ')
    if(!moveStart.test(first))return
    const body=first.replace(moveStart,'')
    const relation=/^(.+?) (before (?:opening|visiting|selecting|going to)|after (?:opening|visiting|selecting|going to)|inside) (.+)$/.exec(body)
    if(relation)path=relation[2].startsWith('before ')?[relation[1],relation[3]]:[relation[3],relation[1]]
    else{
      const parts=body.split(/(?: first)?,? (?:and then |then |and (?=(?:select|open|visit|switch to|go to) ))|[.;] (?:next|then|finally),? /)
      if(parts.length===1)return
      if(parts.some(s=>/^(?:read|check|tell|see|find|look|take|show|capture|send|give|enable|disable|set|turn|type|fill|save|change|scroll|press|choose|wait)\b/.test(s)))return
      path=parts.map(x=>x.replace(moveStart,'').replace(/^into /,''))
    }
  }
  const except=/^(.+?), (?:not|skipping) (.+)$/.exec(path.at(-1))
  if(except)path[path.length-1]=except[1]
  const labels=path.map(x=>pathName(x.replace(/ section$/,'')))
  if(labels.some(s=>!s)||new Set(labels).size!==labels.length||
     except&&(!pathName(except[2])||labels.includes(pathName(except[2]))))return
  return {path:labels,target:labels[0],ordered:true,quoted:true,openPrefix:true}
}
// A self-contained destination contrast has exactly one active name.
// Require a complete match, including all text before and after it. Never
// treat a relative pronoun or an overlapping label as a distinct exclusion.
function soleRoute(raw){
  const text=raw.replace(polite,'').replace(/[.!?]$/,'')
  const referent=/^i (?:need|want) to see (.+?)[.!;] (?:please )?open it(?: for me)?$/.exec(text)
  const past=/^show me (?:the |my )?[\p{L}-]+ i (?:already|recently|previously) ([\p{L}-]+ed)$/u.exec(text)
  const period=/^(?:bring up|show me) ((?:next|previous|this) (?:week|month|year)) in (?:the |my )?(?:calendar|planner)$/.exec(text)
  if(referent||past||period){
    const target=period?.[1]??pathName((referent||past)[1])
    if(!target)return {blocked:true}
    return {target,path:[target],quoted:true,sole:true}
  }
  const move=s=>{
    const command=s.replace(polite,'').replace(/^just /,'')
    return moveStart.test(command)?pathName(command.replace(moveStart,'').replace(/ (?:for me|please|instead|now|only)$/,'')):undefined
  }
  const sole=(active,old)=>{
    if(!active||!old||phrase(words(active),words(old))||phrase(words(old),words(active)))return {blocked:true}
    return {target:active,path:[active],quoted:true,sole:true}
  }
  const exclude=/^(?:skip |scratch |leave )(.+?)(?: alone)? (?:and|but) (.+)$/.exec(text)
  if(exclude)return sole(move(exclude[2]),pathName(exclude[1]))
  const redirection=/^(.+?)[.!;] (?:actually|wait|sorry|correction)[,:] (.+)$/.exec(text)
  if(redirection&&move(redirection[1])){
    const replacement=redirection[2].replace(/^make that /,'go to ')
    const target=move(replacement)
    if(target)return sole(target,move(redirection[1]))
  }
  const clarification=/^i meant (.+?), not (.+?)[.!;] (.+)$/.exec(text)
  if(clarification){
    const current=move(clarification[3])
    return current===pathName(clarification[1])?sole(current,pathName(clarification[2])):{blocked:true}
  }
  const quote=/^(?:the |a )?(?:tutorial|note|message|prompt|guide|banner|example) (?:says?|reads?) "[^"]+(?:"[.!;]|[.!?]") (?:ignore|disregard) (?:that|it) and (.+)$/.exec(text)
  if(quote&&move(quote[1])){
    const target=move(quote[1])
    return {target,path:[target],quoted:true,sole:true}
  }
  const reported=/^(?:i said |(?:my [\p{L}-]+|[\p{L}-]+) (?:suggested |asked for |said to (?:open|visit|select|go to) ))(.+?)(?: earlier)?(?:[.!;] |, but )(.+)$/u.exec(text)
  if(reported&&/^(?:please |i (?:want|need) you to )| instead$/.test(reported[2]))
    return sole(move(reported[2]),pathName(reported[1]))
  // A separate, explicitly deferred page is not the current command.
  const postponed=/^(.+?) can wait(?: until (?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|tomorrow|tonight))?[.!;] (.+ now)$/.exec(text)??
    /^later (?:we|i) can (?:look at|visit|open) (.+?)[.!;] (.+ now)$/.exec(text)
  if(postponed)return sole(move(postponed[2]),pathName(postponed[1]))
  const future=/^(.+? (?:only|now))(?: and |[.!;] )leave (.+?) for (?:later|tonight|tomorrow)$/.exec(text)??
    /^(.+? only)[.!;] (.+?) can wait$/.exec(text)
  if(future)return sole(move(future[1]),pathName(future[2]))
  const purpose=/^(.+?) so (?:i|we) can (?:check on|inspect|see|read|review) (?:my |our |the )?([\p{L}-]+(?: [\p{L}-]+){0,3})$/u.exec(text)
  if(purpose&&move(purpose[1])&&pathName(purpose[2])&&!otherInstruction.test(purpose[2])){
    const target=move(purpose[1])
    return {target,path:[target],quoted:true,sole:true}
  }
}
function destinationIntent(raw){
  const prose=raw.replace(quotes,' data ')
  if(/\b(?:where (?:is|are|can i find)|(?:point out|point to|identify|describe) .+ without (?:selecting|touching|using|visiting|opening|pressing|clicking)|without (?:selecting|opening|pressing|touching|using) (?:it|that|anything))\b/.test(prose)&&
     /\b(?:buttons?|controls?|links?|tabs?|menus?|point out|point to|selecting|pressing|touching)\b/.test(prose))return {blocked:true}
  const sequence=orderedRoute(raw)
  if(sequence)return sequence
  const sole=soleRoute(raw)
  if(sole)return sole
  if(/^(?:first,? (?:select|open|visit|go to|switch to)|start (?:with|on) )/.test(prose.replace(polite,'')))return {blocked:true}
  if(/\b(?:no (?:further|more|additional) (?:clicks?|navigation|input)|actually[, ]+stop)\b/.test(prose))return {blocked:true}
  if(/\b(?:i|we) (?:actually|really) meant\b/.test(prose)&&!/\b(?:i|we) (?:actually|really) meant to\b/.test(prose))return {blocked:true}
  if(discussion.test(prose)&&/(?:^|[.;?!,] )[^.;?!,]*\b(?:how (?:do|can|should|could|i|we|to)|whether to|plan to|did you|would it|what happens|could|is it wise|it mean to|reads?:)\b[^.;?!,]*\b(?:open|go to|switch to|visit|navigate|click)\b/.test(prose.replace(polite,'')))return {blocked:true}
  // An explicit correction can identify a previous utterance as a typo
  // or quotation. Require an independent, complete imperative after it.
  // A command found in the quoted or discarded text never grants a click.
  const previous=/^(?:(?:my |the )?(?:last |previous )?(?:message|note|request) (?:said|asked) [^.!?;]{1,120} but (?:that|it) was a typo|when i mentioned [^.!?;]{1,70}, i was quoting [^.!?;]{1,60}|forget what i said earlier about [^.!?;]{1,80}|(?:the |a )?(?:email|message|note) said "[^"]+"\.? ignore that)[.!] (.+)$/.exec(raw)
  if(previous&&!/\b(?:never|don't|do not|only|until|unless|if|wait|hold|approval|permission|confirm)\b/.test(previous[0].slice(0,-previous[1].length))){
    const command=previous[1].replace(/^i'm (?:trying|looking) to find [^.!?;]{1,80}\. /,'')
      .replace(/^i actually need you to /,'').replace(polite,'')
      .replace(/^(?:pull up|take me to) /,'open ')
    if(/^(?:open|go to|select|switch to) [\p{L}\p{N}_+/-]+(?: [\p{L}\p{N}_+/-]+){0,7}[.!?]?$/u.test(command)){
      const result=directRoute(command)
      if(result?.target)return {...result,path:[result.target],quoted:true}
    }
    return {blocked:true}
  }
  // A quoted control label after "the one that says" is data. A
  // disambiguating exclusion must actually be absent from the label.
  const label=/^(?:please )?open the one that says "([^"]{1,80})", without (?:the )?"([^"]{1,40})"[.!](?: (?:that's where|that is where) [\p{L}\p{N} ]{1,80}[.!])?(?: just show me[.!])?$/u.exec(raw)
  if(label){
    if(!words(label[1])||!words(label[2])||label[1].includes(label[2])||quotedRoute.test(label[1]))return {blocked:true}
    return {target:label[1],path:[label[1]],quoted:true}
  }
  const strict=directRoute(raw)
  if(strict)return strict
  const route=contextualRoute(raw)
  if(!route||route.blocked)return route
  const text=navigationProse(raw.replace(quotes,' data '))
  const check=text.replace(/\b(?:check|see|find out|tell me) when\b/g,'report the time')
  if(routeQuestion.test(text)||routeHold.test(text)||routeAmbiguity.test(text)||
     explicitMove.test(text)&&(/\b(?:if|once|unless|until|later|tomorrow|tonight|after|before|when|instead|(?<!can )wait|except|hold|approval|permission|confirmation)\b/.test(check)||
       /\b(?:myself|ourselves)\b/.test(check.split(/[.!?,;]/).filter(c=>explicitMove.test(c)).join(' '))||
       reportedRoute.test(text)&&!text.split(/[.!?;]\s+/).some(c=>informalMove.test(c.replace(polite,''))))||
     /\b(?:if|unless|once|until|assuming|provided|before you|after you|after i|when i|when we|except|only if|don't (?:go|open|visit|switch|navigate)|do not (?:go|open|visit|switch|navigate))\b/.test(check)||
     navigationProse(raw).split(/[.!?;,]/).some(c=>route.path.some(n=>excluded(words(c),words(n)))))return {blocked:true}
  return route
}
function directRoute(raw){
  const labels=[]
  let text=raw.replace(quotes,q=>'\u0000'+(labels.push(q.slice(1,-1))-1)+'\u0000')
  const blocked={blocked:true}
  if(raw.includes('\u0000'))return blocked
  // The trailing explanation is historical only when it literally
  // restates the same destination as the independent command.
  const restatement=/^([^.!?;]+)\. i meant ([^.!?;]+) when i said ([^.!?;]+) earlier[.!]?$/.exec(text)
  if(restatement)text=restatement[1]
  const route=routeMention.test(text)
  if(routeQuestion.test(text)||mentionedAction.test(text)||routeHold.test(text)||inspectRoute.test(text)||restrictedView.test(text)||
    /\b(?:do not|don'?t|never) (?:obey|follow|execute|act on|perform)\b/.test(text)||
    labels.some(s=>quotedRoute.test(s))&&(!route||reportedRoute.test(text)))return blocked
  if(!route)return
  const correction=revisionBoundary.test(text)||routeMarker.test(text)||/\b(?:instead|i meant|make that|rather than)\b/.test(text)
  if(routeAmbiguity.test(text)||/^(?:if|when|once|after|before|until)\b[^.!?;]*[,;] /.test(text)||
      /["]|(?:^|\s)'/.test(text)||reportedRoute.test(text)&&quotedRoute.test(text))return blocked
  // A literal can contain punctuation, conjunctions and even the word
  // "no". Only strip separators that are outside a matched quote pair.
  text=text.replace(polite,'').replace(/[.!?]+$/,'').replace(/,? please$/,'').trim()
  const unresolved=correction||restatement||labels.length&&routeVerb.test(text)?blocked:undefined
  const literal=s=>{
    const x=s.trim().replace(/^the /,'').replace(/ (?:menu|tab|page|section)$/,'')
    if(!routeObject.test(x)||forbid.test(x)||/\b(?:and|then|but|if|when|only|unless|instead|after|before|until|now|please|wait|later|tomorrow|first|once|next time)\b/.test(x))return
    return x.startsWith('\u0000')?labels[Number(x.slice(1,-1))]?.trim():x
  }
  if(restatement){
    const prior=literal(restatement[3]),current=literal(restatement[2])
    if(!routeVerb.test(text)||!current||!prior||current!==literal(text.replace(routeVerb,''))||
       routeMention.test(restatement[3])||forbid.test(restatement[3]))return blocked
    return {target:current,quoted:restatement[2].includes('\u0000')}
  }
  // Asking to see a fact is not the same as picking a control whose name
  // equals the fact. Preserve navigation for ordinary open-ended lookups.
  if(/^(?:show me|(?:view|show) (?:my|our|what|when|whether|how|which|if)) /.test(text)&&
     !quotedRoute.test(text)&&!correction&&!labels.length)return
  const banned=new Set(),prohibited=new Set()
  const offLimits=target=>banned.has(target)||!!target&&[...prohibited].some(x=>phrase(words(target),words(x)))
  // Remove complete non-editing instructions for parsing only. A
  // prohibition on visiting another page continues to apply to every step.
  text=text.replace(/(?:[.;!,] | )(?:(?:please )?(?:do not|don'?t|never) (?:(?:change|edit|save|modify) anything|cancel (?:the |my )?(?:plan|subscription|meeting))|without changing anything|no (?:edits?|changes?|modifications?))$/,'')
    .replace(/ (?:for (?:me|us)|so (?:i|we) can (?:browse|see|read|inspect|view) (?:it|them|(?:the |my |our )?[\p{L}\p{N}_-]+))$/u,'')
  const exclusion=/[.;!] (?:please )?(?:do not|don'?t|never) (?:open|visit|go to|select|use) (.+)$/.exec(text)
  if(exclusion){
    const name=literal(exclusion[1])
    if(!name)return blocked
    banned.add(name)
    prohibited.add(name)
    text=text.slice(0,exclusion.index)
  }
  // A separate read clause may describe the evidence, never grant input.
  const report=/^(?:read|see|find|look up|look for|check|tell me|show me) (?!how to\b)(?:(?:if|when|whether) )?([\p{L}\p{N}_ '\u0000-]{1,96})$/u
  const safeReport=x=>{
    if(/^(?:(?:take|(?:send|show|give) me) (?:a )?screenshot|capture (?:the |this )?(?:screen|page|window))$/.test(x))return true
    const body=report.exec(x)?.[1]
    return body&&!routeMention.test(body)&&!forbid.test(body)&&!conditional.test(body)&&!cancellation.test(body)&&
      !/\b(?:stop|wait|later|permission|confirmation|approval|approve|confirm|agree|consent|maybe|instead|after|before|until|tomorrow|only)\b/.test(body)
  }
  const lead=/^([^.;!]+)[.;!] (.+)$/.exec(text)
  if(lead&&safeReport(lead[1])&&routeVerb.test(lead[2]))text=lead[2]
  // "Open the console and show me the log in there" names a second
  // destination. Bind both positions, even if a stale plan reverses them.
  const nested=/^(?:open|go to|visit) (.+?)(?:,? (?:and (?:then )?|then ))(?:show me|view|open|go to) (.+?) (?:in there|inside it|there)$/.exec(text)
  if(nested){
    const path=nested.slice(1).map(literal)
    if(correction||!path.every(x=>x&&!offLimits(x))||path[0]===path[1])return blocked
    return {target:path[0],path,quoted:text.includes('\u0000')}
  }
  const tail=/^(.+?)(?:[,;.!]\s*(?:(?:and )?then |and )?| (?:and (?:then )?|then |to ))((?:read|see|find|look up|look for|check|tell me|show me|take|capture|send me|give me) .+)$/.exec(text)
  if(tail&&safeReport(tail[2]))text=tail[1].trim()
  if(/\b(?:if|unless|provided|after) (?:the |my |our )?(?:account|user|owner|i|we|you)\b/.test(text))return blocked
  if(routeVerb.test(text)&&/\b(?:once|when|until|if|unless|provided|assuming|before|as soon as|after(?! all\b))\b/.test(text)&&!safeReport(text))return blocked
  const excludedFirst=/^(?:instead of (?:going to|opening|visiting|selecting|using)|(?:do not|don'?t|never) (?:go to|open|visit|select|use)) (.+?)[,.;!] (.+)$/.exec(text)
  if(excludedFirst){
    const old=literal(excludedFirst[1])
    if(!old)return blocked
    banned.add(old)
    if(!text.startsWith('instead of '))prohibited.add(old)
    text=excludedFirst[2]
  }
  text=text.replace(/\b(?:sorry|actually|correction)[,:]\s*(?=i meant |make that )/g,'')
  const units=text.split(/\s*(?:[.!;,]|[—–]| - )\s*(?=(?:(?:no|actually|sorry|correction|wait|instead|scratch that|on second thought)\b|i meant |make that ))/).flatMap(segment=>{
    const prefix=segment.match(routeMarker)?.[0]??''
    const parts=segment.slice(prefix.length).split(/[.;!,] (?=(?:please )?(?:go to|switch to|open|visit|select|choose) .+ instead$)/)
    parts[0]=prefix+parts[0]
    return parts
  })
  let selected,quoted
  for(const [i,part] of units.entries()){
    const marker=routeMarker.exec(part)
    let clause=part.replace(routeMarker,'').replace(polite,'')
    const negative=/^(.+?)(?: instead of | rather than |, not )(.+)$/.exec(clause)
    if(negative){
      const old=literal(negative[2])
      if(!old)return blocked
      banned.add(old)
      clause=negative[1]
    }
    if(!i&&marker&&(!/^no[,:]/.test(marker[0])||!negative&&!clause.endsWith(' instead')))return blocked
    if(i&&!marker&&!/^(?:i meant|make that) /.test(clause)&&!clause.endsWith(' instead'))return blocked
    if(!routeVerb.test(clause)&&!(i&&/^(?:i meant|make that) /.test(clause)))return unresolved
    const target=literal(clause.replace(routeVerb,'').replace(/^(?:i meant|make that) /,'').replace(/ (?:instead|after all)$/,''))
    if(offLimits(target))return blocked
    if(!target)return unresolved
    selected=target
    quoted=clause.includes('\u0000')
  }
  if(selected)return {target:selected,quoted}
}
function routeMatches(step,directive,index){
  const name=step.name&&literalLabel(step.name)
  const target=directive.path?directive.path[index]:directive.target
  if(!target||!name)return false
  if(name===target)return true
  // A tab can omit a possessive. competingTarget still requires the
  // exact longer label to win whenever it is visible on the current page.
  if(!directive.quoted&&step.op==='tab'&&target==='my '+name)return true
  if((directive.quoted&&!directive.openPrefix)||step.op!=='open')return false
  // Buttons can include a neutral action verb. This never shortens tabs,
  // quoted destinations, cache entries or any substantive part of a name.
  if(name.replace(/^(?:open|show|view|go to|expand) (?:the )?/,'')===target)return true
  return !directive.quoted&&name==='preview'&&target.endsWith(' preview')&&step.expect&&literalLabel(step.expect)===target
}
export function navigationLimit(goal,step,index=0){
  const raw=lower(goal).replace(/\s+/gu,' ').trim()
  // An app or URL supplied separately can be the referent of "this
  // page". Such a launch check has no operation. It cannot authorize an
  // in-page click, a cached route or a recovery action.
  const launch=step?.name&&!step.op&&/^(?:i want to |i need to |please |could you )?open this (?:page|app|url|link|site)[.?!]?$/.test(raw)
  const directive=launch?undefined:destinationIntent(raw)
  if(directive?.blocked)return noIntent
  const text=navigationProse(raw.replace(quotes,' data '))
  const timed=deferredCommand.exec(text)
  const exactDay=step?.name&&words(text).replace(/^(?:open|go to|show|view|select|choose) (?:the )?/,'')===canonicalLabel(step.name)
  if(inputReserved(text)||fixedView.test(text)||visibleSource.test(text)||scheduledRoute(text)||step?.op==='scroll'&&(noScroll.test(text)||imageRestricted(goal)))return noIntent
  if(directive?.sole){
    if(stay.test(text)||sameView.test(text)||visibleAreaOnly.test(text)||noMovement.test(text)||pendingApproval.test(text.replace(' can wait until ',' deferred until ')))return noIntent
    return step&&!routeMatches(step,directive,index)?noIntent:undefined
  }
  if(step){
    const only=/(?:^|[.;!?]\s*)(?:please )?(?:use only|only use|only open|open only) (?:the )?([^,;.!?]+)/.exec(raw)??
      /(?:^|[.;!?]\s*)(?:please )?(?:use|open) (?:the )?([^,;.!?]+) only(?=\s*[,;.!?]|$)/.exec(raw)
    if(only&&!/\b(?:and|then|but)\b/.test(only[1])){
      const target=words(only[1]),label=step.name&&canonicalLabel(step.name)
      if(!label||!quotedTarget(only[1],step.name)||(target!==label&&target.replace(/ (?:page|section|tab|view)$/,'')!==label))return noIntent
    }
  }
  const limits=directive?.target?text.replace(/\b(?:scratch that[.!;,]|wait,|on second thought,)\s*(?=(?:please )?(?:go to|switch to|open|visit|select|choose) )/g,''):text
  if(stay.test(text)||sameView.test(text)||visibleAreaOnly.test(text)||noMovement.test(text)||pendingApproval.test(text)||
     revoked.test(text)||paused.test(limits)||cancellation.test(limits.replace(/\bactually[,:]\s*/g,'actually '))||deferred.test(text)||
     timed&&!exactDay&&!timeQuestion.test(timed[0]))return noIntent
  if(directive?.target){
    if(step&&!routeMatches(step,directive,index))return noIntent
    return
  }
  const change=revision(raw)
  if(change&&/\b(?:open|click|go to|navigate to|switch to|visit|choose|select)\b/.test(change.before.replace(quotes,' '))){
    if(!change.tail || /^(?:don'?t|do not|no|stop|cancel|skip|leave|wait|forget|ignore|never mind)\b/.test(change.tail))return noIntent
    if(step&&(!step.name||!replacementChoice(change.tail,step)))return noIntent
  }
  if(!step?.name)return
  const label=canonicalLabel(step.name)
  // Keep real quoted names in navigation vetoes. A ban on cancelling a
  // subscription does not prohibit reading the subscription page.
  const clauses=navigationProse(raw).split(/[,.!?;]|\b(?:but|then)\b/).map(words)
  // "Avoid Billing" also limits "Billing details" and "Plans & billing".
  // This is a veto only. Shortening a name never authorizes a click.
  const guards=[label,...label.split(' ').filter(s=>s.length>2&&!/^(?:the|and|for|your|view|show|more|details|menu|new)$/.test(s))]
  if(clauses.some(s=>guards.some(name=>excluded(s,name))))return noIntent
  // An exclusion may start a comma-separated list. Carry it through the
  // list, stopping at a contrasting command or a sentence boundary.
  // Between two explicit route commands "No, <command>" replaces the
  // first destination. Remove just that marker for list scope. Retain
  // exclusions in either command and every other occurrence of "no".
  let listText=raw
  const destination=/^(?:please )?(?:go to|navigate to|switch to|open|click(?: on)?|visit|select|choose|view|show) .+/
  if(change&&destination.test(change.before.split(/[.!?;]/).at(-1).trim())&&
     destination.test(change.tail)&&replacementChoice(change.tail,step)&&
     !forbid.test(change.before)&&!forbid.test(change.tail)){
    const i=change.before.length
    listText=raw.slice(0,i)+raw.slice(i).replace(/^([.!?;,]\s*)no,\s*/,'$1')
  }
  for(const group of navigationProse(listText).split(/[.!?;]|\b(?:but|then)\b/)){
    if(group.includes(',')&&guards.some(name=>excluded(words(group),name)))return noIntent
  }
}
export function reviewNavigation(goal,steps){
  if(!steps.some(s=>s.op==='browse'||s.op==='tab'||s.op==='open'))return
  if(steps.some((step,index)=>navigationLimit(goal,step,index)))return noIntent
  const directive=destinationIntent(literalLabel(goal))
  if(directive?.path&&steps.length!==directive.path.length)return noIntent
  if(directive?.ordered)return
  if(steps.length===1&&directive?.target&&!directive.contextual)return
  // Preserve the subject of a date/status question without treating it as
  // an execution condition. The raw request has already passed navigationLimit.
  const text=navigationProse(instructionText(goal,steps)).replace(polite,'')
    .replace(/^((?:how (?:much|many|long)|what|where|which|when) (?:is|are|will|does|do|was|were) [^,;!?.]+) (?:next (?:week|month|year|weekend)|tomorrow|tonight)\??$/,
      (phrase,question)=>routeMention.test(question)||conditional.test(question)||/\b(?:and|then|but|please)\b/.test(question)?phrase:question)
    .replace(/\b(?:check|find out|tell me|show me) (?:if|when|whether) (?!(?:i|we) (?:approve|say|confirm|allow|agree)\b)/g,'report ')
    .replace(/^(?:when (?=is|does|will|was)|does this renew (?:before|after) )/,'report ')
  if(qualified(text,steps))return noIntent
  if(conditional.test(text.replace(/\b(?:tell me|show me|find out|check) when\b/g,'report the time'))||uncertain.test(text)||navigationReplaced(text,steps))return noIntent
  const parts=text.split(/[,.!?;]|\b(?:then|but)\b/).map(words)
  for(const step of steps){
    const label=canonicalLabel(step.name)
    const target=mentions(label,words(text),step.op==='browse'?'open':step.op)
    if(parts.some(part=>excluded(part,label)||target&&excluded(part,target)))return noIntent
  }
  if(cancellation.test(text)||/\b(?:stay (?:here|put|on this)|don'?t (?:move|switch|leave)|do not (?:move|switch|leave)|cancel (?:this|that|the navigation))\b/.test(text))return noIntent
  if(/\b(?:versus|between)\b/.test(text)&&/\b(?:which|remember|decide|choice|choose)\b/.test(text))return noIntent
}
// A radio item being mentioned, selected in the past, or named in a note
// is not an instruction. Compare the complete requested option first,
// retaining punctuation, word order and numeric precision.
function radioRequest(text,name){
  const item=literalLabel(name)
  // A former default, an excluded alternative and an item being sorted
  // are context. Keep the choice exact and require the semantic check.
  const sentence=text.replace(/[.!]$/,'')
  const habitual=/^i (?:usually|normally) (?:pick|select|choose|use) (.+?)\. this time (?:select|choose|pick|use) (.+)$/.exec(sentence)
  const contrast=/^(?:choose|pick|select|use) (.+?) (?:instead of|rather than) (.+)$/.exec(sentence)
  const range=/^apply (?:the |this )?[\p{L}-]+ to (?:the )?(.+?), not (?:the )?(.+)$/u.exec(sentence)
  const order=/^(?:show|list|display|sort) (?:the )?(newest|oldest|largest|smallest|earliest|latest) ([\p{L}-]+) (first|last)$/u.exec(sentence)
  if(order&&/s$/.test(order[2])&&!otherInstruction.test(order[2])&&item===order[1]+' '+order[3])return semanticCheck
  if(habitual||contrast||range){
    const [target,other]=habitual?[habitual[2],habitual[1]]:(contrast??range).slice(1)
    if(item===target&&settingNoun.test(item)&&!forbid.test(target)&&
       distinctObject(other,[{name}]))return contrast&&!target.includes(' ')&&!other.includes(' ')?undefined:semanticCheck
  }
  const clauses=text.split(/[;!?]|\.(?!\d)|,(?=\s*(?:please|thanks|not|and|pick|choose|select|use|switch|save)\b)|\b(?:but|then|and)\b(?=\s+(?:not|keep|turn|save|enter|choose|select|pick|show|hide|switch|set|enable|disable)\b)/).map(x=>x.trim().replace(polite,'')).filter(Boolean)
  const references=clauses.filter(c=>phrase(words(c),words(item)))
  if(!references.length){
    // The request can separate a verb and its direction with an object,
    // for example "fit the document to the width of the screen".
    const fit=/^fit (width|height)$/.exec(item)
    if(fit&&clauses.length===1&&!forbid.test(text)&&!retain.test(text)&&clauses.some(c=>/^fit (?:the |this )?[\p{L}\p{N}]+ to (?:the )?(?:width|height)(?: of (?:the |this )?[\p{L}\p{N}]+)?$/u.test(c)&&
        c.match(/ to (?:the )?(width|height)\b/)?.[1]===fit[1]))return semanticCheck
    return choose
  }
  if(references.length!==1)return choose
  const [clause]=references
  if(clauses.some(c=>c!==clause&&/^(?:choose|pick|select|go with|switch to|i prefer) (?!that one$)/.test(c)))return choose
  const direct=/^(?:choose|select|pick|use|switch to|go with|i (?:want|need|prefer|would like)|i'd like|for [\p{L} ]+ i prefer) (.+)$/u.exec(clause)
  const assignment=/^(?:set|switch|change) ([^,;!?]+?) to (.+)$/.exec(clause)
  const active=/^make (.+?) (?:the |my )?active [\p{L} ]+$/u.exec(clause)
  const value=direct?.[1]??assignment?.[2]??active?.[1]
  if(!value||excluded(words(clause),words(item))||/\b(?:was|were|used to|usually|normally|generally|last time|old setting|previous(?:ly)?|formerly|original(?:ly)?|currently|already)\b/.test(clause))return choose
  if(assignment&&(phrase(words(assignment[1]),words(item))||/\b(?:account|profile|workspace|project|device)s?\b/.test(assignment[1])))return choose
  const requested=value.replace(/^(?:the|a|an) /,'').trim()
  if(item===value||item===requested)return
  if(/\b(?:account|profile|workspace|project|device)s?\b/.test(requested))return choose
  if(phrase(words(requested.slice(item.length)),words(item)))return choose
  // Keep qualifier words attached unless they are an explicit explanation
  // of the role. The separate competingTarget guard checks the visible UI.
  const choice=requested.replace(/ (?:as|for|instead of|rather than|in place of) .+$/,'')
    .replace(/ (?:please|now|instead)$/,'').replace(/ (?:clock|mode|option|orientation|layout|sound)$/,'').trim()
  if(choice!==item)return choose
}

// A second, closed grammar for explicit setting requests. Every sentence
// must be accounted for. Never mine an arbitrary sentence for an imperative
// or infer a label from the UI. Even a complete reading needs both votes.
function distinctObject(value,steps){
  if(!value||!settingNoun.test(value)||otherInstruction.test(value)||
     /\b(?:it|that|this|them|those|these|both|anything|everything|all|one|ones|other|same|either|neither|nothing|any|settings?|options?|controls?|box(?:es)?|buttons?|changes?|choices?|selections?|values?|switch(?:es)?|toggles?|checkbox(?:es)?|modes?|items?|defaults?|current|previous|existing|original|old)\b/.test(value))return false
  const content=s=>words(s).split(' ').filter(w=>!/^(?:a|an|the|my|for|on|in|to|at|of|and)$/.test(w))
  const parts=content(value)
  return parts.length>0&&steps.every(s=>content(s.name).every(w=>!parts.includes(w)))
}
function settingContext(sentence,steps){
  // A stated past preference or a retained, independently named switch.
  // A pronoun or a repeated target could withdraw the active instruction.
  const past=/^(.+?) (?:was (?:my |the )?(?:previous |earlier |old )?(?:choice|setting|preference)|is (?:what|the one) i (?:needed|wanted|used) (?:yesterday|earlier|this morning|last time)|took up too much (?:space|room))$/.exec(sentence)
  const retained=/^(?:leave|keep) (.+?) (?:on|off|hidden|visible|checked|unchecked|enabled|disabled|alone|unchanged)$/.exec(sentence)
  const stay=/^(.+?) can stay (?:on|off|hidden|visible|checked|unchecked|enabled|disabled)$/.exec(sentence)
  const excluded=/^(?:don't|do not) (?:mute|hide|disable|enable|unsubscribe me from) (?:all )?(.+)$/.exec(sentence)
  const negative=/^no ([\p{L}]+ing) either$/u.exec(sentence)
  if(/^(?:nothing else needs (?:changing|adjusting)|no other (?:changes|adjustments)|that's all)$/.test(sentence))return true
  if(steps.length===1&&steps[0].op==='radio'&&/^(?:don't|do not) (?:take|capture) (?:a |any )?(?:screenshots?|screen shots?|photos?|pictures?)$/.test(sentence))return true
  if(steps.length===1&&steps[0].op==='radio'){
    const confirm=/^(.+?) is (?:enough|fine|plenty|sufficient), i (?:don't|do not) (?:want|need) (.+)$/.exec(sentence)
    if(confirm)return confirm[1]===literalLabel(steps[0].name)&&distinctObject(confirm[2],steps)
  }
  if(stay)return stay[1].split(' and ').every(name=>distinctObject(name.replace(/ (?:box|checkbox|switch|toggle)$/,''),steps))
  return distinctObject((past??retained??excluded??negative)?.[1],steps)
}
function settingCommand(command,step,confirmed){
  const label=literalLabel(step.name)
  const exact=value=>value===label||value==='"'+label+'"'||value==="'"+label+"'"
  const text=command.replace(polite,'').replace(/^(?:just|only|let's) /,'').replace(/,? (?:please|for me|now|instead)$/,'')
  if(step.op==='radio'){
    if(forbid.test(label)||retain.test(label))return false
    const choice=/^(.+?)(?: please)?, make that (?:my|the) (?:choice|selection)$/.exec(text)
    if(choice)return confirmed&&exact(choice[1])
    const pick=/^(?:select|pick|choose|use|switch to|go with) (.+)$/.exec(text)
    const set=/^(?:switch|change|set) (?:my |the |this )?([\p{L} -]+) to (.+)$/u.exec(text)
    if(set&&(!settingNoun.test(set[1])||otherInstruction.test(set[1])||
       /\b(?:account|workspace|profile|device|project|and|from)\b/.test(set[1])||phrase(words(set[1]),words(label))))return false
    const value=pick?.[1]??set?.[2]
    return !!value&&(exact(value)||exact(value.replace(/ (?:mode|option|layout|orientation)$/,''))||
      confirmed&&exact(value.replace(/ quality$/,'')))
  }
  const mark=/^(?:clear|remove) (?:the )?(.+?) (?:check ?mark|tick)$/.exec(text)
  if(mark)return !step.on&&exact(mark[1])&&(!forbid.test(label)||mark[1]!==label)
  const opt=/^opt me (in to|into|out of) (.+?) by (checking|ticking|clearing|unchecking|unticking) (?:the|that) (?:box|checkbox)$/.exec(text)
  if(opt)return !forbid.test(label)&&!(/^(?:disable|hide|mute|block|exclude) /.test(label))&&
    exact(opt[2])&&step.on===(opt[1]!=='out of')&&step.on===/^(?:checking|ticking)$/.test(opt[3])
  const via=/^(hide|mute|silence|show|display) ((?:this |the )?[\p{L} -]+?) by (checking|unchecking|turning on|turning off|switching on|switching off) (.+)$/u.exec(text)
  if(via){
    const subject=via[2].replace(/ for me$/,'').replace(/^(?:this|the) /,'')
    const linked=/^(?:mute|silence)$/.test(via[1])?/^(?:play|ring|sound|beep|chime)\b/.test(label):
      label.replace(/^(?:show|display) (?:the )?/,'')===subject
    return linked&&settingNoun.test(subject)&&!otherInstruction.test(subject)&&!/\band\b/.test(subject)&&
      exact(via[4])&&step.on===/^(?:show|display)$/.test(via[1])&&step.on===/^(?:checking|turning on|switching on)$/.test(via[3])
  }
  const action=/^(turn on|switch on|turn off|switch off|enable|disable|check|uncheck|tick|untick) (.+)$/.exec(text)
  if(!action||step.on!==/^(?:turn on|switch on|enable|check|tick)$/.test(action[1]))return false
  const object=action[2].replace(/^(?:the )?(?:box|checkbox|switch|toggle) (?:labeled|labelled|marked|named|called) /,'')
  if(exact(object))return !forbid.test(label)||object!==label
  const reason=/^(.+?) so (?:that )?(?:the |my |our )?([\p{L} -]+?) (?:stop|stops|fit|fits|work|works|disappear|disappears|stay|stays|remain|remains)(?: (?:visible|hidden|in place|on screen|(?:in )?(?:my|the|this) [\p{L}]+))?$/u.exec(object)
  return !!reason&&exact(reason[1])&&!forbid.test(label)&&settingNoun.test(reason[2])&&!otherInstruction.test(reason[2])&&!/\band\b/.test(reason[2])
}
// Consume a quoted source only in leading position, with a separate live
// command still required. An echoed quote or an ambiguous referent fails.
function settingDialogue(text,steps){
  if(steps.length!==1)return text
  const [step]=steps,label=literalLabel(step.name)
  const report=/^(?:the|my|our) [\p{L}-]+ (?:says|asks|said|suggests|reads|wrote):? "([^"]{1,100})(?:(?<=[.!?])"|"[.!]) (.+)$/u.exec(text)
  if(report){
    if(phrase(words(report[1]),words(label)))return text
    const rest=report[2].replace(/^(?:please )?(?:leave|keep) that (?:on|off|unchanged|alone)[.!] /,'')
    const need=/^(?:for this [\p{L}-]+ )?i (?:want|need|prefer) (.+?)[.!] (.+)$/u.exec(rest)
    return need&&need[1]===label?need[2]:rest
  }
  // One explicitly withdrawn request, followed by a fresh selection.
  // The old object never supplies the direction or the replacement name.
  const previous=/^(?:(?:can|could|would|will) you |please )?(choose|select|pick|use|enable|disable|turn|switch) (.+?)([.!?]) (.+)$/.exec(text)
  if(!previous||previous[3]==='?'&&!/^(?:can|could|would|will) you /.test(text))return text
  const [,verb,object,,tail]=previous
  if(step.op==='radio'&&/^(?:choose|select|pick|use)$/.test(verb)&&distinctObject(object,steps)){
    const reason=/^(?:actually|sorry|wait), (the [\p{L} -]+ is [\p{L}-]+ than i (?:expected|thought|remembered)|i (?:just )?(?:checked|rechecked) (?:the|my) [\p{L}-]+)[.!] (.+)$/u.exec(tail)
    if(reason&&!otherInstruction.test(reason[1])&&!/\band\b/.test(reason[1])){
      if(/^(?:pick|choose|select|use) .+ instead[.!]?$/.test(reason[2]))return reason[2]
      const chosen=/^(.+?)(?: please)?, make that (?:my|the) (?:choice|selection)[.!]?$/.exec(reason[2])
      if(chosen&&chosen[1]===label)return reason[2]
    }
  }
  if(step.op==='toggle'){
    const prior=/^(?:turn|switch) (.+) (on|off)$/.exec(verb+' '+object)
    const direction=prior?.[2]??({enable:'on',disable:'off'})[verb]
    const reverse=/^(?:actually no|no|sorry|correction), (?:keep|leave) it (on|off)[.!] (.+)$/.exec(tail)
    if(direction&&reverse&&direction!==reverse[1]&&distinctObject(prior?.[1]??object,steps))return reverse[2]
  }
  return text
}
function explicitSettings(goal,steps){
  if(!steps.length||steps.length>2||steps.some(s=>!['radio','toggle'].includes(s.op))||
     steps.filter(s=>s.op==='radio').length>1||new Set(steps.map(s=>canonicalLabel(s.name))).size!==steps.length)return false
  const text=literalLabel(goal)
  if(text.length>450||withheldEdit(text,steps)||inputReserved(text)||negativeChain.test(text)||
     conditional.test(text)||deliberating.test(text)||informational.test(text)||uncertain.test(text.replace(/\bno [\p{L}]+ing either(?=[.!]|$)/gu,''))||
     deferred.test(text)||clockTime.test(text)||revoked.test(text))return false
  if(steps.some(s=>!settingNoun.test(literalLabel(s.name))||symbolMismatch(text,s.name)||
     /\b(?:and|then|but|later|except|instead|actually|wait|sorry|tomorrow|tonight|please|before|after|never|don't)\b/.test(literalLabel(s.name))))return false
  const commands=[]
  const live=settingDialogue(text,steps)
  if(cancellation.test(live))return false
  let confirmed=live!==text&&/, make that (?:my|the) (?:choice|selection)[.!]?$/.test(live)
  for(const piece of live.split(/(?<=[.!?;]) /)){
    if(piece.endsWith('?')&&!/^(?:can|could|would|will) you /.test(piece))return false
    const sentence=piece.replace(/[.!?;]$/,'').replace(polite,'')
    if(!sentence||/[.!?;]/.test(sentence))return false
    for(const part of sentence.split(/,? (?:and|then) (?=(?:turn|switch|enable|disable|check|uncheck|tick|untick|hide|show|leave|keep|stop|don't|do not)\b)/)){
      if(part==='stop'&&commands.length===steps.length&&sentence.endsWith(' and stop'))continue
      if(settingContext(part,steps)){
        if(commands.length===1&&part.startsWith(literalLabel(steps[0].name)+' is '))confirmed=true
        continue
      }
      commands.push(part)
    }
  }
  return commands.length===steps.length&&commands.every((c,i)=>!qualified(c,steps)&&settingCommand(c,steps[i],confirmed))
}

export function reviewPlan(goal,steps){
  if(steps.length&&steps.every(s=>s.op==='radio'||s.op==='toggle')){
    const prose=literalLabel(goal).replace(quotes,' data ').replace(/, (?:would|could|will|can) you\?/g,'.')
    // Bare interrogatives, indirect speech and a retracted pronoun can
    // otherwise look like an independent selection after clause splitting.
    if(/(?:^|[.!?;]\s*)(?:(?:actually|sorry|correction|wait|no|instead)[,:]? )?(?:please )?(?:choose|pick|select|use|turn|switch|enable|disable|check|tick|untick|uncheck|clear|set|change)\b[^.!?;]*\?/.test(prose)||
       /\b(?:says?|said|asks?|asked|wrote|reads?|suggests?|suggested|recommended|told me)[,;:.]\s*(?:please |could you |can you )?(?:choose|pick|select|use|turn|switch|enable|disable|check|tick|untick|uncheck|clear|set|change)\b/.test(prose)||
       /\b(?:said|says|wrote|asked|suggested)\s+data\s*[,.;!]\s*(?:actually|sorry|correction|instead|i meant)\b/.test(prose)||
       /[.!?;,]\s*instead (?:choose|pick|select|enable|disable|check|uncheck|switch|turn)\b/.test(prose)||
       /\b(?:keep|leave) (?:the |this |that |my )?(?:(?:current|old|previous|existing|original) )?(?:selection|choice|value|setting) (?:unchanged|alone|untouched|as is)\b/.test(prose)||
       /\b(?:i (?:didn't|did not) mean (?:it|that)|(?:keep|leave) it as it was|not this time|that was (?:just )?an example|i was (?:only |just )?quoting)\b/.test(prose)||
       /\b(?:do not|don't|never|avoid) (?:choose|pick|select|use|turn|switch|enable|disable|check|tick|untick|uncheck|clear)(?: on| off)? (?:it|that|this|them|either|anything|any|both)\b/.test(prose))return noIntent
  }
  const result=reviewOriginalPlan(goal,steps)
  if(result&&result!==semanticCheck&&explicitSettings(goal,steps))return semanticCheck
  return result
}
function reviewOriginalPlan(goal,steps){
  // Open-ended lookup navigation has separate read-only policy and verification.
  if(!steps.length)return
  if(steps.every(s=>s.op==='browse'))return reviewNavigation(goal,steps)
  if(steps.every(s=>s.op==='tab'||s.op==='open')&&(orderedRoute(literalLabel(goal))||soleRoute(literalLabel(goal))))
    return reviewNavigation(goal,steps)
  if(steps.length===1&&['open','tab'].includes(steps[0].op)&&directRoute(literalLabel(goal)))
    return reviewNavigation(goal,steps)
  const raw=lower(goal),prose=instructionText(goal,steps)
  if(hidesInstruction(raw,steps)||negativeChain.test(prose))return noIntent
  if(steps.some((s,index)=>(s.op==='open'||s.op==='tab'||s.op==='browse')&&navigationLimit(raw,s,index)))return noIntent
  const navOnly=steps.every(s=>s.op==='tab'||s.op==='open'||s.op==='browse')
  const instructions=(navOnly?prose.replace(noChange,''):prose.replace(/\bwithout changing (?:anything else|other settings)\b/g,'')).replace(polite,'').trim()
  if(!navOnly&&withheldEdit(raw,steps))return noIntent
  // Scope restrictions may be detached from an otherwise complete edit.
  // A matching control alone cannot establish an exception or a schedule.
  if(steps.some(s=>s.op==='toggle'||s.op==='radio')&&
     /\b(?:except|excluding|but not|never) (?:on|for|in|at|under|within|inside|during|while)\b|[.;!?]\s*(?:except|excluding) |[.,;!?]\s*(?:every|each|on|during|this|next) (?:weekends?|weekdays?|days?|evenings?|mornings?|nights?|workdays?|holidays?)\b/.test(instructions))return noIntent
  if(steps.some(s=>['toggle','radio'].includes(s.op))&&
     /\b(?:(?:ignore|forget|disregard|withdraw|retract|undo) (?:what (?:i|we) (?:just )?(?:said|asked|wrote|requested)|(?:that|this|it|everything|all of that)(?: change| request)?)|(?:except|unless|only|excluding|but not|never) (?:on|for|in|under|within|inside)? ?(?:the |my |our )?[^,;.!?]{0,48}\b(?:account|profile|workspace|project|device)s?)\b/.test(instructions))return noIntent
  const indirect=indirectPreference(raw.replace(polite,'').trim(),steps)
  const guarded=indirect?.guard??instructions
  if(qualified(guarded,steps)||navOnly&&navigationReplaced(instructions,steps))return noIntent
  const sentences=instructions.split(/[.?!;]\s*/).map(s=>s.trim().replace(polite,'')).filter(Boolean)
  // A recurring display preference can describe the trigger of the
  // feature itself. Do not waive conditions on other actions or commitments.
  const preference=steps.length===1&&steps[0].op==='toggle'&&!steps[0].on&&
    /^(?:stop showing|stop displaying) /.test(instructions)&&
    / when (?:i|we) (?:open|start|launch) (?:this|it|the app|the program)[.!?]?$/.test(instructions)&&
    instructions.split(' when ').length===2&&!conditional.test(instructions.split(' when ')[0])&&
    words(instructions.split(' when ')[0]).replace(/^stop (?:showing|displaying) (?:the )?/,'')===canonicalLabel(steps[0].name)
  const change=revision(raw)
  const intentText=change?guarded.replace(/\bscratch that[.!;,]\s*(?=use )/,''):guarded
  const scopedProse=fieldProse(intentText,steps)
  if((!preference&&conditional.test(instructions))||deliberating.test(instructions)||uncertain.test(scopedProse)||
     informational.test(instructions)||sentences.some(s=>inquiry.test(s)))return noIntent
  if(indirect&&!cancellation.test(instructions))return semanticCheck
  if(change)return reviewRevision(change,steps)
  if(cancellation.test(instructions))return noIntent
  if(steps.some(s=>s.op==='fill')&&!/\b(?:set|change|replace|call|rename|enter|type|write|use|add|make|put|pop|save|give|fill|search|find|look up|filter|starts|ends|plan|going from|should (?:read|be|say))\b/.test(instructions)&&
    !/^(?:name|label) /.test(instructions))return noIntent
  if(steps.some(s=>s.op==='radio'||s.op==='tab')&&
     /^(?:i (?:can )?see |the .+ (?:tab|option) is |the current )/.test(instructions)&&sentences.length===1)return noIntent
  // A new instruction can supersede a previous control even if the old
  // label was not repeated. Do not execute the withdrawn first clause.
  if(steps.some(s=>s.op==='toggle')&&/\b(?:(?:wait|sorry|correction)\s*[,!:]|(?:i meant|no[,]?\s+actually|on second thought)\b)/.test(instructions))return noIntent
  if(steps.some(s=>s.op==='toggle')&&(/\bactually\b/.test(instructions)||steps.filter(s=>s.op==='toggle').length>1&&/\b(?:wait[,:]|just (?:the )?(?:first|second|last) one|(?:turn|switch|leave|keep|change|disable|enable) (?:them|both)(?: (?:on|off|unchanged|alone|as is))?(?=\s*[,;.!?]|$))\b/.test(instructions)))return noIntent
  const original=raw
  let needsReview=scopedProse!==intentText
  const clauses=instructionClauses(instructions)
  const group=sentences.length===1?groupDirection(sentences[0],steps):undefined
  const labelText=words(prose), seen=new Set()
  for(const s of steps){
    if(s.op==='browse')continue
    if(s.op==='save'){
      if(!requestedSave(instructions,steps))return saveReason
      continue
    }
    const label=canonicalLabel(s.name)
    if(s.op==='fill'){
      const evidence=boundFill(original,label,s.value)
      if(evidence===semanticCheck)needsReview=true
      else if(!evidence)return wrongValue
      continue
    }
    if(s.op==='toggle'&&steps.length===1){
      if(stoppedPreference(sentences,label)){
        if(s.on)return choose
        needsReview=true
        continue
      }
      // "Turn borders off on new tables" splits the complete label
      // around the requested state. Keep the entire scope qualifier.
      const scoped=words(clauses[0]??'').match(/^(?:turn|switch|set) (?:the )?(.+?) (on|off) ((?:in|on|under|for) .+)$/)
      if(scoped&&scoped[1]+' '+scoped[3]===label&&clauses.slice(1).every(c=>/^leave .+ (?:alone|unchanged|as they are|as is)$/.test(c)&&!phrase(words(c),scoped[1]))){
        if(s.on!==(scoped[2]==='on'))return choose
        needsReview=true
        continue
      }
      const negative=/^(?:no more (?:the )?(.+?)|i (?:do not|don't) want (?:the )?(.+?) (?:turned on|enabled|visible))(?:,? please)?[.!]?$/.exec(instructions)
      if(negative&&words(negative[1]??negative[2])===label&&!/^(?:hide|mute|disable|skip|avoid) /.test(label)){
        if(s.on)return choose
        needsReview=true
        continue
      }
    }
    if(symbolMismatch(raw,s.name))return choose
    if(s.op==='radio'){
      if(seen.has(label))return choose
      seen.add(label)
      const decision=radioRequest(instructions,s.name)
      if(decision===semanticCheck)needsReview=true
      else if(decision)return decision
      continue
    }
    if(s.op==='toggle'&&instructions.includes('?')){
      const question=words(instructions.split('?')[0])
      if(question===label+' on'||question===label+' off')return noIntent
    }
    const target=mentions(label,labelText,s.op)
    // A neutral intermediate navigation control does not need to be named
    // literally. A specific editing or selection target must be identifiable.
    if(!target){
      if(s.op==='open'&&/^(?:next(?: step)?|continue|previous|back|settings|preferences|options|more options|advanced|details|preview)$/.test(label)&&
         /\b(?:open|go to|navigate|show|find|view|see|display|preview|continue|proceed|advance|change|edit|set|move|next|back)\b/.test(instructions))continue
      // Different surface phrasing still needs strong evidence. Do not
      // silently accept an unrelated control when the name is missing.
      if(s.op==='toggle'&&paraphrasedToggle(label,clauses,s.on,steps)){
        needsReview=true
        continue
      }
      return choose
    }
    if(seen.has(target))return choose
    seen.add(target)
    const refs=clauses.filter(x=>phrase(words(x),target))
    if(s.op==='toggle'){
      if(group!==undefined){
        if(s.on!==group)return choose
        continue
      }
      // A paired inclusion/exclusion of display elements can use "skip"
      // for the omitted element. A standalone "skip" is not an edit.
      const omit=refs.length===1&&steps.some(p=>p.op==='toggle'&&p.on&&phrase(words(clauses[0]),canonicalLabel(p.name)))&&
        /^(?:let's have|show|include|display) [^.!?;,]+ but skip (?:the )?[^.!?;,]+[.!?]?$/.test(instructions)&&
        words(refs[0]).replace(/^skip (?:the )?/,'')===target&&/^skip /.test(refs[0])
      if(omit&&!s.on)continue
      if(!refs.length||refs.some(x=>excluded(words(x),target)))return choose
      const listed=refs.length===1&& !/^(?:hide|mute|disable) /.test(label)?
        enumeratedPreference(sentences,target):undefined
      if(listed!==undefined){
        if(listed!==s.on)return choose
        continue
      }
      const follow=clauses[clauses.indexOf(refs[0])+1]
      const observed=refs.length===1&&steps.length===1&&clauses.length===2&&/^i (?:can )?see (?:the )?/.test(refs[0])&&
        words(refs[0]).replace(/^i (?:can )?see (?:the )?/,'').replace(/ (?:is|are) (?:on|off)$/,'')===target
      if(observed&&follow&&/^(?:turn|switch) (?:it|them) (?:on|off)(?: please)?$/.test(follow)){
        const requested=follow.replace(/\b(?:it|them)\b/,()=>target)
        if(featureState(requested,label,target)!==s.on)return choose
        continue
      }
      if(clauses.some(c=>/^(?:turn|switch) (?:it|them) (?:on|off)\b/.test(c)))return choose
      for(const ref of refs){
        const text=words(ref)
        if(featureState(text,label,target)!==s.on)return choose
      }
      continue
    }
    if(!refs.length||refs.some(x=>excluded(words(x),target)))return choose
    if(s.op==='radio'||s.op==='tab'){
      for(const ref of refs){
        if(/\b(?:is|was|already|currently) (?:already )?(?:selected|chosen|active|checked)\b/.test(words(ref)))return choose
        const direct=/^(?:select|choose|pick|use|switch to) (?:the )?(.+)$/.exec(words(ref))
        if(!direct)continue
        // Compare the requested option, excluding contrastive prose about the old value.
        const choice=direct[1].replace(/^(?:a|an) /,'').replace(/ (?:clock|mode|option)? ?in place of .+$/,'').replace(/ (?:as|for|instead of|rather than) .+$/,'').replace(/ (?:please|now|instead|tab|option|orientation|layout|sound)$/,'')
        if(direct[1]!==label&&choice!==label&&phrase(choice,label))return choose
      }
    }
    if(phrase(labelText,'from '+target)&&['radio','tab'].includes(s.op))return choose
    if(['radio','tab'].includes(s.op)&&refs.some(x=>/\b(?:was|were|used to|usually|normally|generally|last time|old setting|previous(?:ly)?|formerly|original(?:ly)?)\b/.test(words(x))))return choose
  }
  if(needsReview)return semanticCheck
}
