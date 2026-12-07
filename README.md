# Traffic light controller

A SystemVerilog Moore FSM controls a four-way intersection. Each three-bit vehicle output is one-hot in the order `{red, yellow, green}`. WALK can be active on one crosswalk while both vehicle signals show red. Active-low asynchronous reset selects NS green, clears both requests, and clears all synchroniser stages.

## Inputs, timing, and service

Each of `emergency`, `ns_present`, `ew_present`, `ped_btn_ns`, and `ped_btn_ew` has its own two-flop synchroniser. For a stable input first sampled at edge 1, the second stage updates at edge 2. The FSM or button latch can act on that sample at edge 3. Short pulses must span a sampling edge to be captured. Mechanical button debounce is external.

The normal vehicle sequence is NS green → NS yellow → all-red 1 → EW green → EW yellow → all-red 2. It then repeats. The existing timer convention is inclusive. A phase entered with counter zero spends `TIME + 1` clocks there before a normal timed exit. The timer saturates at its limit during a long emergency.

- A synchronised rising button edge queues one request per direction. Repeated edges before service coalesce. Entering WALK consumes that request. A fresh press during WALK can queue another visit. Holding a button high produces one request.
- All-red 1 can grant EW WALK and all-red 2 can grant NS WALK. Each WALK normally exits to its direction’s green.
- With `ENABLE_VAC=1`, an empty approach can be skipped if only the other approach has demand. A pending pedestrian request keeps its route to the necessary clearance state open. Two empty sensors preserve alternation. Set `ENABLE_VAC=0` for fixed vehicle sequencing.

### Emergency policy

| State when the synchronised request is sampled | Default `EMERG_YELLOW_FIRST=1` | Legacy `EMERG_YELLOW_FIRST=0` |
|---|---|---|
| Either green | Enter that direction’s yellow, complete all-red clearance, then enter EMERGENCY | Enter EMERGENCY on the next state update |
| Either yellow | Finish the current yellow and all-red clearance | Enter EMERGENCY on the next state update |
| Either all-red clearance | Finish the current clearance | Enter EMERGENCY on the next state update |
| Either WALK | End WALK and enter EMERGENCY | End WALK and enter EMERGENCY |
| EMERGENCY | Hold both lights red | Hold both lights red |

A captured one-cycle pulse completes the emergency sequence. Both modes release to NS green when the synchronised level is low and the minimum emergency interval has expired. Queued pedestrian requests survive pre-emption.

## Verification

The testbench drives inputs away from the active clock edge. A separate model samples the external pins, maintains its own request queue and countdown, and predicts the phase and outputs at every rising edge. After sequential updates settle, it checks phase, outputs, requests, and synchroniser values.

Nine numbered tests cover reset and a normal loop, simultaneous buttons, a held button, new requests during WALK, emergency in each of the nine states, a one-cycle emergency pulse, empty and single-sided vehicle demand, mid-operation reset, and 20,000 random cycles per seed. Both emergency policies run with seeds 1, 17, and 2026. Failures print the seed.

The bound checker has concurrent assertions and scenario covers. These are simulation checks sampled on the rising edge and disabled during reset.

| Property | What it checks |
|---|---|
| P1 | The two vehicle directions never both show a non-red signal. |
| P2 | Either WALK requires both lights red. |
| P3 | The WALK outputs are mutually exclusive. |
| P4 | Each yellow exits to red and cannot last beyond its configured duration. |
| P5 | From sampled synchronised emergency, both lights reach red within `max(NS_YELLOW_TIME, EW_YELLOW_TIME) + 2` clocks in default mode or one clock in legacy mode. Red persists while emergency is asserted. |
| P6 | A pending request reaches a new WALK grant within a full uninterrupted round. The bound sums both greens, both yellows, two clearances and two WALKs, plus eight clocks for inclusive timing. Emergency service takes priority and restarts the deadline on release. |
| P7 | Both light vectors are known and one-hot. |

## Results

