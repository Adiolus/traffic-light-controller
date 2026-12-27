set top traffic_light_controller
set profile $::env(PROFILE)
set lib $::env(LIBERTY)
yosys read_verilog -sv rtl/traffic_light_controller_final_design.sv
if {$profile eq "small"} {
    yosys chparam -set NS_GREEN_TIME 20 -set NS_YELLOW_TIME 8 \
        -set EW_GREEN_TIME 17 -set EW_YELLOW_TIME 6 -set ALL_RED_TIME 4 \
        -set PED_WALK_TIME 16 -set EMERGENCY_TIME 12 $top
} elseif {$profile ne "default"} {
    error "Unknown timing profile $profile"
}
yosys hierarchy -check -top $top
yosys proc
yosys select -assert-none {t:$dlatch} {t:$adlatch} {t:$dlatchsr}
yosys synth -top $top -noabc
yosys check -assert
yosys select -assert-none {t:$_*LATCH*}
puts "PASS no inferred latches ($profile)"
yosys dfflibmap -liberty $lib
yosys abc -liberty $lib
yosys clean
yosys tee -o synth/logs/$profile-stat.txt stat -liberty $lib
yosys splitnets
yosys clean -purge
yosys write_verilog -noattr -noexpr -nohex -nodec synth/build/$profile.v
