# =============================================================
# run_mul.do - Test du multiplieur pipeline (fp_mul_pipe) dans ModelSim
# LELEC2531 - Projet P3 FPU
#
# Utilisation : File > Change Directory > fpu (ou, si une simulation est
# chargee : quit -sim, puis cd C:/GitHub/LELEC2531-FPU/fpu), puis :
#     do run_mul.do
# Le Transcript doit finir par "MULTIPLICATION OK : identique au modele".
# Vecteurs : vecteurs_mul.hex (python gen_vecteurs_mul.py pour les regenerer).
#
# Lecture des chronogrammes (fenetre affichee a la fin) : comme pour
# l'addition, trois calculs sont en route a chaque cycle ; on voit le
# produit 48 bits dans R1, le nombre de zeros de tete et les decalages
# dans R2, et le resultat egal a l'attendu.
# =============================================================

catch {quit -sim}
if {[file exists work]} {vdel -lib work -all}
vlib work
vlog -sv fp_mul_pipe.sv fp_mul_pipe_tb.sv
vsim -voptargs=+acc -onfinish stop work.fp_mul_pipe_tb

configure wave -timelineunits ns
configure wave -namecolwidth 170
add wave -label clk /fp_mul_pipe_tb/clk
add wave -divider "Entree (etage 1)"
add wave -label valid_in /fp_mul_pipe_tb/valid_in
add wave -label A -radix hexadecimal /fp_mul_pipe_tb/a
add wave -label B -radix hexadecimal /fp_mul_pipe_tb/b
add wave -label ftz /fp_mul_pipe_tb/ftz
add wave -divider "R1 (etage 2)"
add wave -label p1_valid /fp_mul_pipe_tb/dut/p1_valid
add wave -label p1_produit -radix hexadecimal /fp_mul_pipe_tb/dut/p1_prod
add wave -label p1_somme_exposants -radix decimal /fp_mul_pipe_tb/dut/p1_esum
add wave -divider "R2 (etage 3)"
add wave -label p2_valid /fp_mul_pipe_tb/dut/p2_valid
add wave -label p2_decalage_gauche -radix unsigned /fp_mul_pipe_tb/dut/p2_shl
add wave -label p2_decalage_droite -radix unsigned /fp_mul_pipe_tb/dut/p2_shr
add wave -label p2_denormalise /fp_mul_pipe_tb/dut/p2_denorm
add wave -divider "Sortie"
add wave -label valid_out /fp_mul_pipe_tb/valid_out
add wave -label resultat -radix hexadecimal /fp_mul_pipe_tb/result
add wave -label attendu  -radix hexadecimal /fp_mul_pipe_tb/attendu
add wave -label flags -radix binary /fp_mul_pipe_tb/flags
add wave -label flags_attendus -radix binary /fp_mul_pipe_tb/flags_attendus

run -all
wave zoom range 60ns 260ns
