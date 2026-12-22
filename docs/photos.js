// The photos on this page. None of them are real: every one is drawn here, 24 by 24 pixels, with the paint box of the app.
import { icons, paint } from './art.js'
import { Pixels, seeded } from './frog.js'

export const SIDE = 24
const BAYER = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]

/** From one colour to the next, with a checkerboard in between, like on an old computer. */
function fade(p, y0, y1, colors) {
  for (let y = y0; y < y1; y++) for (let x = 0; x < SIDE; x++) {
    const k = (y - y0) / Math.max(1, y1 - y0 - 1) * (colors.length - 1), n = Math.floor(k), d = (BAYER[(y & 3) * 4 + (x & 3)] + 0.5) / 16
    p.set(x, y, colors[Math.min(colors.length - 1, k - n > d ? n + 1 : n)])
  }
}
const pick = (list, r) => list[Math.floor(r * list.length) % list.length]
const stamp = (p, name, x, y, scale = 1, swap = {}, frame = 0) => p.stamp(icons[name][frame % icons[name].length], x, y, { ...paint, ...swap }, scale)
const hills = (p, y, tall, slow, seed, hex, light) => { for (let x = 0; x < SIDE; x++) { const top = Math.round(y - tall * (0.5 + 0.5 * Math.sin(x / slow + seed * 6))); p.box(x, top, 1, SIDE - top, hex); if (light) p.set(x, top, light) } }
const sea = (p, y, r, colors = ['2F4FA8', '1F8A8A']) => { fade(p, y, SIDE, colors); for (let n = 0; n < 9; n++) p.row(Math.floor(seeded(n, r * 9) * 22), y + 1 + Math.floor(seeded(n, r * 5) * (SIDE - y - 1)), 2 + n % 3, n % 2 ? '8FD9F2' : '3D9BE9') }
const stars = (p, r, high) => { for (let n = 0; n < 12; n++) p.set(Math.floor(seeded(n, r * 7) * 24), Math.floor(seeded(n, r * 3) * high), n % 3 ? '8F9396' : 'FFF7E0') }
const cloud = (p, x, y) => { p.row(x + 2, y, 4, 'FFF7E0'); p.row(x, y + 1, 9, 'FFF7E0'); p.row(x + 1, y + 2, 7, 'BFE9F5') }

const DAY = [['3D9BE9', '8FD9F2'], ['8FD9F2', 'BFE9F5'], ['3D9BE9', 'BFE9F5', 'FFF7E0']], DUSK = [['2A1B4E', '8E3A8C', 'FF4B3E', 'FFC23C'], ['4B2A78', 'D94F9B', 'FF8A2B', 'FFE38A'], ['8E3A8C', 'FF8FA3', 'FFE38A'], ['2F4FA8', 'FF8FA3', 'FFC23C']]
const NIGHT = ['0D1210', '1B1D22', '3B2A5E'], GRASS = [['58C93B', '24613A'], ['A8B84A', '5C6B2E'], ['58C93B', '2C8F3F']]
const COATS = [{}, { o: '8F9396', w: 'FFF7E0' }, { o: '4C5258', k: 'FFC23C', w: '8F9396' }, { o: 'FFF7E0', p: 'FF8FA3', w: 'D8C9A6' }, { o: '8A5A34' }]
const WALLS = [['D8C9A6', '8A5A34'], ['1F8A8A', '173F2B'], ['D94F9B', '7B3F8C'], ['8FD9F2', '3D9BE9'], ['FFE38A', 'FF8A2B'], ['B3263A', '4A3226'], ['A8B84A', '5C6B2E']]

