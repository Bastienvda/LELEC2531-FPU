# gen_vecteurs_div.py - Vecteurs du testbench de la division (fp_div_iter_tb.sv)
# Premier mot : le nombre de calculs. Puis une ligne par mot : a, b, ftz, resultat attendu,
# drapeaux attendus (5 mots par calcul). Drapeaux : bit 4 = division par zero,
# bits 3..0 = {invalid, overflow, underflow, inexact}.
# Valeurs attendues : rtl_div de fpu_model.py (verifie contre un calcul exact independant).
# Lancer depuis fpu/ : python gen_vecteurs_div.py
# (python gen_vecteurs_div.py N : N calculs aleatoires au lieu de 3000, pour un test plus long)
import os, random, sys
ICI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, ICI)
from fpu_model import rtl_div, exact_div, operandes_div

N_ALEATOIRES = int(sys.argv[1]) if len(sys.argv) > 1 else 3000   # un calcul dure ~30 cycles
V = []
def ajoute(a, b, ftz):
    r, fl = rtl_div(a, b, ftz)
    assert (r, fl) == exact_div(a, b, ftz)
    inv, ovf, unf, inx, dz = fl
    V.append((a, b, ftz, r, (dz << 4) | (inv << 3) | (ovf << 2) | (unf << 1) | inx))

# Cas choisis : calculs simples, arrondis, overflow, denormalises (IEEE et FTZ), cas speciaux
CHOISIS = [(0x40C00000, 0x40000000),   # 6 / 2 = 3
           (0x3F800000, 0x40400000),   # 1 / 3 (inexact)
           (0xC0C00000, 0x40800000),   # -6 / 4 = -1,5
           (0x3FC00000, 0x3E800000),   # 1,5 / 0,25 = 6
           (0x3F800000, 0x3F800001),   # 1 / (1 + 2^-23) : mantisse de A plus petite
           (0x3FFFFFFF, 0x3F800001),   # (2 - 2^-23) / (1 + 2^-23)
           (0x3F7FFFFF, 0x3F800000),   # juste sous 1, quotient exact
           (0x7F7FFFFF, 0x3F000000),   # max / 0,5 : overflow
           (0x00800000, 0x40000000),   # plus petit normal / 2 : denormalise exact (IEEE)
           (0x00800001, 0x40000000),   # ... egalite -> pair
           (0x00000001, 0x3F000000),   # plus petit denormalise / 0,5 = 2 x plus petit
           (0x00000001, 0x40000000),   # plus petit denormalise / 2 : egalite -> 0
           (0x00400000, 0x00800000),   # denormalise / plus petit normal = 0,5
           (0x00012345, 0x00054321),   # denormalise / denormalise
           (0x00FFFFFF, 0x3F800001),   # juste sous le plus petit normal
           (0x3F800000, 0x00000001),   # 1 / plus petit denormalise : overflow (IEEE), / 0 (FTZ)
           (0x3F800000, 0x00000000),   # 1 / 0 : division par zero
           (0xBF800000, 0x00000000),   # -1 / 0 = -inf
           (0x3F800000, 0x80000000),   # 1 / -0 = -inf
           (0x00000000, 0x00000000),   # 0 / 0 : invalid
           (0x7F800000, 0x7F800000),   # inf / inf : invalid
           (0x7F800000, 0x00000000),   # inf / 0 = inf (pas de division par zero)
           (0x7F800000, 0xC0000000),   # inf / -2 = -inf
           (0x40000000, 0x7F800000),   # 2 / inf = 0
           (0x00000000, 0xC0A00000),   # 0 / -5 = -0
           (0x7FC00000, 0x3F800000),   # NaN / 1
           (0x3F800000, 0x7FC00000),   # 1 / NaN
           (0x4B800000, 0x3F800000),   # 2^24 / 1
           (0x3DCCCCCD, 0x3E4CCCCD),   # 0,1 / 0,2
           (0x40490FDB, 0x402DF854)]   # pi / e
for a, b in CHOISIS:
    for ftz in (0, 1):
        ajoute(a, b, ftz)

random.seed(2531)
while len(V) < 2 * len(CHOISIS) + N_ALEATOIRES:
    a, b = operandes_div(random)
    ajoute(a, b, random.getrandbits(1))

with open(os.path.join(ICI, 'vecteurs_div.hex'), 'w') as f:
    f.write(f"{len(V):08X}\n")
    for v in V:
        f.write(''.join(f"{w:08X}\n" for w in v))
print(len(V), "vecteurs ecrits dans vecteurs_div.hex")
