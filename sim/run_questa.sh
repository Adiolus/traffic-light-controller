#!/usr/bin/env bash
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
out=${OUT_DIR:-"$root/sim/questa-results"}
mkdir -p "$out"
cd "$out"
for tool in vlib vlog vsim vcover; do
    command -v "$tool" >/dev/null || { echo "Missing Questa executable: $tool" >&2; exit 127; }
done
if [[ ! -d work ]]; then vlib work; fi
vlog -sv "$root"/rtl/*.sv "$root"/sim/*.sv
for mode in 1 0; do
    databases=()
    for seed in 1 17 2026; do
        db="mode${mode}-seed${seed}.ucdb"
        vsim -c -coverage -assertcover -voptargs=+acc -onfinish stop traffic_light_controller_tb \
            -gEMERG_YELLOW_FIRST="$mode" "+SEED=$seed" -l "mode${mode}-seed${seed}.log" \
            -do "onerror {quit -code 1}; run -all; if {[examine -radix decimal sim:/traffic_light_controller_tb/passed] != 1} {quit -code 1}; coverage save $db; quit -code 0"
        databases+=("$db")
    done
    vcover merge "mode${mode}.ucdb" "${databases[@]}"
    vcover report -details -cvg "mode${mode}.ucdb" >"mode${mode}-coverage.txt"
    cat "mode${mode}-coverage.txt"
done
