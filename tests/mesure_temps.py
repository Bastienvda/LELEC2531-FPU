#!/usr/bin/env python3
"""
Où passe le temps d'une opération ? À lancer sur le Pi, depuis la racine du dépôt :

    python3 tests/mesure_temps.py              parties A et B (carte flashée avec la v7)
    python3 tests/mesure_temps.py --sans-carte partie A seulement

A. Sans la carte : coût, sur le Pi, de la vérification que fait pi/fpu.py pour chaque
   opération (modèle fpu/fpu_model.py + numpy), par type d'opération.
B. Avec la carte : temps par opération SANS la vérification dans la boucle chronométrée
   (résultats attendus calculés avant), puis AVEC (comme pi/fpu.py --test), pour un mélange
   sans division (comme en v6) et avec division (comme en v7), à 4 et 8 MHz, 3 essais.
   Les résultats sont vérifiés dans les deux cas : une erreur s'afficherait.
"""

import random
import statistics
import sys
import time
import types
from pathlib import Path

RACINE = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(RACINE / "pi"))
import fpu as F                                   # pi/fpu.py, sans lancer son main()

N = 2000                                          # opérations par mesure
modele = F.charger_modele()


def melange(avec_division, graine):
    """N opérations aléatoires, tirées comme pi/fpu.py --test."""
    rng = random.Random(graine)
    ops = []
    while len(ops) < N:
        v = F.operandes_aleatoires(rng, modele)
        if avec_division or v[2] != 0b11:
            ops.append(v)
    return ops


def us_par_op(debut, n):
    return (time.perf_counter() - debut) / n * 1e6


def partie_a():
    print("A. Coût de la vérification sur ce processeur (modèle + numpy), µs par opération")
    tous = melange(True, 1)
    for code, nom in ((0b00, "addition"), (0b01, "soustraction"), (0b10, "multiplication"),
                      (0b11, "division")):
        ops = [v for v in tous if v[2] == code]
        t = time.perf_counter()
        for a, b, op, mode in ops:
            F.attendu(modele, a, b, op, mode)
        print(f"   {nom:<15} {us_par_op(t, len(ops)):7.1f}")
    for avec, nom in ((False, "mélange +, -, x"), (True, "mélange +, -, x, /")):
        ops = melange(avec, 2)
        t = time.perf_counter()
        for a, b, op, mode in ops:
            F.attendu(modele, a, b, op, mode)
        print(f"   {nom:<19} {us_par_op(t, len(ops)):7.1f}")


def partie_b():
    print()
    print(f"B. Temps par opération sur la carte, µs ({N} opérations par mesure)")
    args = types.SimpleNamespace(vitesse=4_000_000, sans_reset=False)
    boite, fpu, info = F.ouvrir(args)
    resultats = {}
    print(f"   {'SPI':>5}  {'mélange':<10} {'essai':>5}  {'sans vérif':>10}  {'avec vérif':>10}"
          f"  {'écart':>6}  erreurs")
    for hz in (4_000_000, 8_000_000):
        boite.vitesse(hz)
        for essai in range(1, 4):
            for avec, nom in ((False, "+ - x"), (True, "+ - x /")):
                ops = melange(avec, 100 * essai + avec)
                attendus = [F.attendu(modele, *v)[:2] for v in ops]

                t = time.perf_counter()                       # 1. sans vérification
                obtenus = [fpu.operation(*v) for v in ops]
                sans = us_par_op(t, N)
                erreurs = sum(o != e for o, e in zip(obtenus, attendus))

                t = time.perf_counter()                       # 2. avec, comme fpu.py --test
                for v in ops:
                    r_att, st_att, _ = F.attendu(modele, *v)
                    erreurs += fpu.operation(*v) != (r_att, st_att)
                avec_v = us_par_op(t, N)

                resultats.setdefault((hz, nom), []).append((sans, avec_v))
                print(f"   {hz / 1e6:>3g} MHz  {nom:<10} {essai:>5}  {sans:>10.1f}  {avec_v:>10.1f}"
                      f"  {avec_v - sans:>6.1f}  {erreurs}")
    boite.fermer()

    print()
    print("   Médianes des 3 essais (µs par opération ; « par trame » = sans vérif / 8)")
    for (hz, nom), mesures in resultats.items():
        sans = statistics.median(m[0] for m in mesures)
        avec_v = statistics.median(m[1] for m in mesures)
        etendue = max(m[1] for m in mesures) - min(m[1] for m in mesures)
        print(f"   {hz / 1e6:>3g} MHz  {nom:<10} sans {sans:6.1f}  avec {avec_v:6.1f}"
              f"  (écart entre essais : {etendue:4.1f})  par trame {sans / 8:5.1f}")


if __name__ == "__main__":
    partie_a()
    if "--sans-carte" not in sys.argv:
        partie_b()
