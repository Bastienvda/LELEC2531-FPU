#!/usr/bin/env python3
"""
Script du Raspberry Pi pour le FPU de la DE0-Nano (LELEC2531, projet P3, groupe 6).

Le Pi ne parle pas directement au FPU : il dépose sa requête dans la boîte aux lettres
SPI, et le programme asm/fpu_service.s du processeur la confie au FPU puis renvoie la
réponse. Protocole : README, section « Protocole SPI (Pi ↔ processeur) ».

Le FPGA doit être flashé avec le système compilé dans system/ (programme fpu_service).
À lancer sur le Pi, depuis la racine du dépôt :

    python3 pi/fpu.py 1.5 + 2.25              une opération, détaillée
    python3 pi/fpu.py 1e-39 - 5e-40 --ftz     la même chose en mode flush-to-zero
    python3 pi/fpu.py 7F7FFFFF + 7F7FFFFF --hex   opérandes donnés en hexadécimal
    python3 pi/fpu.py 1.5 "*" 2.25            multiplication (guillemets : * est spécial pour le shell)
    python3 pi/fpu.py 1 / 3                   division
    python3 pi/fpu.py --test 10000            10 000 opérations aléatoires vérifiées
    python3 pi/fpu.py --vecteurs              les 200 vecteurs du testbench (system/sim)
    python3 pi/fpu.py --balayage              débit et erreurs de 0,5 à 8 MHz

Options : --vitesse HZ (défaut 4 MHz), --sans-reset, --push (journal sur GitHub).

Chaque résultat est comparé bit à bit (résultat ET drapeaux) au modèle de référence
fpu/fpu_model.py, et le résultat seul à numpy (float32).
"""

import argparse
import datetime
import random
import struct
import subprocess
import sys
import time
from pathlib import Path

# --------------------------------------------------------------------------
# Réglages
# --------------------------------------------------------------------------

DOSSIER_PI = Path(__file__).resolve().parent
RACINE_DEPOT = DOSSIER_PI.parent
DOSSIER_LOGS = RACINE_DEPOT / "tests" / "logs"
VECTEURS = RACINE_DEPOT / "system" / "sim" / "vecteurs.hex"

SPI_BUS, SPI_CS = 0, 0                 # /dev/spidev0.0 (CE0, broche 24 du Pi)
VITESSE_DEFAUT = 4_000_000             # Hz ; validée en simulation (testbench système)
VITESSES_BALAYAGE = [500_000, 1_000_000, 2_000_000, 4_000_000, 8_000_000]
BROCHE_RESET = 19                      # BCM19 = broche 35 du Pi -> GPIO_0_PI[1] = reset du processeur
DELAI_MAX = 0.1                        # s : au-delà, le processeur ne répond plus

# Cases de la boîte aux lettres (voir README)
CASE_A, CASE_B, CASE_CFG0, CASE_CFG1, CASE_TICKET = 0, 1, 2, 3, 4      # Pi -> processeur
CASE_RESULTAT, CASE_STATUT, CASE_ECHO = 0, 1, 2                         # processeur -> Pi

OPERATIONS = {"+": 0b00, "-": 0b01, "*": 0b10, "/": 0b11}
NOMS_OP = {0b00: "addition", 0b01: "soustraction", 0b10: "multiplication", 0b11: "division"}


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


def bits_vers_float(mot):
    return struct.unpack(">f", struct.pack(">I", mot))[0]


def float_vers_bits(x):
    return struct.unpack(">I", struct.pack(">f", x))[0]


def decrire_statut(statut):
    """[0] done, [1] inexact, [2] underflow, [3] overflow, [4] invalid, [5] busy,
    [6] division par zéro."""
    noms = [nom for bit, nom in ((4, "invalid"), (3, "overflow"), (2, "underflow"), (1, "inexact"),
                                 (6, "division par zéro")) if statut >> bit & 1]
    etat = "done" if statut & 1 else "PAS done"
    if statut >> 5 & 1:
        etat += ", busy"
    return f"{etat}, " + (", ".join(noms) if noms else "aucun drapeau")


