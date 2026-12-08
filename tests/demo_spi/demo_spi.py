#!/usr/bin/env python3
"""
Démo SPI : Raspberry Pi <-> DE0-Nano (sans processeur)

Format d'un échange SPI (40 bits = 5 octets, le premier octet part en premier) :

    octet 0      : R/W  0  0  0  A3 A2 A1 A0     R/W = 1 -> le Pi ÉCRIT
    octets 1 à 4 : 32 bits de données

Le SPI est full-duplex : pendant que le Pi envoie ses 5 octets sur MOSI,
le FPGA en renvoie 5 en même temps sur MISO. Il place le registre demandé
dans les octets 1 à 4 de sa réponse (l'octet 0 de la réponse vaut 0).

Utilisation (depuis la racine du dépôt) :
    python3 tests/demo_spi/demo_spi.py write 0x55   ->  les LEDs affichent 01010101
    python3 tests/demo_spi/demo_spi.py read         ->  boutons, interrupteurs, LEDs + 1
    python3 tests/demo_spi/demo_spi.py loop         ->  ping-pong Pi <-> FPGA : les LEDs comptent
                                                        (maintenir KEY0 enfoncé = pause, Ctrl+C = stop)
"""

import sys
import time
import spidev

spi = spidev.SpiDev()
spi.open(0, 0)              # bus SPI 0, chip select CE0 (broche 24 du Pi)
spi.max_speed_hz = 500000   # 500 kHz : un bit toutes les 2 µs


def en_bits(octets):
    """[0x80, 0x55] -> '10000000 01010101' : pour VOIR ce qui circule sur les fils."""
    return " ".join(f"{o:08b}" for o in octets)


def echange(ecriture, adresse, donnee=0, bavard=True):
    """Un échange SPI complet. Renvoie le mot de 32 bits reçu du FPGA."""
    octet0 = (ecriture << 7) | (adresse & 0x0F)
    envoye = [octet0] + list(donnee.to_bytes(4, "big"))
    # xfer2 réécrit la liste qu'on lui passe avec les octets reçus :
    # on lui donne une copie pour pouvoir afficher ce qui a vraiment été envoyé.
    recu = spi.xfer2(list(envoye))      # envoie ET reçoit en même temps
    if bavard:
        sens = "écriture" if ecriture else "lecture"
        print(f"Pi   -> FPGA (MOSI) : {en_bits(envoye)}   ({sens}, registre {adresse})")
        print(f"FPGA -> Pi   (MISO) : {en_bits(recu)}")
    return int.from_bytes(bytes(recu[1:5]), "big")


def decode(mot):
    """Découpe le mot renvoyé par le FPGA en ses champs."""
    return {
        "signature": mot >> 16,          # [31:16]
        "key1": (mot >> 13) & 1,         # [13]
        "key0": (mot >> 12) & 1,         # [12]
        "sw": (mot >> 8) & 0xF,          # [11:8]
        "led_plus_1": mot & 0xFF,        # [7:0]
    }


def afficher(champs):
    print(f"  signature  : 0x{champs['signature']:04X}  (0xCAFE = c'est bien le FPGA qui répond)")
    print(f"  boutons    : KEY1 = {champs['key1']}   KEY0 = {champs['key0']}   (1 = appuyé)")
    print(f"  switches   : {champs['sw']:04b}")
    print(f"  LEDs + 1   : {champs['led_plus_1']}  (calculé par le FPGA)")


def main():
    commande = sys.argv[1] if len(sys.argv) > 1 else "read"

    if commande == "write":
        valeur = int(sys.argv[2], 0) & 0xFF
        echange(1, 0, valeur)
        print(f"-> LEDs = {valeur:08b}")

    elif commande == "read":
        afficher(decode(echange(0, 0)))

    elif commande == "loop":
        print("Ping-pong Pi <-> FPGA. Maintiens KEY0 pour mettre en pause, Ctrl+C pour arrêter.")
        try:
            while True:
                champs = decode(echange(0, 0, bavard=False))   # 1) le Pi lit le FPGA
                if champs["key0"]:                             # 2) le Pi réagit au bouton
                    print("  KEY0 appuyé : pause")
                else:
                    valeur = champs["led_plus_1"]              # 3) le FPGA a calculé LEDs + 1
                    echange(1, 0, valeur, bavard=False)        # 4) le Pi le réécrit
                    print(f"  FPGA a calculé {valeur:3d} -> le Pi le renvoie sur les LEDs : {valeur:08b}")
                time.sleep(0.2)
        except KeyboardInterrupt:
            print()

    else:
        print(__doc__)

    spi.close()


if __name__ == "__main__":
    main()