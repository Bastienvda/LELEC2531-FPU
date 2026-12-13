# v4 intégré : FPU v4 dans le système du Lab 5 (accélérateur initial)

Système du Lab 5 avec le FPU v4 (calcul en 2 cycles, contrainte multicycle), programme
`asm/fpu_service.s` (protocole SPI avec ticket). Quartus Prime 18.1 Lite, EP4CE22F17C6,
horloge 50 MHz, SignalTap désactivé. Compilé le 13/12/2026 (sources du commit c9de40a).

## Ressources (Fitter)

| Mesure | CPU seul (v0) | v4 intégré | dont FPU (`fpu_top`) |
|---|---|---|---|
| Éléments logiques | 1 274 (6 %) | 2 736 (12 %) | 1 060, dont 869 pour le cœur `fp_addsub` |
| Registres | 787 | 1 200 | 151 |
| Bits mémoire | 9 216 | 9 216 | 0 |
| Multiplieurs 9 bits | 0 | 0 | 0 |

L'écart total (+1 462 éléments logiques) ne vient pas que du FPU. Le programme est figé dans
`imem`, que Quartus transforme en logique : il propage ses constantes dans le processeur et
supprime ce que le programme n'utilise jamais. Le PGCD de v0 n'utilisait que R0 à R3 ;
`fpu_service` utilise R0 à R10, et Quartus garde alors tout le banc de registres
(480 registres). Avec le programme PGCD (compilation de l'étape 2), le processeur occupait
995 éléments logiques ; avec `fpu_service`, il en occupe 1 350, sans que le FPU y soit pour
rien. **Le coût propre de l'accélérateur se lit donc dans la ligne `fpu_top` de la
hiérarchie** (Fitter Resource Utilization by Entity, dans `.fit.rpt`).

## Timing (Timing Analyzer, période 20 ns)

| Coin | Setup slack | Hold slack |
|---|---|---|
| Slow 1200 mV 85 °C | +3,019 ns | +0,268 ns |
| Slow 1200 mV 0 °C | +3,774 ns | +0,262 ns |
| Fast 1200 mV 0 °C | +5,327 ns | +0,122 ns |

TNS = 0 partout. Fmax = 57,02 MHz (coin lent 85 °C), limitée par le FPU : ses 2 cycles doivent
contenir environ 35 ns de calcul, soit 17,5 ns par cycle. Le calcul du FPU dépasse 20 ns et
la TNS est nulle : la contrainte multicycle (40 ns) est donc bien appliquée.

Le chemin le plus critique (+3,019 ns) est dans le processeur : le banc de registres, écrit
sur le front descendant, n'a qu'un demi-cycle (10 ns). Il est plus lent qu'avec le PGCD
(+4,175 ns) parce que tout le banc de registres est maintenant conservé.

## Puissance (Power Analyzer, mêmes réglages que v0)

| Ligne | CPU seul (v0) | v4 intégré |
|---|---|---|
| Totale | 179,32 mW | 192,60 mW |
| Dynamique du cœur | 11,68 mW | 24,14 mW |
| Statique du cœur | 77,75 mW | 78,00 mW |
| I/O | 89,89 mW | 90,45 mW |
| Confiance | Low | Low |

Par bloc (colonne « Total Thermal Power by Hierarchy » de `.pow.rpt`) : FPU 9,22 mW (dont
6,24 mW pour le cœur `fp_addsub`), processeur `arm` 7,40 mW, boîte SPI 2,18 mW, `dmem`
0,88 mW, `imem` 0,06 mW.

Le chiffre du FPU est une borne haute : Quartus suppose 12,5 % de basculements à chaque
cycle, donc un FPU qui calcule en permanence. En réalité, le FPU calcule 2 cycles par
opération, et une opération arrive au mieux toutes les ~170 µs (temps d'une opération SPI à
2 MHz) : entre deux, ses opérandes ne changent pas et sa logique ne bascule pas. L'estimation
dépend aussi du netlist : le même FPU était estimé à 11,0 mW avec le programme PGCD.

## Fichiers

- `rapports_quartus/` : `MyDE0_Nano.fit.summary`, `.sta.summary`, `.flow.rpt`,
  `.pow.summary`, `.pow.rpt` (détail par bloc).
- `captures/` : `flow_summary.png`, `timing_multicorner.png`, `power_summary.png`,
  `signaltap_trame_spi.png`.

## Preuve du transfert SPI sur la carte (SignalTap)

`captures/signaltap_trame_spi.png` : compilation de démo (SignalTap activé,
`releases/systeme_fpu_v4_signaltap.sof`), déclenchement sur le front descendant de
`SPI_CS`, commande `python3 pi/fpu.py 1.5 + 2.25 --vitesse 500000` (13/12/2026 18:40).
On y voit la première trame du script, la lecture de synchronisation `[0x02, 0, 0, 0, 0]` :
MOSI ne porte qu'un 1 (octet 0 = `0x02`, lecture de la case 2), `SPI_cnt` compte de 0 à 40,
`SPI_reg_load` charge la réponse au 8ᵉ bit, et MISO renvoie `0x00000001` (seul le dernier
bit vaut 1) : le dernier ticket traité était 1, le script a donc utilisé le ticket 2.
Une trame dure environ 4 600 échantillons à 50 MHz, soit 92 µs (40 bits à 500 kHz).

Test sur carte (`pi/fpu.py`, journaux dans `tests/logs/`) : 200 vecteurs et 10 000 opérations
aléatoires sans aucun écart au modèle (résultat et drapeaux) ni à numpy ; aucune erreur de
0,5 à 8 MHz. Débit de bout en bout : 824 op/s à 0,5 MHz, 3 165 op/s à 4 MHz, 3 490 op/s à
8 MHz (287 µs par opération, dont environ 40 µs de bits SPI ; le reste est le logiciel du Pi).