def statut_attendu(drapeaux):
    """drapeaux = (invalid, overflow, underflow, inexact[, division par zéro])."""
    inv, ovf, unf, inx = drapeaux[:4]
    dz = drapeaux[4] if len(drapeaux) > 4 else 0
    return (dz << 6) | (inv << 4) | (ovf << 3) | (unf << 2) | (inx << 1) | 1


def charger_modele():
    """Le modèle de référence de l'équipe (fpu/fpu_model.py), bit à bit identique au RTL."""
    sys.path.insert(0, str(RACINE_DEPOT / "fpu"))
    try:
        import fpu_model
    except ImportError as e:
        sys.exit(f"Impossible de charger fpu/fpu_model.py ({e}).\n"
                 f"Si numpy manque : sudo apt install -y python3-numpy")
    return fpu_model


def attendu(modele, a, b, op, mode):
    """(résultat, statut) attendus, et résultat numpy pour comparaison."""
    if op == 0b11:                                # division
        r, fl = modele.rtl_div(a, b, mode)
        return r, statut_attendu(fl), modele.ref_div(a, b, mode)
    if op == 0b10:                                # multiplication
        r, fl = modele.rtl_mul(a, b, mode)
        return r, statut_attendu(fl), modele.ref_mul(a, b, mode)
    r, fl = modele.rtl(a, b, op, mode)            # addition / soustraction
    return r, statut_attendu(fl), modele.ref(a, b, op, mode)


# --------------------------------------------------------------------------
# Le matériel : la boîte aux lettres SPI et la broche de reset
# --------------------------------------------------------------------------

class BoiteAuxLettres:
    """Trames de 40 bits : [R/W + case] puis 32 bits de donnée (comme tests/check_pi.py)."""

    def __init__(self, vitesse):
        try:
            import spidev
        except ImportError:
            sys.exit("Module spidev absent : sudo apt install -y python3-spidev")
        self.spi = spidev.SpiDev()
        self.spi.open(SPI_BUS, SPI_CS)
        self.spi.mode = 0
        self.spi.max_speed_hz = vitesse
        self.trames = 0

    def ecrire(self, case, mot):                  # [0x80 | case, d31..24, d23..16, d15..8, d7..0]
        self.spi.xfer2([0x80 | case] + list(mot.to_bytes(4, "big")))
        self.trames += 1

    def lire(self, case):                         # [case, 0, 0, 0, 0] ; la donnée revient dans les octets 1 à 4
        recu = self.spi.xfer2([case, 0, 0, 0, 0])
        self.trames += 1
        return int.from_bytes(bytes(recu[1:5]), "big")

    def vitesse(self, hz):
        self.spi.max_speed_hz = hz

    def fermer(self):
        self.spi.close()


def reset_processeur():
    """Impulsion sur BCM19 : le processeur (et le FPU) repartent de zéro. Le protocole
    fonctionne aussi sans reset : c'est seulement pour partir d'un état propre."""
    try:
        import lgpio                              # bibliothèque par défaut de Raspberry Pi OS Bookworm
        h = lgpio.gpiochip_open(0)
        lgpio.gpio_claim_output(h, BROCHE_RESET, 0)
        lgpio.gpio_write(h, BROCHE_RESET, 1)
        time.sleep(0.001)
        lgpio.gpio_write(h, BROCHE_RESET, 0)
        lgpio.gpiochip_close(h)                   # la broche reste à 0 (et BCM19 a un pull-down)
        return "reset par lgpio"
    except ImportError:
        pass
    try:
        import RPi.GPIO as GPIO
        GPIO.setwarnings(False)
        GPIO.setmode(GPIO.BCM)
        GPIO.setup(BROCHE_RESET, GPIO.OUT, initial=GPIO.LOW)
        GPIO.output(BROCHE_RESET, GPIO.HIGH)
        time.sleep(0.001)
        GPIO.output(BROCHE_RESET, GPIO.LOW)
        return "reset par RPi.GPIO"
    except ImportError:
        return None


# --------------------------------------------------------------------------
# Le protocole, côté Pi (même déroulement que la tâche operation de system/sim/tb_systeme.sv)
# --------------------------------------------------------------------------

