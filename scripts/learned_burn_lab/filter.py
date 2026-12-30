import ctypes, os, subprocess, numpy as np
here = os.path.dirname(os.path.abspath(__file__))
lib = os.path.join(os.environ.get("LAB_TMP", "/tmp"), "learned_filter.dylib")
src = os.path.join(here, "filter.c")
if not os.path.exists(lib) or os.path.getmtime(lib) < os.path.getmtime(src):
    subprocess.check_call(["cc", "-O3", "-shared", "-fPIC", "-o", lib, src])
_l = ctypes.CDLL(lib)
_d = np.ctypeslib.ndpointer(dtype=np.float64, flags="C")
_l.run.argtypes = [ctypes.c_int, _d, _d, _d, _d]
NAMES = ("drift burn0 water rho scale trend unknown cpp share share_sd intake_err carb clip diffuse slow slowrho "
         "student adapt far_err at attau hour tef hour_sd at_sd cpp_sd partial fatk fatb cmix start").split()
# The app's LearnedBurnEngine today.
CURRENT = dict(drift=7, burn0=250, water=.9, rho=.7, scale=.35, trend=.03, unknown=600, cpp=3250, share=.7, share_sd=0,
               intake_err=0, carb=0, clip=3, diffuse=0, slow=0, slowrho=.95, student=0, adapt=0, far_err=0,
               at=0, attau=14, hour=0, tef=1, hour_sd=0,
               at_sd=0, cpp_sd=0, partial=0, fatk=0, fatb=0, cmix=1, start=0)


def pack(D):
    return np.ascontiguousarray(np.column_stack([D[k] for k in ("rest", "act", "intake", "dig", "carbs", "lb", "late")]).astype(float))


def run(X, **params):
    p = np.array([{**CURRENT, **params}[k] for k in NAMES], float)
    out, pred = np.zeros((len(X), 11)), np.zeros((len(X), 2))
    _l.run(len(X), X, p, out, pred)
    return out, pred


def blend(X, drifts=(3, 10, 30), forget=.98, prior=None, **params):
    """Several learners that expect different amounts of change, weighted by how well each has called the scale."""
    runs = [run(X, **{**params, "drift": d}) for d in drifts]
    L = np.array([np.where(np.isnan(r[1][:, 0]), 0, -.5 * (np.log(np.where(np.isnan(r[1][:, 1]), 1, r[1][:, 1])) + np.nan_to_num(r[1][:, 0]**2 / r[1][:, 1]))) for r in runs])
    w = np.log(np.ones(len(drifts)) / len(drifts) if prior is None else np.array(prior)); w0 = w.copy()
    O = np.array([r[0] for r in runs]); out = O[0].copy()
    for i in range(len(X)):
        w = forget * w + (1 - forget) * w0 + L[:, i]; w -= w.max(); q = np.exp(w); q /= q.sum()
        out[i] = q @ O[:, i]; out[i, 5] = q @ (O[:, i, 5] + (O[:, i, 7] - out[i, 7])**2)
    return out, runs[1][1]


def body(inches, age, male, **_):
    """Profile -> parameters for body-fat-based calories per pound (Deurenberg's estimate from BMI)."""
    return dict(fatk=1.2 * .45359237 / (inches * .0254)**2, fatb=.23 * age - 10.8 * male - 5.4)
