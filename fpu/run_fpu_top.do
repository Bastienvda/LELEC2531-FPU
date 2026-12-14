# =============================================================
# run_fpu_top.do - Les tests de fpu_top (addition, soustraction, multiplication, division)
# LELEC2531 - Projet P3 FPU
#
# Utilisation : File > Change Directory > fpu, puis dans le Transcript :
#     do run_fpu_top.do
# Le bilan s'affiche a la fin : "Bilan : 66 OK, 0 ERREUR(S)".
# Les chronogrammes montrent le bit valid qui avance d'un etage par cycle
# (start_q -> p1_valid -> p2_valid -> done), a la place de l'ancien compteur.
# =============================================================

catch {quit -sim}
if {[file exists work]} {vdel -lib work -all}
vlib work
vlog -sv fp_addsub_pipe.sv fp_mul_pipe.sv fp_div_iter.sv fpu_top.sv fpu_top_tb.sv
vsim -voptargs=+acc -onfinish stop work.fpu_top_tb

configure wave -timelineunits ns
configure wave -namecolwidth 170
add wave -label clk /fpu_top_tb/clk
add wave -divider "Bus (processeur)"
add wave -label we /fpu_top_tb/we
add wave -label addr -radix unsigned /fpu_top_tb/addr
add wave -label wdata -radix hexadecimal /fpu_top_tb/wdata
add wave -label rdata -radix hexadecimal /fpu_top_tb/rdata
add wave -divider "FPU"
add wave -label A -radix hexadecimal /fpu_top_tb/dut/a_reg
add wave -label B -radix hexadecimal /fpu_top_tb/dut/b_reg
add wave -label config0 -radix binary /fpu_top_tb/dut/cfg0
add wave -label config1 -radix binary /fpu_top_tb/dut/cfg1
add wave -divider "Le calcul avance d'un etage par cycle"
add wave -label start_q  /fpu_top_tb/dut/start_q
add wave -label p1_valid /fpu_top_tb/dut/core/p1_valid
add wave -label p2_valid /fpu_top_tb/dut/core/p2_valid
add wave -label busy     /fpu_top_tb/dut/busy
add wave -label sortie -radix hexadecimal /fpu_top_tb/dut/out_reg
add wave -label statut -radix binary /fpu_top_tb/dut/status_reg

run -all
wave zoom range 0ns 400ns
