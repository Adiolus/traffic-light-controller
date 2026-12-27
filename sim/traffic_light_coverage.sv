// Compile this verification-only file in Questa.
`timescale 1ns/1ps
module traffic_light_coverage #(parameter bit YELLOW_FIRST = 1, VAC = 1) (
    input logic clk, rst_n,
    input logic [3:0] current_state,
    input logic [1:0] ped_req, present,
    input logic emergency_sync
);
    logic [3:0] previous_state;
    logic valid_pair;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            previous_state <= 0;
            valid_pair <= 0;
        end else begin
            previous_state <= current_state;
            valid_pair <= 1;
        end
    end

    // Sample the pre-edge state and previous sampled state together. Reset
    // invalidates history even if asserted between sampling edges.
    covergroup traffic @(posedge clk);
        option.per_instance = 1;
        states: coverpoint current_state iff (rst_n) {
            bins visited[] = {[0:8]};
            illegal_bins invalid = default;
        }
        // Hex digits are {source,destination} with the RTL's state numbers.
        transitions: coverpoint {previous_state,current_state} iff (rst_n && valid_pair) {
            bins dwell[] = {'h00,'h11,'h22,'h33,'h44,'h55,'h66,'h77,'h88};
            bins normal[] = {'h01,'h12,'h23,'h34,'h45,'h50};
            bins pedestrian[] = {'h27,'h56,'h60,'h73};
            bins vac_skip[] = {'h20,'h53} with (VAC);
            bins emergency_entry[] = {'h28,'h58,'h68,'h78};
            bins immediate[] = {'h08,'h18,'h38,'h48} with (!YELLOW_FIRST);
            bins resume = {'h80};
            illegal_bins forbidden = default;
        }
        requests: coverpoint ped_req iff (rst_n) { bins values[] = {[0:3]}; }
        urgent: coverpoint emergency_sync iff (rst_n);
        vehicles: coverpoint present iff (rst_n) { bins values[] = {[0:3]}; }
        demand: cross requests, urgent, vehicles;
    endgroup

    traffic cg = new();
endmodule

bind traffic_light_controller traffic_light_coverage #(
    .YELLOW_FIRST(EMERG_YELLOW_FIRST), .VAC(ENABLE_VAC)
) coverage_i (
    .clk, .rst_n, .current_state(current_state),
    .ped_req({ped_req_ew,ped_req_ns}), .emergency_sync,
    .present({ew_present_sync,ns_present_sync})
);
