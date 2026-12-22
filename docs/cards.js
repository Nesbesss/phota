// The cards. They all work: tick them, drag them, play the record.
import { Pixels, icon, calm, clamp, mix, Spring } from './frog.js'
import { paint } from './art.js'
import { player, SONGS, pop, chime } from './sound.js'

const el = (tag, cls = '', text = '') => { const e = document.createElement(tag); if (cls) e.className = cls; if (text) e.textContent = text; return e }
const moving = []
const picture = (name, size, swap) => { const p = icon(name, undefined, swap); p.canvas.style.cssText = `width:${p.wide * size}px;height:${p.high * size}px;flex:none`; p.canvas.setAttribute('aria-hidden', 'true'); if (p.moves) moving.push(p); return p.canvas }

/** Name, colour, dark or light letters, how wide, where (0 is left and 1 is right, and pixels from the top), and what's on it. */
const CARDS = {
  music: ['FFE38A', 'light', 400, 0.5, 660, music],
  groceries: ['FF8FA3', 'light', 290, 0.03, 530, c => {
    c.append(title('cart', 'groceries'))
    for (const [what, done] of [['oat milk', true], ['tomatoes', false], ['coffee beans', false], ['flies', false]]) {
      const b = el('button', 'todo'), i = el('i'); b.type = 'button'; b.setAttribute('role', 'checkbox'); b.setAttribute('aria-checked', done); i.append(picture('check', 2)); b.append(i, el('span', '', what))
      b.onclick = () => { const on = b.getAttribute('aria-checked') !== 'true'; b.setAttribute('aria-checked', on); pop(on ? 3 : 0) }
      c.append(b)
    }
  }],
  clock: ['7B3F8C', 'night', 236, 0.70, 170, c => {
    const l = el('div', 'line'), a = el('div'), big = el('div', 'big'), half = el('div'), sky = el('div'); a.append(el('div', 'soft', 'tokyo'), big, half); l.append(a, sky); c.append(l)
    let was = ''
    const show = () => {
      const [time, part] = new Date().toLocaleTimeString('en-US', { timeZone: 'Asia/Tokyo', hour: 'numeric', minute: '2-digit' }).toLowerCase().split(/\s/), hour = +new Date().toLocaleString('en-US', { timeZone: 'Asia/Tokyo', hour: 'numeric', hourCycle: 'h23' })
      big.textContent = time; half.textContent = part
      const now = hour > 6 && hour < 18 ? 'sun' : 'moon'; if (now !== was) { was = now; sky.replaceChildren(picture(now, 5)) }
    }
    show(); setInterval(show, 5000)
  }],
  days: ['FF8A2B', 'light', 200, 0.99, 130, c => {
    const now = new Date(), year = now.getFullYear() + 1, l = el('div', 'line'), n = Math.ceil((new Date(year, 0, 1) - now) / 864e5)
    l.append(el('div', 'big', n), picture('rocket', 4)); c.append(el('div', 'soft', 'days until ' + year), l, el('div', '', n === 1 ? 'day' : 'days'))
  }],
  weather: ['3D9BE9', 'light', 300, 0.97, 336, c => {
    const l = el('div', 'line'), a = el('div'); a.append(el('div', 'big', '18°'), el('div', '', 'mostly sunny')); l.append(a, picture('partly', 7)); c.append(el('div', 'soft', 'lisbon'), l)
    const week = el('div', 'line'); week.style.cssText = 'margin-top:12px;text-align:center;align-items:flex-start'
    for (const [day, sky, t] of [['tue', 'partly', '18°'], ['wed', 'sun', '19°'], ['thu', 'rain', '15°'], ['fri', 'storm', '15°']]) { const d = el('div'), p = picture(sky, 4, { s: '2F4FA8' }); p.style.margin = `${2 + (12 - p.height) * 2}px auto`; d.append(el('div', 'soft', day), p, el('div', '', t)); week.append(d) }
    c.append(week)
  }],
  steps: ['24613A', 'night', 440, 0.13, 838, c => {
    const bars = el('div', 'bars'), all = [['mon', 4.2], ['tue', 8.1], ['wed', 6.4], ['thu', 10.2], ['fri', 7.3], ['sat', 3.1], ['sun', 9]]
    for (const [day, n] of all) { const d = el('div', n === 10.2 ? 'top' : ''), i = el('i'); i.style.height = n * 9 + 'px'; d.append(el('div', n === 10.2 ? '' : 'soft', n + 'k'), i, el('div', 'soft', day)); bars.append(d) }
    c.append(el('div', 'soft', 'steps this week'), bars)
  }],
  water: ['8FD9F2', 'light', 230, 0.90, 730, c => {
    let n = 3
    const l = el('div', 'line'), less = el('button', 'dot cut', '−'), more = el('button', 'dot cut', '+'), big = el('div', 'big'), blocks = el('div', 'blocks'); less.textContent = '-'; less.setAttribute('aria-label', 'one glass less'); more.setAttribute('aria-label', 'one glass more')
    for (let i = 0; i < 8; i++) blocks.append(el('i'))
    const show = () => { big.textContent = n;[...blocks.children].forEach((b, i) => b.classList.toggle('on', i < n)) }
    less.onclick = () => { n = Math.max(0, n - 1); show(); pop(0) }; more.onclick = () => { n = Math.min(8, n + 1); show(); n === 8 ? chime() : pop(n) }
    l.append(less, big, more); c.append(el('div', 'soft', 'glasses of water'), l, blocks); show()
  }],
  // The ones it makes when you ask.
  coin: ['FFC23C', 'light', 230, 0.53, 872, c => {
    const p = new Pixels(20, 20), b = el('button'), say = el('div', '', 'click the coin'); b.setAttribute('aria-label', 'flip the coin'); b.style.cssText = 'display:block;margin:8px auto 10px'; p.canvas.style.cssText = 'width:80px;height:80px'; b.append(p.canvas); say.style.textAlign = 'center'; say.setAttribute('aria-live', 'polite')
    const draw = heads => { p.clear(); p.oval(10, 10, 10, 10, 'B85A12'); p.oval(10, 9.6, 9, 9, 'FFE38A'); heads ? p.stamp(['.gg....gg.', 'gWWg..gWWg', 'gWKggggWKg', 'gggggggggg', 'gKggggggKg', 'ggKKKKKKgg', '.gggggggg.'], 5, 6, { g: '2C8F3F', W: 'FFF7E0', K: '0D1210' }) : p.stamp(['..#.#..', '.#.#.#.', '#..#..#', '.#####.', '..###..', '..###..', '...#...'], 6, 6, { '#': 'B85A12' }); p.show() }
    let busy = false
    const flip = async () => {
      if (busy) return
      busy = true; pop(4); say.textContent = '...'
      const heads = Math.random() < 0.5
      if (!calm) for (let i = 0; i < 9; i++) { draw(i % 2 === (heads ? 0 : 1)); await p.canvas.animate([{ transform: `translateY(${-60 * Math.sin(i / 9 * Math.PI)}px) scaleX(1)` }, { transform: `translateY(${-60 * Math.sin((i + 0.5) / 9 * Math.PI)}px) scaleX(.1)` }, { transform: `translateY(${-60 * Math.sin((i + 1) / 9 * Math.PI)}px) scaleX(1)` }], { duration: 90 }).finished }
      draw(heads); say.textContent = heads ? "heads. that's me" : 'tails. a fly'; pop(1); busy = false
    }
    draw(true); b.onclick = flip; c.append(b, say)
  }],
  tea: ['A8B84A', 'light', 230, 0.80, 890, c => {
    let left = 180, timer = 0
    const l = el('div', 'line'), big = el('div', 'big'), go = el('button', 'dot strong cut', 'start'), show = () => { big.textContent = `${Math.floor(left / 60)}:${String(left % 60).padStart(2, '0')}` }
    go.style.marginTop = '10px'
    const stop = () => { clearInterval(timer); timer = 0; go.textContent = 'start' }
    go.onclick = () => { pop(2); if (timer) return stop(); if (!left) left = 180; const end = Date.now() + left * 1000; show(); go.textContent = 'stop'; timer = setInterval(() => { left = Math.max(0, Math.round((end - Date.now()) / 1000)); show(); if (!left) { stop(); big.textContent = 'tea!'; go.textContent = 'again'; chime() } }, 250) }
    l.append(big, picture('coffee', 4)); c.append(el('div', 'soft', 'tea'), l, go); show()
  }],
  moon: ['3B2A5E', 'night', 250, 0.33, 480, c => {
    // Days since a new moon in January 2000, in turns of 29.53 days.
    const age = ((Date.now() / 864e5 - 10962.76) / 29.530588853 % 1 + 1) % 1, lit = Math.round((1 - Math.cos(age * 2 * Math.PI)) * 50), p = new Pixels(22, 22)
    for (let y = 0; y < 22; y++) { const v = (y + 0.5 - 11) / 10.5, half = Math.sqrt(Math.max(0, 1 - v * v)); for (let x = 0; x < 22; x++) { const u = (x + 0.5 - 11) / 10.5; if (Math.abs(u) > half) continue; const edge = Math.cos(age * 2 * Math.PI) * half, on = age < 0.5 ? u > edge : u < -edge; const spot = [[7, 7, 2.4], [14, 12, 3], [8, 15, 1.8], [15, 5, 1.5]].some(([a, b, r]) => Math.hypot(x - a, y - b) < r); p.set(x, y, on ? spot ? 'D8C9A6' : 'FFF3CF' : spot ? '2A1B4E' : '4B2A78') } }
    p.show(); p.canvas.style.cssText = 'width:88px;height:88px;flex:none'
    const names = ['new moon', 'waxing crescent', 'first quarter', 'waxing gibbous', 'full moon', 'waning gibbous', 'last quarter', 'waning crescent'], l = el('div', 'line'), a = el('div')
    a.append(el('div', 'soft', 'tonight'), el('div', '', names[Math.round(age * 8) % 8]), el('div', 'soft', lit + '% lit')); l.append(a, p.canvas); c.append(l)
  }],
}

