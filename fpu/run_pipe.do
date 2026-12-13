# =============================================================
# run_pipe.do - Test d'equivalence du coeur pipeline (P3) dans ModelSim
# LELEC2531 - Projet P3 FPU
#
# Utilisation : File > Change Directory > fpu, puis dans le Transcript :
#     do run_pipe.do
#
# Lecture des chronogrammes (fenetre affichee a la fin) : a chaque cycle,
# TROIS calculs differents sont en route en meme temps :
#   - "entree" : le calcul n qui entre dans l'etage 1 ;
#   - "R1"     : le calcul n-1, deja aligne (etage 2) ;
#   - "R2"     : le calcul n-2, deja additionne (etage 3) ;
# et "resultat" est celui du calcul n-2, egal a "attendu" (le coeur
# combinatoire, retarde de 2 fronts).
# =============================================================

catch {quit -sim}
if {[file exists work]} {vdel -lib work -all}
vlib work
vlog -sv fp_addsub.sv fp_addsub_pipe.sv fp_addsub_pipe_tb.sv
vsim -voptargs=+acc -onfinish stop work.fp_addsub_pipe_tb

configure wave -timelineunits ns
configure wave -namecolwidth 170
add wave -label clk /fp_addsub_pipe_tb/clk
add wave -divider "Entree (etage 1)"
add wave -label valid_in /fp_addsub_pipe_tb/valid_in
add wave -label A -radix hexadecimal /fp_addsub_pipe_tb/a
add wave -label B -radix hexadecimal /fp_addsub_pipe_tb/b
add wave -label sub /fp_addsub_pipe_tb/sub
add wave -label ftz /fp_addsub_pipe_tb/ftz
add wave -divider "R1 (etage 2)"
add wave -label p1_valid /fp_addsub_pipe_tb/dut/p1_valid
add wave -label p1_exposant -radix unsigned /fp_addsub_pipe_tb/dut/p1_exp_big
add wave -label p1_petite_alignee -radix hexadecimal /fp_addsub_pipe_tb/dut/p1_small_aligned
add wave -label p1_ftz /fp_addsub_pipe_tb/dut/p1_ftz
add wave -divider "R2 (etage 3)"
add wave -label p2_valid /fp_addsub_pipe_tb/dut/p2_valid
add wave -label p2_somme -radix hexadecimal /fp_addsub_pipe_tb/dut/p2_mant_sum
add wave -label p2_zeros_tete -radix unsigned /fp_addsub_pipe_tb/dut/p2_lz
add wave -label p2_ftz /fp_addsub_pipe_tb/dut/p2_ftz
add wave -divider "Sortie"
add wave -label valid_out /fp_addsub_pipe_tb/valid_out
add wave -label resultat -radix hexadecimal /fp_addsub_pipe_tb/result
add wave -label attendu  -radix hexadecimal /fp_addsub_pipe_tb/e2_r
add wave -label flags -radix binary /fp_addsub_pipe_tb/flags

run -all
wave zoom range 60ns 260ns
