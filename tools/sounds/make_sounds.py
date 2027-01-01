"""Makes the game's sound effects: assets/sfx/*.ogg.

Needs Python 3 with numpy, and ffmpeg. Run: python3 tools/sounds/make_sounds.py REPO OUT [name ...]
Most layer files from assets/audio (Kenney, CC0), many of them slowed down, with
synthesized sound; the rest is synthesized whole. Each file has its own random seed,
so making one again changes no other.
"""
import json, os, subprocess, sys, zlib
from concurrent.futures import ThreadPoolExecutor
import numpy as np

SR = 44100
REPO, OUT = sys.argv[1:3]
R = None  # the random generator of the sound being made
_cache = {}


def load(path, rate=1.0):
    if path not in _cache:
        raw = subprocess.run(["ffmpeg", "-v", "error", "-i", f"{REPO}/assets/audio/{path}.ogg", "-ac", "1", "-ar", str(SR), "-f", "f32le", "-"], capture_output=True, check=True).stdout
        x = np.frombuffer(raw, np.float32).astype(float)
        x = x[np.argmax(np.abs(x) > .01 * np.abs(x).max()):]
        _cache[path] = x / np.abs(x).max()
    x = _cache[path]
    return np.interp(np.arange(0, len(x) - 1, rate), np.arange(len(x)), x)


def T(d): return np.arange(int(d * SR)) / SR
def noise(d): return R.standard_normal(int(d * SR))
def jit(a=.06): return R.uniform(1 - a, 1 + a)
def fast(n): return 1 << int(np.ceil(np.log2(n)))


def filt(x, lo=0, hi=20000):
    n = fast(len(x) + 512)
    f = np.fft.rfftfreq(n, 1 / SR)
    g = 1 / (1 + (f / hi) ** 4)
    if lo: g *= 1 - 1 / (1 + (f / lo) ** 4)
    return np.fft.irfft(np.fft.rfft(x, n) * g, n)[:len(x)]


def mix(*events):
    o = np.zeros(max(int(t * SR) + len(x) for t, x in events))
    for t, x in events:
        i = int(t * SR)
        o[i:i + len(x)] += x
    return o


def verb(x, d=1.2, wet=.25, hi=2500):
    ir = filt(noise(d) * np.exp(-T(d) * 5 / d), 120, hi)
    ir /= np.sqrt((ir ** 2).sum())
    m = len(x) + len(ir)
    n = fast(m)
    o = wet * np.fft.irfft(np.fft.rfft(x, n) * np.fft.rfft(ir, n), n)[:m]
    o[:len(x)] += x
    return o


def drop(f0, f1, d, k=12):
    return np.sin(2 * np.pi * np.cumsum(f1 + (f0 - f1) * np.exp(-T(d) * k)) / SR)


def gun(p=1., hi=5000, d=.35):
    t, p = T(d), p * jit(.1)
    crack = filt(noise(d), 300, hi) * np.exp(-t * 38 / p)
    body = filt(noise(d), 60, 900) * np.exp(-t * 16 / p) * 2.2
    return np.tanh(2.2 * (crack * 2.2 + body * .8 + drop(260 / p, 70, d) * np.exp(-t * 16 / p) * .7 * p)) * R.uniform(.75, 1)


def metal(base, d, parts=(1, 2.76, 5.4, 8.93, 11.3), k=6, hi=9000):
    t = T(d)
    x = sum(np.sin(2 * np.pi * base * q * jit(.02) * t + R.uniform(0, 6)) * np.exp(-t * k * (1 + i * .45)) / (1 + i * .5) for i, q in enumerate(parts))
    return filt(x + noise(d) * np.exp(-t * 90) * 1.5, 80, hi) * .5


def thud(d=.4, f=60):
    t = T(d)
    return np.tanh(2 * (drop(f * 3.5, f * 1.3, d, 20) * np.exp(-t * 12) * .8 + filt(noise(d), 150, 1400) * np.exp(-t * 26) * 2.4))


def boom(d=2.6):
    t = T(d)
    return np.tanh(2.5 * (filt(noise(d), 25, 260) * np.exp(-t * 1.9) * 5 + filt(noise(d), 100, 2600) * np.exp(-t * 5) * 1.3 + drop(150, 40, d, 5) * np.exp(-t * 2.2)))


