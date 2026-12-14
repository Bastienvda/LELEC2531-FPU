# gen_vecteurs.py - Vecteurs du banc de test systeme (tb_systeme.sv)
# Une ligne par mot : a, b, op, mode, resultat attendu, statut attendu (6 mots par operation).
# Les valeurs attendues viennent du modele de reference fpu/fpu_model.py.
# Lancer depuis system/sim : python gen_vecteurs.py
import os, random, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'fpu'))
from fpu_model import rtl, rtl_mul, rtl_div, operandes_mul, operandes_div

def statut(fl):                                  # [0] done, [4:1] {invalid, overflow, underflow, inexact},
    inv, ovf, unf, inx = fl[:4]                  # [6] division par zero (5e drapeau, division seulement)
    dz = fl[4] if len(fl) > 4 else 0
    return (dz << 6) | (inv << 4) | (ovf << 3) | (unf << 2) | (inx << 1) | 1

V = []
def ajoute(a, b, op, mode):
    if op == 3:   r, fl = rtl_div(a, b, mode)    # division
    elif op == 2: r, fl = rtl_mul(a, b, mode)    # multiplication
    else:         r, fl = rtl(a, b, op, mode)    # addition / soustraction
    V.append((a, b, op, mode, r, statut(fl)))

# Cas choisis : addition simple, resultat nul, overflow, multiplications, divisions (11),
# inf - inf, denormalises en IEEE et en FTZ
for a, b, op, mode in [(0x3FC00000, 0x40100000, 0, 0), (0x3F800000, 0x3F800000, 1, 0),
                       (0x7F7FFFFF, 0x7F7FFFFF, 0, 0), (0x3F800000, 0x3F800000, 2, 0),
                       (0x3F800000, 0x3F800000, 3, 1), (0x7F800000, 0x7F800000, 1, 0),
                       (0x00800000, 0x00400000, 0, 0), (0x00800000, 0x00400000, 0, 1),
                       (0x00C00000, 0x00800000, 1, 0), (0x00C00000, 0x00800000, 1, 1),
                       (0x3F800000, 0x00000001, 0, 0), (0x80000005, 0x00000003, 0, 0),
                       (0x3FC00000, 0x40100000, 2, 0), (0x7F7FFFFF, 0x40000000, 2, 0),
                       (0x00800000, 0x3F000000, 2, 0), (0x00800000, 0x3F000000, 2, 1),
                       (0x7F800000, 0x00000000, 2, 0), (0x00000003, 0x3F000000, 2, 0),
                       (0x3F800000, 0x40400000, 3, 0), (0x3F800000, 0x00000000, 3, 0),
                       (0x00000000, 0x00000000, 3, 0), (0x00800000, 0x40000000, 3, 0),
                       (0x00800000, 0x40000000, 3, 1), (0x7F7FFFFF, 0x3F000000, 3, 0)]:
    ajoute(a, b, op, mode)

# Cas aleatoires, avec beaucoup d'exposants extremes et d'exposants voisins
random.seed(13)
def x():
    e = random.choice([0, 0, 1, 2, 3, 253, 254, 255]) if random.random() < 0.35 else random.randint(0, 255)
    return (random.getrandbits(1) << 31) | (e << 23) | (random.getrandbits(23) if random.random() > 0.1 else 0)
while len(V) < 200:
    op = random.choice([0, 1, 2, 3])
    if op == 2:
        a, b = operandes_mul(random)
    elif op == 3:
        a, b = operandes_div(random)
    else:
        a, b = x(), x()
        if random.random() < 0.3:
            b = (b & 0x807FFFFF) | (max(0, min(255, ((a >> 23) & 0xFF) + random.randint(-2, 2))) << 23)
    ajoute(a, b, op, random.getrandbits(1))

with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'vecteurs.hex'), 'w') as f:
    for v in V:
        f.write(''.join(f"{w:08X}\n" for w in v))
print(len(V), "vecteurs ecrits dans vecteurs.hex")
