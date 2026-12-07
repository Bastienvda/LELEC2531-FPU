# Modele de reference du FPU (bit a bit identique au SystemVerilog), compare a numpy float32.
# rtl(a, b, sub, ftz) -> (resultat, drapeaux) ; ref(a, b, sub, ftz) -> resultat attendu.
# Lancer ce fichier : 400 000 tests aleatoires.
import struct, random
import numpy as np
def f2b(x): return struct.unpack('>I', struct.pack('>f', x))[0]
def b2f(b): return struct.unpack('>f', struct.pack('>I', b))[0]
NAN=0x7FC00000
def rtl(a,b,sub,ftz):
    sa,ea,fa=a>>31,(a>>23)&0xFF,a&0x7FFFFF
    sb,eb,fb=((b>>31)^sub),(b>>23)&0xFF,b&0x7FFFFF
    a_nan=ea==255 and fa!=0; b_nan=eb==255 and fb!=0
    a_inf=ea==255 and fa==0; b_inf=eb==255 and fb==0
    xa = 1 if ea==0 else ea; xb = 1 if eb==0 else eb      # exposant effectif
    ma = ((1<<23)|fa) if ea else (0 if ftz else fa)
    mb = ((1<<23)|fb) if eb else (0 if ftz else fb)
    a_big=(a&0x7FFFFFFF)>=(b&0x7FFFFFFF)
    eB,eS,mB,mS,sB,sS=(xa,xb,ma,mb,sa,sb) if a_big else (xb,xa,mb,ma,sb,sa)
    d=eB-eS; ext=mS<<3; sh=ext>>d
    mask=(1<<d)-1 if d<27 else (1<<27)-1
    st=1 if ext&mask else 0
    al=sh|st; big=mB<<3; dosub=sB^sS
    s=(big-al) if dosub else (big+al)
    lz=27
    for i in range(27):
        if (s>>i)&1: lz=26-i
    denorm=False
    if (s>>27)&1: mn=(s>>1)|(s&1); en=eB+1
    elif ftz or eB>lz:
        mn=(s<<lz)&((1<<27)-1); en=eB-lz
    else:
        denorm=True; mn=(s<<(eB-1))&((1<<27)-1); en=0
    G,R,S,lsb=(mn>>2)&1,(mn>>1)&1,mn&1,(mn>>3)&1
    mr=(mn>>3)+(G&(R|S|lsb)); inexact=bool(G|R|S)
    if denorm:
        frac=mr&0x7FFFFF; ef=(mr>>23)&1
    elif (mr>>24)&1: frac=(mr>>1)&0x7FFFFF; ef=en+1
    else: frac=mr&0x7FFFFF; ef=en
    ef&=0x3FF; neg=(ef>>9)&1
    ovf=(not neg) and ef>=255 and not denorm
    unf=ftz and (neg or ef==0)
    if a_nan or b_nan: return NAN,(0,0,0,0)
    if a_inf and b_inf and dosub: return NAN,(1,0,0,0)
    if a_inf: return (sa<<31)|0x7F800000,(0,0,0,0)
    if b_inf: return (sb<<31)|0x7F800000,(0,0,0,0)
    if s==0: return ((sa&sb)<<31),(0,0,0,0)
    if ovf: return (sB<<31)|0x7F800000,(0,1,0,1)
    if unf: return (sB<<31),(0,0,1,1)
    return (sB<<31)|((ef&0xFF)<<23)|frac,(0,0,int(denorm and inexact),int(inexact))
def ftzv(x): return (x&0x80000000) if ((x>>23)&0xFF)==0 else x
def ref(a,b,s,ftz):
    if ftz: a,b=ftzv(a),ftzv(b)
    x,y=np.float32(b2f(a)),np.float32(b2f(b))
    with np.errstate(all='ignore'): r=x-y if s else x+y
    if np.isnan(r): return NAN
    rb=f2b(float(r))
    return ftzv(rb) if ftz else rb
if __name__=='__main__':
    T=[(0x00800000,0x00400000,0),(0x00C00000,0x00800000,1),(0x00000001,0x00000001,0),(0x00000003,0x00000001,1),
       (0x00400000,0x00400000,0),(0x3F800000,0x00000001,0),(0x00800001,0x00800000,1),(0x80000005,0x00000003,0)]
    for a,b,s in T:
        for f in (0,1):
            r,fl=rtl(a,b,s,f); e=ref(a,b,s,f)
            print('OK ' if r==e else 'BAD',hex(a),hex(b),s,'ftz',f,f"{r:08X} {e:08X}",''.join(map(str,fl)))
    random.seed(3); bad=0; n=0
    for _ in range(400000):
        def r():
            e=random.choice([0,0,1,2,3,253,254,255]) if random.random()<0.35 else random.randint(0,255)
            return (random.getrandbits(1)<<31)|(e<<23)|(random.getrandbits(23) if random.random()>0.1 else 0)
        a,b,s,f=r(),r(),random.getrandbits(1),random.getrandbits(1)
        if random.random()<0.3: b=(b&0x807FFFFF)|((max(0,min(255,((a>>23)&0xFF)+random.randint(-2,2))))<<23)
        n+=1
        if rtl(a,b,s,f)[0]!=ref(a,b,s,f):
            bad+=1
            if bad<6: print('mismatch',hex(a),hex(b),s,f,hex(rtl(a,b,s,f)[0]),hex(ref(a,b,s,f)))
    print(n,bad)
