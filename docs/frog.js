// The frog from the app, in the browser. Same drawing, same moves, same timing: Phota/Frog/Frog.swift and FrogActing.swift.
import { parts, paint, icons } from './art.js'

export const calm = matchMedia('(prefers-reduced-motion: reduce)').matches

// MARK: Time. Everything in milliseconds.

export const clamp = (x, lo = 0, hi = 1) => Math.min(hi, Math.max(lo, x))
export const mix = (a, b, k) => a + (b - a) * k
export const wave = (t, period, phase = 0) => Math.sin((t / period + phase) * Math.PI * 2)
/** A stable pseudo-random number in 0..<1 for item i. */
export const seeded = (i, salt = 0) => { const x = Math.sin(i * 12.9898 + salt * 78.233) * 43758.5453; return x - Math.floor(x) }

function bezier(x1, y1, x2, y2) {
  const at = (a, b, t) => 3 * a * t * (1 - t) ** 2 + 3 * b * t * t * (1 - t) + t ** 3
  return x => { let lo = 0, hi = 1; for (let i = 0; i < 18; i++) { const m = (lo + hi) / 2; at(x1, x2, m) < x ? lo = m : hi = m } return at(y1, y2, lo) }
}
export const travel = bezier(0.77, 0, 0.175, 1), arrive = bezier(0.23, 1, 0.32, 1), easeIn = bezier(0.42, 0, 1, 1), easeInOut = bezier(0.42, 0, 0.58, 1)
export const seg = (t, a, b, curve = arrive) => t <= a ? 0 : t >= b ? 1 : curve((t - a) / (b - a))

/** A smooth track through key poses that never overshoots one. */
export function flow(t, k) {
  const n = k.length
  if (t <= k[0][0]) return k[0][1]
  if (t >= k[n - 1][0]) return k[n - 1][1]
  let i = 0
  while (k[i + 1][0] < t) i++
  const slope = j => (k[j + 1][1] - k[j][1]) / (k[j + 1][0] - k[j][0])
  const tangent = j => {
    if (j <= 0 || j >= n - 1) return 0
    const a = slope(j - 1), b = slope(j)
    if (a * b <= 0) return 0
    const h0 = k[j][0] - k[j - 1][0], h1 = k[j + 1][0] - k[j][0], w0 = 2 * h1 + h0, w1 = h1 + 2 * h0
    return (w0 + w1) / (w0 / a + w1 / b)
  }
  const h = k[i + 1][0] - k[i][0], s = (t - k[i][0]) / h, s2 = s * s, s3 = s2 * s
  return (2 * s3 - 3 * s2 + 1) * k[i][1] + (s3 - 2 * s2 + s) * h * tangent(i) + (-2 * s3 + 3 * s2) * k[i + 1][1] + (s3 - s2) * h * tangent(i + 1)
}

/** A damped spring that keeps its speed when the goal changes. */
export class Spring {
  constructor(value, response = 0.4, damping = 1) { this.value = this.goal = value; this.speed = 0; this.response = response; this.damping = damping }
  step(dt) {
    const w = 2 * Math.PI / this.response, x = this.value - this.goal, v = this.speed
    if (this.damping >= 0.999) {
      const e = Math.exp(-w * dt)
      this.value = this.goal + e * ((1 + w * dt) * x + dt * v); this.speed = e * (-w * w * dt * x + (1 - w * dt) * v)
    } else {
      const wd = w * Math.sqrt(1 - this.damping ** 2), a = this.damping * w, e = Math.exp(-a * dt), c = Math.cos(wd * dt), s = Math.sin(wd * dt)
      this.value = this.goal + e * ((c + a / wd * s) * x + s / wd * v); this.speed = e * (-s * (wd + a * a / wd) * x + (c - a / wd * s) * v)
    }
  }
  jump(v) { this.value = this.goal = v; this.speed = 0 }
  get isSettled() { return Math.abs(this.value - this.goal) < 0.002 && Math.abs(this.speed) < 0.02 }
}

// MARK: Pixels

