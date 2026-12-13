# v5 pipeline : FPU pipeliné en 3 étages (accélérateur optimisé)

Cœur `fp_addsub_pipe` en 3 étages (décomposition + alignement | addition + zéros de tête |
normalisation, arrondi, cas spéciaux, sortie), branché dans `fpu_top` avec la même interface,
sans contrainte multicycle. Programme `asm/fpu_service.s`. Quartus Prime 18.1 Lite,
EP4CE22F17C6, horloge 50 MHz, SignalTap désactivé. Compilé le 13/12/2026 (sources du commit
5b95818, branche `pipeline`).

## FPU seul (projet `fpu/`, top `fpu_top`)

| | v4 multicycle | v5 pipeliné |
|---|---|---|
| Éléments logiques | 1 095 | 1 070 |
| Registres | 151 | 270 (+120 pour R1 et R2, −1 : le compteur devient `start_q`) |
| Contrainte de timing | multicycle : 2 périodes (40 ns) | aucune : 1 période (20 ns) par étage |
| Chemin le plus long | 33,8 ns (tout le calcul) | 15,6 ns (étage 3) |
| Marge de setup (85 °C) | +6,095 ns sur 40 ns | +4,309 ns sur 20 ns |
| Fmax (85 °C) | 58,99 MHz | 63,73 MHz |
| Latence d'un calcul | 2 cycles | 3 cycles |
| Débit maximal | 1 calcul / 2 cycles, soit 29,5 M/s à Fmax | 1 calcul / cycle, soit 63,7 M/s à Fmax (× 2,2) |

Les 100 chemins les plus critiques du FPU seul sont tous dans l'étage 3 (normalisation, arrondi,
choix de la sortie). Le 100ᵉ a encore 5,4 ns de marge : les étages 1 et 2 en ont donc plus.
L'étage 3 est le plus lent ; pour aller plus vite, c'est lui qu'il faudrait recouper (par exemple
un 4ᵉ étage entre la normalisation et l'arrondi).

## Système complet (KPI)

| | CPU seul (v0) | v4 intégré | v5 pipeliné |
|---|---|---|---|
| Éléments logiques | 1 274 | 2 736 | 2 724 |
| dont FPU (`fpu_top`) | — | 1 060 | 1 041 |
| Registres | 787 | 1 200 | 1 319 |
| dont FPU | — | 151 | 270 |
| Bits mémoire | 9 216 | 9 216 | 9 216 |
| Multiplieurs 9 bits | 0 | 0 | 0 |
| Marge de setup (85 °C) | +3,918 ns | +3,019 ns | +3,151 ns |
| Marge de hold (pire coin) | +0,151 ns | +0,122 ns | +0,161 ns |
| Fmax (85 °C) | non relevée | 57,02 MHz (limitée par le FPU) | 67,53 MHz |
| Puissance totale | 179,32 mW | 192,60 mW | 188,50 mW |
| Dynamique du cœur | 11,68 mW | 24,14 mW | 19,60 mW |
| dont FPU (`fpu_top`) | — | 9,22 mW | 4,54 mW |
| Statique du cœur | 77,75 mW | 78,00 mW | 77,99 mW |
| I/O | 89,89 mW | 90,45 mW | 90,91 mW |

Rappel : en v0, le programme PGCD n'utilise que R0 à R3 et Quartus élague le reste du processeur ;
l'écart v0 → v4/v5 ne mesure donc pas que le FPU (voir `../v4_integre/README.md`). Le coût propre
de l'accélérateur se lit dans les lignes « dont FPU ».

**Surface.** Le pipeline ajoute 119 registres au FPU sans augmenter le nombre d'éléments logiques
(1 060 → 1 041). Dans un Cyclone IV, chaque élément logique contient une table (LUT) ET une
bascule : les registres de R1 et R2 se logent dans des éléments déjà occupés par la logique de
calcul, et le compte à rebours de la version multicycle disparaît.

