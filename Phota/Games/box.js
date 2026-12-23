// What every game on a card can use. It only draws in a little box of letters, where every letter is a colour.
const W = __w, H = __h, __p = new Uint8Array(W * H);
let __held = 0, __hit = 0, __beeps = 0, __score = 0, __over = null, __since = 0, __t = 0;
const __keys = { left: 1, right: 2, up: 4, down: 8, a: 16, b: 32 };
const __c = c => c == null || c === '.' || c === ' ' ? 0 : typeof c === 'string' ? c.charCodeAt(0) : c | 0;

function cls(c = 'k') { __p.fill(__c(c)); }
function px(x, y, c = 'w') { x = Math.floor(x); y = Math.floor(y); if (x >= 0 && y >= 0 && x < W && y < H) __p[y * W + x] = __c(c); }
function get(x, y) { x = Math.floor(x); y = Math.floor(y); return x >= 0 && y >= 0 && x < W && y < H && __p[y * W + x] ? String.fromCharCode(__p[y * W + x]) : '.'; }
function rect(x, y, w, h, c = 'w') {
  const x0 = Math.max(0, Math.floor(x)), x1 = Math.min(W, Math.floor(x) + Math.floor(w)), y0 = Math.max(0, Math.floor(y)), y1 = Math.min(H, Math.floor(y) + Math.floor(h)), v = __c(c);
  for (let j = y0; j < y1; j++) for (let i = x0; i < x1; i++) __p[j * W + i] = v;
}
function line(x0, y0, x1, y1, c = 'w') {
  const n = Math.min(2000, Math.max(1, Math.ceil(Math.max(Math.abs(x1 - x0), Math.abs(y1 - y0)))));
  for (let i = 0; i <= n; i++) px(x0 + (x1 - x0) * i / n, y0 + (y1 - y0) * i / n, c);
}
function circle(x, y, r, c = 'w') { r = Math.min(r, W + H); for (let j = -Math.ceil(r); j <= r; j++) for (let i = -Math.ceil(r); i <= r; i++) if (i * i + j * j <= r * r + 0.5) px(x + i, y + j, c); }
// Rows of letters, a point is nothing. Backwards if you want it to look the other way.
function draw(rows, x, y, back = false) {
  for (let j = 0; j < rows.length; j++) { const r = rows[j], n = r.length; for (let i = 0; i < n; i++) { const c = r[back ? n - 1 - i : i]; if (c !== '.' && c !== ' ') px(x + i, y + j, c); } }
}
function width(s) { let w = 0; for (const c of String(s)) w += (__font[c] || __font['?'])[0]; return Math.max(0, w - 1); }
function text(s, x, y, c = 'w') { for (const l of String(s)) { const g = __font[l] || __font['?']; for (let i = 1; i < g.length; i += 2) px(x + g[i], y + g[i + 1], c); x += g[0]; } }
function middle(s, y, c = 'w') { text(s, Math.round((W - width(s)) / 2), y, c); }

// left, right, up, down, a (space, return or a click) and b (x). held is all the time, hit is only the moment you press it.
function held(k) { return (__held & __keys[k]) !== 0; }
function hit(k) { return (__hit & __keys[k]) !== 0; }
function rnd(n = 1, m) { return m === undefined ? Math.floor(Math.random() * n) : n + Math.floor(Math.random() * (m - n + 1)); }
function pick(list) { return list[rnd(list.length)]; }
// hop, eat, hit, win, lose, tick
function beep(s) { __beeps |= { hop: 1, eat: 2, hit: 4, win: 8, lose: 16, tick: 32 }[s] || 0; }
function score(n) { if (n !== undefined) __score = Math.max(-99999999, Math.min(99999999, Math.floor(n) || 0)); return __score; }
function over(words = 'game over') { if (__over === null) { __over = String(words).slice(0, 24); __since = 0; } }
const console = { log() {} };

function __begin() { __t = 0; __score = 0; __over = null; __hit = 0; if (__game.start) __game.start(); }
function __step(held, hit) {
  __held = held; __hit = hit; __beeps = 0;
  if (__over !== null) {
    if (++__since > 18 && (hit & 48)) __begin(); else { __sign(); return; }
  }
  __game.step(__t++);
  if (__over !== null) __sign();
}
function __sign() {
  const lines = [__over, 'space: again'].filter(l => width(l) <= W - 4), w = Math.max(...lines.map(width), 10) + 8, h = lines.length * 11 + 6, x = Math.round((W - w) / 2), y = Math.round((H - h) / 2);
  rect(x + 1, y, w - 2, h, 'w'); rect(x, y + 1, w, h - 2, 'w');
  lines.forEach((l, i) => { if (i === 0 || __since > 18) middle(l, y + 5 + i * 11, i ? 'e' : 'k'); });
}
