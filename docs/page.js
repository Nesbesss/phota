// One frog, and everything it does on its way down the page.
import { Frog, Pixels, Spring, drawFrog, calm, clamp, CANVAS } from './frog.js'
import { Wall } from './wall.js'
import { Desk } from './cards.js'
import { Screen } from './screen.js'
import { Pond } from './pond.js'
import { player, croak, pop } from './sound.js'

const $ = id => document.getElementById(id), wait = ms => new Promise(r => setTimeout(r, ms))
// The size of the words decides where the photos go. Without the font it goes on after a second.
await Promise.race([document.fonts.load('22px Pixel').catch(() => {}), wait(1000)])

// MARK: What flies in front of everything

const front = {
  canvas: $('front'), pen: $('front').getContext('2d'), isDirty: false,
  // One dot is one point of the page. Everything on it is made of big pixels anyway.
  layout() { this.canvas.width = innerWidth; this.canvas.height = innerHeight },
  clear() { if (this.isDirty) { this.pen.setTransform(1, 0, 0, 1, 0, 0); this.pen.clearRect(0, 0, this.canvas.width, this.canvas.height); this.isDirty = false } },
  /** In the coordinates of the page. */
  draw(f) { const p = this.pen; this.isDirty = true; p.setTransform(1, 0, 0, 1, 0, -Math.round(scrollY)); p.imageSmoothingEnabled = false; f(p) },
  /** A tongue, made of the frog's own pixels, two wide, with a thicker end. */
  limb(from, to, frog, color) {
    const p = this.pen, s = frog.size, g = frog.ground, dx = to.x - from.x, dy = to.y - from.y, long = Math.hypot(dx, dy), flat = Math.abs(dx) > Math.abs(dy), snap = (v, o) => Math.floor((v - o) / s) * s + o
    p.fillStyle = color
    for (let k = 0; k <= long / s * 1.5; k++) { const e = Math.min(1, k * s / 1.5 / Math.max(long, 1)); p.fillRect(snap(from.x + dx * e, g.x), snap(from.y + dy * e, g.y), flat ? s : 2 * s, flat ? 2 * s : s) }
    const x = snap(to.x, g.x), y = snap(to.y, g.y); p.fillRect(x - s, y - 2 * s, 3 * s, 5 * s); p.fillRect(x - 2 * s, y - s, 5 * s, 3 * s)
  },
}
front.layout()

// MARK: Where it sits

const frog = new Frog(), body = new Pixels(CANVAS.width, CANVAS.height, CANVAS.x, CANVAS.y, $('frog')), hello = $('hello')
const isSmall = () => innerWidth <= 760, onSeat = id => { const r = $(id).getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.bottom + scrollY } }
frog.perch = () => ({ ...onSeat('seat'), size: isSmall() ? 5 : 7 })
Object.assign(frog, { ground: onSeat('seat'), size: frog.perch().size })

const wall = new Wall(frog, front), desk = new Desk(), screen = new Screen(frog), pond = new Pond(frog)

const places = [
  { id: 'hero', seat: frog.perch, enter: () => demo.start(), leave: () => { demo.stop(); wall.let() } },
  { id: 'desk', seat: () => ({ ...desk.seat(), size: isSmall() ? 4 : 5 }) },
  { id: 'apps', seat: () => ({ ...screen.seat(), size: isSmall() ? 4 : 5 }), enter: () => screen.enter(), leave: () => screen.leave() },
  { id: 'jobs', seat: () => ({ ...onSeat('jobs-seat'), size: isSmall() ? 8 : 13 }), enter: () => hats.enter(), leave: () => hats.leave() },
  { id: 'home', seat: () => ({ ...pond.seat(), size: 5 }), land: () => pond.land() },
]
let here = places[0], next = here, since = 0

function follow(now) {
  const line = scrollY + innerHeight * 0.58
  // The pond is at the very end: there it's enough to have reached the bottom.
  const at = scrollY + innerHeight > document.documentElement.scrollHeight - 200 ? places[4] : places.findLast(p => $(p.id).offsetTop <= line) ?? places[0]
  if (at !== next) { next = at; since = now }
  if (next === here || now - since < 140 || wall.isBusy && here.id === 'hero' && scrollY < innerHeight * 0.4) return
  here.leave?.(); here = next
  // If it's far away, it comes falling in from just outside the screen.
  const goal = here.seat(), top = scrollY - 40, bottom = scrollY + innerHeight + 120
  if (frog.ground.y < top - 200) frog.ground = { x: goal.x, y: top - 200 }
  if (frog.ground.y > bottom) frog.ground = { x: goal.x, y: bottom }
  frog.goTo(here.seat)
  here.enter?.()
}
frog.onLand = () => here.land?.()

// MARK: Asking for photos

const input = $('question'), count = $('count')
let asking = 0
function ask(question, grabs = 700) {
  const n = wall.find(question), id = ++asking
  count.textContent = n ? n : ''
  if (question.trim().length < 2 || n === null) return wall.let()
  if (!n) { wall.let(); wall.find(''); setTimeout(() => { if (id === asking && question === input.value) { frog.play('no'); count.textContent = 'none' } }, 500); return }
  setTimeout(() => { if (id === asking) wall.grab() }, grabs)
}
input.oninput = () => ask(input.value)
input.onfocus = () => demo.end()
$('ask').onsubmit = e => { e.preventDefault(); input.value.trim() ? ask(input.value, 0) : frog.play('croak') }
$('found').onclick = () => { demo.end(); wall.let() }
wall.canvas.addEventListener('pointermove', e => wall.hover(e.pointerType === 'mouse' ? wall.tileAt(e.clientX, e.clientY + scrollY) : null))
wall.canvas.addEventListener('pointerleave', () => wall.hover(null))
wall.canvas.addEventListener('click', e => { const t = wall.tileAt(e.clientX, e.clientY + scrollY); demo.end(); if (t) { pop(3); wall.grab(t) } })

