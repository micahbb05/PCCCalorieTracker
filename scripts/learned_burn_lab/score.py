"""Walk-forward scoring. Every estimate uses only days before it and is judged only on days after it."""
import numpy as np
from filter import pack, run, blend
C = 3250.  # one fixed value for judging, whatever value a candidate uses


def future_errors(X, burn_of_day, H, start=42, hour=0, C=C):
    """burn_of_day(t) -> predicted burn for each day t..t+H-1. Returns {t: burn the scale implies - predicted}."""
    err = {}
    for t in range(start, len(X) - H + 1):
        W = X[t:t + H]; lb = W[:, 5] - hour * np.clip(np.nan_to_num(W[:, 6]), -3, 3); ok = ~np.isnan(lb); idx = np.where(ok)[0]
        if ok.sum() < 6 or idx[-1] - idx[0] < .7 * H or np.isnan(W[:, 2]).any():
            continue
        b = burn_of_day(t, W)
        if b is None or np.isnan(b).any(): continue
        # remove predicted change; any slope left is burn error
        y = lb - np.concatenate([[0], np.cumsum((W[:, 2] - b) / C)[:-1]])
        s = np.polyfit(idx, y[ok], 1)[0]
        err[t] = -s * C
    return err


def learned(X, **p):
    p = dict(p); o, pr = (blend if p.pop('blend', 0) else run)(X, **p); tau = p.get('attau', 14)
    def f(t, W):
        s = o[t - 1]
        if not s[8]: return None
        # adaptation follows food eaten since, exactly as the app would see it day by day
        ema, extra = s[9], []
        for v in W[:, 2]: extra.append(s[10] * (ema - s[9])); ema += (v - ema) / tau
        return W[:, 0] + s[3] * W[:, 1] + s[6] + np.array(extra)
    return f, o, pr


def weekly(X, D):
    def f(t, W):
        a = D["weekly"][t]
        return None if np.isnan(a) else W[:, 0] + W[:, 1] + a
    return f


def summary(err, keys=None):
    v = np.array([err[k] for k in (keys or sorted(err))])
    return dict(n=len(v), rmse=np.sqrt((v**2).mean()), bias=v.mean(), mae=np.abs(v).mean())


def nll(pr, start=28):
    e, S = pr[start:, 0], pr[start:, 1]; k = ~np.isnan(e)
    return .5 * np.mean(np.log(2 * np.pi * S[k]) + e[k]**2 / S[k])
