@ =============================================================
@ lab5_pgcd.s - Programme de reference du Lab 5 (systeme SANS accelerateur)
@ LELEC2531 - Projet P3 FPU
@
@ PGCD de A et B par soustractions successives (algorithme d'Euclide).
@   - le Pi ecrit A dans le registre SPI 0 (adresse 0x400) et B dans le 1 (0x404),
@   - le Pi remet le processeur a zero : le programme repart du debut,
@   - le resultat est renvoye dans le registre SPI 2 (0x408) et affiche sur les LEDs (0x500).
@
@ Ce processeur ne connait que ADD, SUB, AND, ORR, LDR, STR et B (+ conditions).
@ Pas de CMP : on compare avec SUBS dans un registre "brouillon" (R3),
@ qui met a jour les drapeaux sans toucher a A et B.
@ =============================================================

.text
.balign 4
.global main

        B main
.balign 128

main:
        SUB  R0, R15, R15       @ R0 = 0 (base de toutes les adresses)
        STR  R0, [R0, #0x500]   @ eteindre les LEDs
        LDR  R1, [R0, #0x400]   @ R1 = A (registre SPI 0)
        LDR  R2, [R0, #0x404]   @ R2 = B (registre SPI 1)
        SUBS R3, R1, #0         @ A = 0 ?
        BEQ  done
        SUBS R3, R2, #0         @ B = 0 ?
        BEQ  done

loop:
        SUBS  R3, R1, R2        @ drapeaux <- A - B
        BEQ   done              @ A = B : c'est le PGCD
        SUBGT R1, R1, R2        @ A > B : A <- A - B
        SUBLT R2, R2, R1        @ A < B : B <- B - A
        B     loop

done:
        STR  R1, [R0, #0x408]   @ resultat pour le Pi (registre SPI 2)
        STR  R1, [R0, #0x500]   @ resultat sur les LEDs
fin:
        B    fin                @ on s'arrete ici
.end