def horn(f, d):
    t = T(d)
    x = sum(np.sin(2 * np.pi * f * h * t * (1 + .0015 * np.sin(2 * np.pi * 4 * t))) / h ** 1.25 for h in range(1, 12))
    return filt(np.tanh(x), 40, 1100) * np.minimum(1, t / .12) * np.minimum(1, (d - t) / .5)


def hit(name, rate=1., spread=.07):
    """A recorded impact, one of its five takes."""
    return load(f"Impact/{name}_00{R.integers(5)}", rate * jit(spread))


def slam(d=.22, weight=1.):
    """A dead, heavy blow: noise and a low push of steady pitch, gone at once."""
    t = T(d)
    return np.tanh(2.2 * (filt(noise(d), 60, 520) * np.exp(-t * 34) * 2.2 * weight + np.sin(2 * np.pi * 62 * t) * np.exp(-t * 26) * .7 * weight + filt(noise(d), 700, 5000) * np.exp(-t * 130)))


def crackle(d, rate, lo=1200, hi=7000):
    """Separate tiny snaps, `rate` a second."""
    x = np.zeros(int(d * SR))
    x[R.integers(0, len(x), int(d * rate))] = R.uniform(-1, 1, int(d * rate)) ** 3 * 30
    return filt(x, lo, hi)


def die():
    t = T(.05)
    return (np.sin(2 * np.pi * R.uniform(1500, 2600) * t) * np.exp(-t * 150) + filt(noise(.05), 800, 5000) * np.exp(-t * 220) + np.sin(2 * np.pi * 280 * t) * np.exp(-t * 90) * .7) * R.uniform(.4, 1)


def layered(name, rate, p, hi, d, g=.9):
    return mix((0, gun(p, hi, d)), (0, filt(load("Audio/" + name, rate * jit()), 90, hi) * g))


# --- one shot of each kind of gun ---
def rifle(): return layered("laser%d" % R.choice([5, 6, 9]), .6, 1.05, 5000, .35)
def carbine(): return layered("laser7", .85, .7, 6500, .25) * .8
def auto(): return layered("laser6", .42, 1.7, 3800, .5)
def cannon(): return mix((0, gun(2.6, 3200, 1.1)), (0, boom(1.6) * .8), (.01, filt(load("Audio/spaceTrash3", .4 * jit()), 50, 2200) * .6))
def scatter(): return mix(*[(t, gun(1.2, 4500, .3) * .7) for t in np.sort(R.uniform(0, .05, 4))], (0, filt(load("Audio/laser7", .5 * jit()), 90, 4000) * .7), (.04, filt(noise(.3), 1500, 6000) * np.exp(-T(.3) * 14) * .6))
def rail(): return mix((0, filt(load("Audio/phaserUp1", .8 * jit(.04)), 90, 5000) * .5), (.35, gun(1.6, 7000, .5)), (.35, filt(load("Audio/laser8", .55 * jit()), 90, 8000) * .8), (.35, metal(640, .6, k=8) * .3))


def plasma():
    d, t = .9, T(.9)
    f = (70 + 900 * np.exp(-t * 7)) * jit(.05)
    c = np.sin(2 * np.pi * np.cumsum(f) / SR + 3 * np.exp(-t * 4) * np.sin(2 * np.pi * np.cumsum(f * 1.41) / SR))
    swell = (filt(noise(.3), 200, 5000) * .3 + np.sin(2 * np.pi * np.cumsum(np.linspace(90, 260, int(.3 * SR))) / SR) * .5) * np.linspace(0, 1, int(.3 * SR)) ** 2
    return mix((0, swell), (.3, np.tanh(2.5 * (c * np.exp(-t * 4) + filt(noise(d), 200, 3500) * np.exp(-t * 7)))), (.3, load("Audio/zap2", .6 * jit()) * .5), (.3, filt(load("Audio/spaceTrash4", .6 * jit()), 80, 5000) * .6))


def acid():
    d, t = 1.1, T(1.1)
    spray = filt(noise(d), 700, 5000) * 1.5 * np.minimum(1, t / .03) * np.exp(-t * 6)
    sizzle = (crackle(d, 900, 1500, 6000) * .09 + filt(noise(d), 1800, 6000) * .5) * np.minimum(1, t / .2) * np.exp(-t * 2.4)
    return mix((0, spray), (.1, sizzle), (.12, filt(noise(.25), 200, 1600) * np.exp(-T(.25) * 18) * .8))


