# v0 : CPU seul (référence des KPI)

Système du Lab 5 **sans FPU** : processeur ARM pipeliné, boîte aux lettres SPI, LEDs,
programme PGCD (`asm/lab5_pgcd.s`). Quartus Prime 18.1 Lite, EP4CE22F17C6, horloge 50 MHz,
SignalTap désactivé. Compilé le 13/12/2026.

## Ressources (Fitter)

| Mesure | Valeur |
|---|---|
| Éléments logiques | 1 274 / 22 320 (6 %), dont 1 117 fonctions combinatoires |
| Registres | 787 |
| Bits mémoire | 9 216 (3 blocs M9K) : `dmem` 8 192 + boîte SPI 2 × 512 |
| Multiplieurs 9 bits | 0 |
| PLL | 0 |
| Broches | 154 / 154 |

La synthèse annonce 1 563 éléments logiques, mais c'est une estimation avant placement :
on retient le chiffre du Fitter.

## Timing (Timing Analyzer, période 20 ns)

| Coin | Setup slack | Hold slack |
|---|---|---|
| Slow 1200 mV 85 °C | +3,918 ns | +0,314 ns |
| Slow 1200 mV 0 °C | +4,555 ns | +0,311 ns |
| Fast 1200 mV 0 °C | +5,960 ns | +0,151 ns |

TNS = 0 partout. Attention : la marge ne se convertit pas directement en Fmax, car
certains chemins du processeur ne disposent que d'un demi-cycle (le banc de registres est
écrit sur le front descendant de l'horloge). La Fmax de cette compilation n'a pas été
relevée ; on peut la retrouver en recompilant le commit 50d0eba (compilation reproductible).
Les 4 entrées et 55 sorties ne sont pas contraintes : les signaux du Pi sont asynchrones à
l'horloge du FPGA, seuls les chemins internes sont contraints.

## Puissance (Power Analyzer)

| Ligne | Valeur |
|---|---|
| Totale | 179,32 mW |
| Statique du cœur | 77,75 mW |
| Dynamique du cœur | 11,68 mW |
| I/O | 89,89 mW, dont 59,12 mW de courant de repos des broches |
| Confiance | Low |

Par bloc (colonne « Total Thermal Power by Hierarchy » de `.pow.rpt`) : processeur `arm`
5,62 mW, boîte SPI 2,14 mW, `dmem` 0,93 mW, `imem` 0,04 mW.

Réglages, à garder identiques pour toutes les versions : taux de basculement par défaut
12,5 %, aucun taux issu de simulation, ambiante 25 °C, refroidissement préréglé « 23 mm heat
sink with 200 LFPM airflow » (hérité du projet du cours, alors que la DE0-Nano n'a pas de
radiateur), jonction calculée à 27 °C.

Confiance « Low » : Quartus ne connaît pas l'activité réelle des signaux et suppose 12,5 %
de basculements par cycle. Les valeurs absolues sont indicatives ; la comparaison entre
versions reste valable parce que les réglages sont identiques.

## Fichiers

- `rapports_quartus/` : `MyDE0_Nano.fit.summary`, `.sta.summary`, `.flow.rpt`,
  `.pow.summary`, `.pow.rpt` (détail par bloc).
- `captures/` : `flow_summary.png`, `timing_multicorner.png`, `power_summary.png`.

Refaire la mesure : ouvrir `system/MyDE0_Nano.qpf`, compiler, puis
Processing → Power Analyzer Tool → Start.
