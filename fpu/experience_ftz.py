# Experience : a quelle frequence le flush-to-zero donne-t-il un resultat different
# de la norme IEEE-754 complete ? (a lancer dans le meme dossier que fpu_model.py)
import random, math, struct, numpy as np
from fpu_model import ref, f2b, b2f
random.seed(7)
N=200000
def run(name, gen):
    diff=0; xneqy_zero=0; npairs=0; denorm_in=0
    for _ in range(N):
        x,y=gen(),gen(); s=random.getrandbits(1)
        a,b=f2b(float(np.float32(x))),f2b(float(np.float32(y)))
        if ((a>>23)&0xFF)==0 and a&0x7FFFFF: denorm_in+=1
        if ((b>>23)&0xFF)==0 and b&0x7FFFFF: denorm_in+=1
        r_ieee, r_ftz = ref(a,b,s,0), ref(a,b,s,1)
        if r_ieee!=r_ftz: diff+=1
        if s==1 and a!=b and (r_ftz&0x7FFFFFFF)==0 and ((a^b)&0x7FFFFFFF)!=0: xneqy_zero+=1
    print(f"{name:45s} resultats differents: {100*diff/N:8.4f} %   x!=y mais x-y=0 (FTZ): {xneqy_zero}   entrees denormales: {denorm_in}")
def logu(lo,hi): return lambda: random.choice([-1,1])*2.0**random.uniform(lo,hi)
run("Gaussienne N(0,1)", lambda: random.gauss(0,1))
run("Gaussienne N(0,1e-6)", lambda: random.gauss(0,1e-6))
run("Log-uniforme sur toute la plage float32", logu(-149,127))
run("Log-uniforme pres du seuil [2^-135, 2^-115]", logu(-135,-115))