def blast():
    d, t = 1.1, T(1.1)
    front = filt(noise(d), 500, 7000) * np.exp(-t * 32) * 2.6
    roar = filt(noise(d), 90, 1500) * np.exp(-t * 8) * 2.4 + filt(noise(d), 40, 260) * np.exp(-t * 7) * 6
    return mix((0, np.tanh(1.8 * (front + roar))), (.12, crackle(.8, 160, 500, 3500) * np.exp(-T(.8) * 4) * .18), (0, filt(load("Audio/spaceTrash1", .5 * jit()), 200, 3200) * .5))


def dart():
    puff = filt(noise(.16), 500, 4200) * np.exp(-T(.16) * 30) * 1.6
    rush = filt(noise(.16), 900, 3500) * np.hanning(int(.16 * SR)) * .5
    return mix((0, puff), (.03, rush), (.17, hit("impactWood_heavy", .8) * .9), (.17, slam(.16, .7) * .6))


# --- one blow of each kind of close combat weapon ---
def swing(d=.16, lo=900): return filt(noise(d), lo, 6000) * np.hanning(int(d * SR)) * .35
def blade(): return mix((0, swing(.17, 1100) * 1.5), (.11, filt(noise(.1), 1800, 7000) * np.exp(-T(.1) * 42) * .8), (.115, filt(hit("impactPunch_heavy", 1.2), 90, 3500) * .7))


def chain():
    """A two-stroke motor revs up, bites, and labours."""
    d, t = 1.05, T(1.05)
    f = np.interp(t, [0, .1, .3, .36, .85, 1.05], [75, 90, 185, 128, 140, 80]) * jit(.05)
    ph = np.cumsum(f) / SR
    pop = np.exp(-(ph % 1) * 7) * (1 + .35 * (np.floor(ph) % 2))
    bark = filt(pop - pop.mean(), 80, 5200) * 1.7 + filt(noise(d), 500, 6000) * pop * .55
    teeth = filt(noise(d), 1600, 8000) * (.25 + .75 * (ph * 3 % 1 < .45)) * np.interp(t, [0, .32, .36, .85, .95], [.08, .15, 1, .85, .05])
    return np.tanh(2.6 * (bark + teeth * .8)) * np.interp(t, [0, .04, .9, 1.05], [0, 1, .9, 0])


def hammer(): return mix((0, slam(.25, 1.3)), (0, hit("impactPlate_heavy", .62) * .8), (.004, hit("impactMetal_heavy", .7) * .8), (.03, crackle(.2, 260, 600, 4500) * np.exp(-T(.2) * 16) * .12))


def claw():
    d = .17
    sweep = filt(noise(d), R.uniform(900, 1400), 6500) * np.interp(T(d), [0, .03, .12, d], [0, 1, .6, 0])
    rasp = 1 + .9 * np.sign(np.sin(2 * np.pi * R.uniform(70, 110) * T(d)))
    return mix((0, sweep * rasp), (.05, filt(hit("impactPunch_heavy", 1.4), 120, 4000) * .5))


# --- small, medium and large volleys: shots, seconds they spread over ---
GUNS = {
    "rifle": (rifle, [(2, .2), (5, .6), (9, .9)], 1.1, .3, .15),
    "carbine": (carbine, [(3, .2), (7, .55), (12, .9)], .9, .22, .14),
    "auto": (auto, [(3, .28), (6, .65), (10, 1.)], 1.5, .35, .19),
    "cannon": (cannon, [(1, 0), (2, .35), (3, .75)], 2., .4, .25),
    "scatter": (scatter, [(1, 0), (3, .4), (5, .8)], 1.1, .28, .18),
    "rail": (rail, [(1, 0), (3, .4), (5, .8)], 1.5, .35, .19),
    "plasma": (plasma, [(1, 0), (2, .3), (4, .8)], 1.3, .3, .17),
    "acid": (acid, [(1, 0), (3, .4), (5, .8)], .5, .1, .12),
    "blast": (blast, [(1, 0), (3, .45), (5, .9)], .9, .2, .2),
    "dart": (dart, [(1, 0), (3, .4), (5, .8)], .35, .08, .13),
}
MELEE = {"blade": (blade, 3, .22), "chain": (chain, 1, 0), "hammer": (hammer, 2, .42), "claw": (claw, 5, .15)}
EVEN = ("auto", "cannon")  # these fire at a steady beat


