# Tests du banc : Raspberry Pi ↔ DE0-Nano

Ce dossier vérifie que toute la chaîne matérielle fonctionne **avant** de tester le FPU :
alimentation, réseau, GitHub, pilote SPI, réponse du FPGA, SPI dans les deux sens, fiabilité.

| Fichier | Rôle |
|---|---|
| `pi/` | Script Python du FPU sur le Raspberry Pi (registres de configuration et données envoyés en SPI, lecture du résultat) |
| `tests/` | Bilan du banc Pi ↔ DE0-Nano (`check_pi.py`), démo SPI et journaux de tests (voir `tests/README.md`) |
| `check_pi.py` | Bilan de santé complet, en une commande (8 tests) |
| `demo_spi/demo_spi.py` | Démo manuelle : écrire sur les LEDs, lire le FPGA, ping-pong |
| `demo_spi/fpga/` | Projet Quartus de la démo (sources seulement) |
| `logs/` | Un journal par exécution de `check_pi.py` (créé automatiquement) |
| `../releases/demo_spi.sof` | La démo compilée, prête à flasher |

## Avant chaque session

1. **Brancher** : le Pi sur son propre chargeur (5 V / 2,5 A) et en Ethernet sur le PC ;
   la DE0-Nano en USB.
   Sur le PC, le partage de connexion se coche sur la carte **Wi-Fi** (`ncpa.cpl` → Wi-Fi →
   Propriétés → Partage), pas sur l'Ethernet.
2. **Flasher** `releases/demo_spi.sof` : Quartus → Tools → Programmer → USB-Blaster, mode JTAG → Start.
   À refaire après chaque coupure de courant : la configuration du FPGA est volatile.
3. **Ouvrir** VS Code → File → Open Recent → `LELEC2531-FPU [SSH: pi-fpu]`, puis `git pull`.

## Lancer le bilan

Depuis la racine du dépôt, sur le Pi :

```
python3 tests/check_pi.py             # tous les tests (environ 30 s)
python3 tests/check_pi.py --rapide    # sans le test de fiabilité (environ 5 s)
python3 tests/check_pi.py --push      # + commit et push du journal depuis le Pi
```

| N° | Test | Vérifie | Si ERREUR |
|---|---|---|---|
| 1 | Alimentation | Pas de sous-tension (`vcgencmd get_throttled`) | Chargeur trop faible ou câble trop long |
| 2 | Réseau | Internet et DNS | Partage de connexion coupé ou sur la mauvaise carte ; rebrancher le câble |
| 3 | Heure | Horloge synchronisée (sinon : ATTENTION) | Pas d'Internet, ou attendre 1 min après le démarrage |
| 4 | Accès GitHub | La clé de déploiement du Pi est acceptée | Clé absente des Deploy keys, ou port 22 bloqué (voir plus bas) |
| 5 | Pilote SPI | `/dev/spidev0.0` existe et s'ouvre | `sudo raspi-config nonint do_spi 0` puis `sudo reboot` |
| 6 | FPGA présent | Le FPGA renvoie la signature `0xCAFE` | Que des 0 : FPGA pas flashé, débranché depuis le flash, ou carte d'adaptation mal enfoncée sur GPIO-0 |
| 7 | Deux sens | 20 valeurs écrites puis relues (LEDs + 1) | Signature OK mais LEDs + 1 faux : le sens Pi → FPGA (MOSI) ne passe pas |
| 8 | Fiabilité | 500 allers-retours à 0,5 / 1 / 2 / 4 / 8 MHz | Erreurs à 0,5 MHz : contact, masse ou parasites |

**ATTENTION** signale un point à surveiller qui ne bloque pas. **NON TESTÉ** veut dire qu'un
test précédent a échoué (compte comme un échec). **SAUTÉ** veut dire que le test a été
désactivé avec `--rapide` (ne compte pas).

Le test 8 donne aussi la **plus haute vitesse SPI sans erreur** et le nombre d'échanges par
seconde : utile pour choisir la vitesse du protocole du FPU et pour les KPI de débit.
Le Pi arrondit la vitesse demandée (diviseur de son horloge interne) : la vitesse réelle peut
différer légèrement. Le nombre d'échanges/s est limité par Python, pas par le FPGA.

### Lire le bilan sur les LEDs

| LEDs | Signification |
|---|---|
| `11111111` | Tout est OK |
| autre motif | LED0 allumée = test 1 en échec, LED1 = test 2, …, LED7 = test 8 |
| rien ne change | Le FPGA ne répond pas (test 6) |

Exemple : `00000010` = seul le test 2 (réseau) a échoué.

## Démo manuelle

```
python3 tests/demo_spi/demo_spi.py read         # signature 0xCAFE, boutons, interrupteurs, LEDs + 1
python3 tests/demo_spi/demo_spi.py write 0x55   # LEDs = 01010101
python3 tests/demo_spi/demo_spi.py loop         # les LEDs comptent ; KEY0 = pause ; Ctrl+C = stop
```

## Voir l'échange dans SignalTap

C'est la preuve demandée à l'examen qu'un transfert SPI a bien eu lieu.

1. Ouvrir `demo_spi/fpga/MyDE0_Nano.qpf` dans Quartus, puis Tools → SignalTap
   (`MyDE0_Nano.stp` est déjà configuré sur SPI_CLK, SPI_CS, SPI_MOSI, SPI_MISO).
2. Trigger : clic droit sur **SPI_CS** → *Falling Edge*, puis **Run Analysis**.
3. Sur le Pi : `python3 tests/demo_spi/demo_spi.py write 0x55`.
4. On doit voir 40 impulsions d'horloge, `10000000 … 01010101` sur MOSI et `… CAFE …` sur MISO.

Si SignalTap ne trouve pas l'instance, recompiler le projet de `demo_spi/fpga/` et flasher ce
`.sof`-là (il contient la logique de SignalTap).

## Recompiler la démo

Ouvrir `demo_spi/fpga/MyDE0_Nano.qpf`, lancer *Start Compilation*. Le `.sof` apparaît à côté
du `.qpf` (ce projet n'a pas de dossier `output_files`). S'il change, le copier dans
`releases/demo_spi.sof`.

## Format des trames SPI de la démo

| Octet | Pi → FPGA (MOSI) | FPGA → Pi (MISO) |
|---|---|---|
| 0 | `R/W 0 0 0 A3 A2 A1 A0` (R/W = 1 : écriture) | toujours 0 |
| 1 à 4 | 32 bits de données (poids fort d'abord) | le registre demandé |

Mot renvoyé par la démo : `[31:16]` signature `0xCAFE`, `[13]` KEY1, `[12]` KEY0,
`[11:8]` interrupteurs, `[7:0]` LEDs + 1.

## Si GitHub est injoignable

Certains réseaux (par exemple à l'université) bloquent le port 22. Ajouter dans
`~/.ssh/config` sur le Pi :

```
Host github.com
    HostName ssh.github.com
    Port 443
    User git
```

## Pièges déjà rencontrés

- `spi.xfer2(liste)` **réécrit la liste** avec les octets reçus : toujours lui passer une copie,
  `spi.xfer2(list(liste))`, sinon l'affichage de ce qui a été envoyé est faux.
- Le partage de connexion Windows se coche sur la carte qui **a** Internet (Wi-Fi).
- Le Pi n'a pas de pile : sans Internet, son heure est fausse, et les commits aussi.
- VS Code refuse les Pi en 32 bits : le Pi tourne sous Raspberry Pi OS **Legacy 64 bits Lite**
  (Bookworm), comme recommandé par le cours.