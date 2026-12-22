// A pond at night, where the frog waits for you. The water, the lily pads and the flower are the ones from the first time you open Phota.
import { Pixels, Spring, calm, seeded, ink } from './frog.js'

const U = 4, DEEP = 180, GAP = 184
const BANDS = ['155F62', '104C51', '0C3A41', '092A31'], GLINT = ['1F7B79', '18666A', '124E56', '0D3B44'], EDGES = [7, 15, 24]
const FLOWERS = [
  ['...p...', '..pPp..', '..pPp..', '..gPg..', '...g...'], ['...p...', '.ppPpp.', '.pPwPp.', '.gpPpg.', '...g...'],
  ['....p....', '.p.pwp.p.', '.pppwppp.', 'ppPwywPpp', '.pPpppPp.', '..ggggg..'], ['.....p.....', '..p.pwp.p..', '.wppwwwppw.', 'ppwpyyypwpp', '.pPwyyywPp.', '..PpPPPpP..', '...ggggg...'],
]
const COLORS = { p: 'FF8FB8', P: 'D94F9B', w: 'FFD3E2', y: 'FFC23C', g: '24613A' }
const band = (y, odd) => { const n = EDGES.filter(e => y >= e).length; return n < 3 && y === EDGES[n] - 1 && odd % 2 === 0 ? n + 1 : n }