def volley(kind, size):
    one, sizes, d, wet, _ = GUNS[kind]
    n, span = sizes[size]
    times = np.linspace(0, span, n) if kind in EVEN or n < 3 else np.sort(np.append(R.uniform(0, span, n - 1), 0))
    return verb(mix(*[(t, one()) for t in times]), d, wet)


def melee(kind):
    one, n, gap = MELEE[kind]
    return verb(mix(*[(i * gap * jit(.15), one()) for i in range(n)]), .35, .08)


# --- other moments ---
def dice(n):
    tap = lambda: load("Sounds/" + R.choice(["tap-a", "tap-b", "switch-b"]), jit()) * R.uniform(.5, 1)
    return verb(mix(*[(t, tap()) for t in np.sort(R.uniform(0, .34, n))], *[(t, die() * .5) for t in R.uniform(0, .34, n // 2)]), .3, .1)


def armor(): return verb(mix((0, hit("impactMetal_medium", .9)), (0, filt(hit("impactPlate_medium", 1.1), 300, 6000)[:int(.14 * SR)] * .5), (0, filt(noise(.05), 2000, 8000) * np.exp(-T(.05) * 90) * .6)), .25, .05)
def fall(): return verb(mix((0, hit("impactSoft_heavy", .8)), (0, slam(.2, .8) * .6), (.07, hit("impactPlate_medium", .75)[:int(.2 * SR)] * .7), (R.uniform(.2, .25), hit("impactPunch_heavy", .8) * .5), (.26, hit("footstep_grass", .7) * .8)), .3, .05)


def wreck():
    d = 1.5
    grind = np.tanh(3 * filt(noise(d), 120, 1800) * (.3 + .7 * (np.cumsum(filt(noise(d), 0, 14) * 90 + 26) / SR % 1 < .5))) * np.interp(T(d), [0, .2, .9, d], [0, .5, .35, 0])
    crush = [(a, hit(R.choice(["impactMetal_heavy", "impactPlate_heavy"]), R.uniform(.45, .75)) * R.uniform(.5, 1)) for a in np.sort(R.uniform(.15, 1.3, 9))]
    return verb(mix((0, slam(.35, 1.6) * 1.3), (0, hit("impactPlate_heavy", .45)), (.05, grind * .6), *crush, (1.25, slam(.35, 1.6) * 1.2), (1.25, hit("impactMining", .5) * .8)), .5, .1, 1800)


def explosion():
    return verb(mix((0, boom()), (.05, gun(2, 5000, .6)), (.05, filt(load("Audio/spaceTrash3", .45), 40, 3000) * .9), (.45, filt(load("Audio/spaceTrash1", .5), 40, 2500) * .5), *[(t, metal(R.uniform(250, 700), .3, k=16) * .25) for t in R.uniform(.5, 1.8, 8)]), 2.2, .4, 1400)


def bell(): return mix((0, metal(98, 2.6, (1, 2, 2.4, 3, 4.5, 5.3), k=1.5, hi=2500)), (0, thud(.7, 42) * .8))
def war_horn(): return mix((0, thud(.6, 45)), (.05, horn(73.4, 1.5) * .8), (.05, horn(110, 1.5) * .5))
def round_bell(): return verb(bell(), 2., .35, 1500)
def objective(): return verb(war_horn(), 1.6, .35)
def match_end(): return verb(mix((0, bell()), (.7, horn(73.4, 2.4) * .8), (.7, horn(110, 2.4) * .5), (1.6, horn(146.8, 1.5) * .4), (.7, thud(.6, 45))), 2.2, .35)
def stamp(): return mix((0, slam(.3, 1.5)), (0, hit("impactPlate_heavy", .5) * .7))


def tactic():
    """A hand-cranked air raid siren winding up, then a stamp."""
    d, t = 1.5, T(1.5)
    ph = np.cumsum(np.interp(t, [0, 1.25, d], [90, 430, 440])) / SR
    x = np.tanh(3 * np.sin(2 * np.pi * ph)) * .6 + np.tanh(3 * np.sin(2 * np.pi * ph * 1.2)) * .4
    return verb(mix((0, filt(x, 120, 1900) * np.interp(t, [0, .3, 1.3, d], [0, .6, 1, 0])), (1.4, stamp())), 1., .25)


def broken(): return verb(mix(*[(t, (drop(f * 1.8, f, .5, 14) * np.exp(-T(.5) * 9) + filt(noise(.5), 200, 1400) * np.exp(-T(.5) * 22) * 1.8) * g) for t, f, g in ((0, 120, 1), (.15, 98, .9), (.31, 76, .85))]), 1.1, .35, 1200)
def mark(): return mix((0, load("Sounds/switch-b", .8)), (.07, np.sin(2 * np.pi * 880 * T(.06)) * np.hanning(int(.06 * SR)) * .25), (.17, np.sin(2 * np.pi * 880 * T(.06)) * np.hanning(int(.06 * SR)) * .25))
def button(): return load("Sounds/switch-a", .9)
def refuse(): return mix((0, filt(load("Sounds/tap-b", .7), 60, 1800)), (.07, filt(load("Sounds/tap-b", .6), 60, 1500)))


# --- movement: loops, whose end runs into their start ---
def loop(events, d):
    n = int(d * SR)
    o = np.zeros(n)
    for t, x in events:
        np.add.at(o, (int(t * SR) + np.arange(len(x))) % n, x)
    return o


def hum(d, make):
    """`make(d)` is steady; its last quarter second fades into its first."""
    x, k = make(d + .25), int(.25 * SR)
    n = int(d * SR)
    w = np.linspace(0, 1, k)
    x = x[:n + k].copy()
    x[:k] = x[:k] * np.sqrt(w) + x[n:n + k] * np.sqrt(1 - w)
    return x[:n]


def march(rate, hard):
    """A squad in step: each beat is several boots, a few hundredths apart."""
    return loop([(i / rate + abs(R.normal(0, .014)), step) for i in range(6) for _ in range(5) for step in
        [mix((0, hit("footstep_concrete", .7) * R.uniform(.5, 1)), (0, slam(.12, .8) * .28 * hard), (.01, hit("footstep_grass", .8)[:int(.14 * SR)] * .3))]], 6 / rate)


def skitter(rate):
    """Many hard, light legs."""
    return loop([((i + R.uniform(-.35, .35)) / rate % 1.5, filt(hit("impactWood_light", R.uniform(1.3, 2.1)), 500, 9000)[:int(.06 * SR)] * R.uniform(.35, 1)) for i in range(int(1.5 * rate))], 1.5)


def walker():
    def step(g): return mix((0, slam(.3, 1.7) * g), (0, hit("impactPlate_heavy", .45) * .8 * g), (.01, hit("impactMetal_heavy", .5) * .7 * g), (.02, hit("impactMining", .6) * .35))
    hiss = filt(noise(.16), 1500, 6000) * np.hanning(int(.16 * SR)) * .16
    return loop([(t, x) for i in range(4) for t, x in ((i * .45, step(1 if i % 2 == 0 else .85)), (i * .45 + .24, hiss))], 1.8)


def engine(d):
    t = T(d)
    ph = np.cumsum(34 * (1 + .03 * np.sin(2 * np.pi * .5 * t))) / SR
    fire = np.exp(-(ph * 2 % 1) * 5) * (1 + .3 * np.sin(2 * np.pi * ph))
    return np.tanh(1.5 * (filt(fire - fire.mean(), 60, 700) * 1.6 + filt(noise(d), 180, 1300) * fire * 1.1 + filt(noise(d), 1500, 4000) * (ph * 6 % 1 < .25) * .12))


def bikes(d):
    """Three rough bike engines at full throttle, not quite at the same speed."""
    t, x = T(d), 0
    for rate in (46, 52, 59):
        speed = rate * jit(.02) * (1 + .05 * np.sin(2 * np.pi * (.6 * t + R.uniform())))
        ph = np.cumsum(speed) / SR
        fire = np.exp(-(ph % 1) * 6) * (1 + .35 * (ph / 2 % 1 < .5))
        x = x + filt(fire - fire.mean(), 70, 1600) * 1.3 + filt(noise(d), 250, 3200) * fire * .9
    return np.tanh(1.1 * x)


def whine(d):
    t = T(d)
    f = 210 * (1 + .02 * np.sin(2 * np.pi * .5 * t))
    x = sum(np.sin(2 * np.pi * np.cumsum(f * h) / SR) / h ** 1.2 for h in (1, 2, 3.01, 5.02))
    return np.tanh(x * .8) * .5 + filt(noise(d), 300, 2800) * .55


OTHER = {  # name: (makers, loudness)
    "dice_few": (lambda: dice(6), 3, .07), "dice_many": (lambda: dice(18), 3, .09),
    "armor": (armor, 3, .1), "fall": (fall, 3, .13), "wreck": (wreck, 1, .19), "explosion": (explosion, 2, .25),
    "round": (round_bell, 1, .14), "objective": (objective, 1, .15), "tactic": (tactic, 1, .14), "broken": (broken, 1, .14),
    "match_end": (match_end, 1, .16), "mark": (mark, 1, .03), "button": (button, 1, .018), "refuse": (refuse, 1, .04),
    "move_march": (lambda: march(3.4, .7), 2, .06), "move_charge": (lambda: march(5.6, 1.), 2, .08),
    "move_bike": (lambda: hum(3., bikes), 2, .07), "move_skitter": (lambda: skitter(26), 2, .05), "move_walker": (walker, 1, .1),
    "move_engine": (lambda: hum(3., engine), 1, .06), "move_speeder": (lambda: hum(3., whine), 1, .05),
}


def finish(x, loud, is_loop):
    """To its loudness (RMS of the loudest 300 ms), never over full scale."""
    x = loop([(0, filt(np.concatenate([x, x[:512]]), 55)[:len(x)])], len(x) / SR) if is_loop else filt(np.pad(x, (0, 1500)), 55)
    w = int(.3 * SR)
    e = np.cumsum(np.concatenate([[0], x ** 2]))
    top = (e[w:] - e[:-w]).max() / w if len(x) > w else e[-1] / w
    x = x * loud / np.sqrt(top)
    over = np.abs(x) > .7
    x[over] = np.sign(x[over]) * (.7 + .25 * np.tanh((np.abs(x[over]) - .7) / .25))
    if not is_loop:
        last = np.nonzero(np.abs(x) > .0012)[0][-1] + 1  # cut the silent tail
        x = x[:last]
        k = min(int(.05 * SR), len(x) // 4)
        x[-k:] *= np.linspace(1, 0, k)
    return x


def jobs():
    for kind, g in GUNS.items():
        for size in range(3):
            for v in range(3):
                yield f"{kind}_{'sml'[size]}{v + 1}", (lambda kind=kind, size=size: volley(kind, size)), g[4] * (.85, .93, 1)[size]
    for kind in MELEE:
        for v in range(3):
            yield f"{kind}_{v + 1}", (lambda kind=kind: melee(kind)), .15 if kind in ("hammer", "chain") else .11
    for name, (make, n, loud) in OTHER.items():
        for v in range(n):
            yield f"{name}_{v + 1}", make, loud


def write(name, x):
    subprocess.run(["ffmpeg", "-y", "-v", "error", "-f", "f32le", "-ar", str(SR), "-ac", "1", "-i", "-", "-c:a", "libvorbis", "-q:a", "3", "-map_metadata", "-1", "-fflags", "+bitexact", "-flags:a", "+bitexact", f"{OUT}/{name}.ogg"], input=x.astype(np.float32).tobytes(), check=True)


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    only = sys.argv[3:]
    with ThreadPoolExecutor(4) as pool:
        done = []
        for name, make, loud in jobs():
            if only and not any(name.startswith(o) for o in only): continue
            R = np.random.default_rng(zlib.crc32(name.encode()))
            x = finish(make(), loud, name.startswith("move_"))
            assert np.isfinite(x).all() and np.abs(x).max() < .96, name
            F = np.abs(np.fft.rfft(x, fast(len(x)))) ** 2
            f = np.fft.rfftfreq(fast(len(x)), 1 / SR)
            print(f"{name:14s} {len(x) / SR:5.2f}s peak {np.abs(x).max():.2f} centre {int((F * f).sum() / F.sum()):5d} under200 {F[f < 200].sum() / F.sum():.2f}")
            done.append(pool.submit(write, name, x))
        for d in done: d.result()
