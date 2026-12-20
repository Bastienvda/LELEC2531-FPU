# Division flottante : plan et notes de conception

Branche `division`, créée depuis `v-multiplication` (14/12/2026). L'énoncé de P3 demande
l'addition, la soustraction, la multiplication et, **en option**, la division. Ce document sert de
fil conducteur pour reprendre le travail, puis de base pour le rapport.

## 1. Objectif

Le code d'opération `11` de la config 0, réservé jusqu'ici (il renvoyait NaN + invalid), devient
**A / B**, en IEEE-754 simple précision, avec les mêmes options que les autres opérations :
dénormalisés IEEE ou flush-to-zero (config 1), arrondi au plus proche pair, les 4 drapeaux. La
division ajoute le 5ᵉ drapeau de la norme, **division par zéro**, dans le **bit 6 du statut**.

**Ce qui ne change pas** : les adresses et les bits existants de l'interface de `fpu_top`, le
protocole busy/done, le programme du processeur (il attend `done` et recopie tout le statut), le
protocole SPI. L'addition, la soustraction et la multiplication gardent leur latence (3 cycles).

## 2. Le principe, en intuition

    (-1)^sA · 1,mA · 2^eA  /  (-1)^sB · 1,mB · 2^eB  =  (-1)^(sA⊕sB) · (1,mA / 1,mB) · 2^(eA−eB)

1. **Signe** : un OU exclusif, comme pour la multiplication.
2. **Exposants** : on soustrait les exposants et on remet une fois le biais (127).
3. **Mantisses** : une division entière. Le FPGA n'a pas de diviseur câblé : on la fait **comme à
   la main, en binaire**, un bit du quotient par cycle. À chaque étape on compare le reste au
   diviseur : s'il est plus grand ou égal, le bit vaut 1 et on soustrait ; puis on décale le reste
   d'un rang. C'est l'algorithme « avec restauration » (restoring division).
