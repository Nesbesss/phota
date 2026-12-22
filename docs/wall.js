// The wall of photos around the frog. It breathes them in, blows them out, finds the ones you ask for, and picks one with its tongue.
import { Spring, SNATCH, calm, clamp, mix, seeded, arrive } from './frog.js'
import { photo, finder, SIDE } from './photos.js'

const ZOOM = 2, TILE = SIDE * ZOOM, STEP = TILE + 4, KINDS = 140
const wait = ms => new Promise(r => setTimeout(r, ms))

export class Wall {
  constructor(frog, front) {
    this.frog = frog; this.front = front
    this.hero = document.getElementById('hero'); this.canvas = document.getElementById('wall'); this.pen = this.canvas.getContext('2d')
    this.figure = document.getElementById('found')
    this.photos = Array.from({ length: KINDS }, (_, n) => photo(n))
    this.tiles = []; this.now = 0; this.lively = 0; this.isOut = false; this.isBusy = false; this.prey = null; this.kept = null
    this.layout()
  }

  // MARK: Places

  layout() {
    const wide = this.hero.clientWidth, high = this.hero.clientHeight
    this.canvas.width = wide; this.canvas.height = high; this.width = wide
    // The clearing around the words and the frog.
    const h1 = this.hero.querySelector('h1').getBoundingClientRect(), form = this.hero.querySelector('form').getBoundingClientRect(), row = this.hero.querySelector('.row').getBoundingClientRect(), up = scrollY
    const span = document.createRange(); span.selectNodeContents(this.hero.querySelector('h1'))
    const letters = Math.max(...[...span.getClientRects()].filter(r => r.width < wide).map(r => r.width), 300), narrow = wide < 760
    const mid = (h1.top + form.bottom) / 2 + up, rx = narrow ? wide : Math.max(letters, 480) / 2 + 70, ry = (form.bottom - h1.top) / 2 + (narrow ? 14 : 34)
    const cells = new Map(), old = this.tiles, cols = Math.ceil(wide / STEP) + 1, left = Math.round((wide - cols * STEP + 4) / 2), top = 68
    this.tiles = []
    for (let r = 0; r * STEP + top < high; r++) for (let c = 0; c < cols; c++) {
      const x = left + c * STEP + TILE / 2, y = top + r * STEP + TILE / 2, n = r * 97 + c
      const far = narrow ? Math.abs(y - mid) / (ry + 24) : (Math.abs((x - wide / 2) / rx) ** 3 + Math.abs((y - mid) / (ry + 24)) ** 3) ** (1 / 3)
      if (far >= 1.02 + 0.13 * seeded(n, 2)) cells.set(n, { x, y, n })
    }
    for (const { x, y, n } of cells.values()) {
      if ([-1, 1, -97, 97].filter(d => cells.has(n + d) || y + d * STEP / 97 > high).length < 2) continue
      const i = this.tiles.length
      this.tiles.push({ x, y, n, photo: old[i]?.photo ?? this.photos[Math.floor(seeded(i, 31) * KINDS)], light: new Spring(1, 0.3), grow: new Spring(1, 0.32, 0.55), state: this.isOut ? 'home' : 'gone', at: 0, from: 0 })
    }
    this.lively = this.now + 500
  }

  // MARK: What happens

  /** Everything comes out of its mouth. */
  async burst() {
    const { frog } = this
    this.isBusy = true; this.isOut = true
    for (const t of this.tiles) t.photo = this.photos[Math.floor(Math.random() * KINDS)]
    if (calm) { for (const t of this.tiles) t.state = 'home'; this.lively = this.now + 500; this.isBusy = false; return }
    frog.play('hold'); frog.fat.goal = 1
    await wait(650)
    frog.stop('hold'); frog.play('burst'); frog.fat.goal = 0; frog.fat.response = 0.9
    const m = frog.mouth()
    for (const t of this.tiles) { t.state = 'out'; t.at = this.now + 60 + 950 * clamp(Math.hypot(t.x - m.x, t.y - m.y) / 1100 * 0.6 + seeded(t.n, 5) * 0.4); t.long = 420 + 260 * seeded(t.n, 6); t.bend = (seeded(t.n, 7) - 0.5) * 220 }
    this.lively = this.now + 2600
    await wait(1900)
    frog.fat.response = 0.4; this.isBusy = false
  }

