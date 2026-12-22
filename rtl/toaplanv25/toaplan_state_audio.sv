// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
module toaplan_state_audio (
    input  wire logic clk, rst, owned,
    input  wire logic ym_write, ym_data_port,
    input  wire logic [7:0] ym_data,
    input  wire logic [4:0] ym_div,
    input  wire logic [1:0] timer_flags,
    output logic [1:0] timer_overlay,
    input  wire logic capture_request, restore_valid,
    input  wire logic [4:0] state_index,
    input  wire logic [63:0] restore_word,
    output logic capture_valid, restore_ready,
    output logic [63:0] capture_word,
    output logic rebuilding, restart,
    output logic replay_valid,
    output logic [8:0] replay_payload,
    input  wire logic replay_take, ym_idle
);
    // 28 patch words, one global-register word, then the address/key latches.
    localparam [4:0] GLOBAL=5'd28, LATCHES=5'd29;
    localparam [7:0] AMD=8'd231, PMD=8'd232, FIRST_KEY=8'd233, LAST_KEY=8'd240,
                     TIMER=8'd241, ADDRESS_LATCH=8'd242;
    typedef enum logic [2:0] {IDLE,CAPTURED,RESET_CHIPS,FETCH,ADDRESS,VALUE,DRAIN,COMPLETE} phase_t;
    phase_t phase;
    logic [7:0] address, step;
    logic [6:0] amd,pmd;
    logic [31:0] keys;
    logic [1:0] pending_flags;
    logic diagnostic_status;
    logic [4:0] clear_row;
    wire clearing = clear_row< LATCHES;
    wire access = !rst && owned && !clearing;
    wire restore_patch = access && phase==IDLE && restore_valid && state_index<LATCHES;
    wire restore_latches = access && phase==IDLE && restore_valid && state_index==LATCHES;
    wire record_ym = !rst && ym_write && !rebuilding && !clearing;
    wire write_data = record_ym && ym_data_port;
    logic [2:0] global_lane;
    logic global_write;
    always_comb begin
        global_write=1;
        case (address)
            8'h01: global_lane=0;
            8'h0f: global_lane=1;
            8'h10: global_lane=2;
            8'h11: global_lane=3;
            8'h12: global_lane=4;
            8'h18: global_lane=5;
            8'h1b: global_lane=6;
            8'h14: global_lane=7;
            default: begin global_write=0; global_lane=0; end
        endcase
    end
    function automatic [7:0] global_address(input [2:0] lane);
        case (lane)
            0: return 8'h01;
            1: return 8'h0f;
            2: return 8'h10;
            3: return 8'h11;
            4: return 8'h12;
            5: return 8'h18;
            6: return 8'h1b;
            default: return 8'h14;
        endcase
    endfunction

    wire patch_write=write_data && (address>=8'h20 || global_write);
    wire [4:0] patch_row=address>=8'h20 ? address[7:3]-5'd4 : GLOBAL;
    wire [2:0] patch_lane=address>=8'h20 ? address[2:0] : global_lane;
    // Timer flag clears are strobes, not configuration to reassert later.
    wire [7:0] patch_data=address==8'h14 ? ym_data & 8'h8f : ym_data;
    wire [4:0] write_row=clearing ? clear_row : restore_patch ? state_index : patch_row;
    wire read_req=(access && phase==IDLE && capture_request && state_index<LATCHES) || phase==FETCH;
    wire [4:0] read_row=phase!=FETCH ? state_index : step<8'd224 ? step[7:3] : GLOBAL;
    logic [63:0] patch_q;
    wire [7:0] history_lanes = rst ? 8'h00 : clearing || restore_patch ? 8'hff :
                               patch_write ? 8'h01 << patch_lane : 8'h00;
    wire [7:0][7:0] history_data = clearing ? 64'd0 : restore_patch ? restore_word : {8{patch_data}};
    // Separate packed byte indices let Quartus infer a byte-enabled word.
    (* ramstyle = "M10K" *) logic [7:0][7:0] history [0:31];
    always_ff @(posedge clk) begin
        for (int b=0; b<8; b++)
            if (history_lanes[b]) history[write_row][b] <= history_data[b];
        if (read_req) patch_q <= history[read_row];
    end

    assign capture_valid = access && phase==CAPTURED && capture_request;
    // A latched flag survives a stopped timer. Hold the restored copy until
    // software clears it, and do not overlay the chip's diagnostic status.
    wire [1:0] saved_flags = pending_flags | (diagnostic_status ? 2'd0 : timer_flags);
    assign timer_overlay = diagnostic_status ? 2'd0 : pending_flags;
    assign capture_word = state_index==LATCHES ? {saved_flags,3'd0,ym_div,keys,pmd,amd,address} : patch_q;
    assign restore_ready = restore_patch || (access && restore_valid && phase==COMPLETE);
    assign rebuilding = phase>=RESET_CHIPS && phase<=DRAIN;
    assign restart = phase==RESET_CHIPS;
    assign replay_valid = phase==ADDRESS || phase==VALUE;

    wire [2:0] key_channel=3'(step-FIRST_KEY);
    wire [2:0] replay_lane=step==TIMER ? 3'd7 : step[2:0];
    logic [7:0] replay_addr,replay_data;
    always_comb begin
        replay_data=patch_q[8*replay_lane+:8];
        if (step<8'd224) replay_addr=step+8'h20;
        else if (step<AMD) replay_addr=global_address(replay_lane);
        else if (step==AMD || step==PMD) begin
            replay_addr=8'h19;
            replay_data=step==PMD ? {1'b1,pmd} : {1'b0,amd};
        end else if (step<=LAST_KEY) begin
            replay_addr=8'h08;
            replay_data={1'b0,keys[4*key_channel+:4],key_channel};
        end else if (step==TIMER) replay_addr=8'h14;
        else replay_addr=address;
    end
    assign replay_payload=phase==VALUE ? {1'b1,replay_data} : {1'b0,replay_addr};

    always_ff @(posedge clk) begin
        if (rst) begin
            phase <= IDLE;
            clear_row <= 0;
            {address,amd,pmd,keys} <= '0;
            {pending_flags,diagnostic_status} <= '0;
        end else begin
            if (clearing) clear_row <= clear_row+1'b1;
            if (restore_patch && state_index==GLOBAL) diagnostic_status <= restore_word[6];
            else if (write_data && address==8'h01) diagnostic_status <= ym_data[6];
            if (restore_latches) {pending_flags,keys,pmd,amd,address} <= {restore_word[63:62],restore_word[53:0]};
            else begin
                if (record_ym && !ym_data_port) address <= ym_data;
                if (write_data && address==8'h19) begin
                    if (ym_data[7]) pmd <= ym_data[6:0];
                    else amd <= ym_data[6:0];
                end
                if (write_data && address==8'h08) keys[4*ym_data[2:0]+:4] <= ym_data[6:3];
                if (write_data && address==8'h14) pending_flags <= pending_flags & ~ym_data[5:4];
            end
            case (phase)
                IDLE: if (restore_latches) phase <= RESET_CHIPS;
                      else if (access && capture_request && state_index<=LATCHES) phase <= CAPTURED;
                CAPTURED: phase <= IDLE;
                RESET_CHIPS: begin step <= 0; phase <= FETCH; end
                FETCH: phase <= ADDRESS;
                ADDRESS: if (replay_take) phase <= step==ADDRESS_LATCH ? DRAIN : VALUE;
                VALUE: if (replay_take) begin step <= step+1'b1; phase <= FETCH; end
                DRAIN: if (ym_idle) phase <= COMPLETE;
                COMPLETE: phase <= IDLE;
            endcase
        end
    end
endmodule
`default_nettype wire
