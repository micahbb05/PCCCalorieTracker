import sys; from data import load; from score import *; from filter import body
D=load(sys.argv[1]); X=pack(D); n=len(X)
# Height and age aren't in the export. Resting burn pins down 6.25 cm - 5 age = 973, and body fat barely moves along that line.
me=lambda age: body((973+5*age)/6.25/2.54, age, 1)
rows=[("current",{})]+[(f"cpp {c}",dict(cpp=c)) for c in (2300,2500,2600,2700,2800,2900,3000,3100)]
rows+=[(f"body fat, age {a}, mix {m}",dict(**me(a),cmix=m)) for a,m in ((18,1),(22,1),(28,1),(35,1),(22,.75),(22,.5),(22,.25))]
print("calories per pound at 155 / 141 lb:",[round((lambda L:(L*1816+(1-L)*9441)*.4536)(10.4/(10.4+(me(22)['fatk']*w+me(22)['fatb'])/100*w*.4536))) for w in (155,141)])
print("%-28s"%"judge's calories per pound:", *[f"{c}/{h}d" .rjust(9) for c in (2500,2900,3250,3500) for h in (28,42)], "  from Jun 15 on (3250)")
for name,p in rows:
    L,o,pr=learned(X,**p); v=[summary(future_errors(X,L,h,C=c))['rmse'] for c in (2500,2900,3250,3500) for h in (28,42)]
    late=[summary(future_errors(X,L,h,start=105))['rmse'] for h in (28,42)]
    print("%-28s"%name,*[f"{x:9.0f}" for x in v],"  ",*[f"{x:.0f}" for x in late],f" now {o[-1,7]:.0f}  nll {nll(pr):.3f}")
