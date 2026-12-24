"""Made-up people whose true burn is known. Worlds differ on purpose, so a change must not rely on one set of beliefs."""
import numpy as np
from filter import run, blend, CURRENT
KG = .45359237


def forbes(lb, fat_kg):
    """Calories per pound of weight change for someone with this much fat (Forbes / Hall)."""
    lean = 10.4 / (10.4 + fat_kg)
    return (lean * 1816 + (1 - lean) * 9441) * KG


def body_fat(lb, inches, age, male):
    """Deurenberg estimate from BMI; what the app could work out from the profile."""
    bmi = lb * KG / (inches * .0254)**2
    return np.clip((1.2 * bmi + .23 * age - 10.8 * male - 5.4) / 100, .08, .5)


def person(rng, world="real", n=300):
    force = WORLDS.get(world, {})
    male = rng.random() < .6; age = rng.uniform(20, 60)
    inches = rng.normal(70 if male else 64.5, 2.7); bmi = np.clip(rng.gamma(20, 1.35), 19, 42)
    lb0 = bmi * (inches * .0254)**2 / KG
    est_bf = body_fat(lb0, inches, age, male); bf = np.clip(est_bf + rng.normal(0, .045), .07, .55)
    simple = world == "old"  # exactly what the current engine believes
    cpp = 3250. if simple else forbes(lb0, bf * lb0 * KG) * rng.normal(1, .06)
    share = .7 if simple else np.clip(rng.normal(.72, .2), .2, 1.2)
    at = 0. if simple else np.clip(rng.normal(.12, .08), 0, .4)
    hour = 0. if simple else -np.clip(rng.normal(.15, .07), 0, .4) * lb0 / 160
    if 'cpp' in force: cpp = force['cpp']
    if 'at' in force: at = force['at']
    drift = 7. if simple else np.exp(rng.normal(np.log(6), .6))
    off0 = rng.normal(150, 250)
    under = 0. if simple else np.clip(rng.normal(.08, .08), -.05, .3)
    if 'under' in force: under = force['under']
    wsd = .9 if simple else rng.uniform(.5, 1.2) * lb0 / 160; rho = .7 if simple else rng.uniform(.4, .85)
    scale = .35 if simple else rng.uniform(.15, .45)
    noise = 0. if simple else rng.uniform(.05, .18)
    B = off0 + np.cumsum(rng.normal(0, drift, n))
    if not simple:
        for t in np.where(rng.random(n) < 1 / 150)[0]: B[t:] += rng.normal(0, 120)
        u = under + np.cumsum(rng.normal(0, .0025, n))
        for t in np.where(rng.random(n) < 1 / 200)[0]: u[t:] += rng.normal(0, .05)
    else: u = np.zeros(n)
    amean = rng.uniform(150, 700); act = amean * rng.gamma(4, .25, n)
    act *= np.interp(np.arange(n), [0, n / 3, 2 * n / 3, n], rng.uniform(.6, 1.4, 4))
    # plans: cut, hold or gain for 4-16 weeks at a time
    plan = np.zeros(n); t = 0
    while t < n: k = rng.integers(28, 112); plan[t:t + k] = rng.choice([-600, -400, -200, 0, 150, 300]); t += k
    mc = rng.uniform(.38, .5); cyc = 0 if male or simple else rng.uniform(.3, 1.2)
    carbk = 0 if simple else rng.uniform(0, .5)
    phase = rng.uniform(0, 28); freq = rng.uniform(.3, .95); gapp = rng.uniform(0, .012)
    if 'freq' in force: freq = force['freq']
    miss = rng.uniform(0, .12); partial = 0 if simple else rng.uniform(0, .04)
    X = np.full((n, 7), np.nan); eff = np.zeros(n)
    W, U = lb0, rng.normal() * wsd; ema = ref = None; glyc = 0; gap = 0; wk = rng.integers(7)
    for i in range(n):
        rest = 10 * W * KG + 6.25 * inches * 2.54 - 5 * age + (5 if male else -161)
        if gap > 0: gap -= 1
        elif rng.random() < gapp: gap = rng.integers(7, 28)
        if gap == 0 and rng.random() < freq:
            late = np.clip(rng.normal(0, 1), -3, 3)
            X[i, 6] = late
            X[i, 5] = round((W + U + glyc + cyc * np.sin(2 * np.pi * (i + phase) / 28) + hour * late + rng.normal() * scale) * 5) / 5
        # food: a plan in logged calories with weekend and random excess, sometimes a blowout
        true_b = rest + share * act[i] + B[i]
        logged = max(true_b * (1 - .5 * u[i]) + plan[i] + (120 if (i + wk) % 7 > 4 else -50) + rng.normal(0, 230), 900)
        if rng.random() < .02: logged += rng.uniform(600, 1800)
        real = logged * (1 + u[i]) * (1 + rng.normal() * noise)
        ema = real if ema is None else ema + (real - ema) / 14; ref = ema if ref is None else (ref if i > 28 else ref + (real - ref) / (i + 1))
        dig = .1 * real
        burned = true_b + dig + at * (ema - ref)
        eff[i] = burned - (real - logged) if noise == 0 else burned - logged * u[i]
        W += (real - burned) / cpp
        carb = logged * mc * rng.normal(1, .2) / 4
        glyc = .5 * glyc + .5 * carbk * (carb - logged * mc / 4 + (logged - true_b) * mc / 4) / 100
        U = rho * U + rng.normal() * wsd * np.sqrt(1 - rho**2)
        shown = logged * rng.uniform(.4, .8) if rng.random() < partial else logged
        X[i, 0], X[i, 1] = round(rest), round(act[i])
        if rng.random() >= miss: X[i, 2] = round(shown); X[i, 3] = .1 * shown; X[i, 4] = carb * shown / logged
    return X, eff, dict(lb=lb0, inches=inches, age=age, male=male)


