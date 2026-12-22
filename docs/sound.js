// Sounds like the ones in the app: pulses, triangles and noise. Nothing plays before you click something.
let ctx, out, hiss

function on() {
  if (!ctx) {
    ctx = new AudioContext(); out = ctx.createGain(); out.gain.value = 0.5
    const soft = ctx.createBiquadFilter(); soft.type = 'lowpass'; soft.frequency.value = 5200
    out.connect(soft).connect(ctx.destination)
    hiss = ctx.createBuffer(1, ctx.sampleRate / 4, ctx.sampleRate)
    const d = hiss.getChannelData(0); for (let i = 0; i < d.length; i++) d[i] = Math.random() * 2 - 1
  }
  if (ctx.state === 'suspended') ctx.resume()
  return ctx
}

function note(type, from, to, at, length, volume, stutter = 0) {
  const o = ctx.createOscillator(), g = ctx.createGain()
  o.type = type; o.frequency.setValueAtTime(from, at); o.frequency.exponentialRampToValueAtTime(to, at + length)
  g.gain.setValueAtTime(0, at); g.gain.linearRampToValueAtTime(volume, at + 0.008); g.gain.exponentialRampToValueAtTime(0.0008, at + length)
  if (stutter) { const l = ctx.createOscillator(), a = ctx.createGain(); l.type = 'square'; l.frequency.value = stutter; a.gain.value = volume * 0.45; l.connect(a).connect(g.gain); l.start(at); l.stop(at + length) }
  o.connect(g).connect(out); o.start(at); o.stop(at + length + 0.02)
}
function tick(at, length, volume) {
  const s = ctx.createBufferSource(), g = ctx.createGain(), f = ctx.createBiquadFilter()
  s.buffer = hiss; f.type = 'highpass'; f.frequency.value = 4000; g.gain.setValueAtTime(volume, at); g.gain.exponentialRampToValueAtTime(0.0008, at + length)
  s.connect(f).connect(g).connect(out); s.start(at); s.stop(at + length)
}

export const croak = () => { const t = on().currentTime; note('square', 262, 330, t, 0.13, 0.12, 44); note('square', 330, 540, t + 0.17, 0.17, 0.14, 52) }
export const pop = (n = 0) => { const t = on().currentTime; note('triangle', 330 + n * 60, 620 + n * 60, t, 0.09, 0.25) }
export const chime = () => { const t = on().currentTime;[523, 659, 784, 1047].forEach((f, n) => note('triangle', f, f, t + n * 0.11, 0.4, 0.3)) }

// MARK: The record player. Three little songs, made for this page. Sixteen steps a bar, four bars. Numbers are half tones above the root; '.' is a rest.

const line = s => s.trim().split(/\s+/).map(n => n === '.' ? null : +n)
export const SONGS = [
  { title: 'pond at night', color: 'FFE38A', record: ['58C93B', '2C8F3F'], bpm: 92, root: 220, chords: [[0, 3, 7, 10], [-4, 0, 3, 7], [3, 7, 10, 14], [-2, 2, 5, 10]],
    lead: line('12 . . 15 . . 12 . 10 . . 7 . . . .  12 . . 15 . . 19 . 17 . 15 . 12 . . .  19 . . 22 . . 19 . 15 . . 14 . . . .  17 . . 14 . . 10 . 14 . 12 . 10 . . .') },
  { title: 'friday hop', color: 'FF8FA3', record: ['FFC23C', 'FF8A2B'], bpm: 124, root: 261.6, chords: [[0, 4, 7, 12], [-3, 0, 4, 9], [5, 9, 12, 17], [-5, 2, 7, 11]],
    lead: line('12 . 16 . 19 . 16 . . 14 . 12 . . 7 .  9 . 12 . 16 . 12 . . 11 . 9 . . 4 .  17 . 21 . 24 . 21 . . 19 . 17 . . 12 .  14 . 19 . 23 . 19 . 17 . 16 . 14 . 11 .') },
  { title: 'the long swim', color: '8FD9F2', record: ['3D9BE9', '2F4FA8'], bpm: 78, root: 196, chords: [[0, 4, 7, 11], [-3, 0, 4, 7], [-7, 0, 5, 9], [-5, -1, 2, 7]],
    lead: line('. . . . 11 . . . 16 . . . 14 . . .  . . . . 12 . . . 7 . . . . . . .  . . . . 9 . . . 14 . . . 12 . . .  . . . . 11 . . . 14 . . . 19 . . .') },
]

export const player = {
  n: 0, isPlaying: false, start: 0, step: 0, timer: 0, held: 0,
  get song() { return SONGS[this.n] },
  /** How many beats there have been. */
  get beat() { return this.isPlaying ? Math.max(0, (ctx.currentTime - this.start) * this.song.bpm / 60) : this.held },
  play() {
    on(); this.isPlaying = true; this.start = ctx.currentTime + 0.12 - this.held * 60 / this.song.bpm; this.step = Math.ceil(this.held * 4)
    clearInterval(this.timer); this.timer = setInterval(() => this.fill(), 60); this.fill()
  },
  pause() { this.held = this.beat; this.isPlaying = false; clearInterval(this.timer) },
  toggle() { this.isPlaying ? this.pause() : this.play() },
  next(by) { const was = this.isPlaying; if (was) this.pause(); this.n = (this.n + by + SONGS.length) % SONGS.length; this.held = 0; if (was) this.play() },
  fill() {
    const s = this.song, long = 15 / s.bpm, hz = n => s.root * 2 ** (n / 12)
    while (this.start + this.step * long < ctx.currentTime + 0.25) {
      const at = Math.max(ctx.currentTime, this.start + this.step * long), i = this.step % 64, chord = s.chords[Math.floor(i / 16)], k = i % 16, turn = Math.floor(this.step / 64)
      const lead = s.lead[i]
      if (lead !== null && turn % 4 !== 3) note('square', hz(lead), hz(lead), at, long * 2.6, 0.075)
      if (k % 2 === 0) { const f = hz(chord[[0, 2, 1, 3][k / 2 % 4]]); note('square', f, f, at, long * 1.5, 0.032) }
      if (k === 0 || k === 6 || k === 10) { const f = hz(chord[0]) / 4; note('triangle', f, f, at, long * 3.4, 0.4) }
      if (turn > 0) { if (k % 4 === 2) tick(at, 0.04, 0.07); if (k % 8 === 4) tick(at, 0.11, 0.13); if (k % 8 === 0) note('triangle', 130, 45, at, 0.12, 0.5) }
      this.step++
    }
  },
}