const packed = new Map()
/** '#RRGGBB' without the #, as the canvas wants it. */
export function ink(hex) {
  let c = packed.get(hex)
  if (c === undefined) { const n = parseInt(hex, 16); c = (255 << 24 | (n & 255) << 16 | (n >> 8 & 255) << 8 | n >> 16) >>> 0; packed.set(hex, c) }
  return c
}

/** A tiny screen of whole pixels. */
export class Pixels {
  constructor(width, height, originX = 0, originY = 0, canvas = document.createElement('canvas')) {
    this.width = width; this.height = height; this.ox = originX; this.oy = originY
    this.canvas = canvas; canvas.width = width; canvas.height = height
    this.pen = canvas.getContext('2d'); this.image = this.pen.createImageData(width, height); this.dots = new Uint32Array(this.image.data.buffer)
  }
  clear() { this.dots.fill(0) }
  set(x, y, hex) { x += this.ox; y += this.oy; if (x >= 0 && y >= 0 && x < this.width && y < this.height) this.dots[y * this.width + x] = hex ? ink(hex) : 0 }
  row(x, y, n, hex) { for (let i = 0; i < n; i++) this.set(x + i, y, hex) }
  box(x, y, w, h, hex) { for (let j = 0; j < h; j++) this.row(x, y + j, w, hex) }
  oval(cx, cy, a, b, hex, below = -99) {
    for (let y = Math.floor(cy - b); y <= Math.ceil(cy + b); y++) {
      if (y < below) continue
      const t = (y + 0.5 - cy) / b
      if (Math.abs(t) >= 1) continue
      const half = Math.round(a * Math.sqrt(1 - t * t))
      this.row(cx - half, y, 2 * half, hex)
    }
  }
  /** Rows of letters, every letter a colour. */
  stamp(rows, x, y, colors = paint, scale = 1) {
    rows.forEach((row, r) => { for (let c = 0; c < row.length; c++) { const hex = colors[row[c]]; if (hex) this.box(x + c * scale, y + r * scale, scale, scale, hex) } })
  }
  show() { this.pen.putImageData(this.image, 0, 0) }
}

/** Puts one of the app's little pictures in a canvas. Some of them move. */
export function icon(name, canvas = document.createElement('canvas'), swap = {}) {
  const colors = { ...paint, ...swap }
  const frames = icons[name], wide = Math.max(...frames.flat().map(r => r.length)), high = Math.max(...frames.map(f => f.length))
  const p = new Pixels(wide, high, 0, 0, canvas)
  let shown = -1
  const draw = t => { const n = calm ? 0 : Math.floor(t / 420) % frames.length; if (n === shown) return; shown = n; p.clear(); p.stamp(frames[n], 0, 0, colors); p.show() }
  draw(0)
  return { canvas, draw, wide, high, moves: frames.length > 1 }
}

// MARK: The body

const GREEN = '58C93B', DARK = '2C8F3F', YELLOW = 'FFE38A', INK = '0D1210', RED = 'FF4B3E', BALLOON = 'A8EE5A'
export const CANVAS = { width: 48, height: 44, x: 24, y: 38 }

const rest = () => ({ lift: 0, stretch: 1, lean: 0, lookX: 0, lookY: 0, lids: 0, mouth: 0, throat: 0, fat: 0, cheeks: 0, sink: 0, inAir: false, tongueOut: false, slide: 0, spin: 0, armLeft: false, armRight: false, phones: 0, shades: 0, hats: [], holds: [] })

function grid(p) {
  const a = (6.5 + 8.5 * p.fat) / Math.pow(p.stretch, 0.6)
  return { a, b: (4 + 5.5 * p.fat) * p.stretch, head: Math.round((1 - p.stretch) * 13 - 6.8 * p.fat), shift: Math.round(p.lean / 5), jaw: Math.round(p.mouth * 5), puff: Math.round(p.cheeks * 2), spread: Math.max(0, Math.round(a - 7)) }
}