# Worlds where one of the new beliefs is wrong, or life is harder.
WORLDS = {"no adaptation": dict(at=0.), "strong adaptation": dict(at=.35), "3250 is right": dict(cpp=3250.), "3500 is right": dict(cpp=3500.),
          "logs everything": dict(under=0.), "logs 20% low": dict(under=.2), "weighs weekly": dict(freq=.16), "weighs daily": dict(freq=.97)}


def crowd(seed, count, world="real"):
    rng = np.random.default_rng(seed); return [person(rng, world) for _ in range(count)]


BUCKETS = ((21, 45), (45, 90), (90, 286))


def person_errors(P, params, ahead=14):
    """Mean squared error of the next two weeks' average burn, per person and per stage."""
    out = np.full((len(P), 3), np.nan)
    for j, (X, eff, who) in enumerate(P):
        p = params(who) if callable(params) else params
        p = dict(p); o, _ = (blend if p.pop('blend', 0) else run)(X, **p); days = np.arange(21, len(X) - ahead)
        s = o[days - 1]; ok = s[:, 8] > 0
        f = lambda v: np.convolve(v, np.ones(ahead) / ahead, "valid")[days]
        e = f(X[:, 0]) + s[:, 3] * f(X[:, 1]) + s[:, 6] - f(eff)
        for b, (lo, hi) in enumerate(BUCKETS):
            m = ok & (days >= lo) & (days < hi)
            if m.any(): out[j, b] = (e[m]**2).mean()
    return out


def report(name, P, params, base=None):
    a = person_errors(P, params); r = np.sqrt(np.nanmean(a, 0)); line = f"{name:34s} " + " ".join(f"{v:5.0f}" for v in r)
    tot = np.sqrt(np.nanmean(a[:, 1:])); line += f"  | 45+ {tot:5.1f}"
    if base is not None:
        q = np.nanmean(a[:, 1:], 1) - np.nanmean(base[:, 1:], 1); q = q[~np.isnan(q)]
        line += f"  better for {100*(q<0).mean():.0f}%  z={q.mean()/(q.std()/len(q)**.5):+.1f}"
    print(line, flush=True); return a