class FPU:
    def __init__(self, boite):
        self.boite = boite
        self.ticket = boite.lire(CASE_ECHO)       # 1. dernier ticket traité par le processeur

    def operation(self, a, b, op, mode):
        """Renvoie (résultat, statut). a et b sont les 32 bits IEEE-754 des opérandes."""
        bo = self.boite
        self.ticket = (self.ticket + 1) & 0xFFFFFFFF
        bo.ecrire(CASE_A, a)                      # 2. les données 32 bits...
        bo.ecrire(CASE_B, b)
        bo.ecrire(CASE_CFG0, op)                  #    ...les deux registres de configuration...
        bo.ecrire(CASE_CFG1, mode)
        bo.ecrire(CASE_TICKET, self.ticket)       #    ...et le ticket EN DERNIER
        debut = time.monotonic()
        while bo.lire(CASE_ECHO) != self.ticket:  # 3. attendre que le processeur publie ce ticket
            if time.monotonic() - debut > DELAI_MAX:
                raise TimeoutError(f"pas de réponse au ticket {self.ticket}")
        return bo.lire(CASE_RESULTAT), bo.lire(CASE_STATUT)   # 4. la réponse


def ouvrir(args):
    boite = BoiteAuxLettres(args.vitesse)
    info = None
    if not args.sans_reset:
        info = reset_processeur()
        if info is None:
            journal("Attention : ni lgpio ni RPi.GPIO, pas de reset (le protocole marche sans).")
        time.sleep(0.01)
    fpu = FPU(boite)
    return boite, fpu, info


# --------------------------------------------------------------------------
# Les modes du script
# --------------------------------------------------------------------------

def lire_operande(texte, en_hex):
    if en_hex:
        return int(texte, 16) & 0xFFFFFFFF
    try:
        return float_vers_bits(float(texte))
    except OverflowError:
        sys.exit(f"{texte} dépasse le plus grand float32 (3,4e38) : donne-le en hexadécimal avec --hex.")


def mode_une_operation(args, modele):
    a = lire_operande(args.a, args.hex)
    b = lire_operande(args.b, args.hex)
    op = OPERATIONS[args.op]
    mode = 1 if args.ftz else 0
    boite, fpu, info = ouvrir(args)
    trames0 = boite.trames                        # sans la trame de synchronisation
    t0 = time.perf_counter()
    res, st = fpu.operation(a, b, op, mode)
    duree = time.perf_counter() - t0
    boite.fermer()

    r_att, st_att, r_np = attendu(modele, a, b, op, mode)
    journal(f"  {bits_vers_float(a):.9g} {args.op} {bits_vers_float(b):.9g} = {bits_vers_float(res):.9g}")
    journal(f"  A = 0x{a:08X}, B = 0x{b:08X}, config 0 = {op:02b} ({NOMS_OP[op]}), "
            f"config 1 = {mode} ({'flush-to-zero' if mode else 'IEEE'})")
    journal(f"  résultat = 0x{res:08X}, statut = 0x{st:02X} : {decrire_statut(st)}")
    ok = res == r_att and st == st_att
    journal(f"  modèle fpu_model.py : 0x{r_att:08X}, statut 0x{st_att:02X} -> "
            f"{'identique' if ok else 'DIFFÉRENT'}")
    journal(f"  numpy (float32)     : 0x{r_np:08X} -> {'identique' if res == r_np else 'différent'}")
    journal(f"  ticket {fpu.ticket}, {boite.trames - trames0} trames SPI, {duree * 1e3:.2f} ms"
            + (f", {info}" if info else ""))
    return ok, "OK" if ok else "ERREUR"


def operandes_aleatoires(rng, modele):
    """Comme gen_vecteurs.py : addition, soustraction, multiplication ou division au hasard,
    avec beaucoup d'exposants extrêmes (0, 255...) et d'exposants voisins."""
    op = rng.choice([0b00, 0b01, 0b10, 0b11])
    if op == 0b10:
        a, b = modele.operandes_mul(rng)
        return a, b, op, rng.getrandbits(1)
    if op == 0b11:
        a, b = modele.operandes_div(rng)
        return a, b, op, rng.getrandbits(1)
    def x():
        e = rng.choice([0, 0, 1, 2, 3, 253, 254, 255]) if rng.random() < 0.35 else rng.randint(0, 255)
        return (rng.getrandbits(1) << 31) | (e << 23) | (rng.getrandbits(23) if rng.random() > 0.1 else 0)
    a, b = x(), x()
    if rng.random() < 0.3:
        b = (b & 0x807FFFFF) | (max(0, min(255, ((a >> 23) & 0xFF) + rng.randint(-2, 2))) << 23)
    return a, b, op, rng.getrandbits(1)