export function drawFrog(p, s) {
  s.clear()
  const g = grid(p), put = (id, dx = 0, dy = 0) => { for (const [x, y, n, hex] of parts[id]) s.row(x + dx, y + dy, n, hex) }

  // The belly. Drawn by hand when it's empty, a ball once it has eaten.
  if (p.fat > 0.06) {
    s.oval(0, -g.b - 0.4, g.a, g.b, GREEN)
    s.oval(0, -g.b + 0.4, g.a - 1.2, g.b - 1, YELLOW, g.head - 6)
  } else {
    const top = Math.min(...parts.belly.map(r => r[1]))
    for (let k = 0; k < -g.head; k++) for (const [x, y, n, hex] of parts.belly) if (y === top) s.row(x + g.shift, y - 1 - k, n, hex)
    put('belly')
  }
  const legs = p.inAir ? 'jump' : 'leg'
  put(legs + '-left', -g.spread); put(legs + '-right', g.spread)
  p.armLeft ? put('arm-left', g.shift - g.spread, g.head) : put('hand-left', -Math.trunc(g.spread / 2))
  p.armRight ? put('arm-right', g.shift + g.spread, g.head) : put('hand-right', Math.trunc(g.spread / 2))
  if (p.throat > 0.12) s.oval(g.shift, -3 + g.head * 0.6, 1 + 4.4 * p.throat, 0.6 + 2.2 * p.throat, BALLOON)

  // The head. An open mouth is a dark gap between it and the chin.
  for (let y = 0; y < g.jaw; y++) for (let x = -8; x < 8; x++) s.set(x + g.shift, y - 5 + g.head, x > -7 && x < 6 ? INK : GREEN)
  put('chin', g.shift, g.head + g.jaw); put('head', g.shift, g.head)
  for (let w = 0; w < g.puff; w++) for (let y = w - 8; y <= -5 - w; y++) { s.set(-9 - w + g.shift, y + g.head, GREEN); s.set(8 + w + g.shift, y + g.head, GREEN) }
  const side = Math.sin(p.spin * 2 * Math.PI), isAway = Math.cos(p.spin * 2 * Math.PI) < -0.2, face = Math.round(side * 7)
  if (isAway) {
    for (const x of [-4, 2]) for (let d = 0; d < 2; d++) s.set(x + d + g.shift - Math.trunc(face / 2), -8 + g.head, DARK)
  } else if (g.jaw === 0) {
    for (const [x, y, n, hex] of parts.mouth) for (let i = 0; i < n; i++) if (Math.abs(x + i + face) < 8) s.set(x + i + g.shift + face, y + g.head, hex)
  } else {
    for (let x = -6; x < 6; x++) s.set(x + g.shift, -6 + g.head, INK)
    if (g.jaw > 1 && !p.tongueOut) for (let x = -3; x < 3; x++) s.set(x + g.shift, g.jaw - 6 + g.head, RED)
    if (g.jaw > 3 && !p.tongueOut) for (let x = -2; x < 2; x++) s.set(x + g.shift, g.jaw - 7 + g.head, RED)
  }
  if (!isAway) eyes(p, g, face, s)
  const drop = (id, k) => { if (k > 0.05) put(id, g.shift, g.head - Math.round((1 - k) * 18)) }
  drop('phones', p.phones)
  if (!isAway) drop('shades', p.shades)
  for (const [id, k] of p.hats) drop(id, k)
  for (const [id, x, y] of p.holds) put(id, g.shift + x, g.head + y)
}

