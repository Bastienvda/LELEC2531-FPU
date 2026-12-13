# gen_vecteurs_mul.py - Vecteurs du testbench de la multiplication (fp_mul_pipe_tb.sv)
# Premier mot : le nombre de calculs. Puis une ligne par mot : a, b, ftz, resultat attendu,
# drapeaux attendus (5 mots par calcul).
# Valeurs attendues : rtl_mul de fpu_model.py (verifie contre un calcul exact independant).
# Lancer depuis fpu/ : python gen_vecteurs_mul.py
import os, random, sys
ICI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, ICI)
from fpu_model import rtl_mul, exact_mul, operandes_mul

N_ALEATOIRES = 30000
V = []
def ajoute(a, b, ftz):
    r, fl = rtl_mul(a, b, ftz)
    assert (r, fl) == exact_mul(a, b, ftz)
    inv, ovf, unf, inx = fl
    V.append((a, b, ftz, r, (inv << 3) | (ovf << 2) | (unf << 1) | inx))

# Cas choisis : calculs simples, arrondis, overflow, denormalises (IEEE et FTZ), cas speciaux
for a, b in [(0x3FC00000, 0x40100000),   # 1,5 x 2,25 = 3,375
             (0x40000000, 0x40400000),   # 2 x 3 = 6
             (0xBFC00000, 0x40800000),   # -1,5 x 4 = -6
             (0x3DCCCCCD, 0x3DCCCCCD),   # 0,1 x 0,1 (inexact)
             (0x3F800001, 0x3F800001),   # (1 + 2^-23)^2 : arrondi
             (0x3FFFFFFF, 0x3FFFFFFF),   # (2 - 2^-23)^2 : l'arrondi deborde
             (0x7F7FFFFF, 0x40000000),   # max x 2 : overflow
             (0x00800000, 0x3F000000),   # plus petit normal x 0,5 : denormalise exact (IEEE)
             (0x00800001, 0x3F000000),   # ... inexact
             (0x00000001, 0x4B000000),   # plus petit denormalise x 2^23
             (0x00000003, 0x3F000000),   # denormalise x 0,5 : egalite -> pair
             (0x00012345, 0x00054321),   # denormalise x denormalise : sous le plus petit
             (0x00FFFFFF, 0xBF000000),   # juste sous le plus petit normal (FTZ : vide)
             (0x7F800000, 0x00000000),   # inf x 0 : invalid
             (0x7F800000, 0xC0000000),   # inf x -2 = -inf
             (0x7FC00000, 0x3F800000),   # NaN x 1
             (0x00000000, 0xC0A00000),   # 0 x -5 = -0
             (0x80000000, 0x80000000)]:  # -0 x -0 = +0
    for ftz in (0, 1):
        ajoute(a, b, ftz)

random.seed(2531)
while len(V) < 36 + N_ALEATOIRES:
    a, b = operandes_mul(random)
    ajoute(a, b, random.getrandbits(1))

with open(os.path.join(ICI, 'vecteurs_mul.hex'), 'w') as f:
    f.write(f"{len(V):08X}\n")
    for v in V:
        f.write(''.join(f"{w:08X}\n" for w in v))
print(len(V), "vecteurs ecrits dans vecteurs_mul.hex")
