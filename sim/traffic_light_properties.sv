`timescale 1ns/1ps
module traffic_light_properties #(
    parameter int NS_Y = 1, EW_Y = 1, RESPONSE = 1, ROUND = 1
) (
    input logic clk, rst_n, emergency_sync, emergency_busy,
    input logic [1:0] req, walk,
    input logic [2:0] ns_light, ew_light
);
    localparam logic [2:0] RED = 3'b100, YELLOW = 3'b010;
    wire red = ns_light == RED && ew_light == RED;
    int seed;
    initial if (!$value$plusargs("SEED=%d", seed)) seed = 1;

    task automatic fail(string name);
        $fatal(1, "FAIL SVA=%s seed=%0d time=%0t", name, seed, $time);
    endtask

    p1: assert property (@(posedge clk) disable iff (!rst_n)
        !(|ns_light[1:0] && |ew_light[1:0])) else fail("P1");
    c1: cover property (@(posedge clk) disable iff (!rst_n)
        |ns_light[1:0] && ew_light == RED);

    p2: assert property (@(posedge clk) disable iff (!rst_n)
        (|walk) |-> red) else fail("P2");
    c2: cover property (@(posedge clk) disable iff (!rst_n) (|walk) && red);

    p3: assert property (@(posedge clk) disable iff (!rst_n)
        !( &walk )) else fail("P3");
    c3: cover property (@(posedge clk) disable iff (!rst_n) $onehot(walk));

    // Ages implement bounded obligations without unrolling millions of
    // sequence elements for instances with the real-time timing parameters.
    int unsigned response_age;
    always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) response_age <= 0;
        else if (red) response_age <= 0;
        else if (emergency_sync || response_age != 0) response_age <= response_age + 1;

    p5_arrive: assert property (@(posedge clk) disable iff (!rst_n)
        response_age >= RESPONSE |-> red) else fail("P5 arrival");
    p5_hold: assert property (@(posedge clk) disable iff (!rst_n)
        red && emergency_sync |=> red) else fail("P5 hold");
    c5_arrive: cover property (@(posedge clk) disable iff (!rst_n)
        response_age != 0 && red);
    c5_hold: cover property (@(posedge clk) disable iff (!rst_n)
        red && emergency_sync |=> red && emergency_sync);

    for (genvar d = 0; d < 2; d++) begin : direction
        wire [2:0] lamp = (d == 0) ? ns_light : ew_light;
        localparam int YELLOW_CYCLES = (d == 0 ? NS_Y : EW_Y) + 1;
        int unsigned yellow_age, request_age;
        logic prev_walk;
        wire grant = walk[d] && !prev_walk;

        always_ff @(posedge clk or negedge rst_n) begin
            if (!rst_n) begin
                yellow_age <= 0;
                request_age <= 0;
                prev_walk <= 0;
            end else begin
                prev_walk <= walk[d];
                if (lamp == YELLOW) yellow_age <= yellow_age + 1;
                else yellow_age <= 0;

                // Emergency has priority. Start a fresh deadline on release.
                // Once armed, even an erroneous DUT request drop cannot
                // cancel the obligation before a new WALK grant.
                if (emergency_busy || grant) request_age <= 0;
                else if (req[d] || request_age != 0) request_age <= request_age + 1;
            end
        end

        p4_exit: assert property (@(posedge clk) disable iff (!rst_n)
            lamp == YELLOW |=> (lamp == YELLOW || lamp == RED)) else fail("P4 exit");
        p4_bound: assert property (@(posedge clk) disable iff (!rst_n)
            yellow_age >= YELLOW_CYCLES |-> lamp == RED) else fail("P4 bound");
        c4: cover property (@(posedge clk) disable iff (!rst_n)
            lamp == YELLOW |=> lamp == RED);

        p6: assert property (@(posedge clk) disable iff (!rst_n)
            request_age >= ROUND && !emergency_busy |-> grant) else fail("P6");
        c6: cover property (@(posedge clk) disable iff (!rst_n)
            request_age != 0 && grant);
    end

    p7: assert property (@(posedge clk) disable iff (!rst_n)
        !$isunknown({ns_light, ew_light}) && $onehot(ns_light) && $onehot(ew_light))
        else fail("P7");
    c7: cover property (@(posedge clk) disable iff (!rst_n)
        $onehot(ns_light) && $onehot(ew_light));
endmodule

bind traffic_light_controller traffic_light_properties #(
    .NS_Y(NS_YELLOW_TIME), .EW_Y(EW_YELLOW_TIME),
    .RESPONSE(EMERG_YELLOW_FIRST ?
        (NS_YELLOW_TIME > EW_YELLOW_TIME ? NS_YELLOW_TIME : EW_YELLOW_TIME) + 2 : 1),
    .ROUND(NS_GREEN_TIME + NS_YELLOW_TIME + EW_GREEN_TIME + EW_YELLOW_TIME
           + 2*ALL_RED_TIME + 2*PED_WALK_TIME + 8)
) properties_i (
    .clk, .rst_n, .emergency_sync,
    .emergency_busy(emergency_active || current_state == EMERGENCY),
    .req({ped_req_ew, ped_req_ns}), .walk({ped_walk_ew, ped_walk_ns}),
    .ns_light, .ew_light
);
