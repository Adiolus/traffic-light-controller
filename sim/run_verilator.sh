#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=${OUT_DIR:-"$PWD/sim/verilator-results"}
mkdir -p "$out"
out=$(cd "$out" && pwd)
for mode in 1 0; do
    build="$out/build-$mode"
    verilator --binary --timing --trace --assert --timescale 1ns/1ps -j 3 \
        --top-module traffic_light_controller_tb "-GEMERG_YELLOW_FIRST=1'b$mode" \
        --Mdir "$build" rtl/*.sv sim/traffic_light_{controller_final_testbench,properties}.sv
    for seed in 1 17 2026; do
        "$build/Vtraffic_light_controller_tb" "+SEED=$seed" \
            "+SAMPLES=$out/m$mode-s$seed.samples" | tee "$out/m$mode-s$seed.log"
    done
done
python3 sim/report_samples.py "$out"
