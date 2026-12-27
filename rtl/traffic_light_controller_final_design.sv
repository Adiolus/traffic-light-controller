// =============================================================================
// Module      : traffic_light_controller
// Description : 4-way intersection traffic light controller (FSM based)
//               Supports NS/EW vehicle phases, pedestrian crossing requests,
//               an all-red safety clearance interval between conflicting
//               phases, a highest-priority emergency-vehicle override, and
//               optional Vehicle Actuated Control (VAC): if a direction has
//               no car present when it would normally receive green, that
//               phase is skipped and the other direction gets green instead.
// Author      : ECE Student Portfolio Project
// Notes       : Moore machine. All timing parameters are exposed at the
//               module port so a testbench (or a different target FPGA
//               clock) can override them without editing this file.
// =============================================================================

module traffic_light_controller #(
    // Clock the design is intended to run at (informational / for docs only)
    parameter int CLK_FREQ_HZ    = 1_000_000,   // 1 MHz -> 1 tick = 1 us

    // Phase durations, expressed in clock cycles at CLK_FREQ_HZ
    parameter int NS_GREEN_TIME  = 5_000_000,   // 5 s
    parameter int NS_YELLOW_TIME = 2_000_000,   // 2 s
    parameter int EW_GREEN_TIME  = 5_000_000,   // 5 s
    parameter int EW_YELLOW_TIME = 2_000_000,   // 2 s
    parameter int ALL_RED_TIME   =   600_000,   // 0.6 s safety clearance
    parameter int PED_WALK_TIME  = 4_000_000,   // 4 s
    parameter int EMERGENCY_TIME = 3_000_000,   // 3 s minimum hold

    // Vehicle Actuated Control: when 1, an empty direction (no car sensed)
    // is skipped in favor of the other direction. When 0, the FSM always
    // alternates NS/EW on a fixed timer regardless of ns_present/ew_present,
    // which also makes it safe to tie those two inputs off if no vehicle
    // sensors are wired up.
    parameter bit ENABLE_VAC     = 1,
    parameter bit EMERG_YELLOW_FIRST = 1
) (
    input  logic       clk,          // System clock
    input  logic       rst_n,        // Active-low asynchronous reset
    input  logic       ped_btn_ns,   // Pedestrian button, North-South crossing
    input  logic       ped_btn_ew,   // Pedestrian button, East-West crossing
    input  logic       emergency,    // Emergency vehicle sensor (level, active-high)
    input  logic       ns_present,   // Vehicle sensor: a car is waiting on NS approach
    input  logic       ew_present,   // Vehicle sensor: a car is waiting on EW approach

    output logic [2:0] ns_light,     // North-South light: bit2=Red bit1=Yellow bit0=Green
    output logic [2:0] ew_light,     // East-West  light: bit2=Red bit1=Yellow bit0=Green
    output logic       ped_walk_ns,  // Pedestrian WALK indicator, NS crosswalk
    output logic       ped_walk_ew   // Pedestrian WALK indicator, EW crosswalk
);

    // -------------------------------------------------------------------
    // State encoding
    // -------------------------------------------------------------------
    // ALL_RED_1 sits between NS_YELLOW and EW_GREEN.
    // ALL_RED_2 sits between EW_YELLOW and NS_GREEN.
    // Two distinct states (rather than one shared state) are used so a
    // waveform/state trace immediately shows which direction is about to
    // receive the green light next, without inspecting a separate signal.
    typedef enum logic [3:0] {
        NS_GREEN    = 4'd0,
        NS_YELLOW   = 4'd1,
        ALL_RED_1   = 4'd2,
        EW_GREEN    = 4'd3,
        EW_YELLOW   = 4'd4,
        ALL_RED_2   = 4'd5,
        PED_NS      = 4'd6,
        PED_EW      = 4'd7,
        EMERGENCY   = 4'd8
    } state_t;

    state_t current_state, next_state;

    // -------------------------------------------------------------------
    // Light encoding (one-hot -> maps 1:1 to three physical LED/GPIO pins)
    // -------------------------------------------------------------------
    localparam logic [2:0] RED    = 3'b100;
    localparam logic [2:0] YELLOW = 3'b010;
    localparam logic [2:0] GREEN  = 3'b001;

    // -------------------------------------------------------------------
    // Counter sizing
    // -------------------------------------------------------------------
    // Width is derived from the largest configured phase time instead of
    // being hardcoded to 32 bits. This keeps the register only as wide as
    // it needs to be for whatever parameters are passed in, which matters
    // for FPGA LUT/FF usage once this is instantiated many times or ported
    // to a smaller device.
    function automatic int max2(input int a, input int b);
        max2 = (a > b) ? a : b;
    endfunction

    localparam int MAX_TIME = max2(
                                  max2(max2(NS_GREEN_TIME, NS_YELLOW_TIME),
                                       max2(EW_GREEN_TIME, EW_YELLOW_TIME)),
                                  max2(max2(ALL_RED_TIME, PED_WALK_TIME),
                                       EMERGENCY_TIME)
                              );
    localparam int CNT_W = $clog2(MAX_TIME + 1);

    logic [CNT_W-1:0] counter;
    logic [CNT_W-1:0] time_limit;

    // Independent two-flop synchronisers for asynchronous input levels.
    (* ASYNC_REG = "TRUE" *) logic emergency_meta, emergency_sync;
    (* ASYNC_REG = "TRUE" *) logic ns_present_meta, ns_present_sync;
    (* ASYNC_REG = "TRUE" *) logic ew_present_meta, ew_present_sync;
    (* ASYNC_REG = "TRUE" *) logic ped_btn_ns_meta, ped_btn_ns_sync;
    (* ASYNC_REG = "TRUE" *) logic ped_btn_ew_meta, ped_btn_ew_sync;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            {emergency_sync, emergency_meta} <= '0;
            {ns_present_sync, ns_present_meta} <= '0;
            {ew_present_sync, ew_present_meta} <= '0;
            {ped_btn_ns_sync, ped_btn_ns_meta} <= '0;
            {ped_btn_ew_sync, ped_btn_ew_meta} <= '0;
        end else begin
            {emergency_sync, emergency_meta} <= {emergency_meta, emergency};
            {ns_present_sync, ns_present_meta} <= {ns_present_meta, ns_present};
            {ew_present_sync, ew_present_meta} <= {ew_present_meta, ew_present};
            {ped_btn_ns_sync, ped_btn_ns_meta} <= {ped_btn_ns_meta, ped_btn_ns};
            {ped_btn_ew_sync, ped_btn_ew_meta} <= {ped_btn_ew_meta, ped_btn_ew};
        end
    end

    logic emergency_pending;
    wire emergency_active = emergency_sync || emergency_pending;

    // Pedestrian request latches and synchronised button history
    logic ped_req_ns, ped_req_ew;
    logic ped_btn_ns_prev, ped_btn_ew_prev;

    // -------------------------------------------------------------------
    // Sequential block: state register, timer, pedestrian request latches
    // -------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            emergency_pending <= 1'b0;
            current_state    <= NS_GREEN;
            counter           <= '0;
            ped_req_ns        <= 1'b0;
            ped_req_ew        <= 1'b0;
            ped_btn_ns_prev   <= 1'b0;
            ped_btn_ew_prev   <= 1'b0;
        end else begin
            current_state <= next_state;
            // Finish clearance even when the synchronised pulse has ended.
            emergency_pending <= EMERG_YELLOW_FIRST && emergency_active
                                 && next_state != EMERGENCY;

            // Reload the timer any cycle a state transition is occurring;
            // otherwise keep counting up towards time_limit.
            if (current_state != next_state)
                counter <= '0;
            else if (counter < time_limit)
                counter <= counter + 1'b1;

            // Detect rising edges after both synchroniser stages.
            ped_btn_ns_prev <= ped_btn_ns_sync;
            ped_btn_ew_prev <= ped_btn_ew_sync;


            // Consume requests on entry only. A new edge during WALK queues
            // another visit, including a press for the same crosswalk.
            if (next_state == PED_NS && current_state != PED_NS)
                ped_req_ns <= 1'b0;
            else if (ped_btn_ns_sync && !ped_btn_ns_prev)
                ped_req_ns <= 1'b1;
            if (next_state == PED_EW && current_state != PED_EW)
                ped_req_ew <= 1'b0;
            else if (ped_btn_ew_sync && !ped_btn_ew_prev)
                ped_req_ew <= 1'b1;
        end
    end

    // -------------------------------------------------------------------
    // Combinational block: next-state logic
    // -------------------------------------------------------------------
    always_comb begin
        next_state = current_state;  // default: hold state (avoids latches)

        if (!EMERG_YELLOW_FIRST && emergency_sync) begin
            next_state = EMERGENCY;
        end else if (EMERG_YELLOW_FIRST && emergency_active) begin
            case (current_state)
                NS_GREEN:  next_state = NS_YELLOW;
                EW_GREEN:  next_state = EW_YELLOW;
                NS_YELLOW: if (counter >= time_limit) next_state = ALL_RED_1;
                EW_YELLOW: if (counter >= time_limit) next_state = ALL_RED_2;
                ALL_RED_1, ALL_RED_2:
                           if (counter >= time_limit) next_state = EMERGENCY;
                default:   next_state = EMERGENCY; // PED phases already show red
            endcase
        end else begin
            unique case (current_state)
                NS_GREEN:  if (counter >= time_limit) next_state = NS_YELLOW;

                NS_YELLOW: if (counter >= time_limit) next_state = ALL_RED_1;

                ALL_RED_1: if (counter >= time_limit) begin
                               if (ped_req_ew)
                                   next_state = PED_EW;
                               else if (ENABLE_VAC && !ped_req_ns && !ew_present_sync && ns_present_sync)
                                   // VAC: nobody waiting on EW, NS has demand -> skip EW phase
                                   next_state = NS_GREEN;
                               else
                                   next_state = EW_GREEN;
                           end

                EW_GREEN:  if (counter >= time_limit) next_state = EW_YELLOW;

                EW_YELLOW: if (counter >= time_limit) next_state = ALL_RED_2;

                ALL_RED_2: if (counter >= time_limit) begin
                               if (ped_req_ns)
                                   next_state = PED_NS;
                               else if (ENABLE_VAC && !ped_req_ew && !ns_present_sync && ew_present_sync)
                                   // VAC: nobody waiting on NS, EW has demand -> skip NS phase
                                   next_state = EW_GREEN;
                               else
                                   next_state = NS_GREEN;
                           end

                PED_NS:    if (counter >= time_limit) next_state = NS_GREEN;

                PED_EW:    if (counter >= time_limit) next_state = EW_GREEN;

                EMERGENCY: if (counter >= time_limit && !emergency_sync)
                               next_state = NS_GREEN;

                default:   next_state = NS_GREEN;
            endcase
        end
    end

    // -------------------------------------------------------------------
    // Combinational block: Moore output logic (function of current_state only)
    // -------------------------------------------------------------------
    always_comb begin
        // Safe defaults so every branch of the case does not need to
        // repeat every output, and so nothing infers a latch.
        ns_light    = RED;
        ew_light    = RED;
        ped_walk_ns = 1'b0;
        ped_walk_ew = 1'b0;
        time_limit  = CNT_W'(NS_GREEN_TIME);

        unique case (current_state)
            NS_GREEN: begin
                ns_light   = GREEN;
                time_limit = CNT_W'(NS_GREEN_TIME);
            end

            NS_YELLOW: begin
                ns_light   = YELLOW;
                time_limit = CNT_W'(NS_YELLOW_TIME);
            end

            ALL_RED_1: begin
                time_limit = CNT_W'(ALL_RED_TIME);
            end

            EW_GREEN: begin
                ew_light   = GREEN;
                time_limit = CNT_W'(EW_GREEN_TIME);
            end

            EW_YELLOW: begin
                ew_light   = YELLOW;
                time_limit = CNT_W'(EW_YELLOW_TIME);
            end

            ALL_RED_2: begin
                time_limit = CNT_W'(ALL_RED_TIME);
            end

            PED_NS: begin
                ped_walk_ns = 1'b1;
                time_limit  = CNT_W'(PED_WALK_TIME);
            end

            PED_EW: begin
                ped_walk_ew = 1'b1;
                time_limit  = CNT_W'(PED_WALK_TIME);
            end

            EMERGENCY: begin
                time_limit = CNT_W'(EMERGENCY_TIME);
            end

            default: ; // ns_light/ew_light already default to RED
        endcase
    end

endmodule
