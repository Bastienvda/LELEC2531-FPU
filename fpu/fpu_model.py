# Modele de reference du FPU (bit a bit identique au SystemVerilog), compare a numpy float32.
# rtl(a, b, sub, ftz) -> (resultat, drapeaux) ; ref(a, b, sub, ftz) -> resultat attendu.
# Multiplication : rtl_mul, exact_mul, ref_mul ; division : rtl_div, exact_div, ref_div (voir plus bas).
# Lancer ce fichier : 400 000 tests aleatoires de l'addition, 200 000 de la multiplication,
# 200 000 de la division.
import struct, random
from fractions import Fraction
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
# ---------------------------------------------------------------------------
# Multiplication (op 10). Memes conventions que l'addition (voir MULTIPLICATION.md).
# rtl_mul(a, b, ftz)   -> (resultat, drapeaux) : copie exacte de l'algorithme de fp_mul_pipe.sv
# exact_mul(a, b, ftz) -> (resultat, drapeaux) : calcul exact INDEPENDANT (entiers Python), sert
#                         a verifier rtl_mul, drapeaux compris
# ref_mul(a, b, ftz)   -> resultat : numpy float32 (comme ref pour l'addition)
# Drapeaux : (invalid, overflow, underflow, inexact)
# ---------------------------------------------------------------------------
def _unpack_mul(a, b, ftz):
    sa, ea, fa = a >> 31, (a >> 23) & 0xFF, a & 0x7FFFFF
    sb, eb, fb = b >> 31, (b >> 23) & 0xFF, b & 0x7FFFFF
    sp = {'a_nan': ea == 255 and fa != 0, 'b_nan': eb == 255 and fb != 0,
          'a_inf': ea == 255 and fa == 0, 'b_inf': eb == 255 and fb == 0,
          'a_zero': ea == 0 and (ftz or fa == 0), 'b_zero': eb == 0 and (ftz or fb == 0)}
    ma = ((1 << 23) | fa) if ea else (0 if ftz else fa)
    mb = ((1 << 23) | fb) if eb else (0 if ftz else fb)
    xa = 1 if ea == 0 else ea
    xb = 1 if eb == 0 else eb
    return sa ^ sb, ma, mb, xa, xb, sp

def _specials_mul(s, sp):
    if sp['a_nan'] or sp['b_nan']:
        return NAN, (0, 0, 0, 0)
    if (sp['a_inf'] and sp['b_zero']) or (sp['b_inf'] and sp['a_zero']):
        return NAN, (1, 0, 0, 0)
    if sp['a_inf'] or sp['b_inf']:
        return (s << 31) | 0x7F800000, (0, 0, 0, 0)
    if sp['a_zero'] or sp['b_zero']:
        return s << 31, (0, 0, 0, 0)
    return None

def rtl_mul(a, b, ftz):
    s, ma, mb, xa, xb, sp = _unpack_mul(a, b, ftz)
    # Etage 1 : produit 48 bits, somme des exposants (signee)
    p = ma * mb
    e_sum = xa + xb - 126
    # Etage 2 : zeros de tete, exposant normalise, choix du decalage
    lz = 48 - p.bit_length()                       # 0..47 (48 si p = 0)
    e_norm = e_sum - lz
    denorm = (not ftz) and e_norm < 1
    if not denorm:
        shl, shr = lz, 0
    elif e_sum - 1 >= 0:
        shl, shr = e_sum - 1, 0
    else:
        shl, shr = 0, min(1 - e_sum, 63)
    # Etage 3 : decalage, arrondi au plus proche pair, cas speciaux
    m = (p << shl) & ((1 << 48) - 1)
    st = 0
    if shr:
        st = 1 if (m & ((1 << shr) - 1)) else 0
        m = m >> shr
    lsb, g, r = (m >> 24) & 1, (m >> 23) & 1, (m >> 22) & 1
    s_bit = 1 if (m & ((1 << 22) - 1)) or st else 0
    round_up = g & (r | s_bit | lsb)
    mr = (m >> 24) + round_up                      # 25 bits
    inexact = g | r | s_bit
    if denorm:
        frac, exp_res = mr & 0x7FFFFF, (mr >> 23) & 1
    elif (mr >> 24) & 1:
        frac, exp_res = (mr >> 1) & 0x7FFFFF, e_norm + 1
    else:
        frac, exp_res = mr & 0x7FFFFF, e_norm
    spec = _specials_mul(s, sp)
    if spec:
        return spec
    if exp_res >= 255:
        return (s << 31) | 0x7F800000, (0, 1, 0, 1)
    if ftz and exp_res <= 0:
        return s << 31, (0, 0, 1, 1)
    return (s << 31) | ((exp_res & 0xFF) << 23) | frac, (0, 0, int(denorm and inexact), inexact)

