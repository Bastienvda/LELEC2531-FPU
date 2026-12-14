# =============================================================
# run.do - Simulation du systeme complet (etape 4) dans ModelSim
# LELEC2531 - Projet P3 FPU
#
# Utilisation : File > Change Directory > system/sim, puis dans le Transcript :
#     do run.do
# (Regenerer les vecteurs : python gen_vecteurs.py)
# =============================================================

# Repartir propre si une simulation est deja chargee
catch {quit -sim}

# Le programme du processeur : imem lit "MyProgram_Pipelined.hex" dans le dossier courant
file copy -force ../MyProgram_Pipelined.hex MyProgram_Pipelined.hex

# Compilation. -timescale : les fichiers du cours n'ont pas de `timescale alors que ceux
# du FPU en ont un ; sans cette option, vsim refuse de charger le design.
if {[file exists work]} {vdel -lib work -all}
vlib work
vlog -sv -timescale 1ns/1ps ../MyARM_Pipelined.sv ../MySPI.sv ../MyDE0_Nano.sv \
     ../../fpu/fp_addsub_pipe.sv ../../fpu/fp_mul_pipe.sv ../../fpu/fp_div_iter.sv ../../fpu/fpu_top.sv tb_systeme.sv

# Simulation : +acc garde tous les signaux visibles ; -onfinish stop garde les
# chronogrammes ouverts a la fin au lieu de fermer la simulation
vsim -voptargs=+acc -onfinish stop work.tb_systeme

# ---------- Chronogrammes ----------
configure wave -timelineunits us
configure wave -namecolwidth 190
add wave -divider "Pi (SPI)"
add wave -label CS   /tb_systeme/cs
add wave -label SCLK /tb_systeme/sclk
add wave -label MOSI /tb_systeme/mosi
add wave -label MISO /tb_systeme/miso
add wave -label ticket_Pi -radix unsigned /tb_systeme/ticket
add wave -divider "Boite aux lettres (MySPI)"
add wave -label bits_recus -radix unsigned     /tb_systeme/dut/spi_slave_instance/SPI_cnt
add wave -label registre_40b -radix hexadecimal /tb_systeme/dut/spi_slave_instance/SPI_reg
add wave -label Pi_vers_proc -radix hexadecimal /tb_systeme/dut/spi_slave_instance/mosiRAM
add wave -label proc_vers_Pi -radix hexadecimal /tb_systeme/dut/spi_slave_instance/misoRAM
add wave -divider "Processeur (bus)"
add wave -label PC        -radix hexadecimal /tb_systeme/dut/PCF
add wave -label adresse   -radix hexadecimal /tb_systeme/dut/DataAdrM
add wave -label ecriture                     /tb_systeme/dut/MemWriteM
add wave -label donnee_ecrite -radix hexadecimal /tb_systeme/dut/WriteDataM
add wave -label donnee_lue    -radix hexadecimal /tb_systeme/dut/ReadDataM
add wave -divider "FPU"
add wave -label cs_fpu                      /tb_systeme/dut/cs_fpu
add wave -label we                          /tb_systeme/dut/fpu/we
add wave -label addr   -radix unsigned      /tb_systeme/dut/fpu/addr
add wave -label entree -radix hexadecimal   /tb_systeme/dut/fpu/in_reg
add wave -label A      -radix hexadecimal   /tb_systeme/dut/fpu/a_reg
add wave -label B      -radix hexadecimal   /tb_systeme/dut/fpu/b_reg
add wave -label config0 -radix binary       /tb_systeme/dut/fpu/cfg0
add wave -label config1 -radix binary       /tb_systeme/dut/fpu/cfg1
add wave -label start_q                     /tb_systeme/dut/fpu/start_q
add wave -label p1_valid                    /tb_systeme/dut/fpu/core/p1_valid
add wave -label p2_valid                    /tb_systeme/dut/fpu/core/p2_valid
add wave -label busy                        /tb_systeme/dut/fpu/busy
add wave -label sortie -radix hexadecimal   /tb_systeme/dut/fpu/out_reg
add wave -label statut -radix binary        /tb_systeme/dut/fpu/status_reg
add wave -divider "Carte"
add wave -label LEDs -radix binary /tb_systeme/led

run -all

# Vue d'ensemble : mise a zero de la case 4, synchro, puis la premiere operation (8 trames)
wave zoom range 0us 110us
