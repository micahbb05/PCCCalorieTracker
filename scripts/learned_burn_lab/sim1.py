from simulate import *; import time
fc=lambda w: forbes(w['lb'], body_fat(w['lb'],w['inches'],w['age'],w['male'])*w['lb']*KG)
if __name__=="__main__":
    t=time.time()
    for world in ("real","old"):
        P=crowd(1,400,world); print("\nworld",world,"RMSE at days 21-45, 45-90, 90+", round(time.time()-t))
        b=report("current",P,{})
        r=lambda n,p:report(n,P,p,b)
        r("cpp forbes",lambda w:dict(cpp=fc(w))); r("hour -.15",dict(hour=-.15)); r("hour per lb",lambda w:dict(hour=-.15*w['lb']/160))
        r("water scaled",lambda w:dict(water=.9*w['lb']/160)); r("at .12",dict(at=.12)); r("forbes+hour+at",lambda w:dict(cpp=fc(w),hour=-.15,at=.12))
        for k,vs in dict(drift=(4,10,14,20),trend=(.06,.1),intake_err=(.1,.15),slow=(.5,),share_sd=(.1,.2),student=(6,),clip=(2,),diffuse=(5,),burn0=(150,350),carb=(.25,),adapt=(.05,),far_err=(.5,),unknown=(300,900),tef=(.5,)).items():
            for v in vs: r(f"{k}={v}",{k:v})
