# Horloge de la DE0-Nano : 50 MHz (periode 20 ns)
create_clock -name clk -period 20 [get_ports clk]
derive_clock_uncertainty

# Calcul multicycle (fpu_top, LATENCY = 2) : les chemins qui partent des operandes
# (a_reg, b_reg) et de la configuration (cfg0 = commande, cfg1 = mode) et qui
# traversent fp_addsub ont 2 periodes (40 ns) pour arriver dans le registre de
# sortie et dans le statut. C'est valable parce que fpu_top ignore toute ecriture
# dans cfg0 et cfg1 pendant le calcul (busy = 1).
set_multicycle_path -setup 2 -from [get_registers {a_reg[*] b_reg[*] cfg0[*] cfg1[*]}] -to [get_registers {out_reg[*] status_reg[*]}]
set_multicycle_path -hold  1 -from [get_registers {a_reg[*] b_reg[*] cfg0[*] cfg1[*]}] -to [get_registers {out_reg[*] status_reg[*]}]
