# LELEC2531 – Projet P3 : Floating-Point Unit (FPU)

Groupe 6 : Bastien Van den Abbeele, Simon Danon.

Unité de calcul flottant IEEE-754 simple précision (addition, soustraction, multiplication, division, dénormalisés,
option flush-to-zero, drapeaux) sur DE0-Nano (Cyclone IV E EP4CE22F17C6), intégrée au
processeur ARM pipeliné du Lab 5 et pilotée par un Raspberry Pi via SPI.

## Structure

| Dossier | Contenu |
|---|---|
| `fpu/` | FPU seul : `fp_addsub_pipe.sv` (addition/soustraction pipelinée en 3 étages), `fp_mul_pipe.sv` (multiplication pipelinée en 3 étages, voir `MULTIPLICATION.md`), `fp_div_iter.sv` (division itérative, un bit par cycle, voir `DIVISION.md`), `fp_addsub.sv` (cœur combinatoire d'origine, référence des tests), `fpu_top.sv` (registres + contrôle), testbenches (`run_pipe.do`, `run_mul.do`, `run_div.do`, `run_fpu_top.do`), projet Quartus de test, modèle Python de référence |
| `system/` | Projet Quartus du Lab 5 (processeur pipeliné + SPI + LEDs), dans lequel le FPU est intégré ; `system/sim/` : testbench du système complet avec un Pi virtuel (`do run.do` dans ModelSim) |
| `asm/` | Programmes assembleur (`.s`) et `.hex` générés par `mini_asm.py` (sous-ensemble du processeur du Lab 5 : ADD, SUB, AND, ORR, LDR, STR, B ; pas de CMP ni de MOV) ; `fpu_service.s` est le programme chargé dans `system/`, `lab5_pgcd.s` celui de la référence CPU seul |
| `pi/` | Script Python du FPU sur le Raspberry Pi (registres de configuration et données envoyés en SPI, lecture du résultat) |
| `tests/` | Bilan du banc Pi ↔ DE0-Nano (`check_pi.py`), démo SPI, mesure du temps par opération (`mesure_temps.py`) et journaux de tests (voir `tests/README.md`) |
| `resultats/` | Captures, résumés Quartus et transcripts, par version |
| `releases/` | Fichiers `.sof` validés sur carte (démo SPI, puis versions du FPU) |
| `rapport/` | Rapports remis (PDF) |

## Interface du FPU (`fpu_top`)

Le Pi (ou le processeur) dialogue avec le FPU par 5 registres. L'adresse `addr` fait 3 bits.
Les deux registres de configuration ont des rôles distincts : **config 0 = commande** (ce
qu'il faut faire maintenant), **config 1 = mode** (comment calculer, valable pour tous les
calculs suivants).

| Adresse | Registre | Accès | Contenu |
|---|---|---|---|
| 0 | Entrée | lecture / écriture | Donnée de 32 bits (opérande A ou B) |
| 1 | Config 0 : commande | lecture / écriture | `[1:0]` op (00 = A + B, 01 = A − B, 10 = A × B, 11 = A / B), `[2]` load_a, `[3]` load_b, `[4]` start |
| 2 | Config 1 : mode | lecture / écriture | `[0]` ftz (1 = flush-to-zero, 0 = dénormalisés IEEE, par défaut) ; `[7:1]` réservés |
| 3 | Sortie | lecture seule | Résultat de 32 bits |
| 4 | Statut | lecture seule | `[0]` done, `[4:1]` flags {invalid, overflow, underflow, inexact}, `[5]` busy, `[6]` division par zéro |

Pendant un calcul (`busy = 1`, 3 cycles avec les cœurs pipelinés, 30 pour une division), les écritures dans les deux
registres de configuration sont ignorées : un calcul en cours ne peut pas être modifié.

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

## Protocole SPI (Pi ↔ processeur)

Le Pi ne parle pas directement au FPU : il dépose sa requête dans la boîte aux lettres SPI,
et le programme `asm/fpu_service.s` du processeur la confie au FPU.

| Case | Pi → processeur (le Pi écrit) | Processeur → Pi (le Pi lit) |
|---|---|---|
| 0 | A (32 bits) | Résultat |
| 1 | B (32 bits) | Statut du FPU (`[0]` done, `[4:1]` flags, `[5]` busy, `[6]` division par zéro) |
| 2 | Config 0 : opération `[1:0]` | Ticket traité |
| 3 | Config 1 : mode `[0]` (1 = flush-to-zero) | — |
| 4 | Ticket | — |

Trame SPI de 5 octets : `[0x80 | case, d31..24, d23..16, d15..8, d7..0]` pour écrire,
`[case, 0, 0, 0, 0]` pour lire (la donnée revient dans les 4 derniers octets de la réponse).

Une opération, côté Pi :
1. au lancement du script, lire la case 2 : c'est le dernier ticket traité ;
2. écrire A, B, config 0, config 1, puis le ticket suivant dans la case 4, **en dernier** ;
3. relire la case 2 jusqu'à y trouver ce ticket ;
4. lire le résultat (case 0) et le statut (case 1).

Le processeur fait le chemin inverse : il attend un ticket différent du dernier traité, pilote
le FPU, dépose le résultat et le statut, puis publie le ticket **en dernier**. Au démarrage, il
considère le ticket présent comme déjà traité : relancer le script, avec ou sans reset, ne
rejoue jamais une vieille requête. Les LEDs affichent l'octet bas du dernier ticket traité.

Coût : 8 trames SPI par opération (5 écritures, au moins une lecture du ticket, 2 lectures),
soit 168 µs par opération en simulation avec un SPI à 2 MHz.

## Versions

Les numéros v0 à v7 sont ceux du rapport final. Chaque version validée a son tag, ses mesures
dans `resultats/` et, à partir de v4, son fichier `.sof` dans `releases/`.

| Version | Tag | Mesures | Contenu |
|---|---|---|---|
| v0 | — | `resultats/v0_cpu_seul/` | Système du Lab 5 sans FPU, référence des KPI : 1 274 LE, slack +3,9 ns, 179,3 mW |
| v1 | — | `resultats/v1_ftz_seul/` | FPU seul : flush-to-zero seulement, calcul en 1 cycle (code et mesures archivés) |
| v2 | — | `resultats/v2_ieee_ftz_option/` | FPU seul : dénormalisés IEEE + option flush-to-zero, 1 cycle (code et mesures archivés) |
| v3 | `v-rapport1` | `resultats/v3_rapport1/` | Version du rapport 1 : IEEE + option flush-to-zero, calcul en 2 cycles (contrainte multicycle) |
| v4 | `v-base` | `resultats/v4_interface/`, `resultats/v4_integre/` | Version de base : interface corrigée (config 1 = mode, statut en adresse 4, adresse sur 3 bits), intégrée au système (programme `fpu_service`), validée sur carte (`releases/systeme_fpu_v4_signaltap.sof`) |
| v5 | `v-pipeline` | `resultats/v5_pipeline/` | Addition et soustraction pipelinées en 3 étages, sans contrainte multicycle (`releases/systeme_fpu_v5_pipeline.sof`, démo avec SignalTap : `releases/systeme_fpu_v5_pipeline_signaltap.sof`) |
| v6 | `v-multiplication` | `resultats/v6_multiplication/` | + multiplication pipelinée (op 10) (`releases/systeme_fpu_v6_multiplication.sof`, démo avec SignalTap : `releases/systeme_fpu_v6_multiplication_signaltap.sof`) |
| v7 | `v-division` | `resultats/v7_division/` | + division itérative (op 11, 30 cycles), statut bit 6 = division par zéro ; version présentée le 14/12/2026 (`releases/systeme_fpu_v7_division_signaltap.sof` ; sans SignalTap : `releases/systeme_fpu_v7_division.sof`) |

Recompiler une ancienne version : `git checkout <tag>`, puis revenir avec `git checkout main`.

## Règles de travail

- `main` doit toujours compiler et passer les tests.
- Une branche par chantier (`integration`, `pipeline`, `multiplication`, `division`), fusionnée dans `main` quand les tests passent.
- On ne versionne que les sources : Quartus et ModelSim régénèrent le reste (voir `.gitignore`).
- Le projet `system/` référence les fichiers de `fpu/` (chemins relatifs), il n'en garde pas de copie.