/** How to draw it, what it's called, and the words that find it. r is a different number for every photo. */
const SCENES = [
  ['a sunset', 'sunset sun sea water evening beach orange sky holiday', (p, r) => {
    const y = 13 + Math.floor(r * 4), x = 6 + Math.floor(seeded(1, r) * 12)
    fade(p, 0, y, pick(DUSK, r * 3.7)); p.oval(x, y, 4, 4, 'FFE38A'); sea(p, y, r, ['7B3F8C', '2A1B4E'])
    for (let n = 0; n < 6; n++) p.row(x - 3 + n % 3, y + 1 + n, 5 - n % 3, n % 2 ? 'FFC23C' : 'FF8A2B')
  }],
  ['the beach', 'beach sea sand summer holiday umbrella sun water', (p, r) => { fade(p, 0, 9, pick(DAY, r * 5)); sea(p, 9, r, ['3D9BE9', '8FD9F2']); fade(p, 15, SIDE, ['FFE38A', 'D8C9A6']); stamp(p, 'umbrella', 4 + Math.floor(r * 8), 8, 1, { r: pick(['FF4B3E', 'FFC23C', 'D94F9B', '1F8A8A'], r * 7) }) }],
  ['a boat', 'boat sea water sailing holiday summer', (p, r) => { fade(p, 0, 14, r > 0.6 ? pick(DUSK, r * 9) : pick(DAY, r * 5)); sea(p, 14, r); stamp(p, 'boat', 3 + Math.floor(r * 8), 5, 1, { s: '3D9BE9' }) }],
  ['the mountains', 'mountain mountains snow hiking hike winter holiday', (p, r) => {
    fade(p, 0, SIDE, pick([...DAY, DUSK[2]], r * 9))
    for (const [x, top, c, s] of [[4 + r * 6, 6, '8F9396', 'FFF7E0'], [17 - r * 3, 3, '4C5258', 'FFF7E0']]) for (let y = top; y < 20; y++) { const h = (y - top) * 0.8 + 1; for (let d = -Math.floor(h); d <= h; d++) p.set(Math.round(x + d), y, y - top < 4 + (Math.round(x + d) & 1) ? s : c) }
    hills(p, 21, 3, 3, r, '24613A', '2C8F3F')
  }],
  ['a tree', 'tree forest nature park spring green autumn walk', (p, r) => { fade(p, 0, 18, pick(DAY, r * 5)); fade(p, 17, SIDE, pick(GRASS, r * 3)); if (r > 0.4) cloud(p, 14, 2); stamp(p, 'tree', 2 + Math.floor(r * 9), 7, 1, r > 0.55 ? { g: 'FF8A2B', l: 'FFC23C', d: 'B3263A' } : {}) }],
  ['city at night', 'city night buildings lights evening dark', (p, r) => {
    fade(p, 0, SIDE, NIGHT); stars(p, r, 9); if (r > 0.5) p.oval(5, 4, 2, 2, 'FFE38A')
    for (let n = 0; n < 6; n++) { const w = 4 + Math.floor(seeded(n, r) * 3), top = 7 + Math.floor(seeded(n, r * 2) * 10), x = n * 4; p.box(x, top, w, SIDE - top, n % 2 ? '1B1D22' : '2F4FA8'); for (let y = top + 1; y < SIDE; y += 2) for (let i = x + 1; i < x + w - 1; i += 2) if (seeded(y * 31 + i, r) > 0.45) p.set(i, y, seeded(y + i, r) > 0.8 ? 'FF8A2B' : 'FFE38A') }
  }],
  ['a cat', 'cat cats kitten pet animal cute', (p, r) => { fade(p, 0, SIDE, pick(WALLS, r * 11)); const big = r > 0.45; if (!big) p.box(0, 19, 24, 5, '4A3226'); stamp(p, 'cat', big ? 0 : 6, big ? 2 : 8, big ? 2 : 1, pick(COATS, r * 7)) }],
  ['a cat at home', 'cat cats window pet animal home', (p, r) => { p.box(0, 0, 24, 24, pick(['D8C9A6', '8A5A34', '7B3F8C'], r * 4)); fade(p, 2, 17, pick([...DAY, DUSK[1]], r * 8)); p.box(11, 2, 1, 15, 'FFF7E0'); p.box(0, 17, 24, 2, 'FFF7E0'); stamp(p, 'cat', r > 0.5 ? 1 : 11, 6, 1, pick(COATS, r * 13)) }],
  ['a dog', 'dog dogs puppy pet animal park walk', (p, r) => { fade(p, 0, 9, pick(DAY, r * 5)); fade(p, 9, SIDE, pick(GRASS, r * 5)); const big = r > 0.55; stamp(p, 'dog', big ? 0 : 6, big ? 1 : 9, big ? 2 : 1, r > 0.7 ? { n: 'D8C9A6', u: '8A5A34' } : {}) }],
  ['a birthday cake', 'cake birthday party candles food sweet celebration', (p, r) => {
    fade(p, 0, 18, pick([['3B2A5E', '7B3F8C'], ['1B1D22', '4A3226'], ['1F8A8A', '173F2B'], ['B3263A', '4A3226']], r * 6)); p.box(0, 18, 24, 6, pick(['FFF7E0', 'D8C9A6', '8FD9F2'], r * 8))
    for (let n = 0; n < 9; n++) p.set(Math.floor(seeded(n, r * 4) * 24), Math.floor(seeded(n, r * 8) * 9), pick(['FF4B3E', 'FFC23C', '58C93B', '8FD9F2'], seeded(n, 4)))
    stamp(p, 'cake', 6, 9, 1, { p: pick(['FF8FA3', 'FFF7E0', '8A5A34', '8FD9F2'], r * 5) }, r > 0.5 ? 1 : 0)
  }],
  ['coffee', 'coffee breakfast morning cup cafe table', (p, r) => { fade(p, 0, 15, pick(WALLS, r * 9)); fade(p, 15, SIDE, ['8A5A34', '4A3226']); stamp(p, 'coffee', 6, 7, 1, { t: '4A3226' }, r > 0.5 ? 1 : 0) }],
  ['pizza', 'pizza food dinner eating lunch cheese', (p, r) => { fade(p, 0, SIDE, pick([['B3263A', '4A3226'], ['24613A', '173F2B'], ['4C5258', '1B1D22']], r * 5)); p.oval(12, 12, 11, 11, 'FFF7E0'); stamp(p, 'pizza', 6, 6) }],
  ['tulips', 'flowers flower tulips tulip spring field garden holland', (p, r) => { fade(p, 0, 8, pick(DAY, r * 5)); if (r > 0.3) cloud(p, 3 + Math.floor(r * 9), 2); const rows = ['FF4B3E', 'FFC23C', 'D94F9B', 'FF8A2B', '7B3F8C', 'FF8FA3']; for (let y = 8; y < SIDE; y++) for (let x = 0; x < SIDE; x++) { const n = Math.floor(Math.sqrt((y - 8) * 3)); p.set(x, y, (x + y * 2) % 3 === 0 ? '24613A' : rows[(n + Math.floor(r * 6)) % 6]) } }],
  ['a flower', 'flower flowers garden spring pink', (p, r) => { fade(p, 0, SIDE, pick(GRASS, r * 5)); stamp(p, 'flower', 0, 0, 2, { p: pick(['FF8FA3', 'FF4B3E', 'FFF7E0', 'FFC23C'], r * 9), l: 'FFE38A' }) }],
  ['on the road', 'car road trip drive travel holiday', (p, r) => { fade(p, 0, 13, pick([...DAY, ...DUSK], r * 9)); hills(p, 14, 4, 4, r, '24613A', '2C8F3F'); p.box(0, 16, 24, 8, '4C5258'); for (let x = 1; x < 24; x += 6) p.row(x, 21, 3, 'FFF7E0'); stamp(p, 'car', 3 + Math.floor(r * 8), 9, 1, r > 0.5 ? { r: '3D9BE9', c: '2F4FA8' } : {}) }],
  ['my bike', 'bike bicycle cycling ride street', (p, r) => { fade(p, 0, 17, pick(WALLS, r * 7)); for (let y = 2; y < 17; y += 4) for (let x = (y / 2) % 4; x < 24; x += 6) p.row(x, y, 3, '4A3226'); fade(p, 17, SIDE, ['8F9396', '4C5258']); stamp(p, 'bike', 6, 9) }],
  ['snow', 'house home snow winter cold christmas', (p, r) => { fade(p, 0, 17, r > 0.5 ? ['1B1D22', '2F4FA8'] : ['8F9396', 'BFE9F5']); p.box(0, 17, 24, 7, 'FFF7E0'); stamp(p, 'house', 6, 8, 1, { s: 'FFC23C', w: 'D8C9A6' }); for (let n = 0; n < 22; n++) p.set(Math.floor(seeded(n, r * 3) * 24), Math.floor(seeded(n, r * 6) * 20), 'FFF7E0') }],
  ['from the plane', 'plane flight travel sky clouds holiday airplane', (p, r) => { fade(p, 0, SIDE, r > 0.6 ? pick(DUSK, r * 9) : pick(DAY, r * 5)); cloud(p, Math.floor(r * 6), 4); cloud(p, 13, 18); stamp(p, 'plane', 5, 6) }],
  ['the moon', 'moon night sky stars dark evening', (p, r) => { fade(p, 0, SIDE, NIGHT); stars(p, r, 22); stamp(p, 'moon', 4 + Math.floor(r * 7), 3) ; hills(p, 22, 3, 4, r, '0D1210') }],
  ['christmas', 'christmas tree xmas winter december lights presents', (p, r) => { fade(p, 0, 18, pick([['4A3226', '8A5A34'], ['B3263A', '4A3226'], ['3B2A5E', '1B1D22']], r * 5)); p.box(0, 18, 24, 6, '4A3226'); stamp(p, 'xmas', 3, 7, 1, {}, r > 0.5 ? 1 : 0); stamp(p, 'gift', 14, 13, 1, r > 0.5 ? { r: '3D9BE9', c: '2F4FA8' } : {}) }],
  ['a campfire', 'fire campfire camping night friends evening warm', (p, r) => { fade(p, 0, 17, NIGHT); stars(p, r, 12); hills(p, 19, 3, 5, r, '173F2B'); p.oval(12, 21, 8, 2, 'FF8A2B'); stamp(p, 'fire', 6, 9, 1, {}, r > 0.5 ? 1 : 0) }],
  ['a rainy street', 'rain umbrella city street autumn wet weather', (p, r) => { fade(p, 0, 18, ['4C5258', '8F9396']); p.box(2, 5, 6, 13, '4A3226'); p.box(15, 3, 7, 15, '1B1D22'); for (let y = 6; y < 17; y += 3) { p.set(4, y, 'FFC23C'); p.set(17, y, 'FFE38A'); p.set(19, y + 1, 'FFE38A') } fade(p, 18, SIDE, ['4C5258', '1B1D22']); stamp(p, 'umbrella', 5, 9, 1, { r: pick(['FF4B3E', 'FFC23C', '3D9BE9'], r * 7) }); for (let n = 0; n < 16; n++) { const x = Math.floor(seeded(n, r) * 24), y = Math.floor(seeded(n, r * 2) * 22); p.set(x, y, 'BFE9F5'); p.set(x, y + 1, 'BFE9F5') } }],
  ['the train', 'train station travel trip', (p, r) => { fade(p, 0, 16, pick([...DAY, ...DUSK], r * 9)); fade(p, 16, SIDE, ['8A5A34', '4C5258']); stamp(p, 'train', 6, 8, 1, r > 0.4 ? { s: 'FFC23C', b: '2F4FA8' } : {}) }],
  ['football', 'football ball soccer sport sports game match', (p, r) => { for (let y = 0; y < SIDE; y++) p.row(0, y, 24, Math.floor(y / 4) % 2 ? '58C93B' : '2C8F3F'); if (r > 0.4) p.box(0, 5, 24, 1, 'FFF7E0'); stamp(p, 'ball', 3 + Math.floor(r * 8), 8) }],
  ['a rainbow', 'rainbow rain sky hills weather', (p, r) => { fade(p, 0, SIDE, ['3D9BE9', 'BFE9F5']); ['FF4B3E', 'FF8A2B', 'FFE38A', '58C93B', '3D9BE9', '7B3F8C'].forEach((c, n) => { for (let a = 0; a < 200; a++) { const x = Math.round(12 + Math.cos(a / 200 * Math.PI) * (14 - n)), y = Math.round(19 - Math.sin(a / 200 * Math.PI) * (14 - n)); p.set(x, y, c); p.set(x, y + 1, c) } }); hills(p, 20, 3, 4, r, '2C8F3F', '58C93B') }],
  ['friends', 'friends people sea beach holiday summer together', (p, r) => { fade(p, 0, 10, r > 0.5 ? pick(DUSK, r * 9) : pick(DAY, r * 5)); sea(p, 10, r); fade(p, 16, SIDE, ['FFE38A', 'D8C9A6']); stamp(p, 'people', 6, 11, 1, { r: pick(['FF4B3E', 'FFC23C', '7B3F8C'], r * 7), t: pick(['D8C9A6', '8A5A34', 'FFE38A'], r * 11) }) }],
  ['me', 'frog froggy selfie you me yourself pond green', (p, r) => { fade(p, 0, SIDE, pick([['1F8A8A', '173F2B'], ['3D9BE9', '8FD9F2'], ['FF8FA3', 'D94F9B']], r * 5)); stamp(p, 'frog', 0, 2, 2) }],
]