function eyes(p, g, face, s) {
  let dy = g.head
  if (p.sink > 0.5) {
    for (const [x, y, n] of parts.head) if (y === -13) for (let i = 0; i < n; i++) { s.set(x + i + g.shift, y + dy, null); s.set(x + i + g.shift, y + dy + 1, GREEN) }
    for (const x of [-7, -3, 2, 6]) s.set(x + g.shift, -12 + dy, null)
    dy += 1
  }
  for (const [side, left] of [['left', -6], ['right', 3]]) {
    const top = -12, size = 3, dot = (x, y, hex) => { if (Math.abs(left + x + face) < 8) s.set(left + x + g.shift + face, top + y + dy, hex) }
    if (p.cheeks > 0.4) {
      for (let y = 0; y < size; y++) for (let k = 0; k < 2; k++) { const x = k + (y === 1 ? 1 : 0); dot(side === 'left' ? x : size - 1 - x, y, INK) }
      continue
    }
    const covered = Math.round(p.lids * size)
    if (covered >= size) { for (let x = 0; x < size; x++) dot(x, size - 1, INK); continue }
    for (let y = covered; y < size; y++) for (let x = 0; x < size; x++) dot(x, y, 'FFF7E0')
    const ox = Math.round((p.lookX + 1) / 2), oy = Math.round((p.lookY + 1) / 2)
    for (let y = 0; y < 2; y++) if (y + oy >= covered) for (let x = 0; x < 2; x++) dot(x + ox, y + oy, INK)
  }
}

// MARK: The actor

export const HOP = { crouch: 130, leave: 190, touch: 560, end: 840 }, SNATCH = { open: 90, shoot: 100, hit: 200, pull: 270, home: 520, end: 600 }
const LENGTH = { blink: 300, croak: 1150, hop: HOP.end, gulp: 340, no: 900, burst: 1500, spit: 640, wake: 760, snatch: SNATCH.end }
const HATS = { searching: 'detective', reading: 'spectacles', surfing: 'snorkel', building: 'helmet', sleeping: 'nightcap', conjuring: 'tophat' }
const SWING = 620

export class Frog {
  now = 0; playing = []; ground = { x: 0, y: 0 }; size = 6
  eyeX = new Spring(0.2, 0.22); eyeY = new Spring(0.4, 0.22); alert = new Spring(0, 0.3); fat = new Spring(0, 0.4, 0.6); sway = new Spring(0, 0.45, 0.28)
  groove = new Spring(0, 0.7); beat = 0; phones = new Spring(0, 0.34, 0.5); shades = new Spring(0, 0.42, 0.45); chatter = new Spring(0, 0.16)
  hats = Object.fromEntries(Object.keys(HATS).map(j => [j, new Spring(0, 0.36, 0.5)]))
  tune = 1; job = null; started = 0; isTalking = false; aim = 0
  nextBlink = 1700; nextCroak = 9000; seed = 0; lastStir = 0
  slow = 1; hopHeight = 60; onLand = () => {}; onLeave = () => {}

  play(move) { this.stop(move); this.playing.push([move, this.now]); this.lastStir = this.now }
  stop(move) { this.playing = this.playing.filter(p => p[0] !== move) }
  time(move) { const p = this.playing.find(p => p[0] === move); return p ? this.now - p[1] : null }
  is(move) { return this.time(move) !== null }

  /** What it's doing. It has something to wear for most jobs. */
  work(job) {
    if (job === this.job) return
    this.job = job; this.started = this.now; this.lastStir = this.now
    for (const j in this.hats) this.hats[j].goal = j === job ? 1 : 0
  }

  /** Sits somewhere: a function that says where its feet are and how big it is. It hops there. */
  goTo(perch, height) {
    const p = perch()
    if (calm || !this.perch) { this.perch = perch; this.ground = { x: p.x, y: p.y }; this.size = p.size; this.onLand(); return }
    const far = Math.hypot(p.x - this.ground.x, p.y - this.ground.y)
    this.from = { ...this.ground, size: this.size }; this.perch = perch
    this.slow = far > 40 ? clamp(far / 700, 1, 1.5) : 1
    this.hopHeight = height ?? clamp(far * 0.28, 60, 190)
    this.play('hop')
  }

  look(at) {
    if (!at) { this.eyeX.goal = 0.2; this.eyeY.goal = 0.4; return }
    const dx = (at.x - this.ground.x) / this.size, dy = (at.y - this.ground.y) / this.size + 11, far = Math.max(0.01, Math.hypot(dx, dy))
    this.eyeX.goal = clamp(dx / far * 1.5, -1, 1); this.eyeY.goal = clamp(dy / far * 1.5, -1, 1); this.lastStir = this.now
  }

