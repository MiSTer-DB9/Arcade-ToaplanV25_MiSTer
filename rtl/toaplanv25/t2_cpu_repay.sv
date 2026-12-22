// From MiSTer-devel/Arcade-RaizingMD_MiSTer b718fb0 rtl/cpu/raizing_cpu.sv lines 1530-1597, TheJesusFish, GPL-3.0-or-later.
// Modified: phases from t2_clocken's schedule, a DTACK-sampling phi2 withheld while our DTACK is late and repaid after, state access; see patches/t2_cpu_repay_a.patch and t2_cpu_repay_b.patch.
// SPDX-License-Identifier: GPL-3.0-or-later
// The 68000's phases: the schedule's, a phi2 withheld while DTACK is late, then repay phases for the ones withheld.
`default_nettype none

module t2_cpu_repay (
    input  wire logic        clk,
    input  wire logic        rst,                     // the CPU's reset: no debt, the schedule's own phase types
    input  wire logic        run,                     // phases may be emitted (not held)
    input  wire logic        hold2,                   // withhold a phi2 this clock (fx68k would sample a late DTACK)
    input  wire logic        sched,                   // the schedule's phase this clock (t2_clocken)
    input  wire logic        sched_phi2,              // its type is phi2
    input  wire logic        sched_next,              // the schedule has a phase next clock
    input  wire logic        as_n,
    input  wire logic [1:0]  strobe_n,                // UDS, LDS
    input  wire logic        dtack_n,                 // the DTACK fx68k sees
    output logic        phi1,
    output logic        phi2,
    output logic [9:0]  owed,                    // phases owed
    output logic [9:0]  owed_max,
    output logic [15:0] n_repaid,
    input  wire logic        st_load,
    input  wire logic [31:0] st_in,
    output logic [31:0] st_out
);
    // this clock's phase: the schedule's, its type flipped after an odd number of repaid or withheld phases, or a repay
    logic rp_q;                                  // (a) a repay phase this clock
    logic flip;                                  // (a) an odd number of repaid and withheld phases since reset
    logic last2;                                 // (a) the last phase emitted was phi2
    wire  ty2    = sched ? (sched_phi2 ^ flip) : !last2;
    wire  held   = hold2 && ty2;                 // this clock's phase would be a withheld phi2
    wire  ph     = run && !held && (sched || rp_q);
    wire  rp_now = run && !held && rp_q && !sched;
    wire  w_now  = run && held && sched;         // a scheduled phase withheld
    assign phi1 = ph && !ty2;
    assign phi2 = ph && ty2;
    always_ff @(posedge clk) begin
        if (rst) flip <= 1'b0;
        else if (st_load) flip <= st_in[1];
        else if (rp_now || w_now) flip <= !flip;
    end
    always_ff @(posedge clk) begin
        if (rst) last2 <= 1'b1;
        else if (st_load) last2 <= st_in[0];
        else if (ph) last2 <= ty2;
    end

    // the debt: plus each withheld phase, minus each repay phase
    wire [10:0] o_sum   = {1'b0, owed} + (w_now ? 11'd1 : 11'd0) - (rp_now ? 11'd1 : 11'd0);
    wire [9:0]  owed_d  = o_sum[10] ? 10'h3FF : o_sum[9:0];
    always_ff @(posedge clk) begin
        if (rst) owed <= 10'd0;
        else if (st_load) owed <= st_in[25:16];
        else owed <= owed_d;
    end

    // a repay phase next clock: debt left, no scheduled phase, and no transfer waiting for its DTACK
    wire strobe  = !(&strobe_n);
    wire waiting = !as_n && strobe && dtack_n;
    always_ff @(posedge clk) begin
        if (rst) rp_q <= 1'b0;
        else if (st_load) rp_q <= st_in[2];
        else rp_q <= run && owed_d != 10'd0 && !sched_next && !waiting;
    end

    // counters (saturating)
    always_ff @(posedge clk) begin
        if (rst) begin
            owed_max <= 10'd0;
            n_repaid <= 16'd0;
        end else begin
            if (owed_d > owed_max) owed_max <= owed_d;
            if (rp_now && n_repaid != 16'hFFFF) n_repaid <= n_repaid + 16'd1;
        end
    end
    assign st_out = {6'd0, owed, 13'd0, rp_q, flip, last2};
    wire unused_st = &{1'b0, st_in[31:26], st_in[15:3]};     // the state word's padding
endmodule

`default_nettype wire