/** Photo number n: a small canvas, what it's called, and the words that find it. */
export function photo(n) {
  // The frog doesn't take a selfie that often.
  let s = Math.floor(seeded(n, 21) * (SCENES.length - 0.55))
  const [name, words, draw] = SCENES[s], r = seeded(n, 22), p = new Pixels(SIDE, SIDE)
  draw(p, r)
  // Corners cut like stairs, like in the app.
  for (const [x, y] of [[0, 0], [1, 0], [0, 1]]) for (const [a, b] of [[x, y], [23 - x, y], [x, 23 - y], [23 - x, 23 - y]]) p.set(a, b, null)
  p.show()
  return { canvas: p.canvas, name, words: words.split(' ') }
}

const SKIP = new Set('a an the of at in on my me with and or photo photos picture pictures show find where is are that one from by i to some all'.split(' '))
const base = w => w.replace(/ies$/, 'y').replace(/(s|ing)$/, '')
/** Which photos a question is about. Every word has to fit. */
export function finder(question) {
  const words = question.toLowerCase().replace(/[^a-z ]/g, ' ').split(/\s+/).filter(w => w && (!SKIP.has(w) || question.trim() === 'me'))
  if (!words.length) return null
  return p => words.every(w => p.words.some(t => t.startsWith(w) || base(t) === base(w)))
}
