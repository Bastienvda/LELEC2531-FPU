# Multiplication flottante : plan et notes de conception

Branche `multiplication`, créée depuis `v-pipeline` (13/12/2026). L'énoncé de P3 demande
l'addition, la soustraction et la **multiplication** (la division est optionnelle). Ce document
sert de fil conducteur pour reprendre le travail, puis de base pour le rapport.

## 1. Objectif

Le code d'opération `10` de la config 0, réservé jusqu'ici (il renvoyait NaN + invalid), devient
**A × B**, en IEEE-754 simple précision, avec les mêmes options que l'addition : dénormalisés
IEEE ou flush-to-zero (config 1), arrondi au plus proche pair, les 4 drapeaux.

**Ce qui ne change pas** : l'interface de `fpu_top` (adresses, bits, protocole busy/done), le
programme du processeur, le protocole SPI et le Pi. Le code `11` (division) renvoie toujours
NaN + invalid.

## 2. Le principe, en intuition

Une multiplication flottante est plus simple qu'une addition : pas d'alignement.

    (-1)^sA · 1,mA · 2^eA  ×  (-1)^sB · 1,mB · 2^eB  =  (-1)^(sA⊕sB) · (1,mA × 1,mB) · 2^(eA+eB)

1. **Signe** : un OU exclusif.
2. **Mantisses** : un produit entier 24 × 24 bits = 48 bits. Le FPGA a des **multiplieurs câblés**
   (132 blocs de 9 × 9 bits) : Quartus les utilise automatiquement pour l'opérateur `*`.
3. **Exposants** : on additionne les exposants et on retire une fois le biais (127).
4. **Normalisation** : avec deux nombres normaux, le produit est entre 1 et 4 : au plus 1 bit à
   corriger. Mais avec des dénormalisés (mode IEEE), le produit peut commencer par beaucoup de
   zéros : on compte les zéros de tête, comme pour l'addition.
5. **Arrondi** : comme pour l'addition, avec G, R, S (S = OU de tous les bits perdus).
6. **Résultat trop petit** (mode IEEE) : on décale à droite pour fabriquer un dénormalisé.

## 3. Découpage en 3 étages (même latence que l'addition : 3 cycles)

    a, b, ftz ─► [ ÉTAGE 1 ] ─► R1 ─► [ ÉTAGE 2 ] ─► R2 ─► [ ÉTAGE 3 ] ─► out_reg (fpu_top)
                 décomposition       zéros de tête        décalage, arrondi,
                 + produit 24×24     + exposant           cas spéciaux, sortie
                 + somme des         + choix du décalage
                   exposants

Même découpage que `fp_addsub_pipe` : l'étage 2 compte les zéros de tête, l'étage 3 décale et
arrondit. Les deux unités ont la même latence, donc `fpu_top` les fait travailler **en parallèle**
et choisit le résultat à la sortie selon l'opération.

**Étage 1** : signe, mantisses (`1,m` ou `0,m` pour un dénormalisé, 0 en flush-to-zero),
exposants effectifs (1 pour un dénormalisé), détection de NaN, ∞, zéro ;
produit `P = mA × mB` (48 bits) ; `e_sum = eA + eB − 126`.

**R1** : P (48), e_sum (10, signé), signe, 6 drapeaux de cas spéciaux, ftz, valid.

**Étage 2** : `lz` = zéros de tête de P (0 à 47). L'exposant du résultat normalisé vaut
`E = e_sum − lz` (le « 1, » du produit normalisé est en bit 47). Puis on choisit le décalage :
- résultat normal (ou mode flush-to-zero) : décaler à gauche de `lz` ;
- résultat trop petit (`E < 1`, mode IEEE) : on aligne sur l'exposant minimal 1. Si
  `e_sum − 1 ≥ 0`, décaler à gauche de `e_sum − 1` seulement ; sinon décaler **à droite** de
  `1 − e_sum` (les bits qui sortent vont dans le sticky).

**R2** : P (48), décalage à gauche (6), décalage à droite (6, saturé), E (10), dénormalisé,
signe, cas spéciaux, ftz, valid.

**Étage 3** : décalage, puis arrondi au plus proche pair sur les bits 47..24 avec G = bit 23,
R = bit 22, S = OU des bits 21..0 et des bits sortis à droite ; correction si l'arrondi déborde ;
cas spéciaux et choix de la sortie.

## 4. Conventions (les mêmes que pour l'addition)

| Cas | Résultat | Drapeaux {invalid, overflow, underflow, inexact} |
|---|---|---|
| A ou B est NaN | NaN canonique `7FC00000` | `0000` |
| ∞ × 0 (ou 0 × ∞) | NaN canonique | `1000` invalid |
| ∞ × nombre non nul | ±∞ (signe = sA ⊕ sB) | `0000` |
| 0 × nombre fini | ±0 (signe = sA ⊕ sB) | `0000` |
| Résultat trop grand | ±∞ | `0101` overflow + inexact |
| Flush-to-zero, résultat < plus petit normal | ±0 | `0011` underflow + inexact |
| IEEE, résultat dénormalisé | dénormalisé arrondi | underflow = (trop petit avant arrondi) ET inexact |
| Cas normal | arrondi au plus proche pair | inexact si des bits non nuls ont été perdus |

