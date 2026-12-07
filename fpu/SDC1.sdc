create_clock -name clk -period 20 [get_ports clk]
derive_clock_uncertainty
set_multicycle_path -setup 2 -from [get_registers {a_reg[*] b_reg[*] cfg0[*]}] -to [get_registers {out_reg[*] cfg1[*]}]
set_multicycle_path -hold  1 -from [get_registers {a_reg[*] b_reg[*] cfg0[*]}] -to [get_registers {out_reg[*] cfg1[*]}]