function title(name, words) { const t = el('div', 'soft'); t.style.cssText = 'display:flex;gap:10px;align-items:center;margin-bottom:6px'; t.append(picture(name, 2), el('span', '', words)); return t }

// MARK: The record player

const deck = { angle: 0, speed: new Spring(0, 0.55), needle: new Spring(0, 0.4, 0.8), drawn: '' }
function music(c) {
  c.style.height = '160px'; c.style.padding = '0'
  const disc = new Pixels(68, 68, 34, 34), arm = new Pixels(100, 80), side = el('div'), name = el('div'), who = el('div', 'soft', 'click play'), blocks = el('div', 'blocks'), row = el('div', 'row')
  disc.canvas.style.cssText = 'position:absolute;left:14px;top:12px;width:136px;height:136px'; arm.canvas.style.cssText = 'position:absolute;left:0;top:0;width:200px;height:160px'
  const plate = new Pixels(72, 72, 36, 36); plate.canvas.style.cssText = 'position:absolute;left:10px;top:8px;width:144px;height:144px'
  side.style.cssText = 'position:absolute;left:196px;right:20px;top:18px'; blocks.style.cssText = 'height:8px;gap:2px;margin:10px 0 12px'
  for (let i = 0; i < 23; i++) blocks.append(el('i'))
  row.style.cssText = 'gap:clamp(6px,1.4vw,16px);flex-wrap:nowrap'
  const button = (rows, label, strong) => { const b = el('button', strong ? 'cut' : ''), p = new Pixels(7, 7); b.setAttribute('aria-label', label); p.canvas.style.cssText = 'width:14px;height:14px;margin:auto'; b.style.cssText = strong ? 'background:var(--ink);width:44px;height:32px' : 'width:32px;height:32px'; b.append(p.canvas); b.draw = (rows, hex) => { p.clear(); p.stamp(rows, rows[0].length > 5 ? 0 : 1, 0, { '#': hex }); p.show() }; b.draw(rows, strong ? player.song.color : '0D1210'); return b }
  const PLAY = ['#....', '###..', '####.', '#####', '####.', '###..', '#....'], PAUSE = ['##.##', '##.##', '##.##', '##.##', '##.##', '##.##', '##.##']
  const back = button(['#....#', '#...##', '#..###', '#.####', '#..###', '#...##', '#....#'], 'the song before'), play = button(PLAY, 'play', true), next = button(['#....#', '##...#', '###..#', '####.#', '###..#', '##...#', '#....#'], 'the next song')
  back.onclick = () => player.next(-1); next.onclick = () => player.next(1); play.onclick = () => player.toggle()
  row.append(back, play, next); side.append(name, who, blocks, row); c.append(plate.canvas, disc.canvas, arm.canvas, side)

  deck.draw = dt => {
    const s = player.song, on = player.isPlaying, part = player.beat / (s.bpm / 60) / (64 * 15 / s.bpm * 4)
    deck.speed.goal = on ? 1 : 0; deck.speed.step(dt); deck.angle += deck.speed.value * dt * 2.6
    deck.needle.goal = on || player.held ? 0.35 + 0.65 * (part % 1) : 0; deck.needle.step(dt)
    const turn = calm ? 0 : Math.round(deck.angle / (Math.PI / 20)), look = [player.n, on, turn, Math.round(deck.needle.value * 60), Math.floor(part % 1 * 23)].join()
    if (look === deck.drawn) return
    if (!deck.drawn.startsWith(player.n + ',' + on)) {
      c.style.setProperty('--c', '#' + s.color); name.textContent = s.title; who.textContent = on ? 'froggy' : player.held ? 'paused' : 'click play'
      play.draw(on ? PAUSE : PLAY, s.color); play.setAttribute('aria-label', on ? 'pause' : 'play'); plate.clear(); plate.oval(0, 0, 36, 36, { FFE38A: 'D3BD75', FF8FA3: 'D37889', '8FD9F2': '78B4C9' }[s.color]); plate.show()
    }
    deck.drawn = look;[...blocks.children].forEach((b, i) => b.classList.toggle('on', part > 0 && i <= part % 1 * 23))
    const a = turn * Math.PI / 20, cos = Math.cos(-a), sin = Math.sin(-a); disc.clear()
    for (let y = -34; y < 34; y++) for (let x = -34; x < 34; x++) {
      const px = x + 0.5, py = y + 0.5, far = Math.hypot(px, py)
      if (far >= 33) continue
      if (far < 23) { const u = px * cos - py * sin, v = px * sin + py * cos; disc.set(x, y, far < 1.6 ? '0D0E12' : far < 3 ? 'FFF7E0' : (Math.floor(u / 5.75) + Math.floor(v / 5.75)) & 1 ? s.record[1] : s.record[0]) } else { const lit = Math.abs(px * 0.5 - py) < far * 0.24; disc.set(x, y, Math.floor(far) % 3 === 0 ? lit ? '4A4E59' : '24262D' : lit ? '24262D' : '0D0E12') }
    }
    disc.show(); arm.clear()
    const v = deck.needle.value, deg = v < 0.35 ? mix(-2, 22, clamp(v / 0.35)) : mix(22, 41, (v - 0.35) / 0.65), r = deg * Math.PI / 180, wx = -Math.sin(r), wy = Math.cos(r)
    for (let y = -5; y < 5; y++) for (let x = -5; x < 5; x++) { const d = Math.hypot(x + 0.5, y + 0.5); if (d < 5) arm.set(85 + x, 11 + y, d < 2 ? s.color : '0D1210') }
    for (let k = 0; k <= 96; k++) for (let w = 0; w < 2; w++) arm.set(Math.round(85 + wx * k / 2) - w, Math.round(11 + wy * k / 2), '0D1210')
    arm.box(Math.round(85 + wx * 48) - 3, Math.round(11 + wy * 48) - 3, 5, 6, 'FF4B3E'); arm.show()
  }
}

