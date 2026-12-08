#!/usr/bin/env python3
"""
Bilan de santé du banc LELEC2531 : Raspberry Pi <-> DE0-Nano.

À lancer sur le Pi, depuis la racine du dépôt :
    python3 tests/check_pi.py             tous les tests (environ 30 s)
    python3 tests/check_pi.py --rapide    sans le test de fiabilité (environ 5 s)
    python3 tests/check_pi.py --push      enregistre aussi le journal sur GitHub

Les tests SPI (5 à 8) demandent une DE0-Nano flashée avec releases/demo_spi.sof.

Chaque test affiche OK, ATTENTION (ça marche, mais à surveiller) ou ERREUR,
avec la cause la plus probable. Le journal complet est écrit dans tests/logs/.

À la fin, les LEDs de la DE0-Nano affichent le bilan :
    11111111   tout est OK
    sinon      LED0 allumée = test 1 en échec, LED1 = test 2, ..., LED7 = test 8
"""

import argparse
import datetime
import platform
import random
import socket
import subprocess
import sys
import time
from pathlib import Path

# --------------------------------------------------------------------------
# Réglages
# --------------------------------------------------------------------------

DOSSIER_TESTS = Path(__file__).resolve().parent
RACINE_DEPOT = DOSSIER_TESTS.parent
DOSSIER_LOGS = DOSSIER_TESTS / "logs"

SPI_BUS, SPI_CS = 0, 0                       # /dev/spidev0.0 (CE0, broche 24 du Pi)
SPI_DEVICE = Path(f"/dev/spidev{SPI_BUS}.{SPI_CS}")
VITESSE_REF = 500_000                        # vitesse de la démo, en Hz
VITESSES = [500_000, 1_000_000, 2_000_000, 4_000_000, 8_000_000]
ALLERS_RETOURS = 500                         # par vitesse, pour le test de fiabilité
SIGNATURE = 0xCAFE                           # renvoyée par le design de la démo

OK, ATTENTION, ERREUR = "OK", "ATTENTION", "ERREUR"
SAUTE = "SAUTÉ"            # sauté à la demande (--rapide) : ne compte pas comme un échec
NON_TESTE = "NON TESTÉ"    # impossible à tester à cause d'un échec précédent : compte comme un échec


# --------------------------------------------------------------------------
# Outils
# --------------------------------------------------------------------------

class Journal:
    """Affiche chaque ligne à l'écran et la garde pour le fichier journal."""

    def __init__(self):
        self.lignes = []

    def __call__(self, texte=""):
        print(texte)
        self.lignes.append(texte)


journal = Journal()
resultats = []      # (numéro, nom, statut)


def rapporter(numero, nom, statut, message, details=()):
    journal(f"[{numero}] {nom:<24} {statut:<10} {message}")
    for ligne in details:
        journal(f"      {ligne}")
    resultats.append((numero, nom, statut))


def commande(args, delai=10):
    """Lance une commande système. Renvoie (code de retour, sortie) ; code = None si elle n'a pas pu tourner."""
    try:
        r = subprocess.run(args, capture_output=True, text=True, timeout=delai)
        return r.returncode, (r.stdout + r.stderr).strip()
    except FileNotFoundError:
        return None, f"commande introuvable : {args[0]}"
    except subprocess.TimeoutExpired:
        return None, f"pas de réponse après {delai} s"


class LiaisonSPI:
    """Même protocole que tests/demo_spi/demo_spi.py (trames de 40 bits)."""

    def __init__(self, module_spidev):
        self.spi = module_spidev.SpiDev()
        self.spi.open(SPI_BUS, SPI_CS)
        self.spi.max_speed_hz = VITESSE_REF

    def echange(self, ecriture, adresse, donnee=0):
        octet0 = (ecriture << 7) | (adresse & 0x0F)
        envoye = [octet0] + list(donnee.to_bytes(4, "big"))
        recu = self.spi.xfer2(list(envoye))   # copie : xfer2 réécrit la liste qu'on lui passe
        return int.from_bytes(bytes(recu[1:5]), "big")

    def ecrire_leds(self, valeur):
        self.echange(1, 0, valeur & 0xFF)

    def lire(self):
        return self.echange(0, 0)

    def fermer(self):
        self.spi.close()


def aller_retour_correct(liaison, valeur):
    """Écrit `valeur` sur les LEDs, relit, et vérifie signature + (LEDs + 1)."""
    liaison.ecrire_leds(valeur)
    mot = liaison.lire()
    return (mot >> 16) == SIGNATURE and (mot & 0xFF) == ((valeur + 1) & 0xFF), mot


