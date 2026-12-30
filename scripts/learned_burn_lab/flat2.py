"""How a same-every-day goal should start, and how often it should move. New people, not those in flat.py."""
from multiprocessing import Pool
from flat import *
APP = np.array([1.2, 1.375, 1.55, 1.725, 1.9])  # TDEEActivityLevel


def hold(avg, first=14, every=7, band=0):
    """Moves daily until `first`, then only every so many days, and only when it is off by `band`."""
    out = avg.copy(); last = first
    for t in range(1, len(out)):
        if t <= first or np.isnan(out[t - 1]): continue
        if t - last >= every and abs(avg[t] - out[t - 1]) >= band: last = t
        else: out[t] = out[t - 1]
    return out


def one2(args):
    seed, count, world = args; rng = np.random.default_rng(seed + 9); out = {}
    for X, eff, who in crowd(seed, count, world):
        n = len(X); true = np.mean(eff[:28]) / np.mean(X[:28, 0]); me = {**body(**who), **NEW}
        pick = APP[int(np.clip(np.abs(APP - true).argmin() + round(rng.normal(0, .9)), 0, 4))]
        rnd = APP[int(rng.choice(5, p=[.25, .35, .25, .12, .03]))]  # someone who guesses badly
        H, Z = {}, {}
        for nm, kw in {"app": {}, "lab": me}.items():
            H[nm] = goals(X, **kw)[0]; H[nm + " + level"] = goals(X, **kw, start=pick)[0]
            Z[nm + " 1.4"] = goals(X, health=False, **kw)[0]; Z[nm + " + level"] = goals(X, health=False, **kw, start=pick)[0]
            Z[nm + " + bad level"] = goals(X, health=False, **kw, start=rnd)[0]
        G = {f"Health, {k}": v for k, v in H.items()}; G |= {f"no Health, {k}": v for k, v in Z.items()}
        G["Health, half level"] = (H["lab"] + H["lab + level"]) / 2
        base = H["lab"]
        for f, e, b in ((14, 7, 0), (28, 7, 0), (28, 7, 25), (28, 7, 50), (42, 7, 25), (28, 14, 0)): G[f"lab, daily to {f}, every {e}, if {b}+"] = hold(base, f, e, b)
        for k, v in G.items():
            row = []
            for lo, hi in STAGES:
                x = [abs(v[t] - eff[t:t + 28].mean()) for t in range(lo, min(hi, n - 28)) if not np.isnan(v[t])]; row.append(np.mean(x) if x else np.nan)
            d = np.abs(np.diff(v[28:])); d = d[~np.isnan(d)]; row += [(d > .5).mean() * 30, d[d > .5].mean() if (d > .5).any() else np.nan]
            out.setdefault(k, []).append(row)
    return out


if __name__ == "__main__":
    with Pool(8) as p:
        for world in ("real", "logs everything", "logs 20% low", "weighs weekly", "weighs daily"):
            R = p.map(one2, [(7000 + i, 50 if world == "real" else 15, world) for i in range(8)])
            print(f"\n{world}: miss over the next 28 days | changes a month, size"); print(" " * 38 + "".join(f"{a}-{b}".rjust(9) for a, b in STAGES))
            for k in R[0]:
                if world != "real" and "every" in k: continue
                m = np.nanmean(np.array([r for q in R for r in q[k]]), 0); print(f"{k:38s}" + "".join(f"{v:9.0f}" for v in m[:5]) + f" | {m[5]:4.1f} {m[6]:4.0f}")
