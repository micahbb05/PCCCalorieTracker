"""The shipped rule for a same-every-day goal against following activity, on people used nowhere else, weighing in 1, 3 or 7 times a week."""
from multiprocessing import Pool
from flat import *
APP = np.array([1.2, 1.375, 1.55, 1.725, 1.9])


def shipped(avg, food):
    """AdaptiveWeightGoalEngine.burn"""
    out = avg.copy(); last = None; n = np.r_[0, np.cumsum(~np.isnan(food))]
    for t in range(len(out)):
        if np.isnan(avg[t]): continue
        if last is None or np.isnan(out[t - 1]) or n[t] < 28: last = t; continue
        if t - last >= 7 and abs(avg[t] - out[t - 1]) >= 25: out[t] = np.clip(avg[t], out[t - 1] - 100, out[t - 1] + 100); last = t
        else: out[t] = out[t - 1]
    return out


def one3(a):
    seed, count, freq = a; rng = np.random.default_rng(seed + 11); out = {}
    for X, eff, who in crowd(seed, count, "weighs daily"):
        X = X.copy(); X[rng.random(len(X)) > freq / 7, 5] = np.nan
        true = np.mean(eff[:28]) / np.mean(X[:28, 0]); pick = APP[int(np.clip(np.abs(APP - true).argmin() + round(rng.normal(0, .9)), 0, 4))]
        me = {**body(**who), **NEW}; n = len(X)
        same = shipped(goals(X, health=False, start=pick, **me)[0], X[:, 2]); _, b, s = goals(X)
        guess = X[:, 0] * pick
        P = {"same every day": lambda t: np.full(28, same[t]), "follows activity": lambda t: X[t:t + 28, 0] + s[t] * X[t:t + 28, 1] + b[t], "never learns": lambda t: np.full(28, guess[t])}
        for k, f in P.items():
            r = []
            for lo, hi in STAGES:
                d = [f(t) - eff[t:t + 28] for t in range(lo, min(hi, n - 28)) if not np.isnan(same[t])]
                r += [np.mean([abs(x.mean()) for x in d]) if d else np.nan, np.mean([abs(x[0]) for x in d]) if d else np.nan]
            out.setdefault(k, []).append(r)
    return out


if __name__ == "__main__":
    with Pool(8) as p:
        for q in (1, 3, 7):
            R = p.map(one3, [(9100 + i, 60, q) for i in range(8)]); print(f"\nweighs in {q} times a week: average over next 28 days / that single day"); print(" " * 18 + "".join(f"{a}-{b}".center(12) for a, b in STAGES))
            for k in R[0]:
                m = np.nanmean(np.array([r for z in R for r in z[k]]), 0); print(f"{k:18s}" + "".join("%5.0f/%-4.0f  " % (m[2 * i], m[2 * i + 1]) for i in range(5)))