# --------------------------------------------------------------------------
# Les tests
# --------------------------------------------------------------------------

def test_alimentation():
    code, sortie = commande(["vcgencmd", "get_throttled"])
    if code != 0 or "=" not in sortie:
        return ATTENTION, "état d'alimentation illisible", [sortie]
    etat = int(sortie.split("=")[1], 16)
    _, temperature = commande(["vcgencmd", "measure_temp"])
    details = [f"get_throttled = 0x{etat:X}   {temperature}"]
    conseil = "Cause probable : chargeur trop faible (il faut 5 V / 2,5 A) ou câble trop long et fin."
    if etat & 0x1:
        return ERREUR, "sous-tension EN CE MOMENT", details + [conseil]
    if etat & 0x4:
        return ERREUR, "processeur bridé en ce moment", details + [conseil]
    if etat & 0xA:
        return ATTENTION, "fréquence limitée (température ?)", details
    if etat & 0x10000:
        return ATTENTION, "sous-tension survenue depuis le démarrage", details + [conseil]
    if etat & 0xE0000:
        return ATTENTION, "bridage survenu depuis le démarrage", details
    return OK, f"aucune sous-tension, {temperature.replace('temp=', '')}", []


def test_reseau():
    _, adresses = commande(["hostname", "-I"])
    try:
        socket.create_connection(("8.8.8.8", 53), timeout=3).close()
    except OSError as e:
        return ERREUR, "pas d'accès à Internet", [
            f"adresses du Pi : {adresses or 'aucune'}   ({e})",
            "Cause probable : partage de connexion Windows coupé, ou coché sur la mauvaise carte",
            "(il se coche sur le Wi-Fi, pas sur l'Ethernet). Puis débrancher/rebrancher le câble.",
        ]
    try:
        ip_github = socket.gethostbyname("github.com")
    except OSError as e:
        return ERREUR, "Internet OK, mais les noms ne se résolvent pas (DNS)", [
            str(e), "Cause probable : partage de connexion à réactiver sur le PC."]
    return OK, f"Internet et DNS OK (adresses du Pi : {adresses})", [f"github.com = {ip_github}"]


def test_heure():
    code, sortie = commande(["timedatectl", "show", "-p", "NTPSynchronized", "--value"])
    maintenant = datetime.datetime.now().strftime("%d/%m/%Y %H:%M")
    if sortie == "yes":
        return OK, f"horloge synchronisée ({maintenant})", []
    return ATTENTION, f"horloge NON synchronisée (le Pi croit être le {maintenant})", [
        "Le Pi n'a pas de pile : sans Internet, il repart de la date de l'image.",
        "Les commits et les journaux seront mal datés. Attendre 1 min après le démarrage",
        "ou réparer Internet (test 2).",
    ]


