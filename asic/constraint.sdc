# Timing constraints for otter_core_asic.
#
# The memories sit outside the block. A real memory uses part of the cycle,
# so the I/O paths get a fifth of the period each way. The clock period is
# passed in from config.mk so a run can sweep it.

set clk_period [expr {[info exists ::env(CLOCK_PERIOD_NS)] ? $::env(CLOCK_PERIOD_NS) : 10.0}]
set io_delay [expr {$clk_period * 0.2}]

create_clock -name clk -period $clk_period [get_ports CLK]

set data_inputs [lsearch -inline -all -not -exact [all_inputs] [get_ports CLK]]
set_input_delay $io_delay -clock clk $data_inputs
set_output_delay $io_delay -clock clk [all_outputs]