/** Until you ask something yourself, it shows how that works. */
const demo = {
  words: ['cats', 'the sea', 'birthday cake', 'christmas', 'a city at night', 'dogs in the park', 'me'], n: 0, run: 0, isOver: calm,
  async start() {
    if (this.isOver) return
    const run = ++this.run, stopped = () => run !== this.run || this.isOver
    await wait(1600)
    while (!stopped()) {
      while (wall.isBusy || document.hidden) { await wait(300); if (stopped()) return }
      const words = this.words[this.n++ % this.words.length]
      if (!wall.has(words)) { await wait(50); continue }
      for (let i = 1; i <= words.length; i++) { if (stopped()) return; input.value = words.slice(0, i); await wait(85) }
      if (stopped()) return
      ask(words, 900); await wait(5200)
      if (stopped()) return
      input.value = ''; ask(''); await wait(2000)
    }
  },
  stop() { if (this.isOver) return; this.run++; if (input.value) { input.value = ''; ask('') } },
  end() { this.stop(); this.isOver = true },
}

// MARK: Cards and hats

for (const b of document.querySelectorAll('[data-make]')) b.onclick = async () => {
  if (desk.cards[b.dataset.make]) { pop(2); return desk.make(b.dataset.make) }
  if (b.isBusy) return
  b.isBusy = true; pop(2); frog.work('conjuring')
  await wait(calm ? 0 : 1250)
  desk.make(b.dataset.make, { x: frog.ground.x + 12 * frog.size, y: frog.ground.y - 12 * frog.size })
  await wait(400); b.isBusy = false
  if (frog.job === 'conjuring' && here.id === 'desk') frog.work(null)
}

const hats = {
  buttons: [...document.querySelectorAll('#hats button')], n: 0, timer: 0, isYours: false,
  pick(n) { this.n = n; this.buttons.forEach((b, i) => { b.parentElement.classList.toggle('on', i === n); b.setAttribute('aria-pressed', i === n) }); if (here.id === 'jobs') this.wear() },
  wear() { const j = this.buttons[this.n].dataset.job; frog.work(j === 'music' ? null : j) },
  enter() { this.wear(); clearInterval(this.timer); if (!calm) this.timer = setInterval(() => { if (!this.isYours && !document.hidden) this.pick((this.n + 1) % this.buttons.length) }, 4200) },
  leave() { clearInterval(this.timer); frog.work(null) },
}
hats.buttons.forEach((b, i) => { b.onclick = () => { hats.isYours = true; pop(i); hats.pick(i) } })
hats.pick(0)

// MARK: Hello

hello.onclick = () => {
  croak(); demo.end()
  if (here.id === 'hero' && !wall.isBusy) { input.value = ''; count.textContent = ''; asking++; wall.scan() }
  else if (!frog.is('hop')) { frog.stop('croak'); frog.play('croak'); if (here.id === 'home') setTimeout(() => frog.goTo(here.seat, 90), 300) }
}
hello.onpointerenter = () => { frog.alert.goal = 1 }; hello.onpointerleave = () => { frog.alert.goal = 0 }
let pointer = null, moved = -9e9
addEventListener('pointermove', e => { pointer = { x: e.clientX, y: e.clientY }; moved = performance.now() }, { passive: true })

let sized = 0
addEventListener('resize', () => { clearTimeout(sized); sized = setTimeout(() => { front.layout(); if (wall.width !== wall.hero.clientWidth) wall.let(); wall.layout(); if (wall.kept) wall.place(); desk.layout(); screen.layout() }, 120) })
new ResizeObserver(() => pond.layout()).observe($('home'))

// MARK: Time

let last = performance.now(), placed = ''
function tick(now) {
  const dt = Math.min(0.05, (now - last) / 1000); last = now
  front.clear(); follow(now)
  const isParty = here.id === 'jobs' && hats.buttons[hats.n].dataset.job === 'music', dances = (player.isPlaying || isParty) && !frog.job
  frog.groove.goal = dances ? 1 : 0; frog.phones.goal = dances ? 1 : 0; frog.shades.goal = isParty ? 1 : 0; frog.beat = player.isPlaying ? player.beat : now / 1000 * 1.9; frog.tune = player.n + 1
  frog.look(pointer && now - moved < 4000 ? { x: pointer.x, y: pointer.y + scrollY } : wall.kept ? { x: wall.spot.x + 72, y: wall.spot.y } : null)
  frog.step(dt); wall.step(dt); desk.step(dt, now); pond.step(dt)
  const p = frog.pose(), s = frog.size
  drawFrog(p, body); body.show()
  const x = Math.round(frog.ground.x + (Math.round(p.slide) - CANVAS.x) * s), y = Math.round(frog.ground.y - p.lift * s - CANVAS.y * s), at = `translate(${x}px, ${y}px) scale(${s})`
  if (at !== placed) { placed = at; body.canvas.style.transform = at; hello.style.transform = `translate(${x + 15 * s}px, ${y + 24 * s}px)`; hello.style.width = 18 * s + 'px'; hello.style.height = 14 * s + 'px' }
  requestAnimationFrame(tick)
}
if (!calm) { frog.fat.jump(1); frog.play('hold') }
requestAnimationFrame(tick)
await wall.burst()
if (here.id === 'hero') demo.start()
// For looking at the page from the outside, while testing.
if (location.hash === '#test') window.phota = { frog, wall, desk, screen, pond, player, demo, ask }
