# v6 multiplication : FPU pipeliné, addition, soustraction et multiplication

Unité `fp_mul_pipe` (3 étages, même interface et même latence que `fp_addsub_pipe`), branchée
dans `fpu_top` à côté de l'additionneur : les deux unités calculent en parallèle et `fpu_top` garde
le résultat de l'opération demandée (code 10 = A × B ; 11 = division, pas encore implémentée en v6, ajoutée en v7,
renvoie NaN + invalid). Programme `asm/fpu_service.s` inchangé. Quartus Prime 18.1 Lite,
EP4CE22F17C6, horloge 50 MHz, SignalTap désactivé. Compilé le 13/12/2026 à 22:31 (FPU seul) et
22:33 (système), sources du commit 5c4b2bb, branche `multiplication`.
Détails de conception et de vérification : `fpu/MULTIPLICATION.md`.

## FPU seul (projet `fpu/fpu_p3.qpf`, révision `fpu_addsub`, top `fpu_top`)

| | v5 (add, sub) | v6 (add, sub, mul) |
|---|---|---|
| Éléments logiques | 1 070 | 2 132 (+1 062) |
| Registres | 270 | 405 (+135 : R1 et R2 du multiplieur) |
| Multiplieurs 9 bits | 0 | 7 |
| Marge de setup (85 °C), 20 ns | +4,309 ns | +1,097 ns |
| Fmax (85 °C) | 63,73 MHz | 52,9 MHz |
| Latence / débit | 3 cycles / 1 calcul par cycle | inchangés |
| Dynamique du cœur | 6,07 mW | 13,56 mW |
| Puissance totale | 120,86 mW | 128,82 mW |

Le chemin critique est maintenant dans l'étage 3 du multiplieur : de `p2_prod` à `out_reg`,
19,17 ns de données sur 20 ns. Cet étage fait deux décalages de 48 bits (à gauche pour normaliser,
à droite avec sticky pour les résultats dénormalisés), l'arrondi au plus proche pair, les cas
spéciaux, puis passe par le choix de sortie de `fpu_top`. C'est le prix des dénormalisés en mode
IEEE.

## Système complet (KPI)

| | CPU seul (v0) | v4 intégré | v5 pipeliné | v6 multiplication |
|---|---|---|---|---|
| Éléments logiques | 1 274 | 2 736 | 2 724 | 3 747 (17 %) |
| dont FPU (`fpu_top`) | — | 1 060 | 1 041 | 2 080 |
| dont additionneur / multiplieur | — | — | — | 924 / 921 |
| Registres | 787 | 1 200 | 1 319 | 1 454 |
| dont FPU | — | 151 | 270 | 405 |
| Bits mémoire | 9 216 | 9 216 | 9 216 | 9 216 |
| Multiplieurs 9 bits | 0 | 0 | 0 | 7 |
| Marge de setup (85 °C) | +3,918 ns | +3,019 ns | +3,151 ns | +1,274 ns |
| Marge de hold (pire coin) | +0,151 ns | +0,122 ns | +0,161 ns | +0,163 ns |
| Fmax (85 °C) | non relevée | 57,02 MHz | 67,53 MHz | 53,4 MHz (multiplieur) |
| Puissance totale | 179,32 mW | 192,60 mW | 188,50 mW | 194,36 mW |
| Dynamique du cœur | 11,68 mW | 24,14 mW | 19,60 mW | 25,55 mW |
| dont FPU (`fpu_top`) | — | 9,22 mW | 4,54 mW | 10,00 mW |
| dont additionneur / multiplieur | — | — | — | 3,50 / 4,89 mW |
| Statique du cœur | 77,75 mW | 78,00 mW | 77,99 mW | 78,15 mW |
| I/O | 89,89 mW | 90,45 mW | 90,91 mW | 90,65 mW |

**Surface.** Le multiplieur coûte autant d'éléments logiques que l'additionneur (921 contre 924)
plus 7 multiplieurs câblés : le produit 24 × 24 lui-même ne prend presque rien en logique
(25 éléments autour des blocs câblés). Ce qui coûte, ce sont les décalages de 48 bits, le
comptage des zéros de tête et le sticky, nécessaires pour les dénormalisés.

