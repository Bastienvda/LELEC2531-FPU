# Tests du banc : Raspberry Pi ↔ DE0-Nano

Ce dossier vérifie que toute la chaîne matérielle fonctionne **avant** de tester le FPU :
alimentation, réseau, GitHub, pilote SPI, réponse du FPGA, SPI dans les deux sens, fiabilité.

| Fichier | Rôle |
|---|---|
| `check_pi.py` | Bilan de santé complet, en une commande (8 tests) |
| `demo_spi/demo_spi.py` | Démo manuelle : écrire sur les LEDs, lire le FPGA, ping-pong |
| `demo_spi/fpga/` | Projet Quartus de la démo (sources seulement) |
| `mesure_temps.py` | Où passe le temps d'une opération : coût de la vérification sur le Pi, temps par opération avec et sans elle |
| `logs/` | Un journal par exécution de `check_pi.py` et de `pi/fpu.py` (créé automatiquement) |
| `../releases/demo_spi.sof` | La démo compilée, prête à flasher |

## Se connecter au Pi : deux modes

Le Pi s'appelle `pi-fpu` (utilisateur `pi`, connexion par clé SSH, sans mot de passe).

| Mode | Branchement | Nom SSH | Internet du Pi |
|---|---|---|---|
| **Box** (au kot) | Câble Ethernet du Pi sur la **box** ; PC en Wi-Fi sur la même box | `pi-fpu` → `pi-fpu.home` | Directement par la box |
| **Câble** (ailleurs, présentation) | Câble Ethernet **direct** PC ↔ Pi | `pi-fpu-cable` → `pi-fpu.local` | Par le partage de connexion du PC (à activer seulement si besoin) |

Le mode **box** est le plus stable : il ne dépend ni du partage de connexion Windows, ni de la
liaison directe entre la carte réseau du PC et celle du Pi.

Configuration SSH sur le PC (`C:\Users\<nom>\.ssh\config`), utilisée aussi par VS Code :

```
Host pi-fpu
    HostName pi-fpu.home
    User pi
    IdentityFile ~/.ssh/id_ed25519

Host pi-fpu-cable
    HostName pi-fpu.local
    User pi
    IdentityFile ~/.ssh/id_ed25519
```

En mode câble, si le Pi a besoin d'Internet (`git pull/push`, `apt`) : `ncpa.cpl` → clic droit
sur **Wi-Fi** → Propriétés → Partage → cocher la première case → choisir **Ethernet** dans la
liste (jamais « vEthernet (WSL) » ni « Connexion au réseau local* »). Le partage se coche sur la
carte qui **a** Internet.

Pour qu'un binôme utilise le Pi : ajouter sa clé publique (`id_ed25519.pub`) à la fin de
`~/.ssh/authorized_keys` sur le Pi, et copier les deux blocs ci-dessus dans sa config SSH.

## Avant chaque session

1. **Brancher** : le Pi sur son propre chargeur (idéalement 5 V / 2,5 A), en Ethernet selon le
   mode choisi ; la DE0-Nano en USB sur le PC.
2. **Flasher** `releases/demo_spi.sof` : Quartus → Tools → Programmer → USB-Blaster, mode JTAG → Start.
   À refaire après chaque coupure de courant : la configuration du FPGA est volatile.
3. **Ouvrir** VS Code → File → Open Recent → `LELEC2531-FPU [SSH: pi-fpu]` (ou `pi-fpu-cable`),
   puis `git pull` dans le terminal (et *Pull origin* dans GitHub Desktop sur le PC).
4. **Vérifier** : `python3 tests/check_pi.py --rapide`.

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

## Si la connexion au Pi ne marche pas

Il y a deux chemins indépendants : **parler au Pi** (SSH, VS Code) et **le Pi qui parle à
Internet** (Git, `apt`, heure). Une panne du second n'empêche pas le premier.

### Parler au Pi : remonter les étages un par un

S'arrêter au premier étage qui échoue : rien au-dessus ne peut marcher.

| Étage | Commande (PowerShell sur le PC) | Si ça échoue |
|---|---|---|
| 1. Le Pi est démarré | LEDs : rouge fixe, verte calme, 1 à 2 min après le branchement | Rouge qui s'éteint : sous-tension. Verte éteinte : carte SD |
| 2. Le câble a un lien | `ipconfig` : la carte concernée n'affiche pas *Média déconnecté* ; LEDs du port allumées | Rebrancher le câble |
| 3. Le nom est trouvé | `ping pi-fpu.home` (box) ou `ping pi-fpu.local` (câble) | Attendre la fin du démarrage, puis rebrancher le câble. En mode box : liste des appareils sur `http://192.168.128.1` |
| 4. SSH accepte | `ssh -v pi-fpu` : lire jusqu'où ça va | *REMOTE HOST IDENTIFICATION HAS CHANGED* : `ssh-keygen -R <nom>` **seulement** si le Pi a été réinstallé. *Permission denied* : clé absente de `authorized_keys` |
| 5. VS Code | Si `ssh pi-fpu` marche mais pas VS Code : *View → Output → Remote - SSH* | `Ctrl+Shift+P` → *Remote-SSH: Kill VS Code Server on Host*. En dernier recours, sur le Pi : `pkill -f .vscode-server; rm -rf ~/.vscode-server` |

