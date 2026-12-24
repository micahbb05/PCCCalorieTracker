import sys, itertools; from multiprocessing import Pool
from data import load; from score import *; from filter import body
from simulate import crowd, person_errors
D=load(sys.argv[1]); X=pack(D); ME=body(69,22,1)
P=crowd(5,240); PO=crowd(6,120,"old")
def job(g):
    mix,at,tau,drift,hour=g; k=dict(cmix=mix,at=at,attau=tau,drift=drift,hour=hour)
    L,o,pr=learned(X,**ME,**k); r=[]
    for h in (28,42):
        e=future_errors(X,L,h,C=2900); ks=np.array(sorted(e)); v=np.array([e[i] for i in ks])**2
        r+=[v[ks<105].mean()**.5, v[ks>=105].mean()**.5, v.mean()**.5]
    f=lambda w:{**body(**w),**k}
    s=[np.sqrt(np.nanmean(person_errors(Q,f)[:,1:])) for Q in (P,PO)]
    return g,r,nll(pr),s,o[-1,7]
if __name__=="__main__":
    G=[(0,0,14,7,0)]+list(itertools.product((0,.5,1),(0,.12,.2,.3,.4),(14,),(4,7,12),(-.15,)))+[(m,a,t,7,-.15) for m in (.5,1) for a in (.2,.3) for t in (7,28)]
    with Pool(6) as p: R=p.map(job,G)
    print("mix  at tau drift | 28d: cut later all | 42d: cut later all | nll | sim, old-sim | now")
    f=lambda x:f"{x[0][0]:.1f} {x[0][1]:.2f} {x[0][2]:3d} {x[0][3]:3d} | "+" ".join(f"{v:4.0f}" for v in x[1][:3])+" | "+" ".join(f"{v:4.0f}" for v in x[1][3:])+f" | {x[2]:.3f} | {x[3][0]:.0f} {x[3][1]:.0f} | {x[4]:.0f}"
    print(f(R[0]),"  <- current"); 
    for x in R[1:]: print(f(x))
