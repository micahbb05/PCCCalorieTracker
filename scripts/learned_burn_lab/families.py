"""Is a Kalman filter the right kind of estimator at all? Compares other approaches on people with a known burn."""
from simulate import *; from sim1 import fc; from filter import body
P=crowd(3,300)
def window(X,who,H,t,c,hl=None):
    a=max(0,t-H); W=X[a:t]; lb=W[:,5]; ok=~np.isnan(lb); food=~np.isnan(W[:,2])
    if ok.sum()<5 or food.sum()<10: return np.nan
    d=np.where(food,W[:,2]-W[:,0]-.7*W[:,1]-W[:,3],0); d[~food]=d[food].mean()
    y=lb-np.r_[0,np.cumsum(d/c)[:-1]]; i=np.arange(len(W)); w=np.ones(len(W)) if hl is None else .5**((len(W)-1-i)/hl/2)
    s=np.polyfit(i[ok],y[ok],1,w=w[ok])[0]
    return -s*c+np.nanmean(W[-28:,3])
def score(f):
    r=[]
    for X,eff,who in P:
        e=[]
        for t in range(45,286,5):
            b=f(X,who,t)
            if not np.isnan(b): e.append(((X[t:t+14,0]+.7*X[t:t+14,1]).mean()+b-eff[t:t+14].mean())**2)
        if e: r.append(np.mean(e))
    return np.mean(r)**.5
def kal(par):
    memo={}
    def f(X,who,t):
        if id(X) not in memo: memo[id(X)]=run(X,**(par(who) if callable(par) else par))[0]
        s=memo[id(X)][t-1]; return s[6] if s[8] else np.nan
    return f
print("current filter            %.0f"%score(kal({}))); print("filter + body fat         %.0f"%score(kal(lambda w:body(**w))))
from filter import body
for H in (21,28,42,56,84): print(f"straight line, last {H}d    %.0f   with body fat %.0f"%(score(lambda X,w,t:window(X,w,H,t,3250.)),score(lambda X,w,t:window(X,w,H,t,fc(w)))))
for hl in (21,35,50): print(f"fading line, half-life {hl}  %.0f with body fat"%score(lambda X,w,t:window(X,w,400,t,fc(w),hl)))
for H in (42,56): print(f"average of filter and {H}d line %.0f"%score(lambda X,w,t,k=kal(lambda w:body(**w)):.5*k(X,w,t)+.5*window(X,w,H,t,fc(w))))
