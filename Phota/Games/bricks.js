// Keep the ball on the lily pad.
const colors = ['r', 'o', 'y', 'g', 's'];
let pad, ball, wall, stuck, lives, level;
function lay() { wall = []; for (let r = 0; r < 5; r++) for (let c = 0; c < 8; c++) wall.push({ x: 1 + c * 8, y: 4 + r * 4, c: colors[r] }); }
function serve() { stuck = true; ball = { x: 0, y: 0, vx: rnd(2) ? 0.7 : -0.7, vy: -(0.95 + level * 0.12) }; }
function start() { pad = W / 2 - 7; lives = 3; level = 0; lay(); serve(); }
function step(t) {
  const go = 1.7; if (held('left')) pad -= go; if (held('right')) pad += go;
  pad = Math.max(0, Math.min(W - 14, pad));
  if (stuck) { ball.x = pad + 7; ball.y = H - 6; if (hit('a') || hit('up')) { stuck = false; beep('hop'); } }
  else for (let k = 0; k < 2; k++) {
    ball.x += ball.vx / 2; ball.y += ball.vy / 2;
    if (ball.x < 1) { ball.x = 1; ball.vx = Math.abs(ball.vx); beep('tick'); } if (ball.x > W - 2) { ball.x = W - 2; ball.vx = -Math.abs(ball.vx); beep('tick'); }
    if (ball.y < 1) { ball.y = 1; ball.vy = Math.abs(ball.vy); beep('tick'); }
    if (ball.vy > 0 && ball.y >= H - 5 && ball.y < H - 2 && ball.x >= pad - 1 && ball.x <= pad + 15) { ball.vy = -Math.abs(ball.vy); ball.vx = (ball.x - pad - 7) / 7 * 1.25; if (Math.abs(ball.vx) < 0.15) ball.vx = 0.2; beep('hop'); }
    const i = wall.findIndex(b => ball.x >= b.x - 1 && ball.x < b.x + 8 && ball.y >= b.y - 1 && ball.y < b.y + 4);
    if (i >= 0) { const b = wall[i]; if (ball.x < b.x || ball.x >= b.x + 7) ball.vx = -ball.vx; else ball.vy = -ball.vy; wall.splice(i, 1); score(score() + 1); beep('eat'); }
    if (ball.y > H + 2) { if (--lives <= 0) { beep('lose'); return over('splash!'); } beep('hit'); serve(); break; }
  }
  if (!wall.length) { level++; beep('win'); lay(); serve(); }
  cls('b'); for (let y = 30; y < H; y += 3) for (let x = (y + (t >> 3)) % 7; x < W; x += 7) px(x, y, 's');
  for (const b of wall) { rect(b.x, b.y, 7, 3, b.c); px(b.x, b.y, 'w'); }
  rect(pad + 1, H - 4, 12, 1, 'g'); rect(pad, H - 3, 14, 1, 'g'); rect(pad + 1, H - 2, 12, 1, 'd'); px(pad + 7, H - 4, 'd');
  rect(ball.x - 1, ball.y - 1, 2, 2, 'w');
  for (let i = 0; i < lives - 1; i++) rect(1 + i * 3, 0, 2, 2, 'p');
}
