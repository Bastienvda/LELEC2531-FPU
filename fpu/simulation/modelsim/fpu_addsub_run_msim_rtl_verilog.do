transcript on
if {[file exists rtl_work]} {
	vdel -lib rtl_work -all
}
vlib rtl_work
vmap work rtl_work

vlog -sv -work work +incdir+C:/GitHub/LELEC2531-FPU/fpu {C:/GitHub/LELEC2531-FPU/fpu/fpu_top.sv}
vlog -sv -work work +incdir+C:/GitHub/LELEC2531-FPU/fpu {C:/GitHub/LELEC2531-FPU/fpu/fp_addsub.sv}

vlog -sv -work work +incdir+C:/GitHub/LELEC2531-FPU/fpu {C:/GitHub/LELEC2531-FPU/fpu/fpu_top_tb.sv}
vlog -sv -work work +incdir+C:/GitHub/LELEC2531-FPU/fpu {C:/GitHub/LELEC2531-FPU/fpu/fp_addsub.sv}
vlog -sv -work work +incdir+C:/GitHub/LELEC2531-FPU/fpu {C:/GitHub/LELEC2531-FPU/fpu/fpu_top.sv}

vsim -t 1ps -L altera_ver -L lpm_ver -L sgate_ver -L altera_mf_ver -L altera_lnsim_ver -L cycloneive_ver -L rtl_work -L work -voptargs="+acc"  fpu_top_tb

add wave *
view structure
view signals
run 20 us
