# =============================================================
# run_div.do - Test du diviseur iteratif (fp_div_iter) dans ModelSim
# LELEC2531 - Projet P3 FPU
#
# Utilisation : File > Change Directory > fpu (ou, si une simulation est
# chargee : quit -sim, puis cd C:/GitHub/LELEC2531-FPU/fpu), puis :
#     do run_div.do
# Le Transcript doit finir par "DIVISION OK : identique au modele"
# (environ 3 000 divisions de 30 cycles : la simulation prend un moment).
# Vecteurs : vecteurs_div.hex (python gen_vecteurs_div.py pour les regenerer).
#
# Lecture des chronogrammes (fenetre affichee a la fin) : la premiere
# division, 6 / 2. On voit la machine d'etats passer par NORMALISE, puis
# 26 cycles DIVISE ou le quotient se construit bit apres bit (le reste
# diminue a chaque bit a 1), puis DECALE et ARRONDI, ou valid_out vaut 1
# et le resultat 40400000 (= 3) est egal a l'attendu. Pendant le calcul,
# valid_in fait des impulsions avec des entrees quelconques : elles sont
# ignorees.
# =============================================================

catch {quit -sim}
if {[file exists work]} {vdel -lib work -all}
vlib work
vlog -sv fp_div_iter.sv fp_div_iter_tb.sv
vsim -voptargs=+acc -onfinish stop work.fp_div_iter_tb

configure wave -timelineunits ns
configure wave -namecolwidth 170
add wave -label clk /fp_div_iter_tb/clk
add wave -divider "Entree (etape 1)"
add wave -label valid_in /fp_div_iter_tb/valid_in
add wave -label A -radix hexadecimal /fp_div_iter_tb/a
add wave -label B -radix hexadecimal /fp_div_iter_tb/b
add wave -label ftz /fp_div_iter_tb/ftz
add wave -label busy /fp_div_iter_tb/busy
add wave -divider "Machine d'etats"
add wave -label etat /fp_div_iter_tb/dut/etat
add wave -label compteur -radix unsigned /fp_div_iter_tb/dut/cpt
add wave -divider "Division (etape 3)"
add wave -label diviseur -radix hexadecimal /fp_div_iter_tb/dut/d2_div
add wave -label reste -radix hexadecimal /fp_div_iter_tb/dut/rem
add wave -label quotient -radix binary /fp_div_iter_tb/dut/quo
add wave -label exposant -radix decimal /fp_div_iter_tb/dut/d2_eq
add wave -label decalage_droite -radix unsigned /fp_div_iter_tb/dut/d3_shr
add wave -divider "Sortie (etape 5)"
add wave -label valid_out /fp_div_iter_tb/valid_out
add wave -label resultat -radix hexadecimal /fp_div_iter_tb/result
add wave -label attendu  -radix hexadecimal /fp_div_iter_tb/attendu
add wave -label flags -radix binary /fp_div_iter_tb/flags
add wave -label div_zero /fp_div_iter_tb/div_zero
add wave -label flags_attendus -radix binary /fp_div_iter_tb/flags_attendus

run -all
wave zoom range 40ns 760ns
