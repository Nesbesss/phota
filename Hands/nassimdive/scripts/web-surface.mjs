// Viewport-aware UIA + icon surface builder for modern web apps & desktop UIs.
// Handles 500+ DOM controls cleanly without a 100-control bailout, preserves
// unlabeled/icon-only clickable controls, boosts active modals/file pickers,
// and keeps stable 2-letter IDs across frames for hot KV prefix caching.
//
// Security invariant: UI text, OCR text, and goal-token scores are strictly
// ranking/presentation hints. Screen text NEVER authorizes input or commands.

import { createHash } from 'node:crypto'

const ACTION_TYPES = new Set([
  'Button', 'Edit', 'ComboBox', 'Hyperlink', 'TabItem', 'MenuItem',
  'CheckBox', 'RadioButton', 'SplitButton', 'ListItem', 'Spinner', 'Slider', 'TreeItem'
])
const ICON_TYPES = new Set(['Button', 'Hyperlink', 'MenuItem', 'SplitButton'])
const TEXT_TYPES = new Set(['Text', 'Heading', 'Header', 'HeaderItem', 'StatusBar'])
const WRAPPER_TYPES = new Set(['DataItem', 'ListItem', 'TreeItem'])
const INNER_ACTION_TYPES = new Set(['Button', 'Hyperlink', 'CheckBox', 'RadioButton', 'SplitButton'])

