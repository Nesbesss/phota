// Hop between the reeds.
const frog = ['.gg.gg.', 'gwkgwkg', 'ggggggg', 'gkkkkkg', '.lllll.', 'g.....g'], up = ['.gg.gg.', 'gkwgkwg', 'ggggggg', 'gkkkkkg', '.lllll.', '.g...g.'];
let y, v, reeds, on, far;
function start() { y = 18; v = 0; on = false; far = 0; reeds = [W + 10, W + 44].map(x => ({ x, gap: rnd(6, 24) })); }
function step(t) {
  const speed = 0.9 + Math.min(0.6, score() * 0.02), hole = Math.max(15, 20 - score() / 8);
  if (hit('a') || hit('up')) { on = true; v = -1.55; beep('hop'); }
  if (on) {
    v = Math.min(2.2, v + 0.15); y += v; far += speed;
    for (const r of reeds) { const old = r.x; r.x -= speed; if (old >= 10 && r.x < 10) { score(score() + 1); beep('eat'); } if (r.x < -8) { r.x += 68; r.gap = rnd(4, Math.floor(H - 12 - hole)); } }
    if (y > H - 10 || reeds.some(r => r.x < 18 && r.x + 6 > 12 && (y < r.gap || y + 5 > r.gap + hole))) { beep('lose'); y = Math.min(y, H - 10); return over('splat!'); }
    if (y < 0) { y = 0; v = 0; }
  } else y = 18 + Math.sin(t / 8) * 2;
  cls('i'); circle(52, 9, 5, 'l');
  for (let i = 0; i < 3; i++) { const x = ((i * 34 - far * 0.25) % 102 + 102) % 102 - 16; rect(x, 12 + i * 6, 12, 3, 'w'); rect(x + 3, 10 + i * 6, 6, 2, 'w'); }
  for (const r of reeds) {
    const x = Math.floor(r.x), low = r.gap + Math.floor(hole);
    rect(x, 0, 6, r.gap, 'd'); rect(x + 1, 0, 1, r.gap, 'g'); rect(x - 1, r.gap - 3, 8, 3, 'n');
    rect(x, low, 6, H, 'd'); rect(x + 1, low, 1, H, 'g'); rect(x - 1, low, 8, 3, 'n');
  }
  rect(0, H - 4, W, 4, 'a'); for (let x = -(Math.floor(far) % 6); x < W; x += 6) rect(x, H - 4, 3, 1, 's');
  draw(on && v < 0 ? up : frog, 11, y);
}