def _round_rne(m, sh):
    """m / 2**sh arrondi au plus proche pair (sh >= 0) ; renvoie (quotient, inexact)."""
    if sh <= 0:
        return m << (-sh), 0
    q, rem = m >> sh, m & ((1 << sh) - 1)
    half = 1 << (sh - 1)
    if rem > half or (rem == half and (q & 1)):
        q += 1
    return q, int(rem != 0)

def exact_mul(a, b, ftz):
    s, ma, mb, xa, xb, sp = _unpack_mul(a, b, ftz)
    spec = _specials_mul(s, sp)
    if spec:
        return spec
    M = ma * mb                                    # valeur exacte = M * 2**(xa + xb - 300)
    E2 = xa + xb - 300
    lead = E2 + M.bit_length() - 1                 # le produit est dans [2**lead, 2**(lead+1))
    tiny = lead < -126                             # trop petit AVANT arrondi
    if ftz or not tiny:
        q, inx = _round_rne(M, (lead - 23) - E2)  # 24 bits significatifs, exposant non borne
        if q >> 24:
            q >>= 1; lead += 1
        e_field = lead + 127
        if e_field >= 255:
            return (s << 31) | 0x7F800000, (0, 1, 0, 1)
        if e_field <= 0:                           # seulement en flush-to-zero
            return s << 31, (0, 0, 1, 1)
        return (s << 31) | (e_field << 23) | (q & 0x7FFFFF), (0, 0, 0, inx)
    q, inx = _round_rne(M, -149 - E2)              # multiple de 2**-149 (pas des denormalises)
    return (s << 31) | q, (0, 0, inx, inx)         # q = 2**23 donne le plus petit normal

def ref_mul(a, b, ftz):
    if ftz: a, b = ftzv(a), ftzv(b)
    x, y = np.float32(b2f(a)), np.float32(b2f(b))
    with np.errstate(all='ignore'): r = x * y
    if np.isnan(r): return NAN
    rb = f2b(float(r))
    return ftzv(rb) if ftz else rb

def operande_difficile(rng=random):
    """Operande qui favorise les cas difficiles (exposants extremes, mantisses nulles)."""
    e = rng.choice([0, 0, 1, 2, 3, 253, 254, 255]) if rng.random() < 0.35 else rng.randint(0, 255)
    return (rng.getrandbits(1) << 31) | (e << 23) | (rng.getrandbits(23) if rng.random() > 0.1 else 0)

def operandes_mul(rng=random):
    """Paire d'operandes pour la multiplication : souvent des exposants dont la somme frole
    les limites (resultats denormalises, arrondis vers le plus petit normal, overflow)."""
    a, b = operande_difficile(rng), operande_difficile(rng)
    c = rng.random()
    if c < 0.25:                                   # somme des exposants autour de 127 - 126 = 1
        ea = rng.randint(1, 126)
        eb = max(0, min(254, 127 - ea + rng.randint(-26, 3)))
        a = (a & 0x807FFFFF) | (ea << 23); b = (b & 0x807FFFFF) | (eb << 23)
    elif c < 0.35:                                 # somme des exposants autour de 254 + 127 (overflow)
        ea = rng.randint(128, 254)
        eb = max(1, min(254, 381 - ea + rng.randint(-2, 1)))
        a = (a & 0x807FFFFF) | (ea << 23); b = (b & 0x807FFFFF) | (eb << 23)
    elif c < 0.42:                                 # mantisses 1,111...1 : l'arrondi deborde
        a |= 0x7FFFFF if (a >> 23) & 0xFF not in (0, 255) else 0
    return a, b