4. **Normalisation avant de diviser** : un dénormalisé (mode IEEE) commence par des zéros ; on
   compte ses zéros de tête et on le décale pour que les deux mantisses commencent par un 1. Si la
   mantisse de A est plus petite que celle de B, on la double (et on retire 1 à l'exposant) : le
   quotient est alors toujours entre 1 et 2, son premier bit vaut toujours 1.
5. **Arrondi** : on calcule 26 bits de quotient (1 + 23 bits de mantisse + G + R) ; le **reste**
   final dit s'il reste quelque chose après : c'est le sticky S. Arrondi au plus proche pair, comme
   pour les autres opérations.
6. **Résultat trop petit** (mode IEEE) : on décale à droite pour fabriquer un dénormalisé, avec
   sticky, comme pour la multiplication.

## 3. Une unité itérative, pas pipelinée

Une division bit à bit ne se pipeline pas à bon compte : il faudrait 26 copies de la soustraction.
`fp_div_iter` réutilise **une seule** soustraction de 25 bits pendant 26 cycles. Le calcul dure
donc environ 30 cycles (0,6 µs) : c'est négligeable devant l'aller-retour SPI (≈ 270 µs), et le
programme du processeur attend déjà `done`. Pendant ce temps, `busy` reste à 1 et fpu_top ignore
les écritures de configuration, comme pour les autres opérations.

    a, b, ftz ─► [1 DÉCOMPOSITION] ─► [2 NORMALISATION] ─► [3 DIVISION ×26] ─► [4 DÉCALAGE] ─► [5 ARRONDI] ─► result
                 (au valid_in)        zéros de tête,       1 bit / cycle        dénormalisé     cas spéciaux,
                 cas spéciaux         exposant, décalage                        + sticky        sortie (valid_out)

Une machine d'états (`ATTENTE`, `NORMALISE`, `DIVISE`, `DECALE`, `ARRONDI`) enchaîne les étapes.
Chaque cycle fait peu de logique (la plus longue : zéros de tête puis calcul de l'exposant à
l'étape 2) : l'unité ne devrait pas devenir le chemin critique, qui est aujourd'hui l'étage 3 du
multiplieur (19,2 ns sur 20). Une synthèse indicative avec Yosys (portes génériques, sans
Quartus) donne un chemin logique plus court que celui de `fp_addsub_pipe` (56 portes contre 66).

**Étape 1** (au cycle du `valid_in`, depuis l'état `ATTENTE`) : signe, mantisses (`1,m` ou `0,m`
pour un dénormalisé, 0 en flush-to-zero), exposants effectifs (1 pour un dénormalisé), détection
de NaN, ∞, zéro, et `ftz` : tout est mémorisé (règle d'or : la configuration voyage avec le
calcul). Un `valid_in` qui arrive pendant un calcul est ignoré.

**Étape 2** (`NORMALISE`, 1 cycle) : `lzA`, `lzB` = zéros de tête des mantisses (0 à 23) ;
`MA = mA << lzA`, `MB = mB << lzB` (le 1 de tête en bit 23) ; `ge = (MA ≥ MB)` ;
reste initial `R = MA` si `ge`, sinon `2·MA` ; exposant du quotient
`E = eA − eB + lzB − lzA + 126 + ge`.

**Étape 3** (`DIVISE`, 26 cycles) : `bit = (R ≥ MB)` ; si oui `R = R − MB` ; `R = 2R` ;
`Q = 2Q + bit`. Le reste reste toujours sous `2·MB` : 25 bits suffisent.
Q a alors 26 bits : `Q[25] = 1`, `Q[24:2]` = les 23 bits de mantisse, `Q[1]` = G, `Q[0]` = R.
Pendant ces 26 cycles, on calcule aussi, depuis E mémorisé, si le résultat sera dénormalisé
(`E < 1`, mode IEEE) et de combien il faudra le décaler à droite (`1 − E`, saturé à 31 : au-delà
de 26, tout part dans le sticky). Sortir ce calcul de l'étape 2 raccourcit son chemin.

**Étape 4** (`DECALE`, 1 cycle) : décalage à droite de Q (seulement pour un dénormalisé), les bits
sortis vont dans le sticky, avec « reste ≠ 0 ».

**Étape 5** (`ARRONDI`, 1 cycle, `valid_out = 1`) : arrondi au plus proche pair, correction si
l'arrondi déborde, overflow, flush-to-zero, cas spéciaux ; fpu_top capture le résultat.

**Latence** : 30 cycles entre le `valid_in` et le front où fpu_top capture le résultat
(1 + 1 + 26 + 1 + 1).

## 4. Conventions (celles de l'addition et de la multiplication, plus la division par zéro)

| Cas | Résultat | Drapeaux {invalid, overflow, underflow, inexact} | Division par zéro (bit 6) |
|---|---|---|---|
| A ou B est NaN | NaN canonique `7FC00000` | `0000` | 0 |
| 0 / 0, ∞ / ∞ | NaN canonique | `1000` invalid | 0 |
| ∞ / nombre fini (même 0) | ±∞ (signe = sA ⊕ sB) | `0000` | 0 |
| nombre fini non nul / 0 | ±∞ | `0000` | **1** |
| 0 / nombre non nul, nombre fini / ∞ | ±0 | `0000` | 0 |
| Résultat trop grand | ±∞ | `0101` overflow + inexact | 0 |
| Flush-to-zero, résultat < plus petit normal | ±0 | `0011` underflow + inexact | 0 |
| IEEE, résultat dénormalisé | dénormalisé arrondi | underflow = (trop petit avant arrondi) ET inexact | 0 |
| Cas normal | arrondi au plus proche pair | inexact si le quotient n'est pas exact | 0 |

En flush-to-zero, un dénormalisé en entrée devient un zéro (de même signe), comme pour les
autres opérations : `1 / dénormalisé` donne donc ±∞ avec division par zéro.

**Le statut** (adresse 4 du FPU, case 1 de la boîte aux lettres) : `[0]` done, `[4:1]` drapeaux,
`[5]` busy (inchangés), **`[6]` division par zéro** (nouveau ; vaut 0 après une addition, une
soustraction ou une multiplication).

## 5. Fichiers

| Fichier | Changement |
|---|---|
| `fpu/fp_div_iter.sv` | **nouveau** : le diviseur itératif |
| `fpu/fpu_model.py` | + `rtl_div` (copie exacte de l'algorithme matériel), `exact_div` (calcul exact indépendant avec des fractions, drapeaux compris), `ref_div` (numpy), `operandes_div` |
| `fpu/gen_vecteurs_div.py`, `fpu/vecteurs_div.hex` | **nouveaux** : vecteurs du testbench de la division |
| `fpu/fp_div_iter_tb.sv`, `fpu/run_div.do` | **nouveaux** : testbench (un calcul à la fois, `valid_in` parasites pendant le calcul) et script ModelSim |
| `fpu/fpu_top.sv` | 3ᵉ unité ; op 11 = A / B ; `done` vient du diviseur pour une division ; statut bit 6 |
| `fpu/fpu_top_tb.sv` | le test « division → NaN » devient de vraies divisions ; + tests d'interface pendant une division ; drapeaux comparés sur 5 bits |
| `fpu/run_fpu_top.do`, `fpu/fpu_addsub.qsf` | + `fp_div_iter.sv` |
| `system/MyDE0_Nano.qsf`, `system/sim/run.do` | + `../fpu/fp_div_iter.sv` |
| `system/sim/gen_vecteurs.py`, `vecteurs.hex` | les vecteurs du système contiennent des divisions ; statut avec le bit 6 |
| `pi/fpu.py` | `/` = division, vérifiée bit à bit ; les tests aléatoires mélangent +, −, ×, / ; bit 6 affiché |
| `asm/fpu_service.s` | commentaire seulement (le programme ne change pas) |
| `README.md` | interface (op 11 = A / B, statut bit 6), structure, versions |

## 6. Vérification

Étapes :

1. **Modèle** : `rtl_div` comparé à `exact_div` (calcul exact indépendant, résultat ET drapeaux)
   et à numpy sur des centaines de milliers de cas difficiles.
2. **Cœur** : `fp_div_iter_tb` envoie les vecteurs un par un, avec des `valid_in` et des entrées
   quelconques pendant chaque calcul (ils doivent être ignorés), compare chaque sortie et mesure la
   latence ; bugs injectés exprès pour vérifier que le test les attrape.
3. **fpu_top** : `fpu_top_tb` (tests existants + divisions + interface pendant une division).
4. **Système** : `tb_systeme` avec les nouveaux vecteurs (les quatre opérations).
5. **Carte** : `pi/fpu.py`, comme pour v4, v5 et v6.

Résultats obtenus pendant la préparation : voir la section 8.

## 7. Étapes de validation (sur le PC et la carte)

1. Lire les sections 2 à 4 et le code de `fp_div_iter.sv`.
2. ModelSim : `run_div.do`, `run_fpu_top.do`, puis `system/sim/run.do`.
3. Quartus : FPU seul puis système sans SignalTap (KPI : surface, Fmax, puissance) ; puis
   système avec SignalTap pour la démo.
4. Carte : `pi/fpu.py 1 / 3`, `--vecteurs`, `--test 10000`, `--balayage`.
5. Git : commit sur `division`, fusion dans `main`, tag `v-division`.

## 8. Résultats de la préparation

Obtenus pendant la préparation (nuit du 13 au 14/12/2026, simulateurs Verilator et Icarus, ce
dernier à 4 valeurs comme ModelSim) :

| Test | Résultat |
|---|---|
| Modèle : `rtl_div` contre `exact_div`, 200 000 cas difficiles (+ 1,2 million avec d'autres graines, dont 20 % d'opérandes quelconques) | 0 écart (résultat et drapeaux) |
| Modèle : `rtl_div` contre numpy | 0 écart |
| Cœur : `fp_div_iter_tb`, les 3 060 divisions de `vecteurs_div.hex`, avec environ 26 600 `valid_in` parasites pendant les calculs | 0 erreur, latence 30 cycles |
| Cœur : le même testbench avec 100 060 divisions (`python gen_vecteurs_div.py 100000`) | 0 erreur |
| 7 bugs injectés dans `fp_div_iter` (sticky sans le reste, 25 itérations au lieu de 26, biais faux, `ftz` lu en direct, ∞ / 0 qui lève la division par zéro, décalage non saturé, `valid_in` accepté pendant un calcul) | tous détectés |
| 4 bugs injectés dans `fpu_top` (diviseur lancé à chaque start, résultat des pipelines pris pour une division, `busy` sans le diviseur, bit 6 jamais remis à zéro) | tous détectés |
| `fpu_top_tb` : les 46 tests d'avant (celui « division → NaN » est retiré) + 17 divisions + 1 addition juste après une division par zéro + 2 tests d'interface (30 cycles avec `busy = 1` ; commandes ignorées pendant une division) | 66 OK |
| `tb_systeme` : 200 opérations dont 50 divisions, relance et reset compris | 0 erreur |
| Non-régression : `fp_addsub_pipe_tb`, `fp_mul_pipe_tb` | OK |
| `pi/fpu.py` contre une fausse carte (le modèle derrière un faux `spidev`) : `1 / 3`, `1 / 0`, `--test 5000` (dont 1 225 divisions), `--vecteurs`, `--balayage` | 0 écart |

Estimation avant Quartus : quelques centaines d'éléments logiques et environ 200 registres, aucun
multiplieur câblé.

## 9. Résultats sur le PC et sur la carte (14/12/2026)

| Mesure | Résultat |
|---|---|
| ModelSim : `run_div.do`, `run_fpu_top.do`, `system/sim/run.do` | 3 060 divisions 0 erreur (latence 30), 66 OK, 200 opérations 0 erreur |
| Quartus, FPU seul | 2 965 LE dont diviseur 795, 606 registres dont 200 pour le diviseur, 7 multiplieurs, Fmax 52,9 MHz (chemin critique dans le multiplieur) |
| Quartus, système | 4 634 LE (21 %), FPU 2 941, Fmax 52,5 MHz, 200,5 mW dont FPU 13,4 mW (diviseur 2,6 mW) |
| Carte : `1 / 3`, `1 / 0` | 0x3EAAAAAB inexact ; +inf avec division par zéro (statut 0x41) ; identiques au modèle et à numpy |
| Carte : `--vecteurs`, `--test 10000` (dont 2 423 divisions), `--balayage` | 0 erreur, 0 écart au modèle et à numpy |

Tableaux complets et commentaires : `resultats/v7_division/README.md`.
