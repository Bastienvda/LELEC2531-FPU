# LELEC2531 – Projet P3 : Floating-Point Unit (FPU)

Groupe 6 : Bastien Van den Abbeele, Simon Danon.

Unité de calcul flottant IEEE-754 simple précision (addition / soustraction, dénormalisés,
option flush-to-zero, drapeaux) sur DE0-Nano (Cyclone IV E EP4CE22F17C6), intégrée au
processeur ARM pipeliné du Lab 5 et pilotée par un Raspberry Pi via SPI.

## Structure

| Dossier | Contenu |
|---|---|
| `fpu/` | FPU seul : `fp_addsub.sv` (cœur), `fpu_top.sv` (registres + contrôle), testbenches, projet Quartus de test, modèle Python de référence |
| `system/` | Projet Quartus du Lab 5 (processeur pipeliné + SPI + LEDs), dans lequel le FPU est intégré |
| `asm/` | Programmes assembleur (`.s`) et `.hex` générés par `mini_asm.py` (sous-ensemble du processeur du Lab 5 : ADD, SUB, AND, ORR, LDR, STR, B ; pas de CMP ni de MOV) |
| `pi/` | Script Python du FPU sur le Raspberry Pi (registres de configuration et données envoyés en SPI, lecture du résultat) |
| `tests/` | Bilan du banc Pi ↔ DE0-Nano (`check_pi.py`), démo SPI et journaux de tests (voir `tests/README.md`) |
| `resultats/` | Captures, résumés Quartus et transcripts, par version |
| `releases/` | Fichiers `.sof` validés sur carte (démo SPI, puis versions du FPU) |

## Interface du FPU (`fpu_top`)

Le Pi (ou le processeur) dialogue avec le FPU par 5 registres. L'adresse `addr` fait 3 bits.
Les deux registres de configuration ont des rôles distincts : **config 0 = commande** (ce
qu'il faut faire maintenant), **config 1 = mode** (comment calculer, valable pour tous les
calculs suivants).

| Adresse | Registre | Accès | Contenu |
|---|---|---|---|
| 0 | Entrée | lecture / écriture | Donnée de 32 bits (opérande A ou B) |
| 1 | Config 0 : commande | lecture / écriture | `[1:0]` op (00 = A + B, 01 = A − B, 10/11 = mul/div non implémentés → NaN + invalid), `[2]` load_a, `[3]` load_b, `[4]` start |
| 2 | Config 1 : mode | lecture / écriture | `[0]` ftz (1 = flush-to-zero, 0 = dénormalisés IEEE, par défaut) ; `[7:1]` réservés |
| 3 | Sortie | lecture seule | Résultat de 32 bits |
| 4 | Statut | lecture seule | `[0]` done, `[4:1]` flags {invalid, overflow, underflow, inexact}, `[5]` busy |

Pendant un calcul (`busy = 1`), les écritures dans les deux registres de configuration sont
ignorées : c'est ce qui rend valide la contrainte multicycle de `SDC1.sdc`.

Séquence type : écrire le mode (une fois) → écrire A en 0, `load_a` en 1 → écrire B en 0,
`op | load_b | start` en 1 → lire 4 jusqu'à `done = 1` → lire le résultat en 3.

## Carte mémoire du système (`system/`)

Le processeur atteint ses périphériques avec LDR et STR ; le décodeur d'adresse de
`MyDE0_Nano.sv` regarde les bits 11 à 8 de l'adresse.

| Adresses | Périphérique |
|---|---|
| `0x000`–`0x3FF` | RAM de données (256 mots de 32 bits) |
| `0x400`–`0x43C` | Boîte aux lettres SPI, case k en `0x400 + 4k` : LDR lit la case Pi → processeur, STR écrit la case processeur → Pi |
| `0x500` | LEDs |
| `0x600`–`0x610` | FPU (registre = bits 4 à 2) : `0x600` entrée, `0x604` config 0, `0x608` config 1, `0x60C` sortie, `0x610` statut |

## Versions (tags)

| Tag | Version |
|---|---|
| `resultats/v0_cpu_seul/` | v0 : système du Lab 5 sans FPU, référence des KPI ; 1 274 LE, slack +3,9 ns, 179,3 mW |
| `resultats/v1_ftz_seul/` | v1 : flush-to-zero seul, calcul en 1 cycle (code et mesures archivés) |
| `resultats/v2_ieee_ftz_option/` | v2 : dénormalisés IEEE + option FTZ, 1 cycle (code et mesures archivés) |
| `v-rapport1` | Version du rapport 1 : IEEE + option FTZ, calcul en 2 cycles (multicycle) |
| `resultats/v4_interface/` | v4 : interface corrigée (config 1 = mode, statut en adresse 4, adresse sur 3 bits), 2 cycles ; 1 095 LE, slack +6,1 ns |
| `v-base` | Version de base intégrée au système (à venir) |
| `v-pipeline` | Version optimisée pipelinée (à venir) |
| `demo` | Code gelé pour la présentation (à venir) |

Recompiler une ancienne version : `git checkout <tag>`, puis revenir avec `git checkout main`.

## Règles de travail

- `main` doit toujours compiler et passer les tests.
- Une branche par chantier (`integration`, `pipeline`), fusionnée dans `main` quand les tests passent.
- On ne versionne que les sources : Quartus et ModelSim régénèrent le reste (voir `.gitignore`).
- Le projet `system/` référence les fichiers de `fpu/` (chemins relatifs), il n'en garde pas de copie.