"""Makes Gulp's water sound effects from scratch, so they're ours to ship.

Nothing is sampled or downloaded. The sounds are built the way real water sounds are made:
- a bubble rings like a sine whose pitch depends on its size and rises as it dies away
  (van den Doel, "Physically based models for liquid sounds", 2005);
- a droplet landing is a tiny filtered click, sometimes trapping a bubble;
- a sheet of water falling back is a surging wash of noise over a fizz of tiny bubbles;
- splashes, breath and sloshing are noise shaped by resonant filters;
- a small room echo glues it together so it sounds recorded, not synthetic.

Run from apps/gulp:  python3 tools/make_sounds.py
It writes 16-bit mono WAVs to a temp folder and converts them to CAF in Gulp/Sounds/.
Add a path to also write a WAV preview of them all, one after another:
    python3 tools/make_sounds.py ~/Desktop/gulp-sounds.wav
"""

import math
import os
import random
import struct
import subprocess
import sys
import tempfile
import wave

RATE = 44100
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "Gulp", "Sounds")


# MARK: Building blocks

def silence(seconds):
    return [0.0] * int(seconds * RATE)


def mix(base, layer, at=0.0, gain=1.0):
    start = max(0, int(at * RATE))
    if len(base) < start + len(layer):
        base = base + [0.0] * (start + len(layer) - len(base))
    for i, v in enumerate(layer):
        base[start + i] += v * gain
    return base


def noise(seconds, shape=lambda x: 1.0, seed=1):
    rnd = random.Random(seed)
    n = int(seconds * RATE)
    return [rnd.uniform(-1, 1) * shape(i / n) for i in range(n)]


def biquad(samples, kind, freq, q=0.707):
    """A standard two-pole filter (RBJ cookbook). `freq` may be a function of x (0…1) to sweep it."""
    out = []
    x1 = x2 = y1 = y2 = 0.0
    n = len(samples)
    coeffs = None
    for i, x in enumerate(samples):
        if coeffs is None or (callable(freq) and i % 32 == 0):
            f = freq(i / max(1, n)) if callable(freq) else freq
            w = 2 * math.pi * min(f, RATE * 0.45) / RATE
            alpha = math.sin(w) / (2 * q)
            cw = math.cos(w)
            if kind == "low":
                b0, b1, b2 = (1 - cw) / 2, 1 - cw, (1 - cw) / 2
            elif kind == "high":
                b0, b1, b2 = (1 + cw) / 2, -(1 + cw), (1 + cw) / 2
            else:  # band, 0 dB peak
                b0, b1, b2 = alpha, 0.0, -alpha
            a0, a1, a2 = 1 + alpha, -2 * cw, 1 - alpha
            coeffs = (b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0)
        b0, b1, b2, a1, a2 = coeffs
        y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2, x1, y2, y1 = x1, x, y1, y
        out.append(y)
    return out


def room(samples, size=0.6, wet=0.18, tail=0.35):
    """A small tiled-room echo (Schroeder: four combs into two all-passes)."""
    dry = samples + silence(tail)
    combs = [int(RATE * t * size) for t in (0.0297, 0.0371, 0.0411, 0.0437)]
    feedback = 0.72
    wet_sum = [0.0] * len(dry)
    for d in combs:
        buf = [0.0] * d
        idx, low = 0, 0.0
        for i, x in enumerate(dry):
            y = buf[idx]
            low = y * 0.6 + low * 0.4  # damp the highs, like soft surfaces
            buf[idx] = x + low * feedback
            idx = (idx + 1) % d
            wet_sum[i] += y
    for d, g in ((int(RATE * 0.005), 0.7), (int(RATE * 0.0017), 0.7)):
        buf = [0.0] * d
        idx = 0
        out = []
        for x in wet_sum:
            b = buf[idx]
            y = -g * x + b
            buf[idx] = x + g * y
            idx = (idx + 1) % d
            out.append(y)
        wet_sum = out
    return [a + b * wet / 4 for a, b in zip(dry, wet_sum)]


