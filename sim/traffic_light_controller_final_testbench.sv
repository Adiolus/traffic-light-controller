`timescale 1ns/1ps
module traffic_light_controller_tb #(parameter bit EMERG_YELLOW_FIRST = 1);
    localparam int NS_GREEN_TIME=20, NS_YELLOW_TIME=8, EW_GREEN_TIME=17,
                   EW_YELLOW_TIME=6, ALL_RED_TIME=4, PED_WALK_TIME=16, EMERGENCY_TIME=12;
    typedef enum logic [3:0] {NS_GREEN, NS_YELLOW, ALL_RED_1, EW_GREEN, EW_YELLOW,
                              ALL_RED_2, PED_NS, PED_EW, EMERGENCY} phase_t;
    logic clk=0, rst_n, emergency, ns_present, ew_present, ped_btn_ns, ped_btn_ew;
    logic [2:0] ns_light, ew_light;
    logic ped_walk_ns, ped_walk_ew;
    always #5 clk = ~clk;

    traffic_light_controller #(
        .NS_GREEN_TIME(NS_GREEN_TIME), .NS_YELLOW_TIME(NS_YELLOW_TIME),
        .EW_GREEN_TIME(EW_GREEN_TIME), .EW_YELLOW_TIME(EW_YELLOW_TIME),
        .ALL_RED_TIME(ALL_RED_TIME), .PED_WALK_TIME(PED_WALK_TIME),
        .EMERGENCY_TIME(EMERGENCY_TIME), .EMERG_YELLOW_FIRST(EMERG_YELLOW_FIRST)
    ) dut (.*);

    int seed, checks, errors, trace_fd;
    bit passed;
    task automatic check(input logic ok, input string what);
        checks++;
        if (ok !== 1'b1) begin
            errors++;
            $fatal(1,"FAIL checks=%0d errors=%0d seed=%0d mode=%0d t=%0t %s",
                   checks,errors,seed,EMERG_YELLOW_FIRST,$time,what);
        end
    endtask

    // Independent model: sample the pins through a two-sample history,
    // count remaining ticks down, and choose a phase at each service point.
    typedef struct packed {logic urgent, ns, ew; logic [1:0] buttons;} inputs_t;
    inputs_t stage1, sampled;
    logic [1:0] last_buttons, queue_bits;
    bit clearing;
    phase_t phase;
    int remaining;
    function automatic int duration(phase_t p);
        case (p)
            NS_GREEN: return NS_GREEN_TIME;
            EW_GREEN: return EW_GREEN_TIME;
            NS_YELLOW: return NS_YELLOW_TIME;
            EW_YELLOW: return EW_YELLOW_TIME;
            ALL_RED_1, ALL_RED_2: return ALL_RED_TIME;
            PED_NS, PED_EW: return PED_WALK_TIME;
            default: return EMERGENCY_TIME;
        endcase
    endfunction

    function automatic phase_t scheduled();
        case (phase)
            NS_GREEN: return NS_YELLOW;
            EW_GREEN: return EW_YELLOW;
            NS_YELLOW: return ALL_RED_1;
            EW_YELLOW: return ALL_RED_2;
            ALL_RED_1: begin
                if (queue_bits[1]) return PED_EW;
                if (queue_bits == 0 && sampled.ns && !sampled.ew) return NS_GREEN;
                return EW_GREEN;
            end
            ALL_RED_2: begin
                if (queue_bits[0]) return PED_NS;
                if (queue_bits == 0 && sampled.ew && !sampled.ns) return EW_GREEN;
                return NS_GREEN;
            end
            PED_EW: return EW_GREEN;
            default: return NS_GREEN; // PED_NS or emergency release
        endcase
    endfunction

    always @(posedge clk or negedge rst_n) begin : predict
        phase_t dest;
        if (!rst_n) begin
            phase = NS_GREEN;
            remaining = duration(phase);
            stage1 = '0;
            sampled = '0;
            last_buttons = 0;
            queue_bits = 0;
            clearing = 0;
        end else begin
            dest = phase;
            if (remaining == 0) dest = scheduled();
            if (clearing || sampled.urgent) begin
                if (!EMERG_YELLOW_FIRST) dest = EMERGENCY;
                else case (phase)
                    NS_GREEN: dest = NS_YELLOW;
                    EW_GREEN: dest = EW_YELLOW;
                    NS_YELLOW, EW_YELLOW: ; // ordinary yellow countdown
                    ALL_RED_1, ALL_RED_2: dest = remaining == 0 ? EMERGENCY : phase;
                    default: dest = EMERGENCY;
                endcase
            end
            clearing = (clearing || sampled.urgent) && dest != EMERGENCY;
            queue_bits |= sampled.buttons & ~last_buttons;
            if (dest != phase) begin
                if (dest == PED_NS) queue_bits[0] = 0;
                if (dest == PED_EW) queue_bits[1] = 0;
                remaining = duration(dest);
            end else if (remaining > 0) remaining--;
            phase = dest;
            last_buttons = sampled.buttons;
            sampled = stage1;
            stage1 = {emergency,ns_present,ew_present,ped_btn_ew,ped_btn_ns};
        end
    end

    always @(posedge clk) begin : compare_after_nba
        logic [2:0] ns, ew;
        #1;
        ns = phase == NS_GREEN ? 3'b001 : phase == NS_YELLOW ? 3'b010 : 3'b100;
        ew = phase == EW_GREEN ? 3'b001 : phase == EW_YELLOW ? 3'b010 : 3'b100;
        check(dut.current_state === phase,
              $sformatf("expected %s got state %0d",phase.name(),dut.current_state));
        check({ns_light,ew_light,ped_walk_ns,ped_walk_ew} === {ns,ew,phase==PED_NS,phase==PED_EW},
              "Moore outputs");
        check({dut.ped_req_ew,dut.ped_req_ns} === queue_bits,"latched requests");
        check({dut.emergency_sync,dut.ns_present_sync,dut.ew_present_sync,
               dut.ped_btn_ew_sync,dut.ped_btn_ns_sync} === sampled,"input synchronisers");
        if (trace_fd != 0) $fdisplay(trace_fd,"%0d %0d %0d %0d %0d",rst_n,dut.current_state,
            {dut.ped_req_ew,dut.ped_req_ns},dut.emergency_sync,{dut.ew_present_sync,dut.ns_present_sync});
    end

    task automatic tick(int n=1);
        repeat (n) @(negedge clk);
    endtask
    task automatic reset_dut();
        rst_n=0; emergency=0; {ped_btn_ew,ped_btn_ns}=0; {ew_present,ns_present}=3;
        tick(3);
        rst_n=1;
    endtask
    task automatic buttons(logic [1:0] mask);
        {ped_btn_ew,ped_btn_ns}=mask;
        tick();
        {ped_btn_ew,ped_btn_ns}=0;
    endtask
    task automatic reach(phase_t target);
        for (int i=0; i<200; i++) begin
            if (dut.current_state == target) return;
            tick();
        end
        check(0,{"timeout waiting for ",target.name()});
    endtask

    // Private PRNG makes a seed reproducible across simulators.
    function automatic int unsigned advance(int unsigned x);
        x ^= x << 13; x ^= x >> 17; return x ^ (x << 5);
    endfunction
    initial begin
        phase_t target;
        int unsigned random_word;
        string trace_name;
        if (!$value$plusargs("SEED=%d",seed)) seed=1;
        if ($value$plusargs("SAMPLES=%s",trace_name)) begin
            trace_fd=$fopen(trace_name,"w");
            check(trace_fd!=0,"open sample file");
        end
        if ($test$plusargs("VCD")) begin
            $dumpfile("traffic_light_controller_tb.vcd");
            $dumpvars(0,traffic_light_controller_tb);
        end
        $display("START mode=%0d seed=%0d",EMERG_YELLOW_FIRST,seed);
        // 1. Reset and a complete fixed-demand loop.
        reset_dut(); check(dut.current_state==NS_GREEN,"reset");
        reach(NS_YELLOW); reach(ALL_RED_1); reach(EW_GREEN);
        reach(EW_YELLOW); reach(ALL_RED_2); reach(NS_GREEN);

        // 2. Both buttons in one cycle. Serve both with VAC active.
        reset_dut(); ew_present=0; buttons(3);
        reach(PED_EW); reach(PED_NS);

        // 3. A held button produces just one grant.
        reset_dut(); ped_btn_ns=1; reach(PED_NS); reach(NS_GREEN);
        repeat (160) begin tick(); check(!ped_walk_ns,"held button retriggered"); end

        // 4. New same-direction and opposite-direction requests during WALK.
        reset_dut(); buttons(2); reach(PED_EW); buttons(3);
        reach(PED_NS); reach(PED_EW);

        // 5. The synchronised emergency becomes active in each of nine states.
        for (int i=0; i<9; i++) begin
            target=phase_t'(i);
            reset_dut();
            if (target==PED_NS) buttons(1);
            if (target==PED_EW) buttons(2);
            if (target==EMERGENCY) begin
                emergency=1; reach(EMERGENCY); emergency=0; tick(3);
            end
            reach(target); emergency=1; tick(2);
            check(dut.current_state==target && dut.emergency_sync,"emergency injection state");
            reach(EMERGENCY); tick(EMERGENCY_TIME+64);
            check(dut.current_state==EMERGENCY,"extended emergency hold");
            emergency=0; reach(NS_GREEN);
        end

        // 6. One sampled high cycle must finish clearance and the hold.
        reset_dut(); emergency=1; tick(); emergency=0;
        reach(EMERGENCY); reach(NS_GREEN);

        // 7. Empty sensors alternate. Single-sided demand skips an empty
        // approach, but must not starve a pedestrian on the occupied side.
        reset_dut(); {ew_present,ns_present}=0;
        reach(EW_GREEN); reach(NS_GREEN);
        ns_present=1; reach(ALL_RED_1); reach(NS_GREEN); buttons(1); reach(PED_NS);
        reset_dut(); ns_present=0; reach(ALL_RED_2); reach(EW_GREEN);
        buttons(2); reach(PED_EW);

        // 8. Asynchronous reset during active clearance with requests pending.
        reset_dut(); buttons(3); reach(NS_YELLOW); emergency=1; tick(2);
        rst_n=0; #1;
        check(dut.current_state==NS_GREEN && {dut.ped_req_ns,dut.ped_req_ew,dut.emergency_sync}=='0,
              "asynchronous reset before next clock");
        reset_dut(); reach(EW_GREEN);

        // 9. Exactly 20,000 random stimulus cycles per seed.
        reset_dut(); random_word=seed==0 ? 32'h80000000 : seed;
        repeat (20000) begin
            random_word=advance(random_word);
            ped_btn_ns=(random_word[4:0]==0);
            ped_btn_ew=(random_word[9:5]==0);
            if (random_word[14:10]==0) ns_present=!ns_present;
            if (random_word[19:15]==0) ew_present=!ew_present;
            if (emergency) emergency=(random_word[23:20]!=0);
            else emergency=(random_word[27:20]==0);
            tick();
        end
        if (trace_fd != 0) $fclose(trace_fd);
        passed=1;
        $display("PASS mode=%0d seed=%0d soak=20000 checks=%0d errors=%0d",
                 EMERG_YELLOW_FIRST,seed,checks,errors);
        $finish;
    end
endmodule
