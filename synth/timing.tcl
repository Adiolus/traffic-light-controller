read_liberty $::env(LIBERTY)
read_verilog synth/build/$::env(PROFILE).v
link_design traffic_light_controller
read_sdc synth/controller.sdc
report_checks -path_delay max -digits 3
report_worst_slack -digits 3
exit