Pour surveiller la liaison pendant une session : `ping -t pi-fpu.home` dans une fenêtre à part.
Côté Pi, après une coupure :

```
dmesg | grep -i "link is"                       # le lien physique est-il tombé ?
journalctl -u NetworkManager --since "-30min" --no-pager | grep -iE "eth0|dhcp|state" | tail -25
```

### Le Pi qui parle à Internet

| Symptôme | Cause | Remède |
|---|---|---|
| Carte Wi-Fi du PC en `169.254.x.x` | La box ne lui a pas donné d'adresse IPv4 | `ncpa.cpl` → Wi-Fi → Désactiver, puis Activer |
| (Câble) carte Ethernet du PC pas en `192.168.137.1` | Partage coupé ou vers la mauvaise carte | Recocher le partage sur le Wi-Fi, vers **Ethernet** |
| Pas de ligne `default via …` dans `ip route` sur le Pi | Le Pi n'a pas de passerelle | Rebrancher le câble |
| `Destination Net Unreachable` renvoyé par `192.168.137.1` | Le PC lui-même n'a pas d'Internet en IPv4 | Voir la première ligne |
| Heure du Pi fausse (`timedatectl` : *synchronized: no*) | Le service d'heure a renoncé au démarrage | `sudo systemctl restart systemd-timesyncd` |

## Si GitHub est injoignable

Certains réseaux (par exemple à l'université) bloquent le port 22. Ajouter dans
`~/.ssh/config` sur le Pi :

```
Host github.com
    HostName ssh.github.com
    Port 443
    User git
```

## Réglages faits une fois pour toutes

Sur le Pi (une fois, puis à refaire après chaque réinstallation) :

```
# SPI
sudo raspi-config nonint do_spi 0
# Remise à l'heure dès qu'une connexion réseau s'établit
sudo tee /etc/NetworkManager/dispatcher.d/90-timesync >/dev/null <<'EOT'
#!/bin/sh
[ "$2" = "up" ] && systemctl restart systemd-timesyncd
EOT
sudo chmod 755 /etc/NetworkManager/dispatcher.d/90-timesync
# Mode câble robuste : garder l'adresse fe80:: même si la demande d'adresse (DHCP) échoue
sudo nmcli connection modify "Wired connection 1" ipv6.method link-local ipv4.may-fail yes
# Pas d'économie d'énergie sur la puce Ethernet du Pi 3 B+ (coupures du lien)
echo "dtparam=eee=off" | sudo tee -a /boot/firmware/config.txt
sudo reboot
```

Sur le PC :
- VS Code : `"update.mode": "manual"` dans les réglages (chaque mise à jour de VS Code oblige le
  Pi à télécharger un nouveau serveur de 192 Mo).
- Carte Ethernet Realtek (Gestionnaire de périphériques → Avancé) : *Advanced EEE*, *Ethernet à
  économie d'énergie*, *Ethernet vert*, *Power Saving Mode*, *Désactiver auto gigaoctet*,
  *Gigabit Lite* sur **Désactivé**.

## Pièges déjà rencontrés

- `spi.xfer2(liste)` **réécrit la liste** avec les octets reçus : toujours lui passer une copie,
  `spi.xfer2(list(liste))`, sinon l'affichage de ce qui a été envoyé est faux.
- Le partage de connexion Windows se coche sur la carte qui **a** Internet (Wi-Fi), vers
  **Ethernet**. Depuis l'installation de WSL, Windows demande vers quelle carte partager.
- Le Pi n'a pas de pile : sans Internet, son heure est fausse, et les commits aussi.
- VS Code refuse les Pi en 32 bits : le Pi tourne sous Raspberry Pi OS **Legacy 64 bits Lite**
  (Bookworm), comme recommandé par le cours.
- Le Pi est un **Pi 3 B+** : puce Ethernet `lan78xx` (lien à 1 Gb/s), pas `smsc95xx`. En liaison
  directe avec le PC, le lien tombait de temps en temps, et NetworkManager abandonnait alors toute
  la configuration (environ 1 min sans adresse). D'où le mode box et les réglages ci-dessus.
- Un message *Connection reset* de VS Code veut dire que la liaison a été coupée, pas qu'il faut
  réinitialiser quelque chose. Après une installation interrompue du serveur VS Code, nettoyer
  `~/.vscode-server` avant de réessayer.