  snatch(side) { this.aim = side; this.play('snatch') }
  /** How far the tongue is out. */
  get tongue() { const t = this.time('snatch'); return t === null ? 0 : t < SNATCH.pull ? seg(t, SNATCH.shoot, SNATCH.hit) : 1 - seg(t, SNATCH.pull, SNATCH.home, easeIn) }

  step(dt) {
    const was = this.now
    this.now += dt * 1000
    this.chatter.goal = this.isTalking ? 1 : 0
    for (const s of [this.eyeX, this.eyeY, this.alert, this.fat, this.sway, this.groove, this.phones, this.shades, this.chatter, ...Object.values(this.hats)]) s.step(dt)
    if (this.perch) {
      const p = this.perch(), t = this.time('hop')
      if (t !== null && this.from) {
        const s = t / this.slow, k = clamp((s - HOP.leave) / (HOP.touch - HOP.leave)), before = (was - (this.now - t)) / this.slow
        this.ground = { x: mix(this.from.x, p.x, k), y: mix(this.from.y, p.y, k) }; this.size = mix(this.from.size, p.size, k)
        if (s >= HOP.leave && before < HOP.leave) this.onLeave()
        if (s >= HOP.touch && before < HOP.touch) { this.from = null; this.onLand() }
      } else {
        // Whatever it sits on moves, and it moves along.
        this.sway.speed -= (p.x - this.ground.x) * 5
        this.ground = { x: p.x, y: p.y }; this.size = p.size
      }
    }
    this.playing = this.playing.filter(([m, start]) => this.now - start <= (LENGTH[m] ?? Infinity) * (m === 'hop' ? this.slow : 1))
    if (this.now > this.nextBlink) {
      this.seed++
      if (!['hold', 'burst', 'inhale'].some(m => this.is(m))) this.play('blink')
      this.nextBlink = this.now + (seeded(this.seed, 1) > 0.78 ? 380 : 2200 + 2600 * seeded(this.seed))
    }
    if (this.now > this.nextCroak) {
      this.seed++
      if (!this.playing.length && !calm && !this.groove.goal && !this.job) this.play('croak')
      this.nextCroak = this.now + 8000 + 8000 * seeded(this.seed, 2)
    }
  }

  get dance() { const n = Math.floor(this.beat / 8); return n === 0 ? 'nod' : ['nod', 'sway', 'bounce', 'arms', 'sing', 'steps'][Math.floor(seeded(n + this.tune * 31, 5) * 6) % 6] }

