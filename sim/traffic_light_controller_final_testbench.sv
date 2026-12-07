// =============================================================================
// Testbench   : traffic_light_controller_tb
// Purpose     : Directed + randomized self-checking test of
//               traffic_light_controller. Overrides the real-world timing
//               parameters with small cycle counts so the full NS/EW/PED/
//               EMERGENCY cycle can be exercised in a few thousand cycles
//               instead of tens of millions.
// =============================================================================
`timescale 1ns/1ps

module traffic_light_controller_tb;

    // -------------------------------------------------------------------
    // Fast-simulation timing (same ratios as the real design, scaled down)
    // -------------------------------------------------------------------
    localparam int NS_GREEN_TIME  = 20;
    localparam int NS_YELLOW_TIME = 8;
    localparam int EW_GREEN_TIME  = 20;
    localparam int EW_YELLOW_TIME = 8;
    localparam int ALL_RED_TIME   = 4;
    localparam int PED_WALK_TIME  = 16;
    localparam int EMERGENCY_TIME = 12;

    logic       clk;
    logic       rst_n;
    logic       ped_btn_ns, ped_btn_ew;
    logic       emergency;
    logic       ns_present, ew_present;
    logic [2:0] ns_light, ew_light;
    logic       ped_walk_ns, ped_walk_ew;

    int errors = 0;
    int checks = 0;

    // -------------------------------------------------------------------
    // DUT
    // -------------------------------------------------------------------
    traffic_light_controller #(
        .NS_GREEN_TIME  (NS_GREEN_TIME),
        .NS_YELLOW_TIME (NS_YELLOW_TIME),
        .EW_GREEN_TIME  (EW_GREEN_TIME),
        .EW_YELLOW_TIME (EW_YELLOW_TIME),
        .ALL_RED_TIME   (ALL_RED_TIME),
        .PED_WALK_TIME  (PED_WALK_TIME),
        .EMERGENCY_TIME (EMERGENCY_TIME),
        .ENABLE_VAC     (1)
    ) dut (
        .clk         (clk),
        .rst_n       (rst_n),
        .ped_btn_ns  (ped_btn_ns),
        .ped_btn_ew  (ped_btn_ew),
        .emergency   (emergency),
        .ns_present  (ns_present),
        .ew_present  (ew_present),
        .ns_light    (ns_light),
        .ew_light    (ew_light),
        .ped_walk_ns (ped_walk_ns),
        .ped_walk_ew (ped_walk_ew)
    );

    // 100 MHz-style clock generator (period value itself is irrelevant to
    // the FSM, only the ratio of cycles counted matters)
    initial clk = 0;
    always #5 clk = ~clk;

    // -------------------------------------------------------------------
    // Safety checker: NS and EW must never both show GREEN or YELLOW at
    // the same time. This is the single most important property of a
    // traffic light controller and is checked on every clock edge.
    // -------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst_n) begin
            checks++;
            if ((ns_light[0] || ns_light[1]) && (ew_light[0] || ew_light[1])) begin
                errors++;
                $error("[%0t] SAFETY VIOLATION: ns_light=%b ew_light=%b (both non-red)",
                        $time, ns_light, ew_light);
            end
        end
    end

    // -------------------------------------------------------------------
    // Waveform dump
    // -------------------------------------------------------------------
    initial begin
        $dumpfile("traffic_light_controller_tb.vcd");
        $dumpvars(0, traffic_light_controller_tb);
    end

    // -------------------------------------------------------------------
    // Helper tasks
    // -------------------------------------------------------------------
    task automatic reset_dut();
        rst_n      = 0;
        ped_btn_ns = 0;
        ped_btn_ew = 0;
        emergency  = 0;
        ns_present = 1;   // default: cars present on both approaches
        ew_present = 1;   // (so VAC never skips unless a test says otherwise)
        repeat (3) @(negedge clk);
        rst_n = 1;
        @(negedge clk);
    endtask

    task automatic pulse_button(ref logic btn);
        btn = 1;
        @(negedge clk);
        btn = 0;
    endtask

    task automatic run_cycles(int n);
        repeat (n) @(negedge clk);
    endtask

    task automatic check(bit cond, string msg);
        checks++;
        if (!cond) begin
            errors++;
            $error("[%0t] CHECK FAILED: %s", $time, msg);
        end
    endtask

    // -------------------------------------------------------------------
    // Test sequence
    // -------------------------------------------------------------------
    initial begin
        $display("=== traffic_light_controller_tb starting ===");

        // Test 1: reset behavior
        reset_dut();
        check(dut.current_state == dut.NS_GREEN, "state after reset must be NS_GREEN");
        check(ns_light == 3'b001, "ns_light must be GREEN right after reset");
        check(ew_light == 3'b100, "ew_light must be RED right after reset");

        // Test 2: full NS -> EW loop with no pedestrian/emergency activity
        run_cycles(NS_GREEN_TIME + 2);
        check(dut.current_state == dut.NS_YELLOW, "NS_GREEN should time out into NS_YELLOW");

        run_cycles(NS_YELLOW_TIME + 2);
        check(dut.current_state == dut.ALL_RED_1, "NS_YELLOW should time out into ALL_RED_1");
        check(ns_light == 3'b100 && ew_light == 3'b100, "both directions must be RED during ALL_RED_1");

        run_cycles(ALL_RED_TIME + 2);
        check(dut.current_state == dut.EW_GREEN, "ALL_RED_1 with no ped request should move to EW_GREEN");

        run_cycles(EW_GREEN_TIME + 2);
        check(dut.current_state == dut.EW_YELLOW, "EW_GREEN should time out into EW_YELLOW");

        run_cycles(EW_YELLOW_TIME + 2);
        check(dut.current_state == dut.ALL_RED_2, "EW_YELLOW should time out into ALL_RED_2");

        run_cycles(ALL_RED_TIME + 2);
        check(dut.current_state == dut.NS_GREEN, "ALL_RED_2 with no ped request should move to NS_GREEN");

        // Test 3: pedestrian request during EW phase gets serviced after ALL_RED_1
        reset_dut();
        run_cycles(NS_GREEN_TIME / 2);
        pulse_button(ped_btn_ew);                       // request EW crossing early
        run_cycles(NS_GREEN_TIME);                       // includes synchroniser latency
        run_cycles(NS_YELLOW_TIME + ALL_RED_TIME + 3);
        check(dut.current_state == dut.PED_EW, "latched EW pedestrian request must route through PED_EW");
        check(ped_walk_ew == 1'b1, "ped_walk_ew must assert during PED_EW");
        run_cycles(PED_WALK_TIME + 2);
        check(dut.current_state == dut.EW_GREEN, "PED_EW must hand off to EW_GREEN");

        // Test 4: emergency pre-emption from an arbitrary state, and hold
        reset_dut();
        run_cycles(3);
        emergency = 1;
        run_cycles(3);
        check(dut.current_state == dut.NS_YELLOW, "emergency must start NS clearance");
        run_cycles(NS_YELLOW_TIME + 1);
        check(dut.current_state == dut.ALL_RED_1, "yellow must end in all-red");
        run_cycles(ALL_RED_TIME + 1);
        check(dut.current_state == dut.EMERGENCY, "clearance must end in EMERGENCY");
        check(ns_light == 3'b100 && ew_light == 3'b100, "all-red required during EMERGENCY");
        run_cycles(EMERGENCY_TIME + 2);
        check(dut.current_state == dut.EMERGENCY, "must stay in EMERGENCY while signal still asserted");
        emergency = 0;
        run_cycles(3);
        check(dut.current_state == dut.NS_GREEN, "must return to NS_GREEN once emergency clears and timer expires");

        // Test 6: Vehicle Actuated Control - EW has no car, NS does -> EW phase is skipped
        reset_dut();
        ew_present = 0;                                  // nobody waiting on EW
        run_cycles(NS_GREEN_TIME + 2);
        check(dut.current_state == dut.NS_YELLOW, "VAC: NS_GREEN should still time out normally into NS_YELLOW");
        run_cycles(NS_YELLOW_TIME + 2);
        check(dut.current_state == dut.ALL_RED_1, "VAC: NS_YELLOW should time out into ALL_RED_1");
        run_cycles(ALL_RED_TIME + 2);
        check(dut.current_state == dut.NS_GREEN,
              "VAC: with ew_present=0 and ns_present=1, ALL_RED_1 should skip straight back to NS_GREEN");

        // Test 7: VAC does not skip when a pedestrian request is pending,
        // even if the vehicle sensor for that direction is empty
        reset_dut();
        ew_present = 0;
        run_cycles(NS_GREEN_TIME / 2);
        pulse_button(ped_btn_ew);
        run_cycles(NS_GREEN_TIME);
        run_cycles(NS_YELLOW_TIME + ALL_RED_TIME + 3);
        check(dut.current_state == dut.PED_EW,
              "VAC: a pending pedestrian request must win over a VAC skip");

        // Test 8: with ENABLE_VAC's effect disabled by tying both sensors
        // high, behavior must be identical to the original fixed-timer flow
        reset_dut();
        run_cycles(NS_GREEN_TIME + 2);
        check(dut.current_state == dut.NS_YELLOW, "VAC tied high: normal NS_GREEN timeout unaffected");
        run_cycles(NS_YELLOW_TIME + ALL_RED_TIME + 4);
        check(dut.current_state == dut.EW_GREEN, "VAC tied high: ALL_RED_1 proceeds to EW_GREEN as before");

        // Test 9: randomized soak test with the safety checker running
        reset_dut();
        for (int i = 0; i < 500; i++) begin
            if ($urandom_range(0, 20) == 0) pulse_button(ped_btn_ns);
            if ($urandom_range(0, 20) == 0) pulse_button(ped_btn_ew);
            if ($urandom_range(0, 30) == 0) ns_present = ~ns_present;
            if ($urandom_range(0, 30) == 0) ew_present = ~ew_present;
            if ($urandom_range(0, 100) == 0) begin
                emergency = 1;
                run_cycles($urandom_range(1, 15));
                emergency = 0;
            end
            @(negedge clk);
        end

        // -------------------------------------------------------------
        $display("=== traffic_light_controller_tb finished: %0d checks, %0d errors ===",
                  checks, errors);
        if (errors == 0)
            $display("*** TEST PASSED ***");
        else
            $display("*** TEST FAILED (%0d errors) ***", errors);

        $finish;
    end

endmodule