def test_github():
    code, sortie = commande(
        ["ssh", "-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "git@github.com"], delai=20)
    if "successfully authenticated" in sortie:
        return OK, "accès GitHub OK (clé de déploiement)", []
    if "Host key verification failed" in sortie:
        return ERREUR, "empreinte de GitHub inconnue", [
            "Lancer une fois `ssh -T git@github.com` à la main et répondre yes."]
    if "Permission denied" in sortie:
        return ERREUR, "GitHub refuse la clé du Pi", [
            "Cause probable : clé absente des Deploy keys du dépôt (Settings -> Deploy keys).",
            "Clé du Pi : cat ~/.ssh/id_ed25519.pub"]
    return ERREUR, "GitHub injoignable", [
        sortie[-200:],
        "Cause probable : pas d'Internet (test 2), ou port 22 bloqué (réseau de l'unif) : voir tests/README.md."]


def test_pilote_spi():
    """Renvoie aussi la liaison SPI ouverte (ou None)."""
    if not SPI_DEVICE.exists():
        return ERREUR, f"{SPI_DEVICE} absent", [
            "Cause probable : SPI désactivé -> sudo raspi-config nonint do_spi 0, puis sudo reboot."], None
    try:
        import spidev
    except ImportError:
        return ERREUR, "module Python spidev absent", ["sudo apt install -y python3-spidev"], None
    try:
        liaison = LiaisonSPI(spidev)
    except OSError as e:
        return ERREUR, f"impossible d'ouvrir {SPI_DEVICE}", [
            str(e), "Cause probable : l'utilisateur n'est pas dans le groupe spi (groups)."], None
    return OK, f"{SPI_DEVICE} ouvert à {VITESSE_REF / 1e6:g} MHz", [], liaison


def test_fpga_present(liaison):
    mot = liaison.lire()
    if (mot >> 16) == SIGNATURE:
        key1, key0, sw = (mot >> 13) & 1, (mot >> 12) & 1, (mot >> 8) & 0xF
        return OK, f"signature 0x{SIGNATURE:04X} reçue", [
            f"réponse 0x{mot:08X} : KEY1={key1} KEY0={key0} SW={sw:04b} LEDs+1={mot & 0xFF}"]
    if mot == 0:
        return ERREUR, "le FPGA ne répond pas (que des 0 sur MISO)", [
            "Causes probables : DE0-Nano pas flashée avec releases/demo_spi.sof, débranchée depuis",
            "le flash (la configuration s'efface), ou carte d'adaptation mal enfoncée sur GPIO-0."]
    if mot == 0xFFFFFFFF:
        return ERREUR, "que des 1 sur MISO", [
            "Cause probable : ligne MISO en l'air (carte d'adaptation, ou autre design flashé)."]
    return ERREUR, f"réponse inattendue 0x{mot:08X}", [
        "Causes probables : un autre design est flashé (ex. Lab 5), ou des parasites",
        "(masse, câble). Réessayer, puis reflasher releases/demo_spi.sof."]


def test_deux_sens(liaison, rng):
    valeurs = [0x00, 0xFF, 0x55, 0xAA, 0x01, 0x80] + rng.sample(range(256), 14)
    erreurs = []
    for v in valeurs:
        correct, mot = aller_retour_correct(liaison, v)
        if not correct:
            erreurs.append(f"écrit 0x{v:02X} -> relu 0x{mot:08X} (LEDs+1 attendu 0x{(v + 1) & 0xFF:02X})")
    if not erreurs:
        return OK, f"{len(valeurs)} valeurs écrites puis relues sans erreur", [
            "Pi -> FPGA (MOSI) et FPGA -> Pi (MISO) fonctionnent."]
    return ERREUR, f"{len(erreurs)}/{len(valeurs)} valeurs fausses", erreurs[:5] + [
        "Si la signature est bonne mais pas LEDs+1 : le sens Pi -> FPGA (MOSI) ne passe pas."]


def test_fiabilite(liaison, rng):
    details, erreurs_ref, plus_rapide_ok = [], None, None
    for vitesse in VITESSES:
        liaison.spi.max_speed_hz = vitesse
        erreurs = 0
        debut = time.perf_counter()
        for _ in range(ALLERS_RETOURS):
            correct, _ = aller_retour_correct(liaison, rng.randrange(256))
            erreurs += not correct
        duree = time.perf_counter() - debut
        par_seconde = 2 * ALLERS_RETOURS / duree
        details.append(f"{vitesse / 1e6:4.1f} MHz : {erreurs:3d} erreur(s) sur {ALLERS_RETOURS} allers-retours, "
                       f"{par_seconde:5.0f} échanges SPI/s")
        if vitesse == VITESSE_REF:
            erreurs_ref = erreurs
        if erreurs == 0:
            plus_rapide_ok = vitesse
    liaison.spi.max_speed_hz = VITESSE_REF
    details.append("Les échanges/s sont limités par Python sur le Pi, pas par le FPGA.")
    if erreurs_ref:
        return ERREUR, f"{erreurs_ref} erreur(s) à {VITESSE_REF / 1e6:g} MHz", details + [
            "Cause probable : contact ou masse de la carte d'adaptation, parasites."]
    if plus_rapide_ok is None:
        return ERREUR, "erreurs à toutes les vitesses", details
    return OK, f"0 erreur à {VITESSE_REF / 1e6:g} MHz ; plus haute vitesse sans erreur : "\
               f"{plus_rapide_ok / 1e6:g} MHz", details


# --------------------------------------------------------------------------
# Programme principal
# --------------------------------------------------------------------------

def entete(graine):
    _, systeme = commande(["sh", "-c", ". /etc/os-release && echo $PRETTY_NAME"])
    _, commit = commande(["git", "-C", str(RACINE_DEPOT), "log", "-1", "--format=%h (%s)"])
    _, branche = commande(["git", "-C", str(RACINE_DEPOT), "branch", "--show-current"])
    _, modifs = commande(["git", "-C", str(RACINE_DEPOT), "status", "--porcelain"])
    journal("=" * 78)
    journal("Bilan du banc LELEC2531 (Raspberry Pi <-> DE0-Nano)")
    journal(f"Date      : {datetime.datetime.now():%d/%m/%Y %H:%M:%S}")
    journal(f"Machine   : {platform.node()}, {systeme}, noyau {platform.release()} ({platform.machine()})")
    journal(f"Python    : {platform.python_version()}")
    journal(f"Dépôt     : branche {branche}, commit {commit}"
            + ("  [modifications non commitées]" if modifs else ""))
    journal(f"Graine    : {graine}  (valeurs aléatoires reproductibles)")
    journal("=" * 78)


def enregistrer_sur_github(fichier, resume):
    chemin = str(fichier.relative_to(RACINE_DEPOT))
    git = ["git", "-C", str(RACINE_DEPOT)]
    etapes = [
        ("ajout", git + ["add", chemin]),
        ("commit", git + ["commit", "-m", f"Bilan matériel du {datetime.datetime.now():%d/%m/%Y %H:%M} : {resume}",
                          "--", chemin]),
        ("pull", git + ["pull", "--no-rebase", "--no-edit"]),
        ("push", git + ["push"]),
    ]
    for nom, args in etapes:
        code, sortie = commande(args, delai=60)
        if code != 0:
            print(f"Échec du {nom} :\n{sortie}")
            return False
    print("Journal enregistré sur GitHub (commit + pull + push depuis le Pi).")
    return True


def main():
    parser = argparse.ArgumentParser(description="Bilan de santé du banc Pi <-> DE0-Nano.")
    parser.add_argument("--rapide", action="store_true", help="sauter le test de fiabilité")
    parser.add_argument("--push", action="store_true", help="commit + push du journal sur GitHub")
    parser.add_argument("--sans-journal", action="store_true", help="ne pas écrire de fichier journal")
    args = parser.parse_args()

    graine = int(time.time())
    rng = random.Random(graine)
    entete(graine)

    rapporter(1, "Alimentation", *test_alimentation())
    rapporter(2, "Réseau (Internet, DNS)", *test_reseau())
    rapporter(3, "Heure", *test_heure())
    rapporter(4, "Accès GitHub", *test_github())

    statut, message, details, liaison = test_pilote_spi()
    rapporter(5, "Pilote SPI", statut, message, details)

    try:
        fpga_ok = False
        if liaison:
            statut, message, details = test_fpga_present(liaison)
            rapporter(6, "FPGA présent", statut, message, details)
            fpga_ok = statut == OK
        else:
            rapporter(6, "FPGA présent", NON_TESTE, "pilote SPI indisponible (test 5)")

        if fpga_ok:
            rapporter(7, "SPI dans les deux sens", *test_deux_sens(liaison, rng))
            if args.rapide:
                rapporter(8, "Fiabilité et vitesse", SAUTE, "option --rapide")
            else:
                rapporter(8, "Fiabilité et vitesse", *test_fiabilite(liaison, rng))
        else:
            rapporter(7, "SPI dans les deux sens", NON_TESTE, "le FPGA ne répond pas (test 6)")
            rapporter(8, "Fiabilité et vitesse", NON_TESTE, "le FPGA ne répond pas (test 6)")

        # Bilan
        echecs = [n for n, _, s in resultats if s in (ERREUR, NON_TESTE)]
        nb = {s: sum(1 for _, _, x in resultats if x == s) for s in (OK, ATTENTION, ERREUR, NON_TESTE, SAUTE)}
        resume = f"{nb[OK]}/{len(resultats)} OK" + (f", {nb[ATTENTION]} attention" if nb[ATTENTION] else "") \
                 + (f", {len(echecs)} en échec" if echecs else "")
        motif = 0xFF if not echecs else sum(1 << (n - 1) for n in echecs)

        journal("-" * 78)
        journal(f"BILAN : {resume}" + (f"  (sauté : {nb[SAUTE]})" if nb[SAUTE] else ""))
        if fpga_ok:
            liaison.ecrire_leds(motif)
            if echecs:
                journal(f"LEDs  : {motif:08b}  -> " + ", ".join(f"LED{n - 1} = test {n}" for n in echecs))
            else:
                journal(f"LEDs  : {motif:08b}  -> tout est OK")
        else:
            journal("LEDs  : pas de bilan sur les LEDs (le FPGA ne répond pas)")
    finally:
        if liaison:
            liaison.fermer()

    if not args.sans_journal:
        DOSSIER_LOGS.mkdir(exist_ok=True)
        fichier = DOSSIER_LOGS / f"{datetime.datetime.now():%Y-%m-%d_%Hh%M}_bilan.txt"
        fichier.write_text("\n".join(journal.lignes) + "\n", encoding="utf-8")
        print(f"Journal : {fichier.relative_to(RACINE_DEPOT)}")
        if args.push:
            enregistrer_sur_github(fichier, resume)

    return 1 if echecs else 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        print("\nInterrompu.")
        sys.exit(130)