export class Pond {
  constructor(frog) {
    this.frog = frog; this.section = document.getElementById('home'); this.canvas = document.getElementById('pond'); this.dip = new Spring(0, 0.52, 0.34)
    this.now = 0; this.beat = -1; this.rings = []; this.bloomed = null; this.pads = [-4, -3, -2, -1, 0, 1, 2, 3, 4]
    this.layout()
  }
  layout() {
    const w = Math.ceil(this.section.clientWidth / U / 2) * 2, h = Math.ceil(this.section.clientHeight / U)
    this.p = new Pixels(w, h, 0, 0, this.canvas); this.canvas.style.width = w * U + 'px'; this.canvas.style.height = h * U + 'px'; this.canvas.style.left = (this.section.clientWidth - w * U) / 2 + 'px'
    this.surface = h - DEEP / U; this.beat = -1
    const top = this.section.getBoundingClientRect()
    const words = [...this.section.querySelectorAll('h2, .words > p, .row > a, dt, dd')].map(e => { const r = e.getBoundingClientRect(); return [(r.left - top.left) / U - 2, (r.top - top.top) / U - 1, (r.right - top.left) / U + 2, (r.bottom - top.top) / U + 1] })
    this.stars = Array.from({ length: 130 }, (_, i) => ({ i, x: Math.floor(seeded(i, 13) * w), y: Math.floor(seeded(i, 14) * (this.surface - 14)) })).filter(s => !words.some(([a, b, c, d]) => s.x > a && s.x < c && s.y > b && s.y < d))
  }
  bob(i) { return calm ? 0 : 1.7 * Math.sin(this.now * 1.25 + i * 1.9) }
  /** Where its feet are on the pad in the middle. */
  seat() { const r = this.section.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.bottom + scrollY - DEEP + 18 + Math.round((this.bob(0) + this.dip.value) / U) * U } }
  land() { this.dip.speed += calm ? 0 : 130; this.rings.push(this.now); this.bloomed ??= this.now + 0.25 }

  leaf(cx, cy, i, flower) {
    const p = this.p, m = i % 2 === 0 ? 1 : -1, half = flower === null ? [14, 11, 17, 12][Math.abs(i) % 4] : 18, k = flower === null ? 0.8 : 1
    const set = (x, y, c) => p.set(cx + x, cy + y, c)
    p.oval(cx, cy + 2.2 * k, half, 3.9 * k, '0A2E34'); p.oval(cx, cy + 1.3 * k, half, 3.5 * k, '24613A'); p.oval(cx, cy + 0.6 * k, half - 0.6, 3 * k, '3FA045')
    for (let x = 3; x < half - 4; x++) if (x % 5 !== 4) set(-m * x, -1 - (flower === null ? 0 : 1), '7BD35A')
    for (let x = -half + 4; x < half - 5; x += 6) { set(x, 2, '2E8540'); set(x + 1, 1, '2E8540') }
    if (flower === null) return
    const rows = FLOWERS[flower]; p.stamp(rows, cx - m * 12 - Math.floor(rows[0].length / 2), cy - rows.length + 2, COLORS)
  }

  step(dt) {
    this.now += dt; this.dip.step(dt)
    this.rings = this.rings.filter(r => this.now - r < 1.5)
    const r = this.section.getBoundingClientRect(), beat = calm ? 0 : Math.floor(this.now * (this.rings.length ? 24 : 8))
    if (r.top > innerHeight || beat === this.beat) return
    this.beat = beat
    const { p, surface } = this, w = p.width, t = calm ? 0 : Math.floor(this.now * 8) / 8, mid = w / 2
    p.clear()
    // Stars. Some of them twinkle. They stay away from the words.
    for (const { i, x, y } of this.stars) {
      const k = calm ? 1 : Math.floor(this.now * 1.6 + seeded(i, 12) * 40) % 9, big = i % 9 === 0
      if (k !== 0 || i % 3) p.set(x, y, big ? 'BFE9F5' : k < 3 ? '6B7075' : '3A3F45')
    }
    const mx = Math.floor(w * 0.86), my = 34
    for (let y = -8; y < 8; y++) for (let x = -8; x < 8; x++) if (Math.hypot(x + 0.5, y + 0.5) < 7.4 && Math.hypot(x - 3.2, y + 2.2) >= 6.2) p.set(mx + x, my + y, 'FFF3CF')
    const tops = []
    for (let x = 0; x < w; x++) {
      const top = surface - Math.round(1.15 * Math.sin(x * 0.085 + t) + 0.85 * Math.sin(x * 0.19 - t * 0.75 + 1)); tops[x] = top
      p.set(x, top, '7FE0C4'); p.set(x, top + 1, x % 3 === Math.floor(t * 2) % 3 ? '7FE0C4' : '2E9A8E')
      for (let y = top + 2; y < p.height; y++) p.set(x, y, BANDS[band(y - top, x + y)])
    }
    for (let n = 0; n < 34; n++) {
      const lane = 5 + Math.floor(seeded(n, 3) * 38), long = 3 + Math.floor(seeded(n, 4) * 7), x = (seeded(n, 5) * (w + 30) + t * (0.5 + seeded(n, 6))) % (w + 30) - 15
      if (Math.floor(t * 1.5 + seeded(n, 7) * 9) % 5) p.row(Math.floor(x), surface + lane, long, GLINT[band(lane, 0)])
    }
    // The moon, broken into stripes.
    for (let y = 4; y < 24; y += 2) { const half = Math.round(3.4 - y * 0.09 + 1.3 * Math.sin(y * 1.9 + t * 2.2)), s = Math.round(1.4 * Math.sin(y * 0.8 + t * 1.6)); if (half > 0) p.row(mx + s - half, surface + y, 2 * half, y < 11 ? 'E9DDBB' : '7FA99B') }
    for (const born of this.rings) {
      const age = this.now - born, reach = Math.floor(17 + age * 34), long = Math.max(1, Math.floor(6 - age * 4))
      if (age < 1.1) for (const s of [-1, 1]) for (let k = 0; k < long; k++) { const x = mid + s * (reach + k); if (tops[x]) { p.set(x, tops[x] + 3, '7FE0C4'); if (age < 0.4) p.set(x, tops[x] + 4, '2E9A8E') } }
    }
    for (const i of this.pads) {
      const x = Math.round(mid + i * GAP / U + (i ? 60 / U * (seeded(i + 20, 8) - 0.5) : 0)), y = surface + Math.round(((i ? 20 + 36 * seeded(i + 20, 9) : 14) + this.bob(i) + (i ? 0 : this.dip.value)) / U)
      if (x > -20 && x < w + 20) this.leaf(x, y, i, i ? null : this.bloomed === null ? 0 : calm ? 3 : Math.min(3, Math.max(0, Math.floor((this.now - this.bloomed) / 0.13))))
    }
    p.show()
  }
}