def bubble(radius_mm, rise=0.1, amp=1.0):
    """One bubble ringing in the water. 3 mm ≈ 1.1 kHz; bigger is lower and lasts longer."""
    r = radius_mm / 1000
    f0 = 3.26 / r
    damping = 0.13 / r + 0.0072 * r ** -1.5
    climb = rise * damping
    attack = 0.0015 if r < 0.003 else 0.005
    seconds = min(0.6, 6.5 / damping)
    out, phase = [], 0.0
    for i in range(int(seconds * RATE)):
        t = i / RATE
        phase += 2 * math.pi * f0 * (1 + climb * t) / RATE
        out.append(amp * math.exp(-damping * t) * min(1.0, t / attack) * math.sin(phase))
    return out


def droplet(rnd, size=1.0):
    """One drop landing: a tiny bright tick, and now and then the bubble it traps."""
    tick = biquad(noise(0.004, lambda x: (1 - x) ** 2, seed=rnd.randrange(10 ** 6)),
                  "band", rnd.uniform(2500, 6500), 1.2)
    s = [v * 2.5 * size for v in tick]
    if rnd.random() < 0.35:
        s = mix(s, bubble(rnd.uniform(0.9, 2.2), rnd.uniform(0.05, 0.25), 0.35 * size), at=0.001)
    return s


def spray(seconds, per_second, shape=lambda x: 1.0, seed=3, size=1.0):
    """Lots of drops landing: spatter, rain, a splash falling back."""
    rnd = random.Random(seed)
    out = silence(seconds + 0.2)
    t = 0.0
    while t < seconds:
        t += rnd.expovariate(per_second)
        level = shape(min(1.0, t / seconds))
        if rnd.random() < level:
            out = mix(out, droplet(rnd, size * rnd.uniform(0.3, 1.0)), at=t)
    return out


def rain_drop(rnd, size=1.0):
    """A raindrop landing in water: a soft, dull tap, and usually the "plop" of the bubble it traps.
    Lower and softer than `droplet`, which would sound like ice or grit."""
    tap = biquad(noise(0.009, lambda x: (1 - x) ** 3, seed=rnd.randrange(10 ** 6)),
                 "band", rnd.uniform(650, 2000), 0.8)
    s = [v * 1.4 * size for v in tap]
    if rnd.random() < 0.75:
        s = mix(s, bubble(rnd.uniform(1.8, 4.5), rnd.uniform(0.05, 0.3), 0.55 * size), at=0.002)
    return s


def rain(seconds, per_second, shape=lambda x: 1.0, seed=5):
    """Water raining down onto water: lots of soft plops over a gentle hiss."""
    rnd = random.Random(seed)
    out = silence(seconds + 0.3)
    t = 0.0
    while t < seconds:
        t += rnd.expovariate(per_second)
        level = shape(min(1.0, t / seconds))
        if rnd.random() < level:
            out = mix(out, rain_drop(rnd, rnd.uniform(0.25, 1.0)), at=t)
    hiss = biquad(biquad(noise(seconds, shape, seed=seed + 1), "low", 2200), "high", 300)
    return mix(out, hiss, gain=0.22)


