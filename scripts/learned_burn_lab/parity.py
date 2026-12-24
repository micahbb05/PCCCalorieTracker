"""Checks filter.c with default parameters against the app's own Swift engine, day by day.
usage: parity.py export.json compiled-engine [new]"""
import sys, subprocess, numpy as np
from data import load; from filter import pack, run, body
X = pack(load(sys.argv[1])); X[:, [0, 1, 2]] = np.trunc(X[:, [0, 1, 2]])
rows = "\n".join(",".join("nan" if np.isnan(r[i]) else repr(float(r[i])) for i in (0, 1, 2, 3, 5)) for r in X)
S = np.array([[float(v) for v in l.split()] for l in subprocess.run([sys.argv[2]], input=rows, capture_output=True, text=True).stdout.splitlines()])
new = len(sys.argv) > 3; scale = 1.7 if new else 1
o, _ = run(X, **(dict(body(69, 22, 1), cmix=.75, at=.2, attau=14, burn0=300) if new else {})); ok = ~np.isnan(S[:, 0])
print("days compared", ok.sum(), "gate mismatch", (ok != (o[:, 8] > 0)).sum(), "max difference in base %.2f, burn %.2f, margin %.2f" % (
    np.abs(S[ok, 0] - o[ok, 6]).max(), np.abs(S[ok, 1] - o[ok, 7]).max(), np.abs(S[ok, 2] - scale * 1.645 * np.sqrt(o[ok, 5])).max()))
print("latest: base %d, burn %d, margin %d" % tuple(S[-1]))