**Timing.** La Fmax du système redescend de 67,5 à 53,4 MHz : le multiplieur fixe maintenant la
limite. Elle reste au-dessus des 50 MHz de la carte (marge de 1,27 ns). Pour la remonter, il
faudrait recouper l'étage 3 du multiplieur, ou un seul décaleur dans les deux sens.

**Puissance.** La puissance dynamique du FPU passe de 4,54 à 10,00 mW : les deux unités calculent
à chaque opération et on jette un des deux résultats. N'activer que l'unité demandée (ne charger
les registres d'entrée que de l'unité choisie) est l'optimisation suivante. Confiance « Low »
(estimation sans activité simulée, 12,5 %, 25 °C) : chiffres indicatifs, comparaison valable à
réglages identiques.

## Vérification

- `fpu/fpu_model.py` : `rtl_mul` (miroir du matériel) contre `exact_mul` (référence entière
  indépendante, drapeaux compris) sur 200 000 cas : 0 écart.
- `fpu/fp_mul_pipe_tb.sv` (`run_mul.do`, ModelSim sur le PC le 13/12/2026 à 22:19) :
  30 036 vecteurs, un calcul par cycle puis avec des trous, 0 erreur,
  `MULTIPLICATION OK : identique au modele` ; 4 bugs injectés, tous détectés.
- `fpu/fpu_top_tb.sv` (`run_fpu_top.do`) : 47 OK, 0 erreur (36 + 11 multiplications, division → NaN).
- `system/sim/tb_systeme.sv` (`run.do`) : 200 opérations dont 65 multiplications, 0 erreur,
  relance et reset compris, `ETAPE 4 : SYSTEME OK`.
- `captures/modelsim_multiplication_pipeline.png` : un produit entre et un sort à chaque cycle
  (chaque paire d'opérandes est envoyée deux fois : mode IEEE puis flush-to-zero).
- **Sur la carte, version sans SignalTap** (`releases/systeme_fpu_v6_multiplication.sof`,
  13/12/2026 22:42) : balayage de 0,5 à 8 MHz, 1 000 opérations aléatoires par vitesse (+, −, ×
  mélangés), 0 erreur ; 951, 1 409, 2 483, 3 231 et 3 792 op/s. Même débit qu'en v4 et v5 : le
  goulot reste le Pi (Python et SPI), pas le FPU.
- **Version de démo avec SignalTap** (`releases/systeme_fpu_v6_multiplication_signaltap.sof` :
  5 117 LE, 467 968 bits de mémoire, setup +1,044 ns, hold +0,109 ns), testée le 13/12/2026 à
  22:50 (journaux dans `tests/logs/`) :
  - `1.5 * 2.25` = 0x40580000 (3,375), aucun drapeau, identique au modèle et à numpy ;
  - les 200 vecteurs du testbench : 0 erreur (deux fois) ;
  - 10 000 opérations aléatoires (3 261 additions, 3 395 soustractions, 3 344 multiplications)
    à 4 MHz : 0 écart au modèle (résultat et drapeaux), 0 écart à numpy ; 3 237 op/s.
- `captures/signaltap_ecriture_A.png` (22:51:45, déclenchement sur le front descendant de
  SPI_CS) : la première trame lit la case 2 (dernier ticket), puis le Pi écrit A = 1,5 dans la
  case 0 : `SPI_reg` = 0x803FC00000 (bit d'écriture + case 0, puis 0x3FC00000).

## Fichiers

- `rapports_quartus/` : système (`MyDE0_Nano.fit.summary`, `.sta.summary`, `.flow.rpt`,
  `.pow.summary`, `.pow.rpt`).
- `fpu_seul/` : FPU seul (`fpu_addsub.fit.summary`, `.sta.summary`, `.flow.rpt`, `.pow.summary`).
- `captures/` : `flow_summary.png`, `timing_multicorner.png`, `power_summary.png` (système),
  `fpu_seul_*.png` (FPU seul), `modelsim_multiplication_pipeline.png` (ModelSim),
  `signaltap_ecriture_A.png` (carte).
- `signaltap/` : résumés Quartus de la version de démo avec SignalTap.