def downpour(seconds, shape=lambda x: 1.0, seed=7):
    """A sheet of water falling back into water. Not separate drops, which sound like grit:
    a hiss that surges and eases like a wave breaking, a low weight under it, and a fizz of
    tiny bubbles so dense they blur into one sound."""
    n = int(seconds * RATE)
    # Slow, uneven surges, so it moves like falling water rather than a steady static.
    gust = biquad(biquad(noise(seconds, seed=seed), "low", 9), "low", 9)
    top = max(abs(v) for v in gust) or 1.0
    gust = [0.55 + 0.45 * v / top for v in gust]
    env = [shape(i / n) * g for i, g in enumerate(gust)]
    wash = biquad(biquad(noise(seconds, seed=seed + 1), "low", lambda x: 2800 - 1200 * x, 0.6), "high", 260)
    body = biquad(noise(seconds, seed=seed + 2), "low", 520, 0.9)
    out = [(w * 1.0 + b * 1.6) * e for w, b, e in zip(wash, body, env)]
    fizz = bubbles(seconds, 1600, (0.6, 1.6), rise=(0.0, 0.08), shape=shape, seed=seed + 3)
    out = mix(out + silence(0.3), fizz, gain=0.07)
    # A couple of heavier lumps landing early on, deep and soft.
    rnd = random.Random(seed + 4)
    for at in (0.03, 0.14, 0.27):
        lump = biquad(noise(0.12, lambda x: min(1, x / 0.25) * (1 - x) ** 2, seed=rnd.randrange(10 ** 6)),
                      "low", 380, 0.8)
        out = mix(out, lump, at=at + rnd.uniform(0, 0.04), gain=1.4)
    return out


def bubbles(seconds, per_second, sizes_mm, rise=(0.02, 0.15), shape=lambda x: 1.0, seed=4):
    """A cloud of bubbles: gurgles, glugs, churn."""
    rnd = random.Random(seed)
    out = silence(seconds + 0.3)
    lo, hi = math.log(sizes_mm[0]), math.log(sizes_mm[1])
    t = 0.0
    while t < seconds:
        t += rnd.expovariate(per_second)
        level = shape(min(1.0, t / seconds))
        if rnd.random() < level:
            size = math.exp(rnd.uniform(lo, hi))
            out = mix(out, bubble(size, rnd.uniform(*rise), level * rnd.uniform(0.3, 1.0)), at=t)
    return out


def thud(f0, f1, seconds, decay):
    """A low knock whose pitch drops: something heavy meeting water, or a throat closing."""
    out, phase = [], 0.0
    for i in range(int(seconds * RATE)):
        t = i / RATE
        phase += 2 * math.pi * (f0 + (f1 - f0) * t / seconds) / RATE
        out.append(math.sin(phase) * math.exp(-t / decay) * min(1.0, t / 0.002))
    return out


def env_swell(peak):
    return lambda x: x / peak if x < peak else max(0.0, 1 - (x - peak) / (1 - peak)) ** 2