# ---------------------------------------------------------------------------
# Division (op 11). Memes conventions, plus le drapeau division par zero (voir DIVISION.md).
# rtl_div(a, b, ftz)   -> (resultat, drapeaux) : copie exacte de l'algorithme de fp_div_iter.sv
# exact_div(a, b, ftz) -> (resultat, drapeaux) : calcul exact INDEPENDANT (fractions Python), sert
#                         a verifier rtl_div, drapeaux compris
# ref_div(a, b, ftz)   -> resultat : numpy float32 (comme ref pour l'addition)
# Drapeaux : (invalid, overflow, underflow, inexact, division par zero)
# La decomposition est celle de la multiplication (_unpack_mul).
# ---------------------------------------------------------------------------
def _specials_div(s, sp):
    if sp['a_nan'] or sp['b_nan']:
        return NAN, (0, 0, 0, 0, 0)
    if (sp['a_inf'] and sp['b_inf']) or (sp['a_zero'] and sp['b_zero']):
        return NAN, (1, 0, 0, 0, 0)                # inf / inf, 0 / 0 : invalid
    if sp['a_inf']:
        return (s << 31) | 0x7F800000, (0, 0, 0, 0, 0)
    if sp['b_zero']:
        return (s << 31) | 0x7F800000, (0, 0, 0, 0, 1)   # fini non nul / 0 : division par zero
    if sp['a_zero'] or sp['b_inf']:
        return s << 31, (0, 0, 0, 0, 0)
    return None

def rtl_div(a, b, ftz):
    s, ma, mb, xa, xb, sp = _unpack_mul(a, b, ftz)
    # Etape 2 : zeros de tete, mantisses normalisees (1 en bit 23), reste initial, exposant
    lza, lzb = 24 - ma.bit_length(), 24 - mb.bit_length()   # 0..23 (24 si la mantisse est nulle)
    man, mbn = (ma << lza) & 0xFFFFFF, (mb << lzb) & 0xFFFFFF
    ge = man >= mbn
    rem = man if ge else man << 1                  # quotient toujours entre 1 et 2
    e_q = xa - xb + lzb - lza + 126 + int(ge)      # exposant (biaise) du quotient, AVANT arrondi
    denorm = (not ftz) and e_q < 1
    sh = min(1 - e_q, 31) if denorm else 0
    # Etape 3 : 26 iterations, un bit du quotient par cycle (division avec restauration)
    q = 0
    for _ in range(26):
        bit = int(rem >= mbn)
        if bit:
            rem -= mbn
        rem = ((rem & 0xFFFFFF) << 1)              # registre de 25 bits : {reste[23:0], 0}
        q = (q << 1) | bit
    # Etape 4 : decalage pour un denormalise ; sticky = bits sortis OU reste non nul
    m = q >> sh
    st = 1 if (q & ((1 << sh) - 1)) or rem else 0
    # Etape 5 : arrondi au plus proche pair sur Q[25:2], G = Q[1], R = Q[0]
    lsb, g, r = (m >> 2) & 1, (m >> 1) & 1, m & 1
    round_up = g & (r | st | lsb)
    mr = (m >> 2) + round_up                       # 25 bits
    inexact = g | r | st
    if denorm:
        frac, exp_res = mr & 0x7FFFFF, (mr >> 23) & 1
    elif (mr >> 24) & 1:
        frac, exp_res = (mr >> 1) & 0x7FFFFF, e_q + 1
    else:
        frac, exp_res = mr & 0x7FFFFF, e_q
    spec = _specials_div(s, sp)
    if spec:
        return spec
    if exp_res >= 255:
        return (s << 31) | 0x7F800000, (0, 1, 0, 1, 0)
    if ftz and exp_res <= 0:
        return s << 31, (0, 0, 1, 1, 0)
    return (s << 31) | ((exp_res & 0xFF) << 23) | frac, (0, 0, int(denorm and inexact), inexact, 0)

def _round_frac(x):
    """Fraction positive x arrondie a l'entier le plus proche, egalite vers le pair ;
    renvoie (entier, inexact)."""
    q, rem = divmod(x.numerator, x.denominator)
    if 2 * rem > x.denominator or (2 * rem == x.denominator and (q & 1)):
        q += 1
    return q, int(rem != 0)

