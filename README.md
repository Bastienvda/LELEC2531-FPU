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
| `asm/` | Programmes assembleur (`.s`) et `.hex` générés par AssDeb |
| `pi/` | Scripts Python exécutés sur le Raspberry Pi (démo, tests SPI) |
| `resultats/` | Captures, résumés Quartus et transcripts, par version |
| `releases/` | Fichier `.sof` de la version de démo |

## Versions (tags)

| Tag | Version |
|---|---|
| `resultats/v1_ftz_seul/` | v1 : flush-to-zero seul, calcul en 1 cycle (code et mesures archivés) |
| `resultats/v2_ieee_ftz_option/` | v2 : dénormalisés IEEE + option FTZ, 1 cycle (code et mesures archivés) |
| `v-rapport1` | Version du rapport 1 : IEEE + option FTZ, calcul en 2 cycles (multicycle) |
| `v-base` | Version de base intégrée au système (à venir) |
| `v-pipeline` | Version optimisée pipelinée (à venir) |
| `demo` | Code gelé pour la présentation (à venir) |

Recompiler une ancienne version : `git checkout <tag>`, puis revenir avec `git checkout main`.

## Règles de travail

- `main` doit toujours compiler et passer les tests.
- Une branche par chantier (`integration`, `pipeline`), fusionnée dans `main` quand les tests passent.
- On ne versionne que les sources : Quartus et ModelSim régénèrent le reste (voir `.gitignore`).
- Le projet `system/` référence les fichiers de `fpu/` (chemins relatifs), il n'en garde pas de copie.
