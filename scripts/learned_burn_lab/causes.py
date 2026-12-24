"""What else explains surprise weigh-ins? Correlates the filter's surprises with things known that morning."""
import sys, json, datetime as dt; from data import load, local_hour; from score import *
path=sys.argv[1]; D=load(path); X=pack(D); d=json.load(open(path)); n=len(X); ix={k:i for i,k in enumerate(D["day"])}
f={k:np.zeros(n) for k in ("late_cal","last_meal_hr","fiber","sodium","sodium2","carb","carb2","cal","cal2","act","act2","workout","weekend","gap","grams")}
for m in d["meals"]:
    i=ix.get(m["dayIdentifier"]); 
    if i is None: continue
    h=local_hour(m["createdAt"]); h=h+24 if h<4 else h
    if h>=20: f["late_cal"][i]+=m["calories"]
    f["last_meal_hr"][i]=max(f["last_meal_hr"][i],h); f["fiber"][i]+=m["nutrientValues"].get("g_fiber",0)
f["sodium"]=np.clip(D["sodium"],0,8000); f["sodium2"]=np.r_[0,f["sodium"][:-1]]
cb=np.where(np.isnan(D["carbs"]),np.nanmean(D["carbs"]),D["carbs"]); f["carb"]=cb; f["carb2"]=np.r_[cb[0],cb[:-1]]
f["cal"]=D["intake"]; f["cal2"]=np.r_[D["intake"][0],D["intake"][:-1]]; f["act"]=D["act"]; f["act2"]=np.r_[0,D["act"][:-1]]
for w in d["healthWorkouts"]:
    if w["dayIdentifier"] in ix: f["workout"][ix[w["dayIdentifier"]]]+=w["calories"]
wk=np.array([dt.date.fromisoformat(k).weekday() for k in D["day"]]); f["weekend"]=np.isin(wk,(5,6))*1.
L,o,pr=learned(X,hour=-.18,water=.85); e=pr[1:,0]; ok=~np.isnan(e); ok[:20]=False; j=np.where(ok)[0]
half=j<np.median(j)
for k,v in f.items():
    x=v[:-1][j]; 
    if x.std()==0: continue
    r=lambda q:np.corrcoef(x[q],e[j][q])[0,1]
    print(f"{k:13s} r all {r(j>-1):+.2f}  first half {r(half):+.2f}  second {r(~half):+.2f}   lb per sd {r(j>-1)*e[j].std():+.2f}")
print("noise level for r: +-%.2f"%(2/np.sqrt(len(j))))
for a in range(7): q=wk[1:][j]==a; print("Mon Tue Wed Thu Fri Sat Sun".split()[a], q.sum(), round(e[j][q].mean(),2), end=" | ")