// MARK: The desk

export class Desk {
  constructor() {
    this.section = document.getElementById('desk'); this.box = document.getElementById('cards'); this.tidy = document.getElementById('tidy'); this.cards = {}
    for (const name of ['music', 'groceries', 'clock', 'days', 'weather', 'steps', 'water']) this.add(name)
    this.tidy.onclick = () => { for (const n in this.cards) this.cards[n].moved = null; this.layout(true); this.tidy.hidden = true; pop(1) }
    this.layout()
  }

  add(name) {
    const [color, mood, wide, , , fill] = CARDS[name], c = el('div', 'card ' + mood)
    c.style.setProperty('--c', '#' + color); c.style.width = wide + 'px'; c.name = name; c.classList.toggle('wide', wide >= 300)
    fill(c); this.box.append(c); this.cards[name] = c; this.hold(c)
    return c
  }

  place(c) {
    const [, , wide, x, y] = CARDS[c.name], side = parseFloat(getComputedStyle(this.section).paddingLeft), room = this.section.clientWidth - 2 * side - wide
    return c.moved ? { x: clamp(c.moved.x, 0, this.section.clientWidth - wide), y: c.moved.y } : { x: Math.round(side + x * room), y }
  }
  layout(slowly) {
    for (const n in this.cards) {
      const c = this.cards[n], p = this.place(c), was = { x: c.offsetLeft, y: c.offsetTop }
      c.style.left = p.x + 'px'; c.style.top = p.y + 'px'
      if (slowly && !calm) c.animate([{ transform: `translate(${was.x - p.x}px, ${was.y - p.y}px)` }, { transform: 'none' }], { duration: 480, easing: 'cubic-bezier(.3,1.3,.5,1)' })
    }
  }