def exact_div(a, b, ftz):
    s, ma, mb, xa, xb, sp = _unpack_mul(a, b, ftz)
    spec = _specials_div(s, sp)
    if spec:
        return spec
    v = Fraction(ma, mb) * Fraction(2) ** (xa - xb)   # valeur exacte de |A / B|
    lead = v.numerator.bit_length() - v.denominator.bit_length()
    if Fraction(2) ** lead > v:                    # v est dans [2**lead, 2**(lead+1))
        lead -= 1
    tiny = lead < -126                             # trop petit AVANT arrondi
    if ftz or not tiny:
        q, inx = _round_frac(v / Fraction(2) ** (lead - 23))   # 24 bits significatifs, exposant non borne
        if q >> 24:
            q >>= 1; lead += 1
        e_field = lead + 127
        if e_field >= 255:
            return (s << 31) | 0x7F800000, (0, 1, 0, 1, 0)
        if e_field <= 0:                           # seulement en flush-to-zero
            return s << 31, (0, 0, 1, 1, 0)
        return (s << 31) | (e_field << 23) | (q & 0x7FFFFF), (0, 0, 0, inx, 0)
    q, inx = _round_frac(v * Fraction(2) ** 149)   # multiple de 2**-149 (pas des denormalises)
    return (s << 31) | q, (0, 0, inx, inx, 0)     # q = 2**23 donne le plus petit normal

def ref_div(a, b, ftz):
    if ftz: a, b = ftzv(a), ftzv(b)
    x, y = np.float32(b2f(a)), np.float32(b2f(b))
    with np.errstate(all='ignore'): r = x / y
    if np.isnan(r): return NAN
    rb = f2b(float(r))
    return ftzv(rb) if ftz else rb

def operandes_div(rng=random):
    """Paire d'operandes pour la division : souvent des exposants dont la difference frole
    les limites (resultats denormalises, overflow), des quotients exacts, des divisions par zero."""
    a, b = operande_difficile(rng), operande_difficile(rng)
    c = rng.random()
    if c < 0.25:                                   # quotient autour du plus petit normal : eA - eB ~ -126
        ea = rng.randint(1, 128)
        eb = max(1, min(254, ea + 126 + rng.randint(-3, 26)))
        a = (a & 0x807FFFFF) | (ea << 23); b = (b & 0x807FFFFF) | (eb << 23)
    elif c < 0.35:                                 # quotient autour du plus grand normal : eA - eB ~ 127
        ea = rng.randint(128, 254)
        eb = max(1, min(254, ea - 127 + rng.randint(-1, 2)))
        a = (a & 0x807FFFFF) | (ea << 23); b = (b & 0x807FFFFF) | (eb << 23)
    elif c < 0.42:                                 # memes mantisses : quotient exact (puissance de 2)
        b = (b & 0xFF800000) | (a & 0x007FFFFF)
    elif c < 0.47:                                 # mantisse de B = 1,111...1 ou A = 1,000...0
        b |= 0x7FFFFF if (b >> 23) & 0xFF not in (0, 255) else 0
    elif c < 0.50:                                 # division par zero (ou par un denormalise)
        b = (b & 0x80000000) | (rng.getrandbits(23) if rng.random() < 0.5 else 0)
    return a, b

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

    # --- Multiplication ---
    random.seed(7); n = bad_exact = bad_np = 0
    for _ in range(200000):
        a, b = operandes_mul()
        f = random.getrandbits(1)
        r1 = rtl_mul(a, b, f); r2 = exact_mul(a, b, f); r3 = ref_mul(a, b, f)
        n += 1
        if r1 != r2:
            bad_exact += 1
            if bad_exact < 6: print('mul rtl/exact', hex(a), hex(b), f, r1, r2)
        if r1[0] != r3:
            bad_np += 1
            if bad_np < 6: print('mul rtl/numpy', hex(a), hex(b), f, hex(r1[0]), hex(r3))
    print('multiplication :', n, 'tests,', bad_exact, 'ecarts au calcul exact (resultat+drapeaux),', bad_np, 'ecarts a numpy')

    # --- Division ---
    random.seed(11); n = bad_exact = bad_np = 0
    for _ in range(200000):
        a, b = operandes_div()
        f = random.getrandbits(1)
        r1 = rtl_div(a, b, f); r2 = exact_div(a, b, f); r3 = ref_div(a, b, f)
        n += 1
        if r1 != r2:
            bad_exact += 1
            if bad_exact < 6: print('div rtl/exact', hex(a), hex(b), f, r1, r2)
        if r1[0] != r3:
            bad_np += 1
            if bad_np < 6: print('div rtl/numpy', hex(a), hex(b), f, hex(r1[0]), hex(r3))
    print('division :', n, 'tests,', bad_exact, 'ecarts au calcul exact (resultat+drapeaux),', bad_np, 'ecarts a numpy')