**Timing.** Plus de contrainte multicycle : chaque étage tient dans une période. Le pire chemin du
système est maintenant dans le processeur (banc de registres, écrit sur le front descendant, donc
un demi-cycle de 10 ns). La Fmax du système passe de 57,0 à 67,5 MHz : la limite que le FPU
imposait a reculé. (Le chemin exact qui fixe 67,5 MHz ne figure pas parmi les 100 chemins listés.)

**Puissance.** Le FPU passe de 9,22 à 4,54 mW (−51 %) malgré ses 119 registres de plus. Dans
l'estimation de Quartus (sans activité simulée), l'activité se propage et s'amplifie le long de la
logique combinatoire : les transitions parasites (glitches) d'un chemin de 34 ns sont coupées par
R1 et R2. C'est un effet réel et connu du pipeline, mais la confiance reste « Low » : chiffres
indicatifs, comparaison valable parce que les réglages sont identiques (12,5 %, 25 °C).

**Ce que le pipeline ne change pas.** Le débit de bout en bout sur la carte (environ 3 500
opérations/s à 8 MHz) est limité par le Pi (Python et SPI) : une opération y dure environ 287 µs,
dont 60 ns de calcul au lieu de 40. Les gains du pipeline se mesurent au niveau du FPU : Fmax,
débit d'un calcul par cycle, et ils serviraient si le FPU était alimenté en continu.

## Vérification

- **Sur la carte** (13/12/2026 20:26, `releases/systeme_fpu_v5_pipeline.sof`, journaux dans
  `tests/logs/`) : 200 vecteurs et 10 000 opérations aléatoires sans aucun écart au modèle
  (résultat et drapeaux) ni à numpy ; aucune erreur de 0,5 à 8 MHz. Débit : 912 op/s à 0,5 MHz,
  3 105 op/s à 4 MHz, 3 176 op/s à 8 MHz, soit le même qu'avec la v4 (824, 3 165 et 3 490 op/s)
  aux variations près du logiciel du Pi : la preuve que le goulot est le Pi, pas le FPU.
- **Version de démo avec SignalTap** (`releases/systeme_fpu_v5_pipeline_signaltap.sof` :
  4 072 LE, 467 968 bits de mémoire dont 458 752 pour SignalTap, setup +3,857 ns, hold
  +0,120 ns), testée sur la carte le 13/12/2026 à 20:36 : mêmes résultats, 0 erreur ; débit de
  945 à 3 733 op/s de 0,5 à 8 MHz (d'un essai à l'autre, le débit varie d'environ 10 %).
- `fpu/fp_addsub_pipe_tb.sv` (`run_pipe.do`) : environ 85 000 calculs, un par cycle, identiques
  bit à bit (drapeaux compris) au cœur combinatoire ; 3 bugs de pipeline injectés, tous détectés.
- `fpu/fpu_top_tb.sv` (`run_fpu_top.do`) : 36 OK, 0 erreur.
- `system/sim/tb_systeme.sv` (`run.do`) : 200 opérations, 0 erreur, relance et reset compris.
- `captures/pipeline_3_calculs.png` : trois calculs en route en même temps (A et B = calcul n,
  R1 = calcul n−1, R2 = calcul n−2, résultat = celui de n−2, égal à l'attendu).

## Fichiers

- `rapports_quartus/` : système (`MyDE0_Nano.fit.summary`, `.sta.summary`, `.flow.rpt`,
  `.pow.summary`, `.pow.rpt`).
- `fpu_seul/` : FPU seul (`fpu_addsub.fit.summary`, `.sta.summary`, `.flow.rpt`, `.pow.summary`).
- `captures/` : `flow_summary.png`, `timing_multicorner.png`, `power_summary.png` (système),
  `fpu_seul_*.png` (FPU seul), `pipeline_3_calculs.png` (ModelSim).