def finish(samples, loudness, echo=0.18):
    """Adds the room, then sets how loud it sounds (the loudest 50 ms), not just its peak,
    so a short sharp crack isn't quieter than a long splash."""
    s = room(samples, wet=echo) if echo else samples
    s = biquad(s, "high", 45)  # no rumble below what phones can play
    w = int(0.05 * RATE)
    loudest = max(math.sqrt(sum(v * v for v in s[i:i + w]) / w) for i in range(0, max(1, len(s) - w), w // 4))
    gain = loudness * 0.25 / (loudest or 1.0)
    top = max(abs(v) for v in s) or 1.0
    gain = min(gain, 0.95 / top)
    s = [v * gain for v in s]
    end = len(s)
    while end > 0 and abs(s[end - 1]) < 0.002:
        end -= 1
    s = s[:end + int(0.01 * RATE)]
    n = min(len(s), int(0.01 * RATE))
    for i in range(n):
        s[-1 - i] *= i / n
    return s


# MARK: The sounds

def bubble_wobble():
    # A single drip into a full glass.
    rnd = random.Random(10)
    s = mix(silence(0.25), droplet(rnd, 0.6))
    s = mix(s, bubble(2.9, rise=0.18), at=0.0015, gain=0.9)
    return finish(s, 0.55, echo=0.22)


def bubble_pop():
    # A wet bubble bursting: a sharp crack, then a fine spatter.
    crack = biquad(biquad(noise(0.006, lambda x: (1 - x) ** 3, seed=20), "high", 1800), "low", 7000)
    s = mix(silence(0.3), crack, gain=0.7)
    s = mix(s, biquad(noise(0.04, lambda x: (1 - x) ** 1.5, seed=21), "band", 1100, 0.9), at=0.001, gain=1.6)
    s = mix(s, spray(0.14, 160, lambda x: 1 - x, seed=22, size=0.7), at=0.008, gain=1.2)
    return finish(s, 0.75, echo=0.15)


def bubble_split():
    # A finger swished through water.
    swish = biquad(noise(0.2, lambda x: math.sin(math.pi * x) ** 1.5, seed=30), "band",
                   lambda x: 500 + 1400 * x, 1.4)
    s = mix(silence(0.35), swish, gain=1.4)
    s = mix(s, bubbles(0.16, 220, (2, 6), shape=lambda x: math.sin(math.pi * x), seed=31), at=0.03, gain=0.25)
    s = mix(s, spray(0.1, 60, seed=32, size=0.4), at=0.12, gain=0.5)
    return finish(s, 0.6)


def whale_wiggle():
    # A belly full of water sloshing: there and back again.
    def slosh(seed, gain):
        wash = biquad(noise(0.22, env_swell(0.35), seed=seed), "band", lambda x: 260 + 260 * x, 1.6)
        glug = bubbles(0.2, 90, (7, 18), rise=(0.05, 0.2), shape=env_swell(0.4), seed=seed + 1)
        return mix([v * 1.6 for v in wash], glug, gain=0.5 * gain)
    s = mix(silence(0.6), slosh(40, 1.0))
    s = mix(s, slosh(42, 0.8), at=0.2, gain=0.8)
    return finish(s, 0.6, echo=0.25)


def whale_turn():
    # The whale clears its blowhole: a deep rumble, a big breath out, then the spray rains down.
    rumble = thud(95, 60, 0.4, 0.15)
    breath = biquad(noise(0.55, lambda x: min(1, x / 0.06) * (1 - x) ** 1.6, seed=50), "band",
                    lambda x: 900 + 700 * (1 - x), 0.6)
    hiss = biquad(noise(0.45, lambda x: min(1, x / 0.05) * (1 - x) ** 2.5, seed=51), "high", 3500)
    s = mix(silence(1.5), rumble, gain=0.5)
    s = mix(s, breath, at=0.03, gain=1.5)
    s = mix(s, hiss, at=0.04, gain=0.35)
    s = mix(s, rain(0.8, 160, lambda x: min(1, x / 0.2) * (1 - x), seed=52), at=0.35, gain=0.6)
    return finish(s, 0.65, echo=0.2)


def gulp():
    # A proper throat gulp: wet click, a deep "glunk", a little gurgle on the way down.
    click = biquad(noise(0.008, lambda x: (1 - x) ** 2, seed=60), "band", 1700, 2.0)
    knock = noise(0.02, lambda x: (1 - x) ** 2, seed=61) + silence(0.12)
    glunk = [a + b * 0.6 for a, b in zip(biquad(knock, "band", 210, 9), biquad(knock, "band", 640, 7))]
    s = mix(silence(0.45), click, gain=0.6)
    s = mix(s, [v * 9 for v in glunk], at=0.035)
    s = mix(s, thud(130, 85, 0.12, 0.04), at=0.035, gain=0.35)
    s = mix(s, bubbles(0.12, 70, (8, 14), rise=(0.1, 0.3), seed=62), at=0.15, gain=0.25)
    return finish(s, 0.75, echo=0.1)


def ungulp():
    # A spit take: a sharp "pfft" and a spatter of water everywhere.
    pfft = biquad(noise(0.16, lambda x: min(1, x / 0.015) * (1 - x) ** 2.2, seed=70), "band",
                  lambda x: 2600 - 900 * x, 0.9)
    lips = biquad(noise(0.012, lambda x: (1 - x) ** 2, seed=71), "band", 450, 3)
    s = mix(silence(0.7), lips, gain=1.2)
    s = mix(s, pfft, at=0.006, gain=1.6)
    s = mix(s, spray(0.35, 160, lambda x: min(1, x / 0.15) * (1 - x) ** 1.3, seed=72), at=0.09, gain=0.6)
    return finish(s, 0.65, echo=0.18)


def goal():
    # The whale blows its water out, timed to the animation: a quick breath in (0–0.25 s),
    # a big blow through the blowhole with the jet rushing up, then the water rains down.
    breath = biquad(noise(0.25, lambda x: x ** 2, seed=80), "band", lambda x: 500 + 700 * x, 0.7)
    blow = biquad(noise(0.9, lambda x: min(1, x / 0.03) * (1 - x) ** 2, seed=81), "band",
                  lambda x: 430 - 160 * x, 0.5)
    rumble = thud(78, 44, 0.5, 0.17)
    rush = biquad(noise(0.55, lambda x: min(1, x / 0.02) * (1 - x) ** 1.5, seed=82), "band",
                  lambda x: 3600 - 1200 * x, 0.7)
    gurgle = bubbles(0.3, 220, (4, 12), shape=lambda x: 1 - x, seed=83)
    shower = downpour(1.5, lambda x: min(1, x / 0.15) * (1 - x) ** 1.5, seed=84)
    s = mix(silence(2.6), breath, gain=0.35)
    s = mix(s, blow, at=0.25, gain=1.7)
    s = mix(s, rumble, at=0.25, gain=0.6)
    s = mix(s, rush, at=0.26, gain=0.55)
    s = mix(s, gurgle, at=0.25, gain=0.2)
    s = mix(s, shower, at=0.65, gain=1.4)
    return finish(s, 0.8, echo=0.28)


def bloop(radius_mm, amp=1.0):
    """A big, cartoonish bubble: rings low and swoops up in pitch as it rises. "Bloop"."""
    return bubble(radius_mm, rise=0.55, amp=amp)


def whale_call():
    # The reminder: just bubbles blooping up from the whale. Two big ones, a breath,
    # then a run climbing up like a giggle.
    s = silence(1.6)
    for at, size in ((0.0, 6.5), (0.15, 5.0)):
        s = mix(s, bloop(size), at=at, gain=0.9)
    for i, size in enumerate((5.5, 4.4, 3.5, 2.7)):
        s = mix(s, bloop(size), at=0.5 + i * 0.11, gain=0.85 - i * 0.08)
    s = room(biquad(s, "low", 3500), size=0.7, wet=0.3, tail=0.4)
    return finish(s, 0.85, echo=0)


SOUNDS = {
    "bubble-wobble": bubble_wobble,
    "bubble-pop": bubble_pop,
    "bubble-split": bubble_split,
    "whale-wiggle": whale_wiggle,
    "whale-turn": whale_turn,
    "gulp": gulp,
    "ungulp": ungulp,
    "goal": goal,
    "whale-call": whale_call,
}


def write_wav(path, samples):
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, v)) * 32767)) for v in samples))


def main():
    os.makedirs(OUT, exist_ok=True)
    preview = []
    with tempfile.TemporaryDirectory() as tmp:
        for name, make in SOUNDS.items():
            samples = make()
            wav = os.path.join(tmp, name + ".wav")
            write_wav(wav, samples)
            caf = os.path.join(OUT, name + ".caf")
            subprocess.run(["afconvert", "-f", "caff", "-d", "LEI16", wav, caf], check=True)
            print(f"{os.path.normpath(caf)}  {len(samples) / RATE:.2f} s")
            # In the preview, the quick ones play three times, as they would in the app.
            repeats = 3 if name in ("bubble-wobble", "bubble-pop", "whale-wiggle") else 1
            for _ in range(repeats):
                preview += samples + silence(0.35)
            preview += silence(0.6)
    if len(sys.argv) > 1:
        write_wav(os.path.expanduser(sys.argv[1]), preview)


if __name__ == "__main__":
    main()
