// Somebody's mail, and the frog that answers it. It asks before it sends anything.
import { Pixels, icon, calm } from './frog.js'
import { pop, chime } from './sound.js'

const REPLY = 'hi marta,\nwe arrive around 16:00. no parking needed.\nsee you friday!', ASKED = 'answer this. we arrive at four, no car.'
const BAYER = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]

export class Screen {
  constructor(frog) {
    this.frog = frog; this.box = document.getElementById('screen'); this.reply = document.getElementById('reply'); this.bubble = document.getElementById('bubble'); this.key = document.getElementById('key'); this.seatAt = document.getElementById('screen-seat')
    this.run = 0; this.isHere = false; this.wasShown = false
    this.key.onclick = () => { pop(2); this.play() }
    addEventListener('keydown', e => { if (e.code === 'MetaRight' && this.isHere && !e.repeat) this.play() })
    this.layout(); this.say(null, 'ask me anything')
  }

  layout() {
    // A wallpaper of sky and hills.
    const w = Math.ceil(this.box.clientWidth / 4), h = Math.ceil(this.box.clientHeight / 4), p = new Pixels(w, h, 0, 0, document.getElementById('paper')), sky = ['3D9BE9', '8FD9F2', 'FFE3C2', 'FFB9A0']
    p.canvas.style.width = w * 4 + 'px'; p.canvas.style.height = h * 4 + 'px'
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) { const k = y / h * 3.2, n = Math.floor(k), d = (BAYER[(y & 3) * 4 + (x & 3)] + 0.5) / 16; p.set(x, y, sky[Math.min(3, k - n > d ? n + 1 : n)]) }
    for (const [cx, cy, s] of [[w * 0.8, h * 0.22, 1], [w * 0.92, h * 0.4, 0.6]]) for (const [dx, dy, r] of [[-12, 0, 5], [-3, -3, 8], [8, 0, 6]]) p.oval(Math.round(cx + dx * s), cy + dy * s, r * 1.6 * s, r * s, 'FFF7E0', -99)
    for (let x = 0; x < w; x++) { const a = Math.round(h * 0.84 - 6 * Math.sin(x / 23) - 2 * Math.sin(x / 7)), b = Math.round(h * 0.93 - 4 * Math.sin(x / 31 + 2)); p.box(x, a, 1, h - a, '2C8F3F'); p.set(x, a, '58C93B'); p.box(x, b, 1, h - b, '24613A'); p.set(x, b, '2C8F3F') }
    p.show()
  }

  seat() { const r = this.seatAt.getBoundingClientRect(); return { x: r.left, y: r.bottom + scrollY } }

  say(said, words, ask) {
    const box = document.createElement('div')
    if (said) { const p = document.createElement('p'); p.className = 'said'; p.textContent = said; box.append(p) }
    const w = document.createElement('p'); w.textContent = words; box.append(w)
    if (ask) {
      const row = document.createElement('div'); row.className = 'row'
      for (const [t, main] of [['yes', true], ['no', false]]) { const b = document.createElement('button'); b.className = 'button cut' + (main ? ' main' : ''); b.style.padding = '6px 20px 8px'; b.textContent = t; b.onclick = () => this.answer(main); row.append(b) }
      box.append(row)
    }
    this.bubble.replaceChildren(box)
    return w
  }

  async play() {
    const run = ++this.run, wait = ms => new Promise(r => setTimeout(r, calm ? 0 : ms)), isOver = () => run !== this.run, { frog } = this
    this.wasShown = true; this.isWaiting = false
    this.key.classList.add('down'); setTimeout(() => this.key.classList.remove('down'), 260)
    this.reply.textContent = ''; frog.work(null); frog.play('wake'); this.say(null, '')
    const said = this.bubble.querySelector('p')
    for (let n = 1; n <= ASKED.length; n++) { said.textContent = ASKED.slice(0, n); await wait(34); if (isOver()) return }
    await wait(420); if (isOver()) return
    frog.work('reading'); this.say(ASKED, 'reading along...')
    await wait(1700); if (isOver()) return
    frog.work('writing'); this.say(ASKED, 'writing...'); this.reply.classList.add('typing')
    await wait(500)
    for (let n = 1; n <= REPLY.length; n++) { if (isOver()) return; this.reply.textContent = REPLY.slice(0, n); await wait(REPLY[n - 1] === '\n' ? 200 : 30) }
    this.reply.classList.remove('typing')
    await wait(350); if (isOver()) return
    this.isWaiting = true; frog.work('asking'); this.say(null, "it's in there. shall i send it?", true)
  }

  answer(yes) {
    this.run++; this.isWaiting = false; this.frog.work(null)
    if (!yes) { this.frog.play('no'); this.say(null, 'okay. it stays a draft.'); pop(0); return }
    this.say(null, 'sent!'); chime(); this.frog.play('spit')
    if (calm) return
    const p = icon('mail').canvas, a = this.reply.getBoundingClientRect(), b = this.box.getBoundingClientRect(); p.style.cssText = 'position:absolute;width:72px;height:60px;z-index:3;left:0;top:0'; this.box.append(p)
    const x = a.left - b.left + a.width / 2, y = a.top - b.top + 20
    p.animate([{ transform: `translate(${x}px, ${y}px) scale(.3)` }, { transform: `translate(${x}px, ${y - 50}px) scale(1)`, offset: 0.35 }, { transform: `translate(${b.width + 90}px, ${-90}px) rotate(12deg)` }], { duration: 1100, easing: 'cubic-bezier(.5,0,.7,.6)' }).finished.then(() => p.remove())
  }

  enter() { this.isHere = true; if (!this.wasShown) setTimeout(() => this.isHere && !this.wasShown && this.play(), calm ? 0 : 1100); else if (this.isWaiting) this.frog.work('asking') }
  leave() {
    this.isHere = false; this.frog.work(null)
    // It finishes what it was doing, without you.
    if (this.wasShown && !this.isWaiting && this.reply.textContent !== REPLY) { this.run++; this.reply.textContent = REPLY; this.reply.classList.remove('typing'); this.isWaiting = true; this.say(null, "it's in there. shall i send it?", true) }
  }
}