En flush-to-zero, un dénormalisé en entrée devient un zéro (de même signe), sans drapeau,
exactement comme pour l'addition.

## 5. Fichiers

| Fichier | Changement |
|---|---|
| `fpu/fp_mul_pipe.sv` | **nouveau** : le cœur pipeliné de multiplication |
| `fpu/fpu_model.py` | + `rtl_mul` (copie exacte de l'algorithme matériel), `ref_mul` (numpy), `exact_mul` (calcul exact indépendant, avec drapeaux) |
| `fpu/gen_vecteurs_mul.py`, `fpu/vecteurs_mul.hex` | **nouveaux** : vecteurs du testbench de la multiplication |
| `fpu/fp_mul_pipe_tb.sv`, `fpu/run_mul.do` | **nouveaux** : testbench (un calcul par cycle) et script ModelSim |
| `fpu/fpu_top.sv` | les deux unités en parallèle, choix du résultat selon l'opération |
| `fpu/fpu_top_tb.sv` | le test « opération 10 → NaN » devient une vraie multiplication ; + tests de multiplication et un test « division → NaN » |
| `fpu/run_fpu_top.do`, `fpu/fpu_addsub.qsf` | + `fp_mul_pipe.sv` |
| `system/MyDE0_Nano.qsf`, `system/sim/run.do` | + `../fpu/fp_mul_pipe.sv` |
| `system/sim/gen_vecteurs.py`, `vecteurs.hex` | les vecteurs du système contiennent des multiplications |
| `pi/fpu.py` | `*` = multiplication, vérifiée bit à bit ; les tests aléatoires mélangent +, −, × |
| `asm/fpu_service.s` | commentaire seulement (le programme ne change pas) |
| `README.md` | interface (op 10 = A × B), structure |

## 6. Vérification

Résultats obtenus pendant la préparation (13/12/2026, simulateurs Verilator et Icarus, ce
dernier à 4 valeurs comme ModelSim) :

| Test | Résultat |
|---|---|
| Modèle : `rtl_mul` contre `exact_mul`, 200 000 cas difficiles | 0 écart (résultat et drapeaux) |
| Modèle : `rtl_mul` contre numpy | 1 écart, en flush-to-zero (voir ci-dessous) |
| Cœur : `fp_mul_pipe_tb`, 30 036 calculs (un par cycle, puis avec des trous) | 0 erreur |
| 4 bugs injectés (sticky oublié, `ftz` lu en direct, biais faux, décalage non saturé) | tous détectés |
| `fpu_top_tb` : 36 tests d'origine + 11 de multiplication + division → NaN | 47 OK |
| `tb_systeme` : 200 opérations dont 65 multiplications | 0 erreur |

**L'écart avec numpy** : `0x00FFFFFF × −0,5` en flush-to-zero. Le produit exact vaut
(1 − 2⁻²⁴) × 2⁻¹²⁶, juste sous le plus petit normal. Notre FPU arrondit sur 24 bits avec un
exposant non borné (résultat exactement représentable avec l'exposant −127), voit un exposant
≤ 0 et rend 0 avec underflow, comme l'addition. numpy arrondit d'abord au format dénormalisé :
c'est une égalité, qui va vers le pair, donc vers le plus petit normal, que le vidage garde.
Le flush-to-zero ne fait pas partie de la norme IEEE : les deux conventions existent ; la
nôtre est la même pour l'addition et la multiplication.

Étapes :

1. **Modèle** : `rtl_mul` comparé à `exact_mul` (calcul exact indépendant, résultat ET drapeaux)
   et à numpy (mode IEEE) sur des centaines de milliers de cas.
2. **Cœur** : `fp_mul_pipe_tb` envoie un calcul par cycle et compare chaque sortie aux vecteurs
   du modèle ; bugs injectés exprès pour vérifier que le test les attrape.
3. **fpu_top** : `fpu_top_tb` (tests existants + nouveaux).
4. **Système** : `tb_systeme` avec les nouveaux vecteurs (addition, soustraction, multiplication).
5. **Carte** : `pi/fpu.py`, comme pour v4 et v5.

## 7. Étapes de validation (sur le PC et la carte)

1. Lire les sections 2 à 4 et le code de `fp_mul_pipe.sv` (même structure que `fp_addsub_pipe`).
2. ModelSim : `run_mul.do`, `run_fpu_top.do`, puis `system/sim/run.do`.
3. Quartus : FPU seul puis système sans SignalTap (KPI : multiplieurs câblés, surface, Fmax,
   puissance) ; puis système avec SignalTap pour la démo.
4. Carte : `pi/fpu.py 1.5 "*" 2.25`, `--vecteurs`, `--test 10000`, `--balayage`.
5. Git : commit sur `multiplication`, fusion dans `main`, tag `v-multiplication`.
