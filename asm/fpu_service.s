@ =============================================================
@ fpu_service.s - Programme du processeur : service FPU pour le Pi
@ LELEC2531 - Projet P3 FPU
@
@ Le processeur tourne en boucle : il attend une requete du Pi dans la boite
@ aux lettres SPI, la confie au FPU, puis depose la reponse pour le Pi.
@
@ Boite aux lettres, Pi -> processeur (le processeur lit avec LDR) :
@   0x400 case 0 : A (32 bits)
@   0x404 case 1 : B (32 bits)
@   0x408 case 2 : config 0, operation [1:0] (00 = A + B, 01 = A - B, 10 = A x B, 11 = A / B)
@   0x40C case 3 : config 1, mode [0] (1 = flush-to-zero, 0 = IEEE)
@   0x410 case 4 : ticket, ecrit EN DERNIER par le Pi
@ Boite aux lettres, processeur -> Pi (le processeur ecrit avec STR) :
@   0x400 case 0 : resultat
@   0x404 case 1 : statut du FPU ([0] done, [4:1] flags, [5] busy, [6] division par zero)
@   0x408 case 2 : ticket traite, ecrit EN DERNIER par le processeur
@ FPU : 0x600 entree, 0x604 config 0, 0x608 config 1, 0x60C sortie, 0x610 statut
@ LEDs : 0x500 (octet bas du dernier ticket traite)
@
@ Regle du ticket : chacun ecrit son ticket en dernier. Quand l'autre voit
@ le nouveau ticket, tout le reste est deja en place.
@ Ce processeur ne connait que ADD, SUB, AND, ORR, LDR, STR et B :
@ pas de CMP (on compare avec SUBS dans un registre brouillon), pas de MOV
@ (on copie avec ADD #0), immediats de 0 a 255.
@
@ Registres : R0 = 0 (base des adresses), R8 = dernier ticket traite,
@ R9 = ticket lu, R1 = A, R2 = B, R3 = operation, R4 = mode,
@ R5 = commande du FPU, R6 = statut, R7 = resultat, R10 = brouillon.
@ =============================================================

.text
.balign 4
.global main

        B main
.balign 128

main:
        SUB  R0, R15, R15       @ R0 = 0
        LDR  R8, [R0, #0x410]   @ le ticket deja present est considere comme traite :
        STR  R8, [R0, #0x408]   @ on le publie, le Pi repartira de ce numero + 1
        STR  R8, [R0, #0x500]   @ (aucune vieille requete n'est rejouee au redemarrage)

attente:
        LDR  R9, [R0, #0x410]   @ ticket du Pi
        SUBS R10, R9, R8        @ meme ticket que le dernier traite ?
        BEQ  attente            @ oui : rien de neuf, on relit

        ADD  R8, R9, #0         @ nouvelle requete : on retient son ticket
        LDR  R1, [R0, #0x400]   @ A
        LDR  R2, [R0, #0x404]   @ B
        LDR  R3, [R0, #0x408]   @ operation (config 0)
        LDR  R4, [R0, #0x40C]   @ mode (config 1)

        STR  R4, [R0, #0x608]   @ FPU config 1 = mode
        STR  R1, [R0, #0x600]   @ FPU entree = A
        ADD  R5, R0, #4         @ commande load_a
        STR  R5, [R0, #0x604]
        STR  R2, [R0, #0x600]   @ FPU entree = B
        AND  R3, R3, #3         @ on ne garde que l'operation [1:0]
        ORR  R5, R3, #24        @ commande op | load_b | start
        STR  R5, [R0, #0x604]

calcul:
        LDR  R6, [R0, #0x610]   @ statut du FPU
        ANDS R10, R6, #1        @ done ?
        BEQ  calcul             @ pas encore : on relit

        LDR  R7, [R0, #0x60C]   @ resultat
        STR  R7, [R0, #0x400]   @ case 0 : resultat pour le Pi
        STR  R6, [R0, #0x404]   @ case 1 : statut pour le Pi
        STR  R8, [R0, #0x408]   @ case 2 : ticket traite, EN DERNIER
        STR  R8, [R0, #0x500]   @ LEDs : octet bas du ticket
        B    attente
.end
