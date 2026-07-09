# Traffic Light Controller (FSM-based, SystemVerilog)

## Overview
A 4-way intersection traffic light controller implemented as a finite state
machine in SystemVerilog. It drives North-South and East-West vehicle
signals, services pedestrian crossing requests, inserts an all-red safety
clearance interval between conflicting phases, and supports a highest-priority
emergency-vehicle override. Built as an academic/portfolio RTL project to
practice FSM design, parameterized timing, and self-checking verification.

## Features
- Moore FSM with 9 states covering NS/EW vehicle phases, pedestrian phases,
  an all-red clearance interval, and emergency override
- Emergency signal pre-empts all other traffic immediately and holds a
  minimum all-red interval before returning to normal operation
- Edge-detected, latched pedestrian requests (a button press is remembered
  even if pressed mid-phase, and serviced on the next valid opportunity)
- All phase durations are module parameters, overridable per instance
  (e.g. a testbench can shrink 5-second phases down to a few clock cycles)
- Counter register width is derived automatically (`$clog2`) from the
  largest configured phase time instead of being hardcoded
- Self-checking testbench with a directed test sequence, a randomized soak
  test, and a continuous "NS and EW are never both non-red" safety assertion

## FSM Description
| State       | Meaning                                   |
|-------------|--------------------------------------------|
| `NS_GREEN`  | North-South green, East-West red            |
| `NS_YELLOW` | North-South yellow, East-West red           |
| `ALL_RED_1` | Safety clearance before EW gets green       |
| `EW_GREEN`  | East-West green, North-South red            |
| `EW_YELLOW` | East-West yellow, North-South red           |
| `ALL_RED_2` | Safety clearance before NS gets green       |
| `PED_NS`    | All-red, North-South pedestrian WALK        |
| `PED_EW`    | All-red, East-West pedestrian WALK          |
| `EMERGENCY` | All-red, pre-empts everything, highest priority |

Normal flow: `NS_GREEN → NS_YELLOW → ALL_RED_1 → EW_GREEN → EW_YELLOW → ALL_RED_2 → NS_GREEN → ...`

A pending pedestrian request is serviced by branching out of `ALL_RED_1`
(into `PED_EW`) or `ALL_RED_2` (into `PED_NS`) instead of going straight to
the next green phase. `emergency` can pre-empt from any state and forces
`EMERGENCY` immediately; the FSM returns to `NS_GREEN` once `emergency`
deasserts and a minimum hold time has elapsed.

## Inputs and Outputs
**Inputs**
- `clk` — system clock
- `rst_n` — active-low asynchronous reset
- `ped_btn_ns`, `ped_btn_ew` — pedestrian call buttons
- `emergency` — active-high emergency vehicle sensor

**Outputs**
- `ns_light [2:0]`, `ew_light [2:0]` — one-hot encoded `{Red, Yellow, Green}`
- `ped_walk_ns`, `ped_walk_ew` — pedestrian WALK indicators

## Folder Structure
```
traffic-light-controller/
├── README.md
├── rtl/
│   └── traffic_light_controller.sv     # synthesizable design
├── sim/
│   └── traffic_light_controller_tb.sv  # self-checking testbench
└── visualization/
    └── visualization.html              # browser-based FSM/timing visualizer
```
> `PROJECT_EXPLAINED.md` is a personal interview-prep study document, kept
> locally and listed in `.gitignore` — it is intentionally not part of the
> public repo structure above.

## How to Run
Any SystemVerilog-capable simulator works. Example with Icarus Verilog:
```bash
iverilog -g2012 -o sim_out rtl/traffic_light_controller.sv sim/traffic_light_controller_tb.sv
vvp sim_out
```
Example with Verilator (lint + simulate):
```bash
verilator --binary -Wall rtl/traffic_light_controller.sv sim/traffic_light_controller_tb.sv --top-module traffic_light_controller_tb
./obj_dir/Vtraffic_light_controller_tb
```

## Simulation
The testbench overrides the real-world timing parameters (5 s, 2 s, etc.)
with small cycle counts so a full NS → EW → pedestrian → emergency cycle
runs in a few thousand clock cycles instead of tens of millions. It checks:
1. Correct state after reset
2. A full untriggered NS/EW/all-red loop
3. A pedestrian request latched mid-phase and serviced at the correct point
4. Emergency pre-emption from an arbitrary state, hold behavior, and recovery
5. A 500-cycle randomized soak test with a continuous safety assertion that
   NS and EW are never both green/yellow at the same time

A VCD waveform (`traffic_light_controller_tb.vcd`) is produced for viewing
in GTKWave or a similar tool.

## Future Improvements
- On-chip debouncing/synchronizer stage for the raw pedestrian buttons
  (currently assumed pre-debounced)
- Configurable/adaptive green time based on vehicle sensor input
- A "night flashing yellow" low-traffic mode
- A fault/watchdog state for stuck-sensor or invalid-state recovery
- Align the browser visualization's extra concepts (adaptive timing,
  anti-starvation, fault/night modes) with the RTL, or trim the
  visualization down to only what the RTL actually implements

## Technologies Used
- SystemVerilog (IEEE 1800), synthesizable RTL subset
- FSM design (Moore machine, two-process style: sequential + combinational)
- Self-checking testbench with assertions and randomized stimulus
- HTML/CSS/JavaScript for the browser-based visualizer
