import sys; from data import load; from score import *
D = load(sys.argv[1]); X = pack(D)
for H in (28, 42):
    L, o, pr = learned(X); a = future_errors(X, L, H); b = future_errors(X, weekly(X, D), H)
    k = sorted(set(a) & set(b))
    print("H", H, "learned all", summary(a)); print("  same days: learned", summary(a, k), "\n             weekly ", summary(b, k))
    q = np.array(sorted(a)); print("  learned error by month", {D["day"][m][:7]: round(np.mean([a[t] for t in q if D["day"][t][:7] == D["day"][m][:7]])) for m in q})
print("nll", nll(pr)); e = pr[28:, 0] / np.sqrt(pr[28:, 1]); e = e[~np.isnan(e)]
print("standardized surprise: mean %.2f sd %.2f max %.1f lag1 %.2f" % (e.mean(), e.std(), abs(e).max(), np.corrcoef(e[1:], e[:-1])[0, 1]))
print("raw surprise sd", np.nanstd(pr[28:,0]))
for t in range(20, len(X), 21): print(D["day"][t], "burn", round(o[t, 7]), "base", round(o[t, 6]), "+-", round(1.645 * o[t, 5]**.5), "weekly adj", D["weekly"][t], "lb", X[t,5])
for n in ("carbs", "sodium", "intake"):
    x = D[n]; y = pr[1:, 0]; k = ~np.isnan(x[:-1]) & ~np.isnan(y); xx=x[:-1][k]
    if n=="sodium": xx=np.clip(xx,0,8000)
    print(n, "yesterday vs surprise r=%.2f slope/100=%.3f n=%d" % (np.corrcoef(xx, y[k])[0, 1], np.polyfit(xx, y[k], 1)[0]*100, k.sum()))
k = ~np.isnan(pr[:, 0]); print("weigh hour vs surprise r=%.2f" % np.corrcoef(D["hour"][k], pr[k, 0])[0, 1])