  /** And everything goes back in, and out again. */
  async scan() {
    if (this.isBusy || calm) return
    this.isBusy = true; this.let()
    const { frog } = this
    frog.stop('blink'); frog.play('inhale'); frog.fat.response = 0.9; frog.fat.goal = 1
    for (const t of this.tiles) { t.state = 'in'; t.at = this.now + 850 * seeded(t.n, 8); t.long = 560; t.light.goal = 1; t.grow.goal = 1 }
    this.lively = this.now + 6000
    await wait(1450)
    frog.stop('inhale'); this.isOut = false
    await this.burst()
  }

  /** Lights up what you asked for. Returns how many there are, or null if you didn't ask anything. */
  find(question) {
    const fits = finder(question), m = { x: this.width / 2, y: this.frog.ground.y }
    let many = 0
    for (const t of this.tiles) {
      const isIt = fits ? fits(t.photo) : null
      if (isIt) many++
      t.fits = isIt; t.turn = this.now + (calm ? 0 : Math.hypot(t.x - m.x, t.y - m.y) * 0.45)
    }
    this.lively = this.now + 2500
    return fits ? many : null
  }

  /** Its tongue gets one of them, and it shows you what it has. */
  async grab(tile) {
    const { frog } = this
    if (this.isBusy) return
    this.let()
    const near = t => Math.hypot(t.x - frog.ground.x, t.y - frog.ground.y), seen = this.tiles.filter(t => t.fits && t.state === 'home' && t.y > scrollY + 70 && t.y < scrollY + innerHeight - 20)
    tile ??= seen.sort((a, b) => near(a) - near(b))[Math.floor(Math.random() * Math.min(6, seen.length))]
    if (!tile || tile.state !== 'home') return
    this.isBusy = true
    if (!calm) {
      const m = frog.mouth(); this.prey = tile; this.lively = this.now + 1500
      frog.snatch(clamp((tile.x - m.x) / 160, -1, 1))
      await wait(SNATCH.home + 20)
      frog.play('gulp'); this.prey = null; tile.state = 'gone'
      await wait(300)
      frog.play('spit')
      await wait(140)
    } else tile.state = 'gone'
    this.kept = tile; this.lively = this.now + 500
    this.show(tile)
    this.isBusy = false
  }

  show(tile) {
    const f = this.figure, pen = f.firstElementChild.getContext('2d'), s = frog => frog.size
    pen.clearRect(0, 0, SIDE, SIDE); pen.drawImage(tile.photo.canvas, 0, 0); f.lastElementChild.textContent = tile.photo.name
    f.hidden = false; this.place()
    if (calm) return
    const m = this.frog.mouth(), b = { x: this.spot.x + 72, y: this.spot.y + 60 }
    f.animate([{ transform: `translate(${m.x - b.x}px, ${m.y - b.y}px) scale(.12)`, transformOrigin: '72px 60px' }, { transform: `translate(${(m.x - b.x) * 0.4}px, ${(m.y - b.y) * 0.4 - 70}px) scale(.7)`, transformOrigin: '72px 60px', offset: 0.45 }, { transform: 'none', transformOrigin: '72px 60px' }], { duration: 420, easing: 'cubic-bezier(.3,.7,.4,1.35)' })
  }
  place() { const g = this.frog.ground, s = this.frog.size; this.spot = { x: Math.round(Math.min(g.x + s * 9 + 8, this.width - 150)), y: Math.round(g.y - this.figure.offsetHeight - 32) }; this.figure.style.translate = `${this.spot.x}px ${this.spot.y}px` }