Verilator 5.032 ran the bound assertions and cycle-by-cycle checks. The [regression transcript excerpt](sim/logs/verilator-summary.txt) records the results. The six runs completed 120,000 random cycles in total, in addition to the directed tests.

| Emergency policy | Seeds | Checks per run | Errors per run |
|---|---|---:|---:|
| Yellow first | 1, 17, 2026 | 88,457 | 0 |
| Direct | 1, 17, 2026 | 88,145 | 0 |

**Functional coverage.** The following counts come from sampling the DUT in the Verilator regression and merging the three seeds per policy. The transition audit includes dwell cycles and rejects forbidden edges. The demand cross uses two latched request bits, synchronised emergency, and two synchronised vehicle bits.

| Measured bins | Yellow first | Direct | Missing bins |
|---|---:|---:|---|
| States | 9/9 (100%) | 9/9 (100%) | None |
| Legal state pairs | 26/26 (100%) | 30/30 (100%) | None |
| Demand cross | 32/32 (100%) | 32/32 (100%) | None |

**Questa coverage is unmeasured.** The coverage module and bound checker passed slang elaboration for both policies. Questa executables were unavailable, so UCDB percentages, assertion-cover hit counts, and any Questa-specific holes are unknown.

**Synthesis and timing.** Yosys 0.52 mapped to the Sky130 HD typical 25 °C, 1.80 V library. OpenSTA 2.0.17 analysed setup at an ideal 1 MHz clock (1,000 ns period) with a 10 fF output load, zero external output delay, and pre-layout interconnect. The SDC exempts the asynchronous pins and reset from input timing while retaining the clocked paths between synchroniser stages.

| Timing parameters | Mapped cells | Flip-flops | Inferred latches | Worst setup slack |
|---|---:|---:|---:|---:|
| RTL defaults | 226 | 42 | 0 | +994.697 ns |
| Testbench durations | 110 | 24 | 0 | +996.823 ns |

Full Yosys statistics, latch checks, timing paths, and tool logs are in [synth/logs](synth/logs/). The STA figures apply to the specified library corner and constraints.

## Run from the repository root

**Verilator** requires a C++ compiler, Make, Bash and Python 3. This runs both modes, all three seeds, and the sampled-bin audit.

```sh
./sim/run_verilator.sh
```

The output directory defaults to `sim/verilator-results/`. Replay a single seed with the generated binary. Add `+VCD` to write a waveform in the working directory.

```sh
sim/verilator-results/build-1/Vtraffic_light_controller_tb +SEED=17 +VCD
```

**Questa** requires licensed `vlib`, `vlog`, `vsim` and `vcover` executables. The runner enables coverage, saves a UCDB per run, and merges and reports each emergency policy separately. The covergroup bins states, successive state pairs and the full demand cross. It marks forbidden state pairs illegal.

```sh
./sim/run_questa.sh
```

Results default to `sim/questa-results/`. Set `OUT_DIR` to choose a different directory for either simulator.

**Yosys and OpenSTA** require the matching Liberty file. The following commands use the revision and checksum from the reported runs.

```sh
rev=79e67247dd4d713a542a13510cb23fe616e6c851
lib=sky130_fd_sc_hd__tt_025C_1v80.lib
curl -fL "https://raw.githubusercontent.com/The-OpenROAD-Project/OpenROAD-flow-scripts/$rev/flow/platforms/sky130hd/lib/$lib" -o "/tmp/$lib"
echo "ec0e1067a35c8bf20b11e58d1e8ac53326067e4dac84a125cc1b917a3518d0d9  /tmp/$lib" | sha256sum -c -
LIBERTY="/tmp/$lib" ./synth/run.sh
```

The synthesis script writes mapped netlists to `synth/build/` and refreshes the reports in `synth/logs/`. Simulation uses scaled durations of 20/8 clocks for NS green/yellow, 17/6 for EW green/yellow, 4 for clearance, 16 for WALK, and 12 for the emergency hold, all subject to the inclusive timing convention above.

The original [browser visualisation](visualization/visualization.html) illustrates the project separately from the verified RTL testbench.
