// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// nuV35 D2 adapts the byte bus and native state port to the board interface.
module nuv35_chip (
    input  wire logic        clk_i,
    input  wire logic        rst_ni,
    input  wire logic        osc_tick_i,
    input  wire logic [7:0]  port0_i,
    input  wire logic [7:0]  port1_i,
    input  wire logic [7:0]  port2_i,
    input  wire logic [7:0]  portt_i,
    output      logic [7:0]  port0_o,
    output      logic [7:0]  port0_oe_o,
    output      logic [7:0]  port1_o,
    output      logic [7:0]  port1_oe_o,
    output      logic [7:0]  port2_o,
    output      logic [7:0]  port2_oe_o,
    input  wire logic [7:0]  opcode_decoded_i,
    output      logic [7:0]  opcode_raw_o,
    output      logic        opcode_fetch_o,
    output      logic [19:0] bus_addr_o,
    output      logic [7:0]  bus_data_o,
    input  wire logic [7:0]  bus_data_i,
    input  wire logic        ready_i,
    output      logic        bus_data_oe_o,
    output      logic        bus_read_o,
    output      logic        bus_mreq_no,
    output      logic        bus_mstb_no,
    output      logic        bus_iostb_no,
    output      logic        refrq_no,
    output      logic        halted_o,
    output      logic        fault_o,
    output      logic [19:0] debug_pc_o,
    output      logic        quiescent_o,
    output      logic        unsupported_pck_o,
    output      logic        clkout_o,
    input  wire logic        snapshot_request_i,
    output      logic        snapshot_ready_o,
    output      logic        snapshot_frozen_o,
    output      logic [31:0] state_schema_o,
    output      logic [31:0] state_word_count_o,
    input  wire logic [31:0] state_schema_i,
    input  wire logic        state_restore_commit_i,
    input  wire logic [63:0] state_data_i,
    input  wire logic [31:0] state_addr_i,
    input  wire logic        state_write_i,
    input  wire logic        state_read_i,
    output      logic [63:0] state_data_o,
    output      logic        state_ack_o,
    output      logic        state_error_o,
    input  wire logic [1:0]  rxd_i,
    input  wire logic [1:0]  cts_ni,
    output      logic [1:0]  txd_o,
    output      logic [1:0]  txd_oe_o,
    output      logic        cts0_o, cts0_oe_o,
    output      logic        bus_control_oe_o
);
    // Release reset after two consecutive full translation-table passes have matching checksums.
    logic [7:0]  walk = 8'd0, raw_q = 8'd0, tt_a = 8'd0, tt_d = 8'd0;
    logic        raw_v = 1'b0, tt_we = 1'b0, core_rst_n = 1'b0, fresh = 1'b0, have_prev = 1'b0, full = 1'b0;
    logic [15:0] sum = 16'd0, prev = 16'd0;
    wire  [15:0] sum_in = tt_a == 8'd0 ? 16'd0 : sum;
    wire  [15:0] sum_nx = {sum_in[14:0], sum_in[15]} ^ {tt_a, tt_d};
    always_ff @(posedge clk_i) begin
        if (!core_rst_n) walk <= walk + 8'd1;
        raw_q <= walk;
        raw_v <= !core_rst_n;
        tt_a <= raw_q;
        tt_d <= opcode_decoded_i;
        tt_we <= raw_v && !core_rst_n;
        if (tt_we) begin
            sum <= sum_nx;
            if (tt_a == 8'd0) full <= 1'b1;         // this pass started at entry 0 inside the present hold
            if (tt_a == 8'hff && full) begin
                prev <= sum_nx;
                have_prev <= 1'b1;
                fresh <= have_prev && sum_nx == prev;   // a pass that differs withdraws the confirmation
            end
        end
        if (!rst_ni) begin
            core_rst_n <= 1'b0;
            if (core_rst_n) begin                   // a new reset: the table must be confirmed again
                fresh <= 1'b0;
                have_prev <= 1'b0;
                full <= 1'b0;
            end
        end else if (fresh) core_rst_n <= 1'b1;
    end
    assign opcode_raw_o = raw_q;
    assign opcode_fetch_o = 1'b0;

    // ---- the core
    wire [15:0] core_data;
    wire [19:0] pin_addr;
    wire        a0, a19_unused, a18_unused, read_write, parked, hldak_n;
    wire [8:0]  mux_unused;
    wire [1:0]  txd;
    wire        rsck0, rsck0_oe;
    logic [9:0]  ss_addr = 10'd0;
    logic [15:0] ss_din = 16'd0;
    logic        ss_we = 1'b0, ss_rd = 1'b0;
    wire  [15:0] ss_dout;
    wire         ss_valid;
    v35_top core (
        .clk(clk_i), .ce(osc_tick_i), .reset_n(core_rst_n),
        .data_in({bus_data_i, bus_data_i}),
        .ns(1'b0),
        .nmi(port1_i[0]), .intp_n(port1_i[3:1]), .int_req(port1_i[4]),
        .dmarq(2'b00), .rxd(rxd_i), .cts_n(cts_ni), .ready(ready_i), .hldrq(port2_i[7]),
        .a0(a0), .a19(a19_unused), .a18_ube(a18_unused), .mux_address(mux_unused),
        .data_out(core_data), .mreq_n(bus_mreq_no), .mstb_n(bus_mstb_no), .iostb_n(bus_iostb_no),
        .read_write(read_write), .refrq_n(refrq_no), .intak_n(),
        .p0_in(port0_i), .p1_in(port1_i), .p2_in(port2_i), .pt_in(portt_i), .pin_addr(pin_addr),
        .p0_out(port0_o), .p0_oe(port0_oe_o), .p1_out(port1_o), .p1_oe(port1_oe_o), .p2_out(port2_o), .p2_oe(port2_oe_o),
        .tout(), .sck0_n(), .dmaak_n(), .tc_n(), .hldak_n(hldak_n), .clkout(clkout_o),
        .txd(txd), .rsck0(rsck0), .rsck0_oe(rsck0_oe),
        .tt_we(tt_we), .tt_a(tt_a), .tt_d(tt_d),
        .ss_req(snapshot_request_i), .ss_parked(parked), .ss_frozen(snapshot_frozen_o),
        .ss_addr(ss_addr), .ss_din(ss_din), .ss_we(ss_we), .ss_rd(ss_rd),
        .ss_dout(ss_dout), .ss_valid(ss_valid)
    );

    // ---- the V25-shaped bus
    // The address is registered once: it leaves the core at the B1 edge and /MREQ falls half a CPU clock later.
    always_ff @(posedge clk_i) bus_addr_o <= pin_addr;
    // A byte is on the lane of its own address (a pair's halves are driven on both lanes by the bus unit).
    assign bus_data_o = a0 ? core_data[15:8] : core_data[7:0];
    assign bus_read_o = read_write;
    assign bus_data_oe_o = !read_write;
    assign bus_control_oe_o = hldak_n;

    assign txd_o = txd;
    assign txd_oe_o = 2'b11;
    assign cts0_o = rsck0;
    assign cts0_oe_o = rsck0_oe;
    assign halted_o = 1'b0;
    assign fault_o = 1'b0;
    assign debug_pc_o = bus_addr_o;
    assign quiescent_o = parked;
    assign unsupported_pck_o = 1'b0;

    // Pack four native words per beat, skipping board word 44 for the oscillator.
    assign snapshot_ready_o = parked;
    assign state_schema_o = 32'h4e55_5302;             // this wrapper, the core's format word
    assign state_word_count_o = 32'd48;
    assign state_error_o = 1'b0;
    function automatic logic [9:0] ss_index(input logic [7:0] j);
        if (j == 8'd0) ss_index = 10'h000;
        else if (j <= 8'd35) ss_index = {2'b00, j};
        else if (j <= 8'd163) ss_index = 10'h080 + 10'(j - 8'd36);
        else if (j <= 8'd187) ss_index = 10'h100 + 10'(j - 8'd164);
        else ss_index = 10'h3ff;                        // past the state: reads zero, ignores writes
    endfunction
    typedef enum logic [2:0] {SS_IDLE, SS_RD, SS_WAIT, SS_WR, SS_ACK} ss_state_e;
    ss_state_e   sst = SS_IDLE;
    logic [5:0]  sk = 6'd0;                             // the chip's word number of the board word
    logic [1:0]  si = 2'd0;
    logic [63:0] sq = 64'd0;
    always_ff @(posedge clk_i) begin
        state_ack_o <= 1'b0;
        ss_rd <= 1'b0;
        ss_we <= 1'b0;
        if (!core_rst_n) sst <= SS_IDLE;
        else case (sst)
            SS_IDLE: if (parked && (state_read_i || state_write_i)) begin
                sk <= state_addr_i[5:0] == 6'd44 ? 6'd63 : state_addr_i[5:0] > 6'd44 ? state_addr_i[5:0] - 6'd1 : state_addr_i[5:0];
                si <= 2'd0;
                sq <= 64'd0;
                sst <= state_write_i ? SS_WR : SS_RD;
            end
            SS_RD: begin
                ss_addr <= ss_index({sk, si});
                ss_rd <= 1'b1;
                sst <= SS_WAIT;
            end
            SS_WAIT: if (ss_valid) begin
                sq[16*si +: 16] <= ss_dout;
                si <= si + 2'd1;
                sst <= si == 2'd3 ? SS_ACK : SS_RD;
            end
            SS_WR: begin
                ss_addr <= ss_index({sk, si});
                ss_din <= state_data_i[16*si +: 16];
                ss_we <= 1'b1;
                si <= si + 2'd1;
                if (si == 2'd3) sst <= SS_ACK;
            end
            SS_ACK: begin
                state_ack_o <= 1'b1;
                sst <= SS_IDLE;
            end
            default: sst <= SS_IDLE;
        endcase
    end
    assign state_data_o = sq;
    wire unused = &{1'b0, state_schema_i, state_restore_commit_i, state_addr_i[31:6], a19_unused, a18_unused, mux_unused};
endmodule
`default_nettype wire
