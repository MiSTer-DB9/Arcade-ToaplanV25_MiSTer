// SPDX-License-Identifier: GPL-3.0-or-later
// The M6295 status bits as the CPU reads them, timed as the OKI data sheet's start and stop figures; a phrase end's
// fall at the next sample point.
`default_nettype none
module t2_oki_status #(
    parameter bit END_AT_SAMPLE = 1'b1      // a phrase end's fall waits for the next sample point
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        state_freeze,
    input  logic        cen,                // chip clock
    input  logic        cen_sr,             // sample point
    input  logic        ss,                 // pin 7: n = 4 high, 5 low
    input  logic        wrn,
    input  logic        last_wrn,           // the control block's previous /WR
    input  logic        cmd,                // the control block awaits a start command's second byte
    input  logic [7:0]  din,
    input  logic [3:0]  eng,                // the engine's busy | start
    input  logic [3:0]  stop_ack,           // a voice takes its stop
    output logic [3:0]  status,
    output logic [15:0] n_late_start,       // starts whose phrase was not yet in when the status rose
    input  logic        auto_ss_rd,
    input  logic        auto_ss_wr,
    input  logic [31:0] auto_ss_data_in,
    input  logic [7:0]  auto_ss_device_idx,
    input  logic [15:0] auto_ss_state_idx,
    input  logic [7:0]  auto_ss_base_device_idx,
    output logic [31:0] auto_ss_data_out,
    output logic        auto_ss_ack
);
    typedef enum logic [2:0] {V_FOLLOW, V_START_W, V_START_C, V_STOP_W, V_STOP_S, V_STOP_Z, V_END_S} vst_e;

    vst_e             vs [4];               // (a) each voice's place in a command or a phrase end
    vst_e             vs_d [4];
    logic [3:0][6:0]  vc, vc_d;             // (a) chip clocks since a start's /WR rose
    logic [3:0]       acked, acked_d;       // (a) the voice took its stop since the stop was written
    logic [3:0]       shown_d;
    logic [3:0]       late_ev, late_q;      // (b) voices late this clock, counted on the next
    logic [2:0]       late_n;
    logic [16:0]      late_sum;
    assign late_n = 3'(late_q[0]) + 3'(late_q[1]) + 3'(late_q[2]) + 3'(late_q[3]);
    assign late_sum = {1'b0, n_late_start} + {14'd0, late_n};

    logic wr_fall, wr_rise, state_hit, state_write;
    logic [6:0] lim15;
    assign wr_fall = last_wrn && !wrn;
    assign wr_rise = !last_wrn && wrn;
    assign lim15 = ss ? 7'd60 : 7'd75;
    assign state_hit = auto_ss_device_idx == auto_ss_base_device_idx;
    assign state_write = auto_ss_wr && state_hit;

    // Each voice's next place, count and status bit.
    always_comb begin
        for (int v = 0; v < 4; v++) vs_d[v] = vs[v];
        vc_d = vc;
        acked_d = acked;
        shown_d = status;
        late_ev = 4'd0;
        for (int v = 0; v < 4; v++) begin
            unique case (vs[v])
                V_FOLLOW: begin
                    if (END_AT_SAMPLE && status[v] && !eng[v] && !cen_sr) vs_d[v] = V_END_S;   // a phrase end
                    else shown_d[v] = eng[v];
                end
                V_END_S: if (cen_sr) begin vs_d[v] = V_FOLLOW; shown_d[v] = eng[v]; end
                V_START_W: if (wr_rise) begin vs_d[v] = V_START_C; vc_d[v] = 7'd0; end
                V_START_C: if (cen) begin
                    if (vc[v] == lim15 - 7'd1) begin
                        vs_d[v] = V_FOLLOW;
                        shown_d[v] = eng[v];
                        late_ev[v] = !eng[v];
                    end else vc_d[v] = vc[v] + 7'd1;
                end
                V_STOP_W: begin
                    if (stop_ack[v]) acked_d[v] = 1'b1;
                    if (wr_rise) vs_d[v] = V_STOP_S;
                end
                V_STOP_S: begin
                    if (stop_ack[v]) acked_d[v] = 1'b1;
                    if (cen_sr) begin
                        if (acked[v] || stop_ack[v]) begin vs_d[v] = V_FOLLOW; shown_d[v] = eng[v]; end
                        else begin vs_d[v] = V_STOP_Z; shown_d[v] = 1'b0; end
                    end
                end
                V_STOP_Z: begin
                    shown_d[v] = 1'b0;
                    if (stop_ack[v] || !eng[v] || cen_sr) vs_d[v] = V_FOLLOW;   // a stop not taken in a sample: the engine's
                end
                default: vs_d[v] = V_FOLLOW;
            endcase
            if (wr_fall && cmd && din[4 + v]) begin
                vs_d[v] = V_START_W;
                shown_d[v] = status[v];
            end else if (wr_fall && !cmd && !din[7] && din[3 + v]) begin
                vs_d[v] = V_STOP_W;
                acked_d[v] = 1'b0;
                shown_d[v] = status[v];
            end
        end
    end

    // Each voice's place, count and stop flag: reset, then a state load, then the freeze.
    always_ff @(posedge clk) begin
        if (rst) begin
            for (int v = 0; v < 4; v++) vs[v] <= V_FOLLOW;
            vc <= '0;
            acked <= 4'd0;
        end else if (state_write) begin
            case (auto_ss_state_idx)
                16'd0: begin
                    for (int v = 0; v < 4; v++) vs[v] <= vst_e'(auto_ss_data_in[4 + 3 * v +: 3]);
                    acked <= auto_ss_data_in[19:16];
                end
                16'd1: for (int v = 0; v < 4; v++) vc[v] <= auto_ss_data_in[7 * v +: 7];
                default: ;
            endcase
        end else if (!state_freeze) begin
            for (int v = 0; v < 4; v++) vs[v] <= vs_d[v];
            vc <= vc_d;
            acked <= acked_d;
        end
    end

    // The status bits the CPU reads.
    always_ff @(posedge clk) begin
        if (rst) status <= 4'd0;
        else if (state_write) begin
            if (auto_ss_state_idx == 16'd0) status <= auto_ss_data_in[3:0];
        end else if (!state_freeze) status <= shown_d;
    end

    // The voices late on the previous clock.
    always_ff @(posedge clk) begin
        if (rst) late_q <= 4'd0;
        else if (state_write) begin
            if (auto_ss_state_idx == 16'd2) late_q <= auto_ss_data_in[19:16];
        end else if (!state_freeze) late_q <= late_ev;
    end

    // Late starts counted (saturating).
    always_ff @(posedge clk) begin
        if (rst) n_late_start <= 16'd0;
        else if (state_write) begin
            if (auto_ss_state_idx == 16'd2) n_late_start <= auto_ss_data_in[15:0];
        end else if (!state_freeze) n_late_start <= late_sum[16] ? 16'hFFFF : late_sum[15:0];
    end

    // State read.
    always_comb begin
        auto_ss_data_out = 32'd0;
        auto_ss_ack = 1'b0;
        if (auto_ss_rd && state_hit) begin
            unique case (auto_ss_state_idx)
                16'd0: begin
                    auto_ss_ack = 1'b1;
                    auto_ss_data_out[3:0] = status;
                    for (int v = 0; v < 4; v++) auto_ss_data_out[4 + 3 * v +: 3] = vs[v];
                    auto_ss_data_out[19:16] = acked;
                end
                16'd1: begin
                    auto_ss_ack = 1'b1;
                    for (int v = 0; v < 4; v++) auto_ss_data_out[7 * v +: 7] = vc[v];
                end
                16'd2: begin
                    auto_ss_ack = 1'b1;
                    auto_ss_data_out[15:0] = n_late_start;
                    auto_ss_data_out[19:16] = late_q;
                end
                default: ;
            endcase
        end
    end
endmodule
`default_nettype wire