  /** Puts back what it's holding. */
  let() {
    if (!this.kept) return
    const t = this.kept, m = this.frog.mouth(); this.kept = null; this.figure.hidden = true
    if (calm) t.state = 'home'
    else { t.state = 'out'; t.at = this.now; t.long = 480; t.bend = 60; t.start = { x: m.x + 100, y: m.y } }
    this.lively = this.now + 1200
  }

  has(question) { const fits = finder(question); return this.tiles.some(t => fits(t.photo)) }
  tileAt(x, y) { return this.tiles.find(t => t.state === 'home' && Math.abs(t.x - x) <= STEP / 2 && Math.abs(t.y - y) <= STEP / 2) }
  hover(tile) { if (tile === this.hovered) return; this.hovered = tile; this.canvas.style.cursor = tile ? 'pointer' : ''; this.lively = this.now + 900 }

  // MARK: Drawing

  step(dt) {
    this.now += dt * 1000
    if (this.now > this.lively || scrollY > this.canvas.clientHeight) return
    const { pen } = this
    pen.imageSmoothingEnabled = false
    pen.clearRect(0, 0, this.canvas.width, this.canvas.height)
    const m = this.frog.mouth(), draw = (pen, t, x, y, k) => { const s = Math.max(2, TILE * k); pen.drawImage(t.photo.canvas, Math.round(x - s / 2), Math.round(y - s / 2), Math.round(s), Math.round(s)) }
    for (const t of this.tiles) {
      if (t.turn && this.now >= t.turn) { t.light.goal = t.fits === false ? 0.13 : 1; t.grow.goal = t.fits === false ? 0.72 : 1; if (t.fits) t.grow.speed += calm ? 0 : 7; t.turn = 0 }
      t.light.step(dt); t.grow.step(dt)
      if (t.state === 'home' && t !== this.prey) {
        pen.globalAlpha = clamp(t.light.value); draw(pen, t, t.x, t.y, t.grow.value * (t === this.hovered ? 1.2 : 1))
      } else if (t.state === 'out') {
        const k = (this.now - t.at) / t.long
        if (k < 0) continue
        if (k >= 1) { t.state = 'home'; t.start = null; t.grow.jump(1.14); t.grow.goal = 1; pen.globalAlpha = 1; draw(pen, t, t.x, t.y, 1.14); continue }
        const e = 1 - (1 - k) ** 2.4, from = t.start ?? m, bow = Math.sin(k * Math.PI)
        this.front.draw(p => draw(p, t, mix(from.x, t.x, e) + bow * t.bend * 0.4, mix(from.y, t.y, e) - bow * 70, mix(0.2, 1, e)))
      } else if (t.state === 'in') {
        const k = clamp((this.now - t.at) / t.long)
        if (k >= 1) { t.state = 'gone'; continue }
        const e = k * k * k, dx = t.x - m.x, dy = t.y - m.y, a = Math.atan2(dy, dx) + 2.2 * e, far = Math.hypot(dx, dy) * (1 - e)
        this.front.draw(p => draw(p, t, m.x + Math.cos(a) * far, m.y + Math.sin(a) * far, 1 - 0.75 * e))
      }
    }
    pen.globalAlpha = 1
    if (this.prey) {
      const t = this.prey, k = this.frog.tongue, tip = { x: mix(m.x, t.x, k), y: mix(m.y, t.y, k) }, hit = (this.frog.time('snatch') ?? 0) >= SNATCH.hit
      if (!hit) draw(pen, t, t.x, t.y, 1)
      if (k > 0.01) this.front.draw(p => { this.front.limb(m, tip, this.frog, '#FF4B3E'); if (hit) draw(p, t, tip.x, tip.y, 0.4 + 0.6 * k) })
    }
  }
}