  hold(c) {
    if (!matchMedia('(hover: hover) and (pointer: fine)').matches) return
    c.addEventListener('pointerdown', e => {
      if (e.button || e.target.closest('button') || innerWidth <= 1180) return
      const from = { x: e.clientX - c.offsetLeft, y: e.clientY - c.offsetTop }
      c.setPointerCapture(e.pointerId); c.classList.add('held')
      const move = e => { c.moved = { x: clamp(e.clientX - from.x, 0, this.section.clientWidth - c.offsetWidth), y: clamp(e.clientY - from.y, 0, this.section.clientHeight - c.offsetHeight) }; c.style.left = c.moved.x + 'px'; c.style.top = c.moved.y + 'px'; this.tidy.hidden = false }
      const up = () => { c.classList.remove('held'); c.removeEventListener('pointermove', move); c.removeEventListener('pointerup', up); c.removeEventListener('pointercancel', up); if (c.moved) this.box.append(c) }
      c.addEventListener('pointermove', move); c.addEventListener('pointerup', up); c.addEventListener('pointercancel', up)
    })
  }

  /** The frog makes a card, and it comes flying out of its wand. If it's already there, that one jumps. */
  make(name, from) {
    let c = this.cards[name]
    if (c) { if (!calm) c.animate([{ transform: 'none' }, { transform: 'translateY(-14px)' }, { transform: 'none' }, { transform: 'translateY(-5px)' }, { transform: 'none' }], { duration: 420 }); return c }
    c = this.add(name); this.layout(); pop(5)
    const r = c.getBoundingClientRect(), dx = from.x - (r.left + r.width / 2), dy = from.y - scrollY - (r.top + r.height / 2)
    if (!calm) c.animate([{ transform: `translate(${dx}px, ${dy}px) scale(.05)` }, { transform: `translate(${dx * 0.35}px, ${dy * 0.35 - 80}px) scale(.8)`, offset: 0.5 }, { transform: 'none' }], { duration: 560, easing: 'cubic-bezier(.3,.7,.4,1.2)' })
    return c
  }

  /** The frog sits on the record player. */
  seat() { const r = this.cards.music.getBoundingClientRect(); return { x: r.left + r.width * 0.72, y: r.top + scrollY + 2 } }
  step(dt, t) { for (const p of moving) p.draw(t); deck.draw(dt) }
}
