# Traffic Light Controller (FSM-based, SystemVerilog)

## Overview
A 4-way intersection traffic light controller implemented as a finite state
machine in SystemVerilog. It drives North-South and East-West vehicle
signals, services pedestrian crossing requests, inserts an all-red safety
clearance interval between conflicting phases, supports a highest-priority
emergency-vehicle override, and optionally skips a direction's green phase
entirely if no vehicle is waiting there (Vehicle Actuated Control). Built as
an academic/portfolio RTL project to practice FSM design, parameterized
timing, and self-checking verification.

## Features
- Moore FSM with 9 states covering NS/EW vehicle phases, pedestrian phases,
  an all-red clearance interval, and emergency override
- A synchronised emergency request takes priority and holds a
  minimum all-red interval before returning to normal operation
- Edge-detected, latched pedestrian requests (a button press is remembered
  even if pressed mid-phase, and serviced on the next valid opportunity)
- Vehicle Actuated Control (VAC): if a direction has no car sensed
  (`ns_present`/`ew_present` low) when it would normally get the next green,
  that phase is skipped in favor of the other direction. Disabled with the
  `ENABLE_VAC` parameter, which also makes it safe to tie both sensor inputs
  off if no vehicle detectors are wired up
- A pending pedestrian request always takes priority over a VAC skip
- All phase durations are module parameters, overridable per instance
  (e.g. a testbench can shrink 5-second phases down to a few clock cycles)
- Counter register width is derived automatically (`$clog2`) from the
  largest configured phase time instead of being hardcoded
- Self-checking testbench with a directed test sequence, dedicated VAC test
  cases, a randomized soak test, and a procedural light-conflict check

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
the next green phase. If no pedestrian is waiting and VAC is enabled, the
same branch point checks whether the *next* direction actually has a car
present (`ns_present`/`ew_present`); if not, that direction's green phase is
skipped and the other direction gets green immediately instead.

With `EMERG_YELLOW_FIRST=1` (default), a synchronised emergency arriving
during green starts that approach's yellow interval, followed by its all-red
clearance and then EMERGENCY. A request during yellow or clearance finishes
the remaining interval. A request during WALK enters EMERGENCY on the next
clock. A sampled pulse is remembered through clearance. With
`EMERG_YELLOW_FIRST=0`, every state goes directly to the all-red EMERGENCY
state on the next clock after synchronisation. Both modes hold EMERGENCY
until the input clears and the minimum hold has elapsed, then resume NS green.

## Inputs and Outputs
**Inputs**
- `clk` — system clock
- `rst_n` — active-low asynchronous reset
- `ped_btn_ns`, `ped_btn_ew` — pedestrian call buttons
- `emergency` — active-high emergency vehicle sensor
- `ns_present`, `ew_present` — active-high vehicle sensors, used by VAC to
  decide whether to skip an empty direction's green phase

**Outputs**
- `ns_light [2:0]`, `ew_light [2:0]` — one-hot encoded `{Red, Yellow, Green}`
- `ped_walk_ns`, `ped_walk_ew` — pedestrian WALK indicators

## Folder Structure
```
traffic-light-controller/
├── README.md
├── rtl/
│   └── traffic_light_controller_final_design.sv     # synthesizable design
├── sim/
│   └── traffic_light_controller_final_testbench.sv  # self-checking testbench
└── visualization/
    └── visualization.html                           # browser-based FSM/timing visualizer
```

## Simulation
The testbench overrides the real-world timing parameters (5 s, 2 s, etc.)
with small cycle counts so a full NS → EW → pedestrian → emergency cycle
runs in a few thousand clock cycles instead of tens of millions. It checks:
1. Correct state after reset
2. A full untriggered NS/EW/all-red loop
3. A pedestrian request latched mid-phase and serviced at the correct point
4. Emergency pre-emption from an arbitrary state, hold behavior, and recovery
5. VAC skipping an empty direction's green phase
6. A pending pedestrian request winning over a VAC skip
7. VAC tied high behaving identically to the original fixed-timer flow
8. A 500-cycle randomized soak test (also randomizing the vehicle-present
   signals) with a continuous safety check that NS and EW are never both
   green/yellow at the same time
## Technologies Used
- SystemVerilog (IEEE 1800), synthesizable RTL subset
- FSM design (Moore machine, two-process style: sequential + combinational)
- Self-checking testbench with randomized stimulus
- HTML/CSS/JavaScript for the browser-based visualizer
