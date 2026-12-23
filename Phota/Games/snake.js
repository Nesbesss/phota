// Eat the flies. Don't bite yourself.
const S = 3, C = Math.floor(W / S), R = Math.floor(H / S);
let body, way, turns, fly, grow, wait;
const free = () => { let f; do f = [rnd(C), rnd(R)]; while (body.some(b => b[0] === f[0] && b[1] === f[1])); return f; };
function start() { body = [[6, 8], [5, 8], [4, 8]]; way = [1, 0]; turns = []; grow = 0; wait = 0; fly = [15, 8]; }
function step(t) {
  for (const [k, v] of [['left', [-1, 0]], ['right', [1, 0]], ['up', [0, -1]], ['down', [0, 1]]])
    if (hit(k)) { const last = turns.length ? turns[turns.length - 1] : way; if (last[0] + v[0] || last[1] + v[1]) if (turns.length < 2) turns.push(v); }
  if (++wait >= Math.max(2, 5 - Math.floor(score() / 6))) {
    wait = 0;
    if (turns.length) way = turns.shift();
    const n = [(body[0][0] + way[0] + C) % C, (body[0][1] + way[1] + R) % R];
    if (body.slice(0, -1).some(b => b[0] === n[0] && b[1] === n[1])) { beep('lose'); return over('ouch!'); }
    body.unshift(n);
    if (n[0] === fly[0] && n[1] === fly[1]) { score(score() + 1); grow += 2; beep('eat'); fly = free(); }
    if (grow > 0) grow--; else body.pop();
  }
  for (let y = 0; y < R; y++) for (let x = 0; x < C; x++) rect(x * S, y * S, S, S, (x + y) % 2 ? 'd' : 'j');
  body.forEach((b, i) => rect(b[0] * S, b[1] * S, S, S, i === 0 ? 'l' : i % 2 ? 'g' : 'q'));
  const h = body[0]; px(h[0] * S + 1 + way[0] - way[1], h[1] * S + 1 + way[1] - way[0], 'k'); px(h[0] * S + 1 + way[0] + way[1], h[1] * S + 1 + way[1] + way[0], 'k');
  px(fly[0] * S + 1, fly[1] * S + 1, 'k'); px(fly[0] * S + (t >> 2) % 2 * 2, fly[1] * S, 'i'); px(fly[0] * S + 2 - (t >> 2) % 2 * 2, fly[1] * S, 'i'); px(fly[0] * S + 1, fly[1] * S + 2, 'k');
}
