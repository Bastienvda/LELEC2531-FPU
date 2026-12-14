# v7 division : FPU avec addition, soustraction, multiplication et division

Unité `fp_div_iter` (division à restauration, un bit de quotient par cycle, 30 cycles), branchée
dans `fpu_top` à côté de l'additionneur et du multiplieur. Elle ne démarre que pour le code 11
(A / B), donc l'addition et la multiplication gardent leurs 3 cycles. Le bit 6 du statut signale
la division par zéro. Programme `asm/fpu_service.s` inchangé (commentaires seulement).
Quartus Prime 18.1 Lite, EP4CE22F17C6, horloge 50 MHz, SignalTap désactivé. Compilé le
14/12/2026 à 10:48 (FPU seul) et 10:51 (système), sources du commit 8116558, branche `division`.
Détails de conception et de vérification : `fpu/DIVISION.md`.

## FPU seul (projet `fpu/fpu_p3.qpf`, révision `fpu_addsub`, top `fpu_top`)

| | v6 (add, sub, mul) | v7 (add, sub, mul, div) |
|---|---|---|
| Éléments logiques | 2 132 | 2 965 (+833, dont diviseur 795) |
| Registres | 405 | 606 (+201 : opérandes, reste, quotient, compteur et état du diviseur, bit 6) |
| Multiplieurs 9 bits | 7 | 7 (le diviseur n'en utilise aucun) |
| Marge de setup (85 °C), 20 ns | +1,097 ns | +1,087 ns |
| Fmax (85 °C) | 52,9 MHz | 52,87 MHz |
| Latence / débit | 3 cycles / 1 calcul par cycle | inchangés pour +, −, × ; division : 30 cycles, un calcul à la fois |
| Dynamique du cœur | 13,56 mW | 17,17 mW |
| Puissance totale | 128,82 mW | 135,22 mW |

Le chemin critique ne bouge pas : les 100 pires chemins de setup sont tous dans le multiplieur
(le 100e a encore 1,602 ns de marge). Le diviseur n'en fait pas partie : chaque cycle ne contient
qu'une soustraction de 26 bits et un multiplexeur, et le calcul du décalage des résultats
dénormalisés a été déplacé de l'état NORMALISE vers l'état DIVISE pour raccourcir le chemin.

## Système complet (KPI)

| | CPU seul (v0) | v4 intégré | v5 pipeliné | v6 multiplication | v7 division |
|---|---|---|---|---|---|
| Éléments logiques | 1 274 | 2 736 | 2 724 | 3 747 (17 %) | 4 634 (21 %) |
| dont FPU (`fpu_top`) | — | 1 060 | 1 041 | 2 080 | 2 941 |
| dont additionneur / multiplieur / diviseur | — | — | — | 924 / 921 / — | 898 / 920 / 795 |
| Registres | 787 | 1 200 | 1 319 | 1 454 | 1 655 |
| dont FPU | — | 151 | 270 | 405 | 606 |
| Bits mémoire | 9 216 | 9 216 | 9 216 | 9 216 | 9 216 |
| Multiplieurs 9 bits | 0 | 0 | 0 | 7 | 7 |
| Marge de setup (85 °C) | +3,918 ns | +3,019 ns | +3,151 ns | +1,274 ns | +0,945 ns |
| Marge de hold (pire coin) | +0,151 ns | +0,122 ns | +0,161 ns | +0,163 ns | +0,155 ns |
| Fmax (85 °C) | non relevée | 57,02 MHz | 67,53 MHz | 53,4 MHz (multiplieur) | 52,48 MHz (multiplieur) |
| Puissance totale | 179,32 mW | 192,60 mW | 188,50 mW | 194,36 mW | 200,50 mW |
| Dynamique du cœur | 11,68 mW | 24,14 mW | 19,60 mW | 25,55 mW | 30,16 mW |
| dont FPU (`fpu_top`) | — | 9,22 mW | 4,54 mW | 10,00 mW | 13,41 mW |
| dont additionneur / multiplieur / diviseur | — | — | — | 3,50 / 4,89 / — mW | 3,42 / 4,91 / 2,59 mW |
| Statique du cœur | 77,75 mW | 78,00 mW | 77,99 mW | 78,15 mW | 78,30 mW |
| I/O | 89,89 mW | 90,45 mW | 90,91 mW | 90,65 mW | 92,04 mW |

**Surface.** Le diviseur est la plus petite des trois unités : 795 éléments logiques et
200 registres, sans multiplieur câblé. Il réutilise le même soustracteur pendant 26 cycles au lieu
d'en aligner un par bit de quotient : une version dépliée ou pipelinée en demanderait 26, avec
les registres entre les étages. On échange du débit (un calcul tous les 30 cycles) contre de la
surface.

**Timing.** La Fmax du système passe de 53,4 à 52,5 MHz, toujours fixée par le multiplieur : même
chemin, placé un peu autrement parce qu'il y a plus de logique. La marge reste positive
(0,945 ns à 50 MHz, coin le plus lent).

**Latence.** Une division prend 30 cycles, soit 600 ns : 1 cycle pour capturer, 1 pour normaliser,
26 itérations, 1 pour le décalage des dénormalisés et 1 pour l'arrondi et les cas spéciaux.
Pendant ce temps, `busy` vaut 1 et une nouvelle commande est ignorée ; le programme du processeur
attend `done`, comme pour les autres opérations.

**Puissance.** La dynamique du FPU passe de 10,00 à 13,41 mW, dont 2,59 mW pour le diviseur.
L'estimation est faite sans activité simulée (12,5 % de basculement par défaut, 25 °C, confiance
« Low ») : elle ne voit pas que le diviseur reste au repos hors des divisions. Chiffres
indicatifs, comparaison valable à réglages identiques.

