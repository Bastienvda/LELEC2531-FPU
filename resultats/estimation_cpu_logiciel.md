# Estimation : une opération flottante en logiciel sur le CPU seul

Le KPI demandé compare une implémentation « CPU seul » (le processeur du Lab 5, sans
accélérateur) à l'accélérateur. Pour la surface et la puissance, c'est la mesure `v0_cpu_seul`.
Pour le **temps de calcul**, il faudrait un programme d'addition flottante en logiciel. Nous ne
l'avons pas écrit : ce document en **estime** le coût, en expliquant pourquoi il est si élevé.
C'est une estimation, à ±50 % près, pas une mesure.

## Pourquoi c'est si cher sur ce processeur

Le processeur du Lab 5 ne connaît que 7 instructions : ADD, SUB, AND, ORR (valeurs immédiates de
0 à 255, sans rotation), LDR, STR (adresse = registre + constante) et B (avec conditions).

| Ce qui manque | Conséquence pour un calcul flottant |
|---|---|
| Aucun décalage (LSL, LSR) | Extraire l'exposant (bits 30..23), aligner les mantisses, normaliser, replacer l'exposant : chaque décalage devient une boucle |
| Pas de CMP, pas de MOV | Comparaison = SUBS dans un registre brouillon ; copie = ADD #0 |
| Immédiats limités à 255 | Les masques (`0x7F800000`, `0x007FFFFF`…) doivent être préparés en registre ou en mémoire |
| Pas de multiplication | Une multiplication 24 × 24 bits = boucle de 24 additions et décalages |
| Pas d'adressage indexé par registre | Une table de masques demande de calculer l'adresse à chaque accès |

Un décalage à gauche d'un cran, c'est `ADD R, R, R` (une instruction). Un décalage à **droite**
est bien pire : il faut reconstruire le nombre bit par bit (tester chaque bit avec AND, puis
ajouter la puissance de 2 correspondante).

## Estimation pour une addition flottante (cas courant)

| Étape | Instructions (environ) |
|---|---|
| Préparer les masques (une fois par appel, constantes en registres) | 5 |
| Décomposer A et B : signe, exposant (8 bits extraits un par un : AND puis ADD conditionnel), mantisse | 40 à 50 |
| Cas spéciaux (zéro, ∞, NaN, dénormalisés) | 15 à 25 |
| Comparer \|A\| et \|B\| et échanger | 10 |
| Aligner la petite mantisse : décalage à droite de d crans (0 à 26), avec G, R, S et sticky | 60 à 200 |
| Addition ou soustraction | 3 |
| Normaliser : boucle « doubler et décrémenter l'exposant » (1 à 26 tours) ou décalage d'un cran à droite | 10 à 150 |
| Arrondi au plus proche pair (G, R, S) et correction | 10 à 15 |
| Replacer l'exposant (8 bits) et assembler le résultat | 20 à 25 |
| **Total** | **≈ 200 à 500 instructions** |

Dans le pipeline du processeur, chaque branchement pris coûte 2 cycles de plus (les 2
instructions déjà chargées sont annulées) et chaque lecture suivie de son utilisation 1 cycle de
plus. Les boucles en contiennent beaucoup : **≈ 300 à 700 cycles par addition, soit 6 à 14 µs à
50 MHz**. Une multiplication en logiciel serait du même ordre ou pire (boucle de 24 additions et
décalages pour les mantisses).

## Comparaison avec l'accélérateur

| | CPU seul (logiciel, estimé) | Avec le FPU (mesuré / compté) |
|---|---|---|
| Cycles du processeur par opération | ≈ 300 à 700 | ≈ 30 à 35 (programme `fpu_service` : 4 LDR, 5 STR vers le FPU, attente de `done`, 1 LDR, 4 STR) |
| Temps de calcul | — | 2 cycles (v4) ou 3 cycles (v5, pipeliné) |
| Débit du calcul seul à 50 MHz | ≈ 0,1 M opérations/s | 25 M/s (v4) ; 50 M/s (v5 : un calcul par cycle) |
| Gain par opération, vu du processeur | 1 | **≈ 10 à 20 fois plus rapide** |
| Énergie par opération (dynamique du cœur × temps, estimations Quartus « Low ») | ≈ 11,7 mW × 10 µs ≈ 120 nJ | ≈ 19,6 mW × 0,6 µs ≈ 12 nJ, **≈ 10 fois moins** |

Le gain en énergie vient surtout du temps : le circuit consomme un peu plus de puissance, mais
pendant 10 à 20 fois moins longtemps. Si l'on compte aussi la puissance statique (78 mW, la même
dans les deux cas), l'écart grandit encore, puisqu'elle est payée pendant toute la durée du calcul.

## La nuance importante : notre démonstration est limitée par le Pi

Sur la carte, une opération demandée par le Pi dure environ 290 µs de bout en bout (8 trames SPI
et le logiciel du Pi). Un calcul logiciel de 10 µs sur le processeur n'y ajouterait que 3 % : vue
depuis le Pi, la différence serait presque invisible. L'accélérateur montre tout son intérêt quand
le calcul est **local au FPGA** : un programme du processeur qui enchaîne beaucoup d'opérations
flottantes (filtre, calcul matriciel…) gagne alors un facteur 10 à 20, et un flux continu de
calculs vers le FPU pipeliné en gagnerait bien plus.

## Pourquoi nous ne donnons qu'une estimation

Écrire et vérifier une addition flottante IEEE-754 complète (dénormalisés, arrondi au plus proche
pair, cas spéciaux) en assembleur, sans aucune instruction de décalage, est un projet en soi.
Le compte ci-dessus suit les étapes de notre algorithme matériel (`fp_addsub.sv`) et donne l'ordre
de grandeur ; la fourchette reflète le nombre très variable de tours de boucle selon les
opérandes (écart d'exposants, annulations lors des soustractions).
