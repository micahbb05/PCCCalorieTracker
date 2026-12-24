"""Final test of the chosen version on people never used for tuning, on wrong-belief worlds, and on the real log."""
import sys; from multiprocessing import Pool
from data import load; from score import *; from filter import body
from simulate import crowd, person_errors, WORLDS
D=load(sys.argv[1]); X=pack(D); ME=body(69,22,1)
NEW=dict(cmix=.75,at=.2,attau=14,burn0=300)
V={"current":None,"NEW":NEW,"NEW + weigh-in time":{**NEW,"hour":-.15},"NEW + learns adaptation":{**NEW,"at_sd":.1},"NEW, drift 5":{**NEW,"drift":5},"NEW, drift 10":{**NEW,"drift":10},
   "NEW, blend of 3 speeds":{**NEW,"blend":1},"NEW, blend 4/7/14":{**NEW,"blend":1,"drifts":(4,7,14)},"NEW, surprise-driven speed":{**NEW,"adapt":.05},"NEW, carb water":{**NEW,"carb":.25},
   "NEW, at .15":{**NEW,"at":.15},"NEW, mix .5":{**NEW,"cmix":.5},"NEW, mix 1":{**NEW,"cmix":1},"only body fat":{**NEW,"at":0},"only adaptation":{**NEW,"cmix":0}}
par=lambda k:(lambda w:{**body(**w),**k}) if k else {}
def realerr(k,h):
    L,_,pr=learned(X,**({**ME,**k} if k else {})); return future_errors(X,L,h,C=2900),nll(pr)
def job(a):
    world,name=a
    if world!="real": return a,np.nanmean(person_errors(crowd(900,150,world),par(V[name])),0)
    return a,person_errors(crowd(900+int(name[0]),200),par(V[name[1:]]))
def cover(name):
    k=par(V[name]); hit=[];w=[]
    for Xp,eff,who in crowd(950,300):
        o,_=run(Xp,**(k(who) if callable(k) else k))
        for t in range(60,280,10):
            s=o[t-1]
            if s[8]: hit.append(abs(Xp[t-28:t,0].mean()+s[3]*Xp[t-28:t,1].mean()+s[6]-eff[t-28:t].mean())<1.645*s[5]**.5); w.append(1.645*s[5]**.5)
    return name,np.mean(hit),np.mean(w)
if __name__=="__main__":
    with Pool(7) as p:
        a=p.map(job,[("real",f"{i}{n}") for n in V for i in range(3)],chunksize=1); w=p.map(job,[(w,n) for w in ["old"]+list(WORLDS) for n in ("current","NEW")],chunksize=1); c=p.map(cover,("current","NEW"))
    A={n:np.concatenate([r for (x,m),r in a if m[1:]==n]) for n in V}; b=np.nanmean(A["current"][:,1:],1); nb=np.nanmean(A["NEW"][:,1:],1)
    print("600 unseen people: error at days 21-45, 45-90, 90+ | better than current for | vs NEW z || real log 28d cut/later/all, 42d, nll")
    for n in V:
        q=np.nanmean(A[n][:,1:],1); d=(q-b); z=q-nb; z=z[~np.isnan(z)]; r=[]
        for h in (28,42):
            e,L=realerr(V[n],h); ks=np.array(sorted(e)); v=np.array([e[i] for i in ks])**2; r.append("%.0f/%.0f/%.0f"%(v[ks<105].mean()**.5,v[ks>=105].mean()**.5,v.mean()**.5))
        print(f"{n:27s}"," ".join("%4.0f"%x for x in np.sqrt(np.nanmean(A[n],0))),f"| {100*np.nanmean(d[~np.isnan(d)]<0):3.0f}% | {z.mean()/(z.std()/len(z)**.5+1e-9):+5.1f} || {r[0]}  {r[1]}  {L:.3f}")
    print("\nworlds (45+ days): current -> NEW"); G={k:np.sqrt(v[1:].mean()) for k,v in w}
    for x in ["old"]+list(WORLDS): print(f"  {x:18s} {G[x,'current']:.0f} -> {G[x,'NEW']:.0f}")
    for n,h,m in c: print(f"margin: {n} covers the truth {100*h:.0f}% of the time (should be 90%), average +-{m:.0f}")
    # block bootstrap on the real log: 6-week blocks, since nearby days share the same water and weigh-ins
    rng=np.random.default_rng(0)
    for h in (28,42):
        e0,e1=realerr(None,h)[0],realerr(NEW,h)[0]; ks=np.array(sorted(set(e0)&set(e1))); d=np.array([e1[k]**2-e0[k]**2 for k in ks]); m=len(ks); s=[]
        for _ in range(4000):
            i=np.concatenate([np.arange(a,a+42)%m for a in rng.integers(0,m,m//42+1)])[:m]; s.append(d[i].mean())
        print(f"real log {h}d: chance NEW is really better {100*np.mean(np.array(s)<0):.0f}%")