## Vérification

- `fpu/fpu_model.py` : `rtl_div` (miroir du matériel) contre `exact_div` (référence en fractions
  exactes, drapeaux compris) sur 200 000 cas difficiles, plus 1,2 million avec d'autres graines :
  0 écart.
- `fpu/fp_div_iter_tb.sv` (`run_div.do`, ModelSim sur le PC le 14/12/2026 vers 10:40) :
  3 060 divisions (30 cas choisis dans les deux modes + 3 000 aléatoires), 26 584 impulsions
  parasites de `valid_in` pendant les calculs, toutes ignorées, latence mesurée 30 cycles,
  0 erreur, `DIVISION OK : identique au modele`. Avec 100 060 divisions (Icarus et Verilator) :
  0 erreur. 7 bugs injectés dans le diviseur, tous détectés.
- `fpu/fpu_top_tb.sv` (`run_fpu_top.do`) : 66 OK, 0 erreur (17 divisions, une addition juste après
  une division par zéro, `done` à la 30e lecture du statut, commandes ignorées pendant une
  division) ; 4 bugs injectés dans `fpu_top`, tous détectés.
- `system/sim/tb_systeme.sv` (`run.do`) : 200 opérations dont 50 divisions, 0 erreur, relance et
  reset compris, `SYSTEME OK`.
- Non-régression : `fp_addsub_pipe_tb` et `fp_mul_pipe_tb` toujours OK.
- `captures/modelsim_division.png` : une division vue de l'intérieur (`etat`, `cpt` qui descend
  de 25 à 0, reste et quotient).
- **Sur la carte, version de démo avec SignalTap** (`system/MyDE0_Nano.sof`, archivé dans
  `releases/systeme_fpu_v7_division_signaltap.sof`, 14/12/2026 vers 11:00, journaux dans
  `tests/logs/`) :
  - `1 / 3` = 0x3EAAAAAB (0,333333343), statut 0x03 (done, inexact), identique au modèle et à
    numpy ;
  - `1 / 0` = 0x7F800000 (+inf), statut 0x41 (done, division par zéro), identique au modèle et
    à numpy ;
  - les 200 vecteurs du testbench (dont 50 divisions) : 0 erreur ;
  - 10 000 opérations aléatoires (2 533 additions, 2 494 soustractions, 2 550 multiplications,
    2 423 divisions) à 4 MHz : 0 écart au modèle (résultat et drapeaux), 0 écart à numpy ;
    3 070 op/s, 326 µs par opération, 8 trames SPI par opération ;
  - balayage de 0,5 à 8 MHz, 1 000 opérations aléatoires par vitesse (les quatre opérations
    mélangées), 0 erreur : 915, 1 401, 2 439, 3 103 et 3 235 op/s.
- **Débit.** Le goulot reste le Pi (Python et SPI) : environ 320 µs par opération, contre 0,6 µs
  pour une division dans le FPU. Le chronomètre de `pi/fpu.py` inclut aussi le calcul de la
  valeur attendue par le modèle Python, plus lent pour une division : cela explique une partie de
  la petite baisse par rapport à la v6 (3 231 op/s à 4 MHz). L'écart plus grand à 8 MHz
  (3 792 op/s en v6) ne vient pas du FPU ; il faudrait remesurer pour savoir s'il se répète.

## Version de démo avec SignalTap

`system/MyDE0_Nano.sof` compilé le 14/12/2026 à 10:55, copié dans
`releases/systeme_fpu_v7_division_signaltap.sof` : 5 999 LE, 2 807 registres, 467 968 bits de
mémoire, 7 multiplieurs, setup +1,162 ns, hold +0,113 ns (pire coin). Résumés dans `signaltap/`.
C'est cette version qui a passé les tests sur carte ci-dessus. La version sans SignalTap
(`releases/systeme_fpu_v7_division.sof`, compilée à 10:51 à partir des mêmes sources) n'a pas été
testée sur la carte.

## Fichiers

- `rapports_quartus/` : système (`MyDE0_Nano.fit.summary`, `.sta.summary`, `.flow.rpt`,
  `.pow.summary`, `.pow.rpt`).
- `fpu_seul/` : FPU seul (`fpu_addsub.fit.summary`, `.sta.summary`, `.flow.rpt`, `.pow.summary`).
- `captures/` : `flow_summary.png`, `timing_multicorner.png`, `power_summary.png` (système),
  `fpu_seul_*.png` (FPU seul), `modelsim_division.png` (ModelSim).
- `signaltap/` : résumés Quartus de la version de démo avec SignalTap.