def serie(fpu, modele, operations, nom):
    """Exécute une liste (a, b, op, mode[, résultat, statut]) et compte les erreurs."""
    erreurs = ecarts_numpy = 0
    t0 = time.perf_counter()
    for v in operations:
        a, b, op, mode = v[:4]
        if len(v) == 6:
            r_att, st_att = v[4], v[5]
            r_np = None
        else:
            r_att, st_att, r_np = attendu(modele, a, b, op, mode)
        try:
            res, st = fpu.operation(a, b, op, mode)
        except TimeoutError as e:
            journal(f"  ERREUR : {e}")
            return erreurs + 1, ecarts_numpy, time.perf_counter() - t0, False
        if res != r_att or st != st_att:
            erreurs += 1
            if erreurs <= 10:
                journal(f"  ERREUR {nom} : a=0x{a:08X} b=0x{b:08X} op={op:02b} mode={mode} -> "
                        f"0x{res:08X} statut 0x{st:02X} (attendu 0x{r_att:08X} statut 0x{st_att:02X})")
        if r_np is not None and res != r_np:
            ecarts_numpy += 1
    return erreurs, ecarts_numpy, time.perf_counter() - t0, True


def mode_test(args, modele):
    rng = random.Random(args.graine)
    ops = [operandes_aleatoires(rng, modele) for _ in range(args.test)]
    boite, fpu, info = ouvrir(args)
    boite.trames = 0
    journal(f"{args.test} opérations aléatoires (graine {args.graine}), SPI à {args.vitesse / 1e6:g} MHz"
            + (f", {info}" if info else ""))
    erreurs, ecarts, duree, complet = serie(fpu, modele, ops, "test")
    boite.fermer()
    n = args.test
    journal(f"  {n} opérations en {duree:.2f} s : {n / duree:.0f} opérations/s, "
            f"{duree / n * 1e6:.0f} µs par opération, {boite.trames / n:.2f} trames SPI par opération")
    journal(f"  dont {sum(1 for v in ops if v[2] == 0)} additions, {sum(1 for v in ops if v[2] == 1)} "
            f"soustractions, {sum(1 for v in ops if v[2] == 2)} multiplications, "
            f"{sum(1 for v in ops if v[2] == 3)} divisions")
    journal(f"  écarts au modèle fpu_model.py (résultat + drapeaux) : {erreurs}")
    journal(f"  écarts à numpy (résultat seul)                     : {ecarts}")
    if ecarts and not erreurs:
        journal("  (en flush-to-zero, numpy peut différer sur un résultat juste sous le plus petit normal :"
                " voir fpu/MULTIPLICATION.md et fpu/DIVISION.md)")
    ok = complet and erreurs == 0
    return ok, f"{'OK' if ok else 'ERREUR'} : {n} opérations, {erreurs} erreur(s), {n / duree:.0f} op/s"


def mode_vecteurs(args, modele):
    mots = [int(l, 16) for l in VECTEURS.read_text().split()]
    ops = [tuple(mots[i:i + 6]) for i in range(0, len(mots), 6)]
    boite, fpu, info = ouvrir(args)
    journal(f"{len(ops)} vecteurs du testbench ({VECTEURS.relative_to(RACINE_DEPOT)}), "
            f"SPI à {args.vitesse / 1e6:g} MHz" + (f", {info}" if info else ""))
    erreurs, _, duree, complet = serie(fpu, modele, ops, "vecteur")
    boite.fermer()
    ok = complet and erreurs == 0
    journal(f"  {len(ops)} vecteurs, {erreurs} erreur(s), {duree:.2f} s")
    return ok, f"{'OK' if ok else 'ERREUR'} : {len(ops)} vecteurs, {erreurs} erreur(s)"