  pose() {
    const p = rest(), live = calm ? 0 : 1, now = this.now
    p.stretch = 1 - 0.058 * (0.5 - 0.5 * Math.cos(now / 2600 * Math.PI * 2)) * live * (1 - 0.8 * this.alert.value) + 0.045 * this.alert.value * live
    p.lookX = this.eyeX.value; p.lookY = this.eyeY.value; p.fat = clamp(this.fat.value, 0, 1.15)
    p.lids = 0.4 * seg(now, this.lastStir + 14000, this.lastStir + 15500, travel) * (1 - clamp(this.alert.value))
    p.lean += clamp(this.sway.value, -24, 24) * live
    p.phones = clamp(this.phones.value, 0, 1.06); p.shades = clamp(this.shades.value, 0, 1.06)
    const close = k => { p.lids = mix(p.lids, 1, k) }, open = k => { p.lids *= 1 - k }
    if (this.groove.value > 0.01 && !this.is('hop')) this.#groove(p, this.groove.value * live)
    for (const j in this.hats) if (this.hats[j].value > 0.05) p.hats.push([HATS[j], clamp(this.hats[j].value, 0, 1.06)])
    if (this.job && !this.is('hop')) this.#work(p, live)
    if (this.chatter.value > 0.05) {
      const o = seeded(Math.floor(now / 85), 4), c = this.chatter.value
      p.mouth = Math.max(p.mouth, c * (o > 0.3 ? 0.2 + 0.35 * o : 0) * (calm ? 0.5 : 1)); p.stretch *= 1 + 0.03 * wave(now, 340) * c * live; p.lean += 2.5 * wave(now, 1300) * c * live
    }
    for (const [move, start] of this.playing) {
      let t = now - start
      if (move === 'blink') close(t < 130 ? seg(t, 0, 90, travel) : 1 - seg(t, 130, 300))
      else if (move === 'croak') {
        p.throat = flow(t, [[0, 0], [240, 1], [330, 0.7], [430, 1], [530, 0.7], [640, 1], [760, 0.85], [1150, 0]]) * live
        close(0.45 * seg(t, 80, 260) * (1 - seg(t, 820, 1080)))
      } else if (move === 'hop') {
        t /= this.slow
        const b = HOP, k = clamp((t - b.leave) / (b.touch - b.leave))
        p.stretch *= flow(t, [[0, 1], [b.crouch, 0.77], [b.leave + 30, 1.16], [380, 1.04], [b.touch - 30, 1.10], [b.touch + 35, 0.76], [690, 1.05], [b.end, 1]])
        p.lift = this.hopHeight / this.size * 4 * k * (1 - k); p.inAir = t > b.leave + 20 && t < b.touch - 40
        close(seg(t, b.touch - 10, b.touch + 40) * (1 - seg(t, b.touch + 80, b.touch + 200)))
      } else if (move === 'gulp') {
        p.sink = flow(t, [[0, 0], [90, 1], [210, 1], [340, 0]])
        p.throat = Math.max(p.throat, flow(t, [[0, 0], [100, 0.4], [200, 0.3], [320, 0], [340, 0]]))
        p.stretch *= flow(t, [[0, 1], [110, 0.90], [230, 1.05], [340, 1]]); close(flow(t, [[0, 0], [80, 1], [200, 1], [320, 0], [340, 0]]))
      } else if (move === 'inhale') {
        const k = seg(t, 0, 140)
        p.mouth = Math.max(p.mouth, k * (0.92 + 0.08 * wave(t, 110) * live)); p.stretch *= mix(1, 1.07, k); p.lean += 3.2 * wave(t, 170) * k * live
        p.lookX = mix(p.lookX, wave(t, 420), k * live); p.lookY = mix(p.lookY, -0.6, k); open(k)
      } else if (move === 'hold') {
        const k = seg(t, 0, 380)
        p.cheeks = k; p.stretch *= mix(1, 0.88, k); p.lean += 4.4 * wave(t, 96) * seg(t, 180, 560, easeIn) * live
      } else if (move === 'burst') {
        const blow = seg(t, 0, 80) * (1 - seg(t, 1080, 1330, travel))
        p.cheeks = Math.max(p.cheeks, 1 - seg(t, 90, 240)); p.mouth = Math.max(p.mouth, blow * (0.90 + 0.10 * wave(t, 130) * live))
        p.stretch *= flow(t, [[0, 0.88], [90, 1.22], [260, 1.10], [1080, 1.08], [1330, 0.90], [1430, 1.05], [1500, 1]])
        p.lean += 3.6 * wave(t, 150) * blow * live; p.lookY = mix(p.lookY, -1, blow); close(seg(t, 1290, 1360) * (1 - seg(t, 1400, 1500)))
      } else if (move === 'spit') {
        p.mouth = Math.max(p.mouth, flow(t, [[0, 0], [70, 0.3], [150, 1], [440, 0.9], [560, 0], [640, 0]]))
        p.stretch *= flow(t, [[0, 1], [70, 0.80], [170, 1.18], [440, 1.08], [560, 0.92], [640, 1]]); p.lookY = mix(p.lookY, -1, seg(t, 40, 140) * (1 - seg(t, 440, 560)))
      } else if (move === 'wake') {
        p.stretch *= mix(1, flow(t, [[0, 1], [90, 1.24], [240, 1.12], [420, 0.94], [600, 1.03], [760, 1]]), live)
        p.mouth = Math.max(p.mouth, flow(t, [[0, 0], [90, 0.5], [300, 0.4], [520, 0], [760, 0]])); open(1)
      } else if (move === 'snatch') {
        const b = SNATCH
        p.stretch *= flow(t, [[0, 1], [b.open, 0.88], [b.hit, 1.12], [b.pull, 1.10], [b.home, 0.9], [b.end, 1]])
        p.lean += 14 * this.aim * flow(t, [[0, 0], [b.open, -0.4], [b.hit, 1], [b.pull, 1], [b.home, -0.3], [b.end, 0]])
        p.mouth = Math.max(p.mouth, flow(t, [[0, 0], [b.open, 0.5], [b.hit, 0.7], [b.pull, 0.8], [b.home - 60, 1], [b.home, 0.8], [b.end, 0]]))
        p.tongueOut = this.tongue > 0.01; p.lookX = mix(p.lookX, this.aim > 0 ? 1 : -1, seg(t, 0, b.open)); p.lookY = mix(p.lookY, -1, seg(t, 0, b.open)); open(seg(t, 0, b.open))
      } else if (move === 'no') {
        const side = flow(t, [[0, 0], [110, -1], [290, 1], [470, -1], [650, 1], [900, 0]])
        p.lean += 7 * side; p.lookX = side; close(0.5 * seg(t, 0, 120) * (1 - seg(t, 700, 900)))
      }
    }
    return p
  }

