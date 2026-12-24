import sys; from multiprocessing import Pool; from validate import *
def z(name):
    k=par(V[name]); r=[]
    for Xp,eff,who in crowd(960,400):
        o,_=run(Xp,**(k(who) if callable(k) else k))
        for t in range(45,280,10):
            s=o[t-1]
            if s[8]: r.append(abs(Xp[t-28:t,0].mean()+s[3]*Xp[t-28:t,1].mean()+s[6]-eff[t-28:t].mean())/s[5]**.5)
    return np.percentile(r,90)/1.645
if __name__=="__main__":
    with Pool(2) as p: print("margin should be multiplied by: current %.2f, NEW %.2f"%tuple(p.map(z,("current","NEW"))))
    # the real log, after removing the judge's own scale noise (28d/42d floors from scan2)
    for n in ("current","NEW"):
        k=V[n]; e=realerr(k,42)[0]; v=np.sqrt(max(np.mean(np.array(list(e.values()))**2)-88**2,0)); o=run(X,**({**ME,**k} if k else {}))[0]; s=np.sqrt(np.mean(o[45:,5])); print(n,"real log: likely error sd %.0f vs claimed %.0f -> x%.2f"%(v,s,v/s))
