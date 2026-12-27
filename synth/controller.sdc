# Time in ns. Ideal 1 MHz clock, zero external output delay, 10 fF load.
create_clock -name clk -period 1000 [get_ports clk]
set_output_delay -clock clk 0 [all_outputs]
set_load 0.010 [all_outputs]
# The five pins have no defined arrival time relative to clk. The path
# between each first and second synchroniser stage is still timed.
set_false_path -from [get_ports {ped_btn_ns ped_btn_ew emergency ns_present ew_present}]
# Reset distribution/recovery/removal are outside this pre-layout run.
set_false_path -from [get_ports rst_n]