  #work(p, live) {
    const t = this.now - this.started, k = seg(t, 120, 420) * live, isOn = t > 260
    switch (this.job) {
      case 'thinking':
        p.lookX = mix(p.lookX, 0.8 * wave(t, 3600), seg(t, 0, 200)); p.lookY = mix(p.lookY, -1, seg(t, 0, 200)); p.lean += 4 * wave(t, 3600) * k
        p.throat = Math.max(p.throat, 0.35 * (0.5 + 0.5 * wave(t, 900)) * k); break
      case 'searching': {
        const s = wave(t, 2300)
        p.slide += 4 * s * k; p.lean += 9 * wave(t, 2300, 0.14) * k; p.lookX = mix(p.lookX, s, k); p.lookY = mix(p.lookY, 0.7, k)
        if (isOn) p.holds.push(['lens', 0, 0]); break
      }
      case 'reading': {
        const line = t / 760, part = line % 1
        p.lookX = part < 0.86 ? mix(-1, 1, part / 0.86) : 1 - 2 * (part - 0.86) / 0.14; p.lookY = 1; p.stretch *= 1 - 0.04 * k
        if (isOn) p.holds.push(['book', 0, Math.floor(line) % 4 === 3 && part > 0.7 ? -1 : 0]); break
      }
      case 'surfing':
        p.lift += (4 + 2.4 * wave(t, 1700)) * k; p.lean += 9 * wave(t, 2100) * k; p.slide += 2 * wave(t, 2900) * k
        if (k > 0.6) p.inAir = Math.floor(t / 260) % 2 === 0
        p.lookX = mix(p.lookX, wave(t, 2900), k); break
      case 'building': {
        const s = Math.max(0, t - 400) / SWING, down = s % 1 > 0.62 && t > 400
        if (isOn) p.holds.push([down && live ? 'hammer-down' : 'hammer-up', 0, 0])
        p.stretch *= mix(1, down ? 0.88 : 1.05, k); p.lean += (down ? 7 : -5) * k; p.lookX = mix(p.lookX, 1, k); p.lookY = mix(p.lookY, down ? 1 : -0.4, k); break
      }
      case 'writing': {
        const n = Math.floor(t / 110) % 6
        if (isOn) p.holds.push(['pad', 0, 0], ['pencil', [0, -1, -1, -2, -3, -1][n] * live, [0, 0, 1, 0, 1, 0][n] * live])
        p.lookX = mix(p.lookX, 0.2, k); p.lookY = mix(p.lookY, 1, k); p.lean += 2 * wave(t, 660) * k; break
      }
      case 'asking':
        if (isOn) p.armRight = true
        p.stretch *= 1 + 0.05 * k; p.lean += 3 * wave(t, 1500) * k; break
      case 'conjuring': {
        const part = t / 1100 % 1, down = part > 0.30 && part < 0.52 || part > 0.74 && part < 0.9
        if (isOn) { p.holds.push([down ? 'wand-down' : 'wand-up', 0, 0]); if (live) p.holds.push([down ? 'spark-c' : part < 0.3 && Math.floor(t / 140) % 2 === 0 || part > 0.9 ? 'spark-a' : 'spark-b', 0, 0]) }
        p.lean += (down ? 6 : -4) * k; p.stretch *= mix(1, down ? 0.94 : 1.05, k); p.lookX = mix(p.lookX, 1, k); p.lookY = mix(p.lookY, down ? 0.6 : -1, k); break
      }
      case 'sleeping':
        p.lids = Math.max(p.lids, seg(t, 0, 900)); p.stretch *= 1 - 0.05 * (0.5 + 0.5 * wave(t, 3800)) * live
        p.throat = Math.max(p.throat, 0.4 * (0.5 + 0.5 * wave(t, 3800)) * live); break
    }
  }

  #groove(p, g) {
    const n = Math.floor(this.beat), b = this.beat - n, left = n % 2 === 0 ? -1 : 1
    p.stretch *= 1 + g * flow(b, [[0, -0.13], [0.28, 0.05], [0.72, 0.02], [1, -0.13]])
    p.lookX = mix(p.lookX, 0.3 * left, g); p.lookY = mix(p.lookY, 0.2, g)
    const bell = (t, a, c) => { const k = clamp((t - a) / (c - a)); return 4 * k * (1 - k) }
    switch (this.dance) {
      case 'nod': p.lean += 5 * left * g * flow(b, [[0, -0.6], [0.3, 1], [1, 0.6]]); p.lids = Math.max(p.lids, 0.34 * g); break
      case 'sway': { const s = Math.sin(this.beat * Math.PI); p.lean += 11 * s * g; p.slide += 2 * s * g; p.lids = Math.max(p.lids, (Math.floor(n / 2) % 4 < 2 ? 1 : 0.34) * g); break }
      case 'bounce': p.lift += 24 * b * (1 - b) * g; if (g > 0.6 && b > 0.16 && b < 0.86) p.inAir = true; break
      case 'arms':
        p.lean += 6 * left * g * flow(b, [[0, 0], [0.25, 1], [1, 0.7]])
        if (g > 0.6) { p.armLeft = left < 0 || n % 8 > 5; p.armRight = left > 0 || n % 8 > 5 }
        if (n % 8 > 5) p.lift += 12 * b * (1 - b) * g; break
      case 'sing': {
        const k = n % 4 < 3 ? flow(b, [[0, 0.15], [0.2, 0.9], [0.6, 0.7], [1, 0.15]]) : flow(b, [[0, 0.15], [0.4, 0], [1, 0]])
        p.mouth = Math.max(p.mouth, k * g); p.throat = Math.max(p.throat, (0.25 + 0.6 * k) * g); p.lean += 6 * Math.sin(this.beat * Math.PI / 2) * g
        p.lookY = mix(p.lookY, -1, g); p.lids = Math.max(p.lids, 0.34 * g); break
      }
      case 'steps': {
        const side = n => [-3, -6, -3, 0, 3, 6, 3, 0][n % 8]
        p.slide += mix(side(n), side(n + 1), seg(b, 0.35, 0.85, easeInOut)) * g; p.lift += 2.4 * bell(b, 0.35, 0.85) * g; p.lean += 5 * (n % 8 < 2 || n % 8 === 7 ? -1 : 1) * g
      }
    }
    if (n % 8 >= 6 && seeded(Math.floor(n / 8) + this.tune, 9) > 0.5 && g > 0.6) p.spin = seg((this.beat - Math.floor(n / 8) * 8 - 6) / 2, 0.05, 0.8, easeInOut) % 1
  }

  /** From frog pixels to the page. */
  spot(x, y, p) { return { x: this.ground.x + (x + Math.round(p.slide)) * this.size, y: this.ground.y + (y - p.lift) * this.size } }
  mouth(p = this.pose()) { const g = grid(p); return this.spot(g.shift, -5.5 + g.head + g.jaw / 2, p) }
}