def mode_balayage(args, modele):
    rng = random.Random(args.graine)
    n = args.test or 1000
    boite, fpu, info = ouvrir(args)
    journal(f"Débit de bout en bout selon la vitesse SPI ({n} opérations par vitesse)"
            + (f", {info}" if info else ""))
    journal(f"  {'vitesse':>9}  {'op/s':>7}  {'µs/op':>7}  erreurs")
    tout_ok = True
    for hz in VITESSES_BALAYAGE:
        boite.vitesse(hz)
        ops = [operandes_aleatoires(rng, modele) for _ in range(n)]
        erreurs, _, duree, complet = serie(fpu, modele, ops, f"{hz / 1e6:g} MHz")
        tout_ok &= complet and erreurs == 0
        journal(f"  {hz / 1e6:>6g} MHz  {n / duree:>7.0f}  {duree / n * 1e6:>7.0f}  {erreurs}"
                + ("" if complet else "  (plus de réponse)"))
    boite.fermer()
    return tout_ok, "OK" if tout_ok else "ERREUR"


# --------------------------------------------------------------------------
# Journal et GitHub
# --------------------------------------------------------------------------

def enregistrer(resume, pousser):
    DOSSIER_LOGS.mkdir(parents=True, exist_ok=True)
    fichier = DOSSIER_LOGS / f"{datetime.datetime.now():%Y-%m-%d_%Hh%M_%S}_fpu.txt"
    fichier.write_text("\n".join(journal.lignes) + "\n", encoding="utf-8")
    print(f"Journal : {fichier.relative_to(RACINE_DEPOT)}")
    if not pousser:
        return
    chemin = str(fichier.relative_to(RACINE_DEPOT))
    git = ["git", "-C", str(RACINE_DEPOT)]
    for nom, cmd in [("ajout", git + ["add", chemin]),
                     ("commit", git + ["commit", "-m", f"Test FPU sur carte du "
                                                       f"{datetime.datetime.now():%d/%m/%Y %H:%M} : {resume}",
                                       "--", chemin]),
                     ("pull", git + ["pull", "--no-rebase", "--no-edit"]),
                     ("push", git + ["push"])]:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=60)
        if r.returncode != 0:
            print(f"Échec du {nom} :\n{(r.stdout + r.stderr).strip()}")
            return
    print("Journal enregistré sur GitHub (commit + pull + push depuis le Pi).")


def main():
    p = argparse.ArgumentParser(description="FPU de la DE0-Nano piloté en SPI (voir l'en-tête du script).")
    p.add_argument("a", nargs="?", help="opérande A")
    p.add_argument("op", nargs="?", choices=list(OPERATIONS), help="+, -, * ou /")
    p.add_argument("b", nargs="?", help="opérande B")
    p.add_argument("--hex", action="store_true", help="A et B sont donnés en hexadécimal (32 bits)")
    p.add_argument("--ftz", action="store_true", help="mode flush-to-zero (config 1 = 1)")
    p.add_argument("--test", type=int, metavar="N", help="N opérations aléatoires vérifiées")
    p.add_argument("--vecteurs", action="store_true", help="les 200 vecteurs du testbench")
    p.add_argument("--balayage", action="store_true", help="débit de 0,5 à 8 MHz (N = --test, défaut 1000)")
    p.add_argument("--graine", type=int, default=2531, help="graine du hasard (défaut 2531)")
    p.add_argument("--vitesse", type=int, default=VITESSE_DEFAUT, metavar="HZ", help="vitesse SPI (défaut 4 MHz)")
    p.add_argument("--sans-reset", action="store_true", help="ne pas remettre le processeur à zéro")
    p.add_argument("--push", action="store_true", help="enregistrer le journal sur GitHub")
    args = p.parse_args()

    modele = charger_modele()
    journal("=" * 78)
    journal(f"FPU sur DE0-Nano, {datetime.datetime.now():%d/%m/%Y %H:%M:%S}")
    journal("=" * 78)
    if args.balayage:
        ok, resume = mode_balayage(args, modele)
    elif args.vecteurs:
        ok, resume = mode_vecteurs(args, modele)
    elif args.test:
        ok, resume = mode_test(args, modele)
    elif args.a is not None and args.op is not None and args.b is not None:
        ok, resume = mode_une_operation(args, modele)
    else:
        p.print_help()
        return 2
    enregistrer(resume, args.push)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
