import sys; from data import load; from score import *
D = load(sys.argv[1]); X = pack(D)
def show(name, **p):
    L, o, pr = learned(X, **p); r=[]
    for hr in (0,-.18):
        a = [summary(future_errors(X, L, H, hour=hr)) for H in (28, 42)]; r.append(f"{a[0]['rmse']:.0f}({a[0]['bias']:+.0f}) {a[1]['rmse']:.0f}({a[1]['bias']:+.0f})")
    h = len(X)//2
    print(f"{name:44s} nll {nll(pr):.4f} ({nll(pr[:h]):.3f}/{nll(pr[h:],0):.3f}) raw target {r[0]} | time-corrected target {r[1]} now {o[-1,7]:.0f}+-{1.645*o[-1,5]**.5:.0f} hr {o[-1,0]:.1f}")
show("current")
for h in (.1,.15,.2,.25): show(f"hour {h}", hour=-h)
show("hour learned prior .1+-.1", hour=-.1, hour_sd=.1)
show("no hr, hour_sd .05",hour=-.12,hour_sd=.06)
for k in (0,.1,.14,.2): 
  for w in (.7,.75,.8,.85,.9): show(f"at {k} hour .18 water {w}", at=k, hour=-.18, water=w)
B=dict(at=.1,hour=-.18,water=.85)
for k,vs in dict(rho=(.5,.6,.8),scale=(.1,.25,.5),trend=(0,.06,.1,.15),drift=(0,3,5,10,14,20),intake_err=(.05,.1,.2),carb=(.2,.4,.6),slow=(.4,.7,1),cpp=(2700,2900,3100,3500),student=(8,),clip=(5,),share=(.5,.6,.85,1),diffuse=(5,),share_sd=(.2,),tef=(0,.5),burn0=(150,)).items():
  for v in vs: show(f"B {k}={v}",**{**B,k:v})
