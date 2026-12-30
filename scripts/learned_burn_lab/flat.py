"""One goal for every day against a goal that follows activity.

Both use the same learned burn. The first has to guess coming activity from the past; the second sees each day's own.
usage: python3 flat.py export.json"""
import sys; from multiprocessing import Pool
from data import load; from score import future_errors, pack; from filter import run, body
from simulate import crowd
import numpy as np
NEW = dict(cmix=.75, at=.2, attau=14, burn0=300)
LEVELS = np.array([1.4, 1.5, 1.6, 1.75, 1.9]); OLD = np.array([1.2, 1.375, 1.55, 1.725, 1.9])
STAGES = ((7, 14), (14, 28), (28, 56), (56, 112), (112, 272))


def back(v, tau, kind):
    """Average of what came before each day (index t uses days < t)."""
    out = np.full(len(v) + 1, np.nan); m = None
    for i, x in enumerate(v):
        if kind == "flat": out[i + 1] = np.nanmean(v[max(0, i + 1 - tau):i + 1])
        else: m = x if m is None else m + max(1 / tau, 1 / (i + 1)) * (x - m); out[i + 1] = m
    return out


def goals(X, window=28, kind="flat", weekly=False, health=True, **p):
    """(average burn known each morning, base, share)"""
    if not health: X = X.copy(); X[:, 1] = 0
    o, _ = run(X, **p); n = len(X)
    base = np.r_[np.nan, o[:, 6]]; share = np.r_[np.nan, o[:, 3]]
    avg = np.r_[np.nan, X[:, 0]] + share * back(X[:, 1], window, kind) + base
    started = np.r_[False, np.cumsum(~np.isnan(X[:, 5])) > 0]; avg[~started] = np.nan
    if weekly:
        held = avg.copy()
        for t in range(1, n + 1):
            # settles daily for two weeks, then moves once a week
            if t > 14 and t % 7 and not np.isnan(held[t - 1]): held[t] = held[t - 1]
        avg = held
    return avg[:n], base[:n], share[:n]


def one(args):
    seed, count = args; out = {}
    rng = np.random.default_rng(seed + 5)
    for X, eff, who in crowd(seed, count):
        n = len(X); true_level = np.mean(eff[:28]) / np.mean(X[:28, 0])
        pick = int(np.clip(np.abs(LEVELS - true_level).argmin() + round(rng.normal(0, .8)), 0, 4))
        me = {**body(**who), **NEW}
        V = {"daily, app": dict(day=1), "daily, lab": dict(day=1, **me)}
        for w in (7, 14, 28, 56): V[f"flat, {w}d avg"] = dict(window=w)
        V["flat, 14 smooth"] = dict(window=14, kind="ema"); V["flat, 28 smooth"] = dict(window=28, kind="ema")
        V["flat, 28d weekly"] = dict(weekly=True); V["flat, 28d lab"] = me; V["flat, 28d lab weekly"] = dict(weekly=True, **me)
        V["flat, ignores Health"] = dict(health=False)
        V["no Health, 1.4 start"] = dict(health=False)
        V["no Health, picked level"] = dict(health=False, start=LEVELS[pick])
        V["no Health, old levels"] = dict(health=False, start=OLD[pick])
        V["no Health, level, 350"] = dict(health=False, start=LEVELS[pick], burn0=350)
        V["no Health, level, lab"] = dict(health=False, start=LEVELS[pick], **me)
        V["no Health, level, weekly"] = dict(health=False, start=LEVELS[pick], weekly=True)
        for name, v in V.items():
            v = dict(v); day = v.pop("day", 0); avg, base, share = goals(X, **v)
            pred_day = X[:, 0] + share * X[:, 1] + base if day else avg
            row = []
            for lo, hi in STAGES:
                a, b, c = [], [], []
                for t in range(lo, min(hi, n - 28)):
                    if np.isnan(avg[t]): continue
                    p = (X[t:t + 28, 0] + share[t] * X[t:t + 28, 1] + base[t]) if day else np.full(28, avg[t])
                    d = p - eff[t:t + 28]; a.append(d.mean()); b.append(d[:7].mean()); c.append(d[0])
                row += [np.mean(np.abs(x)) if x else np.nan for x in (a, b, c)]
            step = np.abs(np.diff(avg[28:])); row += [np.nanmean(step) if not day else np.nan]
            out.setdefault(name, []).append(row)
    return out


if __name__ == "__main__":
    with Pool(8) as p: R = p.map(one, [(3000 + i, 60) for i in range(8)])
    print("480 made-up people. Average miss in cal a day: next 28 days | next 7 days | that day.  Stage = days since starting")
    print(" " * 26 + "".join(f"{a}-{b}".center(17) for a, b in STAGES) + " day-to-day move")
    for name in R[0]:
        m = np.nanmean(np.array([r for q in R for r in q[name]]), 0)
        print(f"{name:25s} " + "".join("%4.0f/%4.0f/%4.0f   " % tuple(m[3 * i:3 * i + 3]) for i in range(5)) + f"{m[-1]:5.1f}")
    if len(sys.argv) > 1:
        D = load(sys.argv[1]); X = pack(D); me = {**body(69, 22, 1), **NEW}
        print("\nreal log, RMS miss against the scale (28 / 42 days ahead)")
        F = {"daily, app": dict(day=1), "daily, lab": dict(day=1, **me), "flat 14": dict(window=14), "flat 28": {}, "flat 56": dict(window=56),
             "flat 28 weekly": dict(weekly=True), "flat 28 lab": me, "flat 28 lab weekly": dict(weekly=True, **me), "flat, no Health": dict(health=False), "flat, no Health, lab": dict(health=False, **me)}
        for name, v in F.items():
            v = dict(v); day = v.pop("day", 0); r = []
            Y = X.copy(); Y[:, 1] = np.where(np.isnan(Y[:, 1]), np.nanmean(Y[:, 1]), Y[:, 1]); Y[:, 0] = np.where(np.isnan(Y[:, 0]), np.nanmean(Y[:, 0]), Y[:, 0])
            Z = X.copy()
            avg, base, share = goals(Y if 0 else np.where(np.isin(np.arange(7), (0, 1)), Y, Z), **v)
            for H in (28, 42):
                e = future_errors(X, lambda t, W: (Y[t:t + H, 0] + share[t] * Y[t:t + H, 1] + base[t]) if day else np.full(H, avg[t]), H)
                x = np.array(list(e.values())); r.append(f"{(x**2).mean()**.5:4.0f} (bias {x.mean():+4.0f}, n={len(x)})")
            print(f"  {name:22s}", " / ".join(r))