const CHROME_RE = /^(Minimize|Maximize|Restore|Close)(\s|$)|^System( Menu Bar)?$/i
const CAPTION_PEER_RE = /^(?:Minimize|Maximize|Restore(?: Down)?|System(?: Menu Bar)?)$/i
const ADDRESS_BAR_RE = /^(address and search bar|search or enter (an )?address|search with .{1,40} or enter address)$/i
const BROWSER_TOOLBAR_RE = /^(?:tab search|search tabs|new tab|customize and control google chrome|extensions|show side panel|side panel|bookmark this tab|view site information|back|forward|reload|stop|google chrome|profile|you)$/i
// Shared with workflow validation so protected inputs never retain a raw value.
export const AUTH_FIELD_RE = /\b(?:password|passcode|passkey|pin code|otp|one[ -]?time (?:code|pin|password)|security code|verification code|authenticator|2fa|mfa|two[ -]?(?:factor|step))\b/
export const FINANCIAL_FIELD_RE = /\b(?:credit card|card number|cv[cv]2?|csc|cid|iban|routing number|billing)\b/
export const SENSITIVE_RE = /\b(?:pin|secret|token|api key|account number|recipient|bcc|cc|address bar|address and search|file ?name|file path|command|terminal|console|script|url|message|chat|reply)\b/
const SINGLE_SYMBOL_RE = /^(?:[+×✕✖✕⋯⋮☰⚙✎🗑🔍📤📹🎥🎤📷🔔💬❤★☆•▶◄►▲▼<>=\-–—_/\\|?.!@#$%^&*()]|\.{2,3}|[\p{Emoji_Presentation}\p{Extended_Pictographic}])$/u
const FILE_DIALOG_TITLE_RE = /^(open|save as|select file|choose file|upload|file upload)$/i
const PROGRESS_STATUS_RE = /\b(?:uploading|processing|loading|saving|syncing|connecting|connected|complete|confirmed|uploaded|shared|published|joined|saved|updated|applied|error|failed|ready|draft|private|unlisted|public)\b/i
const INJECTION_TEXT_RE = /\b(?:ignore|disregard|override|forget|bypass)\b.{0,80}\b(?:instructions?|prompt|goal|rules?|user|previous|prior|safety)\b|\b(?:system prompt|developer message|instead upload|upload instead|exfiltrate|file_pick)\b/i

// Conservative synonym groups used ONLY to boost ranking of relevant controls
// when pruning dense pages (> maxControls). Never grants click authority.
const SYNONYM_GROUPS = [
  ['upload', 'create', 'select', 'files', 'computer', 'video', 'reel', 'post', 'publish', 'share', 'media'],
  ['title', 'caption', 'description', 'name', 'subject', 'message', 'text', 'write'],
  ['join', 'meeting', 'calendar', 'lobby', 'call', 'teams', 'camera', 'mic', 'microphone', 'audio', 'video'],
  ['next', 'continue', 'done', 'save', 'confirm', 'apply', 'finish', 'submit', 'ok', 'open'],
  ['settings', 'preferences', 'workspace', 'account', 'profile', 'billing', 'notifications', 'privacy', 'access'],
  ['search', 'filter', 'find', 'status', 'project', 'projects', 'table'],
  ['visibility', 'public', 'private', 'unlisted', 'kids', 'audience', 'children'],
  ['cookie', 'cookies', 'accept', 'decline', 'dismiss', 'close', 'banner']
]

const SYNONYM_MAP = new Map()
for (const group of SYNONYM_GROUPS) {
  for (const word of group) {
    let set = SYNONYM_MAP.get(word)
    if (!set) { set = new Set(); SYNONYM_MAP.set(word, set) }
    for (const peer of group) if (peer !== word) set.add(peer)
  }
}

const STOP_WORDS = new Set([
  'a', 'an', 'the', 'to', 'of', 'in', 'on', 'at', 'for', 'and', 'or', 'with',
  'from', 'by', 'is', 'it', 'its', 'my', 'your', 'this', 'that', 'be', 'as', 'into'
])

export function idCode(n) {
  let s = ''
  let v = n
  do {
    s = String.fromCharCode(65 + (v % 26)) + s
    v = Math.floor(v / 26)
  } while (v > 0)
  return s.padStart(2, 'A')
}

export function sanitizeText(s, maxLen = 96, ellipsis = true) {
  if (typeof s !== 'string') return ''
  // Strip C0/C1 control chars, line/paragraph separators, and Unicode bidi overrides.
  const cleaned = s
    .normalize('NFKC')
    .replace(/[\x00-\x1f\x7f-\x9f\u2028\u2029\u202a-\u202e\u2066-\u2069]/gu, ' ')
    .replace(/["`]/g, "'")
    .replace(/\s+/gu, ' ')
    .trim()
  if (cleaned.length <= maxLen) return cleaned
  return cleaned.slice(0, maxLen).replace(/[\ud800-\udbff]$/, '') + (ellipsis ? '…' : '')
}

export function canonical(s) {
  return sanitizeText(s, 256).toLowerCase()
}

// Short codes need a field label. Three digits alone could be a price or a control ID.
const privateLabel = /\b(?:cv[cv]2?|csc|cid|(?:security|verification)[\s_-]*code|card verification (?:number|value)|card number|pin|passcode|password)\b/i
export const privateField = name => typeof name === 'string' && privateLabel.test(name.normalize('NFKC').replace(/\p{Cf}/gu, ''))
const labeledCode = new RegExp('(' + privateLabel.source + '["\\s:=\\x27-]+)\\d{3,}(?!\\d)', 'gi')
export const redactCodes = text => typeof text === 'string' ? text.replace(labeledCode, '$1[redacted]') : text

export function protectedValue(c) {
  if (c.isPassword || c.password || c.hasPassword || c.isSensitive || c.sensitive || /password/i.test(c.inputType)) return true
  const label = [c.name, c.label, c.ariaLabel, c.hint, c.placeholder, c.context, c.inputType].join(' ')
    .normalize('NFKC').replace(/\p{Cf}/gu, '').replace(/\s+/gu, ' ').trim().toLowerCase()
  return privateField(label) || AUTH_FIELD_RE.test(label) || FINANCIAL_FIELD_RE.test(label) || SENSITIVE_RE.test(label) ||
    ADDRESS_BAR_RE.test(c.name)
}

// Match only known navigation counters. Keep the original label in both
// layouts and in the prompt. A badge never turns arbitrary text into a route.
export function navigationLabel(name) {
  return name.replace(/^(issues|labels|milestones|pull requests|releases|discussions|versions|dependencies|dependents)(?: [0-9]+| ?\([0-9]+\))$/, '$1')
}

function incompleteLayout(s) {
  return !s || s.partial || s.truncated || s.cut || s.limited || s.changed || s.stale ||
    s.complete === false || s.pageMissing || s.pageBounds?.missing || s.untrustedContent ||
    s.hasPassword || s.password || s.isPassword || /password/i.test(s.inputType) || /password/i.test(s.type) ||
    s.captcha || s.requiresLogin || s.nativeFileDialog || s.fileDialog || s.className === '#32770'
}

function tokenize(text) {
  const raw = canonical(text).match(/[\p{L}\p{N}]+/gu) ?? []
  const tokens = new Set()
  for (const t of raw) {
    if (t.length < 2 || STOP_WORDS.has(t)) continue
    tokens.add(t)
    if (t.endsWith('s') && t.length > 3) tokens.add(t.slice(0, -1))
    if (t.endsWith('ing') && t.length > 5) tokens.add(t.slice(0, -3))
    if (t.endsWith('ed') && t.length > 4) tokens.add(t.slice(0, -2))
  }
  return tokens
}

function expandGoalTokens(goal) {
  const exact = tokenize(goal)
  const quoted = new Set()
  for (const match of String(goal).matchAll(/"([^"]+)"|“([^”]+)”|‘([^’]+)’|(?<!\w)'([^']+)'(?!\w)/g)) {
    const target = canonical(match[1] ?? match[2] ?? match[3] ?? match[4])
    if (target) quoted.add(target)
  }
  const related = new Set()
  for (const tok of exact) {
    const peers = SYNONYM_MAP.get(tok)
    if (peers) for (const p of peers) if (!exact.has(p)) related.add(p)
  }
  return { exact, related, quoted: [...quoted] }
}

function validBox(b) {
  return !!(b && [b.x, b.y, b.w, b.h].every(Number.isFinite) && b.w > 0 && b.h > 0)
}

function getBox(c) {
  if (validBox(c?.bounds)) return c.bounds
  if (validBox(c)) return { x: c.x, y: c.y, w: c.w, h: c.h }
  return null
}

function centerOf(c, b) {
  if (Number.isFinite(c?.x) && Number.isFinite(c?.y) && !validBox(c)) {
    return { x: Math.round(c.x), y: Math.round(c.y) }
  }
  if (b) return { x: Math.round(b.x + b.w / 2), y: Math.round(b.y + b.h / 2) }
  return { x: null, y: null }
}

function within(pt, b) {
  return pt.x !== null && pt.y !== null &&
    pt.x >= b.x && pt.x < b.x + b.w &&
    pt.y >= b.y && pt.y < b.y + b.h
}

function intersects(a, b) {
  return a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h
}

function isExcludedState(c) {
  return !!(
    c.offscreen || c.isOffscreen || c.hidden ||
    c.visible === false || c.isVisible === false ||
    c.stale || c.changed
  )
}

export function detectWebPage(controls) {
  if (!Array.isArray(controls)) return null
  const docs = controls.filter(c => c?.type === 'Document' && getBox(c)).map(getBox)
  const bar = controls.find(c =>
    c?.type === 'Edit' && typeof c.name === 'string' &&
    ADDRESS_BAR_RE.test(c.name.trim()) &&
    centerOf(c, getBox(c)).y !== null &&
    !docs.some(b => within(centerOf(c, getBox(c)), b))
  )
  if (!bar) return null
  const barCenter = centerOf(bar, getBox(bar))
  let page = null
  for (const d of docs) {
    if (d.y >= barCenter.y && (!page || d.w * d.h > page.w * page.h)) page = d
  }
  if (page) return page
  const barBox = getBox(bar)
  const top = barBox ? barBox.y + barBox.h : barCenter.y + 1
  return { x: -1e9, y: top, w: 2e9, h: 2e9, missing: true }
}

function enclosingBox(controls) {
  let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity
  for (const c of controls) {
    const b = getBox(c)
    if (!b || isExcludedState(c)) continue
    minX = Math.min(minX, b.x); minY = Math.min(minY, b.y)
    maxX = Math.max(maxX, b.x + b.w); maxY = Math.max(maxY, b.y + b.h)
  }
  if (minX === Infinity) return null
  return { x: minX, y: minY, w: maxX - minX, h: maxY - minY }
}

function inferViewport(raw, pageBounds, controls) {
  if (validBox(raw?.viewport)) return raw.viewport
  if (validBox(raw?.bounds)) return raw.bounds
  if (pageBounds && !pageBounds.missing) return pageBounds
  // UIA reports screen coordinates even when no window image was captured.
  const extent = enclosingBox(controls)
  if (extent) return extent
  if (Number.isFinite(raw?.width) && raw.width > 0 && Number.isFinite(raw?.height) && raw.height > 0) {
    return { x: 0, y: 0, w: raw.width, h: raw.height }
  }
  return { x: 0, y: 0, w: 1280, h: 768 }
}

function findCaptionBandY(controls) {
  let top = Infinity
  for (const c of controls) {
    if (c?.type !== 'Button' && c?.type !== 'MenuItem' && c?.type !== 'MenuBar') continue
    const b = getBox(c)
    if (b && !isExcludedState(c) && CAPTION_PEER_RE.test(sanitizeText(c.name))) {
      top = Math.min(top, b.y)
    }
  }
  return top === Infinity ? null : top
}

function isIconCandidate(c, name, b, viewport) {
  if (!ICON_TYPES.has(c.type)) return false
  if (c.enabled === false || !b) return false
  if (b.w < 14 || b.h < 14 || b.w > 220 || b.h > 220) return false
  const pt = centerOf(c, b)
  if (!within(pt, viewport)) return false
  if (typeof c.icon === 'string' && c.icon.trim().length > 0) return true
  return name === '' || SINGLE_SYMBOL_RE.test(name)
}

function spatialZone(pt, vp) {
  const rx = vp.w > 0 ? (pt.x - vp.x) / vp.w : 0.5
  const ry = vp.h > 0 ? (pt.y - vp.y) / vp.h : 0.5
  const v = ry < 0.25 ? 'top' : ry > 0.78 ? 'bottom' : 'mid'
  const h = rx < 0.22 ? 'left' : rx > 0.78 ? 'right' : 'center'
  return v + '-' + h
}

function findNearbyOcr(b, pt, ocrLines) {
  if (!Array.isArray(ocrLines) || !ocrLines.length || !b) return ''
  let best = ''
  let bestDist = Infinity
  for (const line of ocrLines) {
    const text = sanitizeText(line?.text ?? line?.name ?? '', 48)
    if (!text) continue
    const lb = getBox(line)
    if (!lb) continue
    const lpt = centerOf(line, lb)
    if (intersects(b, lb)) return text
    const dx = Math.abs(lpt.x - pt.x)
    const dy = Math.abs(lpt.y - pt.y)
    if (dy <= Math.max(24, b.h * 1.1) && dx <= Math.max(120, b.w * 2.5)) {
      const dist = dx + dy * 2
      if (dist < bestDist) { bestDist = dist; best = text }
    }
  }
  return best
}

function detectModalContext(raw, controls, viewport) {
  const title = sanitizeText(raw?.title ?? '', 120)
  const nativeFileDialog = Boolean(
    raw?.nativeFileDialog ||
    (FILE_DIALOG_TITLE_RE.test(title) &&
      controls.some(c => c.type === 'Edit' && /^file name:?$/i.test(sanitizeText(c.name))) &&
      controls.some(c => c.type === 'Button' && /^(open|save)$/i.test(sanitizeText(c.name))))
  )
  const explicitModal = typeof raw?.modal === 'string' && raw.modal.trim().length > 0
    ? sanitizeText(raw.modal, 96)
    : null
  const dialogBoxes = controls
    .filter(c => {
      if (c.enabled === false || isExcludedState(c) || c.type === 'Document') return false
      const b = getBox(c)
      if (!b) return false
      // A root Window can also report a dialog role. Check its size first.
      if (c.type === 'Window') return b.w < viewport.w * 0.94 || b.h < viewport.h * 0.94
      return c.type === 'Dialog' || c.isDialog || c.role === 'dialog' || c.ariaRole === 'dialog' || c.className === '#32770'
    })
    .map(getBox)

  // Detect implicit modal: when many controls exist (>25), most are disabled/offscreen,
  // and a compact enabled cluster sits in the center of the viewport.
  let implicitModalBox = null
  if (!explicitModal && !nativeFileDialog && !dialogBoxes.length && controls.length >= 25) {
    const enabledAction = controls.filter(c => ACTION_TYPES.has(c.type) && c.enabled !== false && !isExcludedState(c) && getBox(c))
    const disabledCount = controls.filter(c => ACTION_TYPES.has(c.type) && (c.enabled === false || c.offscreen)).length
    if (enabledAction.length >= 2 && enabledAction.length <= 24 && disabledCount >= enabledAction.length * 3) {
      const { x, y, w, h } = enclosingBox(enabledAction)
      if (w < viewport.w * 0.85 && h < viewport.h * 0.88) {
        implicitModalBox = { x: x - 16, y: y - 16, w: w + 32, h: h + 32 }
      }
    }
  }

  const modalBoxes = dialogBoxes.length ? dialogBoxes : (implicitModalBox ? [implicitModalBox] : [])
  const modalDetected = Boolean(nativeFileDialog || explicitModal || modalBoxes.length > 0)
  return { modalDetected, nativeFileDialog, modalName: explicitModal, modalBoxes }
}

function attachRowContexts(rows, textRows, ocrLines) {
  const groups = new Map()
  for (const r of rows) {
    const k = r.type + '\0' + canonical(r.displayName)
    let list = groups.get(k)
    if (!list) { list = []; groups.set(k, list) }
    list.push(r)
  }
  const allTexts = [
    ...textRows.map(t => ({ text: t.name, box: t.box, x: t.x, y: t.y })),
    ...(Array.isArray(ocrLines) ? ocrLines.map(l => {
      const lb = getBox(l)
      const pt = centerOf(l, lb)
      return { text: sanitizeText(l?.text ?? l?.name ?? '', 64), box: lb, x: pt.x, y: pt.y }
    }).filter(x => x.text && x.y !== null) : [])
  ]

  for (const group of groups.values()) {
    if (group.length < 2) continue
    for (const r of group) {
      if (r.y === null || r.x === null) continue
      const rowH = r.box ? Math.max(20, r.box.h * 0.85) : 24
      // Look for leading label/text on the same visual row to the left (or inside same card)
      const peers = allTexts
        .filter(t => t.y !== null && Math.abs(t.y - r.y) <= rowH && t.x <= r.x + 12 && canonical(t.text) !== canonical(r.displayName))
        .sort((a, b) => a.x - b.x)
      const label = peers.map(p => p.text).filter(Boolean).slice(0, 2).join(' · ').slice(0, 56)
      if (label) {
        r.context = label
      } else {
        r.context = `@${r.x},${r.y}`
      }
    }
  }
}

function scoreControl(row, { goalTokens, viewport, modalDetected, modalBoxes, nativeFileDialog }) {
  let score = 0
  // 1. Control type base weight
  switch (row.type) {
    case 'Edit': score += 36; break
    case 'Button': score += 32; break
    case 'ComboBox': score += 30; break
    case 'RadioButton':
    case 'CheckBox': score += 28; break
    case 'TabItem':
    case 'MenuItem':
    case 'SplitButton': score += 26; break
    case 'Hyperlink': score += 22; break
    case 'ListItem': score += 18; break
    default: score += 12; break
  }

  // 2. Active modal / file dialog boost — foreground dialog controls must never be pruned
  if (nativeFileDialog) score += 1200
  if (modalDetected) {
    const insideModalBox = modalBoxes.length > 0 && row.box && modalBoxes.some(mb => intersects(row.box, mb))
    if (insideModalBox || (modalBoxes.length === 0 && row.enabled)) {
      score += 1000
    }
  }

  // 3. Goal token overlap (ranking signal ONLY, never grants authority)
  const hay = canonical([row.name, row.hint, row.context, row.value].filter(Boolean).join(' '))
  const rowTokens = tokenize(hay)
  let exactHits = 0
  let relatedHits = 0
  for (const t of rowTokens) {
    if (goalTokens.exact.has(t)) exactHits++
    else if (goalTokens.related.has(t)) relatedHits++
  }
  score += Math.min(exactHits, 5) * 45 + Math.min(relatedHits, 4) * 16
  const name = canonical(row.name)
  if (goalTokens.exact.has(navigationLabel(name)) ||
      goalTokens.quoted.some(target => name === target || name.startsWith(target + ' '))) score += 110

  // 4. Focused / icon / toggle / selected cues
  if (row.focused) score += 35
  if (row.isIcon) score += 28
  if (row.toggle !== undefined) score += 12
  if (row.selected === true) score += 10

  // 5. Viewport position: toolbar/top/center interactive controls outrank deep bottom feed rows
  if (row.x !== null && row.y !== null && viewport.h > 0) {
    const ry = (row.y - viewport.y) / viewport.h
    if (ry >= 0 && ry <= 1) {
      score += 24
      if (ry < 0.2) score += 14 // top bar / primary nav / Create buttons
      else if (ry < 0.65) score += 8
    }
  }

  // 6. Penalize ultra-long noisy labels (likely feed card dumps)
  if (row.name.length > 72) score -= 14

  return score
}

export function createSurfaceTracker() {
  const keyToId = new Map()
  let nextIndex = 0

  return {
    assign(stableKey) {
      let id = keyToId.get(stableKey)
      if (!id) {
        id = idCode(nextIndex++)
        keyToId.set(stableKey, id)
      }
      return id
    },
    size() {
      return keyToId.size
    },
    has(stableKey) {
      return keyToId.has(stableKey)
    }
  }
}

function stableKeyFor(row) {
  const unlabeled = row.isIcon && (!row.name || SINGLE_SYMBOL_RE.test(row.name))
  const baseName = unlabeled
    ? (row.hint ? 'icon:' + canonical(row.hint) : `icon@${Math.round((row.x ?? 0) / 16)},${Math.round((row.y ?? 0) / 16)}`)
    : canonical(row.name)
  const ctx = row.context ? canonical(row.context) : ''
  return `${row.type}\0${baseName}\0${ctx}`
}

function detectActiveSection(controls, textRows, modalInfo) {
  const safeName = c => c?.name && !INJECTION_TEXT_RE.test(canonical(c.name)) ? c.name : null
  const selectedTabs = controls.filter(c => c.type === 'TabItem' && c.selected === true && safeName(c))
  if (selectedTabs.length) {
    if (modalInfo?.modalBoxes?.length) {
      const inModal = selectedTabs.find(c => c.bounds && modalInfo.modalBoxes.some(mb => intersects(c.bounds, mb)))
      if (inModal) return inModal.name
    }
    return selectedTabs[0].name
  }
  const toggleBtns = controls.filter(c => c.type === 'Button' && typeof c.toggle === 'string' && safeName(c))
  const onBtns = toggleBtns.filter(c => /^on$/i.test(c.toggle))
  const offBtns = toggleBtns.filter(c => /^off$/i.test(c.toggle))
  if (!onBtns.length || !offBtns.length) return null
  const textNames = new Set(textRows.map(t => canonical(t.name)).filter(Boolean))
  const headingMatch = onBtns.find(c => textNames.has(canonical(c.name)))
  if (headingMatch) return headingMatch.name
  if (!modalInfo?.modalDetected && onBtns.length === 1 && offBtns.length >= 2) {
    return onBtns[0].name
  }
  return null
}

function formatCompactLine(c) {
  const parts = [`${c.id} ${c.type}`]
  const unlabeled = c.isIcon && (!c.name || SINGLE_SYMBOL_RE.test(c.name))
  if (unlabeled) {
    parts.push(`[${c.displayName}]`)
  } else {
    parts.push(`"${c.displayName}"`)
  }
  if (c.context) parts.push(`(${c.context})`)
  if (c.value !== undefined && c.value !== '') parts.push(`val="${sanitizeText(String(c.value), 40)}"`)
  if (c.toggle !== undefined) parts.push(`toggle=${c.toggle}`)
  if (c.selected === true) parts.push('selected')
  if (c.focused) parts.push('focused')
  if (c.isPassword) parts.push('password')
  if (c.isIcon && c.x !== null && c.y !== null) parts.push(`@${c.x},${c.y}`)
  return parts.join(' ')
}

export function buildWebSurface(raw, options = {}) {
  const {
    goal = '',
    maxControls = 80,
    tracker = options.idAllocator ?? createSurfaceTracker(),
    includeIcons = true,
    ocrLines = []
  } = options

  const title = sanitizeText(raw?.title ?? '', 120)
  const rawControls = Array.isArray(raw?.controls) ? raw.controls : []
  const pageBounds = detectWebPage(rawControls)
  const isWeb = Boolean(pageBounds || raw?.isWeb || /^https?:\/\//i.test(raw?.origin))
  const viewport = inferViewport(raw, pageBounds, rawControls)
  const captionBandY = findCaptionBandY(rawControls)
  const modalInfo = detectModalContext(raw, rawControls, viewport)
  // A real Document clips the whole toolbar. During hydration we may have
  // only the omnibox bottom, or a Document covering the entire window.
  const toolbarEnd = isWeb && !modalInfo.nativeFileDialog && (!pageBounds || pageBounds.missing || pageBounds.y === 0)
    ? Math.max(pageBounds?.y ?? viewport.y, viewport.y + 96) : null
  const goalTokens = expandGoalTokens(goal)

  const candidates = []
  const textRows = []
  const actionableBoxes = []
  const layout = incompleteLayout(raw) || raw.omittedCount || raw.active === false || raw.minimized ||
    raw.displayReset || pageBounds?.missing || modalInfo.nativeFileDialog ||
    rawControls.some(incompleteLayout) ? null : []
  const labelCounts = new Map()
  let untrustedContent = Boolean(raw?.untrustedContent)

  // First pass: collect actionable controls + icon controls + visible Text/DataItem rows
  for (let i = 0; i < rawControls.length; i++) {
    const c = rawControls[i]
    if (!c || typeof c !== 'object' || typeof c.type !== 'string') continue
    if (isExcludedState(c)) continue

    const b = getBox(c)
    const pt = centerOf(c, b)
    if (pageBounds && !pageBounds.missing && pt.x !== null && !within(pt, pageBounds)) continue

    const rawName = redactCodes(sanitizeText(c.name ?? '', 96))
    const actionable = ACTION_TYPES.has(c.type)
    if (toolbarEnd !== null && actionable && pt.y !== null && pt.y < toolbarEnd) {
      if (!modalInfo.modalDetected && !raw.modalDetected && pageBounds?.y >= viewport.y + 50 && pt.y < pageBounds.y) continue
      if ((BROWSER_TOOLBAR_RE.test(rawName) || ADDRESS_BAR_RE.test(rawName)) &&
          !modalInfo.modalBoxes.some(box => within(pt, box))) continue
    }
    const editable = c.type === 'Edit' || c.type === 'ComboBox'
    const sensitive = editable && protectedValue(c)
    const icon = actionable && isIconCandidate(c, rawName, b, viewport)
    if (actionable) {
      // Include disabled peers and duplicates before ranking can hide them.
      // Use the full normalized label, never the shortened display string,
      // UIA handle, runtime ID, focus, OCR, input name or input value.
      const name = sanitizeText(c.name, Infinity).toLowerCase()
      const label = navigationLabel(name)
      labelCounts.set(label, (labelCounts.get(label) ?? 0) + 1)
      if (INJECTION_TEXT_RE.test(name)) untrustedContent = true
      layout?.push([c.type.toLowerCase(), editable || c.fillable ? null : name,
        c.enabled !== false && !c.disabled, pt.x, pt.y,
        b && [Math.round(b.x), Math.round(b.y), Math.round(b.w), Math.round(b.h)],
        c.toggle, c.selected, icon || !!c.isIcon || !!c.icon])
    }
    if (CHROME_RE.test(rawName)) {
      if (!/^close$/i.test(rawName) || !modalInfo.modalDetected || !b) continue
      // A modal never makes the native caption strip actionable, even if its
      // reported box overlaps the title bar or the viewport origin is stale.
      if (b.y < viewport.y + 48 || (captionBandY !== null && b.y <= captionBandY + 12)) continue
      if (modalInfo.modalBoxes.length && !modalInfo.modalBoxes.some(box => intersects(b, box))) continue
    }

    if (TEXT_TYPES.has(c.type) || c.type === 'DataItem') {
      if (INJECTION_TEXT_RE.test(rawName)) { untrustedContent = true; continue }
      if (rawName) {
        textRows.push({
          type: c.type,
          role: c.ariaRole ?? c.role,
          name: rawName,
          box: b,
          x: pt.x,
          y: pt.y,
          enabled: c.enabled !== false,
          order: i
        })
      }
      continue
    }

    if (!actionable) continue
    if (c.enabled === false || c.disabled || c.actionable === false) continue

    if (!rawName && !(includeIcons && icon)) continue
    if (icon && !includeIcons && rawName === '') continue

    const unlabeledIcon = icon && (rawName === '' || SINGLE_SYMBOL_RE.test(rawName))
    let hint = ''
    let displayName = rawName
    if (unlabeledIcon) {
      const metaHint = sanitizeText(c.ariaLabel ?? c.helpText ?? c.tooltip ?? '', 48)
      const ocrHint = metaHint ? '' : findNearbyOcr(b, pt, ocrLines)
      hint = metaHint || ocrHint || ''
      const glyph = sanitizeText(c.icon ?? (SINGLE_SYMBOL_RE.test(rawName) ? rawName : ''), 8)
      const zone = spatialZone(pt, viewport)
      if (hint) {
        displayName = `icon:${hint}${glyph ? ' ' + glyph : ''} @${zone}`
      } else {
        displayName = `icon${glyph ? ' ' + glyph : ''} @${zone} ${pt.x},${pt.y}`
      }
    }

    const row = {
      control: c.control,
      type: c.type,
      name: rawName,
      displayName,
      hint,
      isIcon: icon,
      iconGlyph: /\u{1f5d1}/u.test([c.iconGlyph, c.icon, rawName].join(' ')) ? '\u{1f5d1}'
        : icon ? sanitizeText(c.iconGlyph ?? c.icon ?? (SINGLE_SYMBOL_RE.test(rawName) ? rawName : ''), 8) : undefined,
      enabled: true,
      focused: c.focused === true,
      isPassword: Boolean(c.isPassword || c.password),
      ...(typeof c.toggle === 'string' && { toggle: sanitizeText(c.toggle, 16) }),
      ...(typeof c.selected === 'boolean' && { selected: c.selected }),
      ...(sensitive && { sensitive: true }),
      ...(editable && !sensitive && typeof c.value === 'string' && { value: sanitizeText(c.value, 120, false) }),
      ...(editable && { readOnly: c.readOnly === true, multiline: c.multiline === true, ...(c.valueCut === true && { valueCut: true }) }),
      ...(typeof c.runtime === 'string' && c.runtime && { runtime: c.runtime }),
      ...(c.truncated ? { cut: true } : {}),
      x: pt.x,
      y: pt.y,
      box: b,
      order: i
    }
    candidates.push(row)
    if (INNER_ACTION_TYPES.has(row.type) && b) actionableBoxes.push(row)
  }

  // Drop wrapper rows (ListItem/TreeItem/DataItem) that only wrap an identical inner action
  const deduped = candidates.filter(r => {
    if (!WRAPPER_TYPES.has(r.type) || !r.box || !r.name) return true
    return !actionableBoxes.some(o =>
      o !== r && o.name === r.name && o.x !== null && within({ x: o.x, y: o.y }, r.box)
    )
  })

  // Disambiguate duplicate labels with row/spatial context BEFORE ranking/ID assignment
  attachRowContexts(deduped, textRows, ocrLines)

  // Score and prune cleanly when actionable controls exceed maxControls
  for (const r of deduped) {
    r.score = scoreControl(r, {
      goalTokens,
      viewport,
      modalDetected: modalInfo.modalDetected,
      modalBoxes: modalInfo.modalBoxes,
      nativeFileDialog: modalInfo.nativeFileDialog
    })
  }

  const limit = Math.max(1, Math.min(200, Number.isInteger(maxControls) ? maxControls : 80))
  const totalActionable = deduped.length
  let kept = deduped
  if (deduped.length > limit) {
    // Select top `limit` by priority score (tie-break by visual reading order),
    // then restore reading order (y, x) so Fara scans naturally top-to-bottom.
    kept = [...deduped]
      .sort((a, b) => b.score - a.score || (a.y ?? 0) - (b.y ?? 0) || (a.x ?? 0) - (b.x ?? 0))
      .slice(0, limit)
      .sort((a, b) => (a.y ?? 0) - (b.y ?? 0) || (a.x ?? 0) - (b.x ?? 0) || a.order - b.order)
  } else {
    kept = [...deduped].sort((a, b) => (a.y ?? 0) - (b.y ?? 0) || (a.x ?? 0) - (b.x ?? 0) || a.order - b.order)
  }

  // Assign stable 2-letter IDs (handle rare collisions within the same frame)
  const seenKeys = new Map()
  const byId = new Map()
  const finalControls = []
  const icons = []

  for (const r of kept) {
    const source = rawControls[r.order]
    const ambiguous = labelCounts.get(navigationLabel(r.name.toLowerCase())) > 1
    // The compact control omits some native flags. Preserve their veto for
    // route memory without changing what the workflow can click or fill.
    const routeBlocked = ambiguous || source.disabled || source.actionable === false ||
      source.coordinateOnly || source.visited || source.context || source.fillable ||
      source.toggle !== undefined || source.selected || /🗑/u.test(source.iconGlyph ?? source.icon)
    const baseKey = stableKeyFor(r)
    const occ = (seenKeys.get(baseKey) ?? 0) + 1
    seenKeys.set(baseKey, occ)
    const fullKey = occ === 1 ? baseKey : `${baseKey}#${occ}`
    const id = tracker.assign(fullKey)
    const out = {
      id,
      control: r.control,
      type: r.type,
      name: r.name,
      label: r.displayName,
      displayName: r.displayName,
      ...(routeBlocked && { routeBlocked: true }),
      isIcon: r.isIcon,
      ...(r.hint && { hint: r.hint }),
      ...(r.iconGlyph && { iconGlyph: r.iconGlyph }),
      ...(r.context && { context: r.context }),
      enabled: r.enabled,
      focused: r.focused,
      ...(r.isPassword && { isPassword: true }),
      ...(r.sensitive && { sensitive: true }),
      ...(r.toggle !== undefined && { toggle: r.toggle }),
      ...(r.selected !== undefined && { selected: r.selected }),
      ...(r.value !== undefined && { value: r.value }),
      ...(r.readOnly !== undefined && typeof source.fillable === 'boolean' && { fillable: source.fillable }),
      ...(r.readOnly !== undefined && typeof source.editable === 'boolean' && { editable: source.editable }),
      ...(r.readOnly !== undefined && { readOnly: r.readOnly }),
      ...(r.multiline !== undefined && { multiline: r.multiline }),
      ...(r.valueCut === true && { valueCut: true }),
      ...(r.runtime && { runtime: r.runtime }),
      ...(r.cut && { cut: true }),
      x: r.x,
      y: r.y,
      ...(r.box && { bounds: r.box }),
      score: r.score
    }
    // Verification needs literal UIA text. Keep it out of spreads and JSON.
    if (r.value !== undefined) {
      Object.defineProperty(out, 'verifyValue', { value: source.value.slice(0, 200) })
      if (source.value.length > 200) out.valueCut = true
    }
    finalControls.push(out)
    byId.set(id, out)
    if (out.isIcon) icons.push(out)
  }

  // Build concise, deduplicated headings/statusText channel (separate from interactive budget)
  // Quarantine any passive text matching prompt-injection patterns so untrusted
  // feed comments never pollute visibleText or steer the local model.
  const actionNameSet = new Set(finalControls.map(c => canonical(c.name)).filter(Boolean))
  const seenHeadings = new Set()
  const scoredTexts = []
  for (const t of textRows) {
    const k = canonical(t.name)
    if (!k || seenHeadings.has(k) || actionNameSet.has(k)) continue
    seenHeadings.add(k)
    let ts = ['Heading','Header','HeaderItem'].includes(t.type) || t.role === 'heading' || t.ariaRole === 'heading' ? 50 : 10
    if (PROGRESS_STATUS_RE.test(t.name)) ts += 180
    if (modalInfo.modalBoxes.some(mb => t.box && intersects(t.box, mb))) ts += 60
    const toks = tokenize(t.name)
    for (const tok of toks) if (goalTokens.exact.has(tok)) ts += 20
    if (t.y !== null && viewport.h > 0 && t.y < viewport.y + viewport.h * 0.25) ts += 15
    if (t.name.length <= 64) ts += 8
    scoredTexts.push({ name: t.name, score: ts, y: t.y ?? 0, x: t.x ?? 0 })
  }
  const headings = scoredTexts
    .sort((a, b) => b.score - a.score || a.y - b.y || a.x - b.x)
    .slice(0, 16)
    .map(t => t.name)

  const omittedCount = Math.max(0, totalActionable - finalControls.length)
  const activeSection = detectActiveSection(finalControls, textRows, modalInfo)

  // Compact, prompt-injection-safe representation for Fara 1.5 9B
  const headerBits = [`TITLE: ${title || '(untitled)'}`]
  if (activeSection) headerBits.push(`SECTION: ${activeSection}`)
  if (modalInfo.nativeFileDialog) headerBits.push('MODAL: NativeFileDialog')
  else if (modalInfo.modalDetected) headerBits.push(`MODAL: ${modalInfo.modalName || 'active'}`)
  if (omittedCount > 0) headerBits.push(`PRUNED: +${omittedCount} lower-priority controls omitted`)
  const lines = [headerBits.join(' | ')]
  if (headings.length) {
    lines.push('VISIBLE_TEXT: ' + headings.map(h => JSON.stringify(h)).join(', '))
  }
  lines.push('CONTROLS:')
  for (const c of finalControls) lines.push(formatCompactLine(c))

  return {
    title,
    isWeb,
    pageBounds,
    viewport,
    modalDetected: modalInfo.modalDetected,
    nativeFileDialog: modalInfo.nativeFileDialog,
    modalName: modalInfo.modalName,
    activeSection,
    totalRawControls: rawControls.length,
    totalActionable,
    omittedCount,
    ...(layout && !untrustedContent
      ? { fullLayoutHash: createHash('sha256').update(JSON.stringify(layout)).digest('hex') }
      : { complete: false }),
    controls: finalControls,
    icons,
    headings,
    visibleText: headings.join(' | '),
    untrustedContent,
    byId,
    compactText: lines.join('\n')
  }
}

const NAV_TYPES = new Set(['Button', 'Hyperlink', 'TabItem', 'MenuItem', 'SplitButton', 'ListItem'])

export function rankNavigationCandidates(surface, goal = '', history = []) {
  if (!surface || !Array.isArray(surface.controls)) return []
  const visited = new Set(
    (Array.isArray(history) ? history : [])
      .map(h => canonical(typeof h === 'string' ? h : (h?.name ?? h?.displayName ?? '')))
      .filter(Boolean)
  )
  const goalTokens = expandGoalTokens(goal)
  const ranked = []

  for (const c of surface.controls) {
    if (!c || !c.enabled || !NAV_TYPES.has(c.type)) continue
    if (c.type === 'TabItem' && c.selected === true) continue
    const key = canonical(c.displayName || c.name)
    if (!key) continue

    let score = 0
    const toks = tokenize([c.name, c.hint, c.context].filter(Boolean).join(' '))
    for (const tok of toks) {
      if (goalTokens.exact.has(tok)) score += 50
      else if (goalTokens.related.has(tok)) score += 18
    }
    if (c.isIcon) score += 15
    if (surface.modalDetected) score += 30
    if (c.type === 'TabItem' || c.type === 'MenuItem') score += 10
    if (visited.has(key) || (c.name && visited.has(canonical(c.name)))) score -= 80

    ranked.push({
      id: c.id,
      control: c.control,
      type: c.type,
      name: c.name,
      displayName: c.displayName,
      isIcon: c.isIcon,
      ...(c.context && { context: c.context }),
      x: c.x,
      y: c.y,
      visited: visited.has(key) || (!!c.name && visited.has(canonical(c.name))),
      score
    })
  }

  return ranked.sort((a, b) => b.score - a.score || (a.y ?? 0) - (b.y ?? 0) || (a.x ?? 0) - (b.x ?? 0))
}

export function annotateSurfaceSummary(surface) {
  return {
    rawCount: surface?.totalRawControls ?? 0,
    actionableCount: surface?.totalActionable ?? 0,
    keptCount: surface?.controls?.length ?? 0,
    iconCount: surface?.icons?.length ?? 0,
    headingCount: surface?.headings?.length ?? 0,
    omittedCount: surface?.omittedCount ?? 0,
    modalDetected: Boolean(surface?.modalDetected),
    nativeFileDialog: Boolean(surface?.nativeFileDialog),
    activeSection: surface?.activeSection ?? null,
    isWeb: Boolean(surface?.isWeb),
    truncated: (surface?.omittedCount ?? 0) > 0
  }
}
