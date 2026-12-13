# Horloge de la DE0-Nano : 50 MHz (periode 20 ns)
create_clock -name clk -period 20 [get_ports clk]
derive_clock_uncertainty

# Version pipelinee (fp_addsub_pipe, 3 etages) : chaque etage tient dans un
# cycle de 20 ns, il n'y a donc PLUS de contrainte multicycle.
# (La version multicycle, tag v-base, declarait ici setup 2 / hold 1 de
#  {a_reg b_reg cfg0 cfg1} vers {out_reg status_reg}.)
