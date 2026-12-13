#**************************************************************
# This .sdc file is created by Terasic Tool.
# Users are recommended to modify this file to match users logic.
#**************************************************************

#**************************************************************
# Create Clock
#**************************************************************
create_clock -period 20 [get_ports CLOCK_50]

#**************************************************************
# Create Generated Clock
#**************************************************************
derive_pll_clocks



#**************************************************************
# Set Clock Latency
#**************************************************************



#**************************************************************
# Set Clock Uncertainty
#**************************************************************
derive_clock_uncertainty



#**************************************************************
# Set Input Delay
#**************************************************************



#**************************************************************
# Set Output Delay
#**************************************************************



#**************************************************************
# Set Clock Groups
#**************************************************************



#**************************************************************
# Set False Path
#**************************************************************



#**************************************************************
# Set Multicycle Path
#**************************************************************
# FPU (fpu_top, LATENCY = 2) : les chemins qui partent des operandes (a_reg,
# b_reg) et de la configuration (cfg0 = commande, cfg1 = mode) et qui traversent
# fp_addsub ont 2 periodes (40 ns) pour arriver dans le registre de sortie et
# dans le statut. Valable parce que fpu_top ignore toute ecriture dans cfg0 et
# cfg1 pendant le calcul (busy = 1). Meme contrainte que fpu/SDC1.sdc, avec le
# chemin hierarchique de l'instance (fpu_top:fpu).
set_multicycle_path -setup 2 -from [get_registers {fpu_top:fpu|a_reg[*] fpu_top:fpu|b_reg[*] fpu_top:fpu|cfg0[*] fpu_top:fpu|cfg1[*]}] -to [get_registers {fpu_top:fpu|out_reg[*] fpu_top:fpu|status_reg[*]}]
set_multicycle_path -hold  1 -from [get_registers {fpu_top:fpu|a_reg[*] fpu_top:fpu|b_reg[*] fpu_top:fpu|cfg0[*] fpu_top:fpu|cfg1[*]}] -to [get_registers {fpu_top:fpu|out_reg[*] fpu_top:fpu|status_reg[*]}]



#**************************************************************
# Set Maximum Delay
#**************************************************************



#**************************************************************
# Set Minimum Delay
#**************************************************************



#**************************************************************
# Set Input Transition
#**************************************************************



#**************************************************************
# Set Load
#**************************************************************



