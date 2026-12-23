// Catch flies with your tongue. Leave the wasps alone.
const me = ['..gg...gg..', '.gwkg.gwkg.', '.ggggggggg.', 'ggggggggggg', 'gkkkkkkkkkg', '.ggggggggg.', 'dglllllllgd', 'dd.g...g.dd'];
let x, tongue, bugs, left, wait;
function start() { x = W / 2 - 5; tongue = 0; bugs = []; left = 3; wait = 0; }
function step(t) {
  if (tongue === 0) { if (held('left')) x -= 1.4; if (held('right')) x += 1.4; x = Math.max(0, Math.min(W - 11, x)); }
  if (tongue === 0 && (hit('a') || hit('up'))) { tongue = 1; beep('hop'); }
  const long = tongue ? Math.round(Math.sin(tongue / 12 * Math.PI) * 34) : 0, tip = H - 7 - long;
  if (tongue && ++tongue > 12) tongue = 0;
  if (--wait <= 0) { const way = rnd(2) ? 1 : -1; bugs.push({ x: way > 0 ? -4 : W + 4, y: rnd(3, 24), way, v: 0.4 + Math.random() * 0.5 + score() * 0.015, bad: rnd(5) === 0 && score() > 3, n: rnd(99) }); wait = Math.max(12, 34 - score()); }
  for (const b of bugs) {
    b.x += b.way * b.v; const y = b.y + Math.sin((t + b.n) / 5) * 2;
    if (long > 3 && Math.abs(b.x - x - 5) < 4 && Math.abs(y - tip) < 4) { b.gone = true; if (b.bad) { left--; beep('hit'); } else { score(score() + 1); beep('eat'); } }
    else if (b.x < -6 || b.x > W + 6) { b.gone = true; if (!b.bad) { left--; beep('tick'); } }
  }
  bugs = bugs.filter(b => !b.gone);
  cls('v'); for (let i = 0; i < 14; i++) px(i * 37 % W, i * 23 % 30, i % 3 ? 'p' : 'l');
  circle(54, 9, 4, 'l'); rect(0, H - 3, W, 3, 'd');
  for (const b of bugs) { const y = Math.round(b.y + Math.sin((t + b.n) / 5) * 2), f = (t >> 1) % 2; rect(b.x - 1, y, 3, 2, b.bad ? 'y' : 'k'); if (b.bad) px(b.x, y, 'k'); px(b.x - 1 - f, y - 1, 'i'); px(b.x + 1 + f, y - 1, 'i'); }
  if (long) { rect(x + 5, tip, 1, long, 'r'); rect(x + 4, tip - 1, 3, 2, 'r'); }
  draw(me, x, H - 10);
  for (let i = 0; i < left; i++) rect(1 + i * 4, 1, 3, 2, 'r');
  if (left <= 0) { beep('lose'); over('still hungry'); }
}
