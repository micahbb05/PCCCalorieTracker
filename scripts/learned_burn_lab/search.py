"""Random search over every setting at once. Ranked on simulated people; the real log is shown, not optimised."""
import sys; from multiprocessing import Pool
from data import load; from score import *; from filter import body
from simulate import crowd, person_errors
D=load(sys.argv[1]); X=pack(D); ME=body(69,22,1); P=crowd(21,200); PO=crowd(22,60,"old")
def real(k):
    L,o,pr=learned(X,**ME,**k); r=[]
    for h in (28,42):
        e=future_errors(X,L,h,C=2900); ks=np.array(sorted(e)); v=np.array([e[i] for i in ks])**2; r+=[v[ks<105].mean()**.5,v[ks>=105].mean()**.5,v.mean()**.5]
    return r+[nll(pr),o[-1,7]]
def sims(k,A=P,O=PO):
    f=lambda w:{**body(**w),**k}
    a=person_errors(A,f); b=person_errors(O,f); return np.sqrt(np.nanmean(a[:,1:])),np.sqrt(np.nanmean(b[:,1:])),np.sqrt(np.nanmean(a[:,0]))
def job(k): return k,sims(k),real(k)
BASE=dict(cmix=.75,at=.2,attau=14,drift=7,hour=-.15)
if __name__=="__main__":
    rng=np.random.default_rng(int(sys.argv[2]) if len(sys.argv)>2 else 0); R=lambda a,b:round(float(rng.uniform(a,b)),3)
    G=[{"cmix":0},BASE]
    for _ in range(500):
        G.append(dict(cmix=R(.4,1),at=R(.1,.35),attau=R(7,21),drift=R(4,14),hour=R(-.2,-.1),at_sd=rng.choice([0,.05,.1]),share=R(.6,.85),share_sd=rng.choice([0,.1,.2]),
          water=R(.7,1),rho=R(.5,.8),scale=R(.25,.45),trend=R(0,.1),burn0=R(200,400),carb=R(0,.4),intake_err=R(0,.12),diffuse=rng.choice([0,3]),clip=R(2.5,5)))
    with Pool(7) as p: S=p.map(job,G,chunksize=4)
    f=lambda s:f"sim {s[1][0]:.1f} old {s[1][1]:.1f} early {s[1][2]:.0f} | 28d {s[2][0]:.0f} {s[2][1]:.0f} {s[2][2]:.0f} 42d {s[2][3]:.0f} {s[2][4]:.0f} {s[2][5]:.0f} nll {s[2][6]:.3f} now {s[2][7]:.0f}"
    print("current:",f(S[0])); print("base   :",f(S[1]))
    T=sorted(S[2:],key=lambda s:s[1][0]+.25*s[1][1])
    for s in T[:12]: print(f(s),{a:float(b) for a,b in s[0].items()})
    # which settings matter: correlation of each with sim error and with real error
    Z=S[2:]; sim=np.array([s[1][0] for s in Z]); re=np.array([s[2][2]+s[2][5] for s in Z])
    print("setting: link to sim error, link to real error, median in best 40")
    for a in G[2]: v=np.array([s[0][a] for s in Z],float); print(f"  {a:10s} {np.corrcoef(v,sim)[0,1]:+.2f} {np.corrcoef(v,re)[0,1]:+.2f}  {np.median([s[0][a] for s in T[:40]]):.3f}")
    print("sim vs real agreement r=%.2f"%np.corrcoef(sim,re)[0,1])
