// SPDX-License-Identifier: GPL-3.0-or-later
// W7: exact lookahead registers for ikautil_sdram's one-clock issue stage (PHASE3_TRUXTON2_PLAN 5r, L1-L6). Each holds,
// at every clock, the value of the upstream expression it replaces, loaded one clock early from that value's next state,
// so the patched controller grants, commands and answers on the same clock as upstream (ikautil_sdram W7_LA = 1).
// L3's registered bank flags and L6's one-hot grant follow MiSTer-devel/Arcade-RaizingMD_MiSTer b718fb0
// rtl/memory/ika95/ikautil_sdram_rz.sv lines 385-391, 556-578 and 697-737 (Copyright (c) 2026, Raki, BSD-2-Clause; the
// licence text is rtl/modules/ikautil_sdram/LICENSE). Line references "l." are ikautil_sdram.sv's upstream text.
`default_nettype none

module t2_sdram_la #(
    parameter int         DQM_SHARED = 1,
    parameter int         RFSHCNT    = 9,
    parameter bit [11:0]  SLOT_ENS   = 12'hFFF,      // enabled slots
    parameter bit [35:0]  SLOT_BANKS = 36'd0,        // slot s's bank (the even bank of a ROM pair) at [3*s +: 3]
    parameter bit [275:0] SLOT_SAS   = 276'd0        // slot s's start address at [23*s +: 23]
) (
    input  logic               i_CLK,
    input  logic               i_RST_n,
    input  logic               init_done,
    // operation units
    input  logic [2:0]         u_busy,
    input  logic [2:0][4:0]    u_ctr,
    input  logic [2:0]         u_chip,
    input  logic [2:0][1:0]    u_type,
    input  logic [2:0]         u_rw,
    input  logic [2:0][2:0]    u_bank,
    input  logic [1:0]         free_unit,
    // the decision (upstream text)
    input  logic               gr_valid,
    input  logic [2:0]         gr_class,
    input  logic [2:0]         gr_bank,
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [3:0]         gr_slot,        // the self-checks' only
    /* verilator lint_on UNUSEDSIGNAL */
    input  logic [11:0]        c_valid,
    input  logic [11:0][2:0]   c_class,
    input  logic [11:0][2:0]   c_bank,
    input  logic               pl_valid,
    input  logic [2:0]         pl_class,
    input  logic [2:0]         pl_bank,
    // bank tracker
    input  logic [7:0]         bk_open,
    input  logic [7:0][12:0]   bk_row,
    input  logic [7:0][1:0]    bk_ops,
    input  logic [7:0][3:0]    bk_rc,
    input  logic [7:0][3:0]    bk_ras,
    input  logic [7:0][3:0]    bk_rp,
    input  logic [7:0][3:0]    bk_wr,
    // requests: held (pending, req_addr; index 12 the preload) and offered (the slot and preload addresses)
    input  logic [12:0]        pending,
    input  logic [12:0][22:0]  req_addr,
    input  logic [11:0][22:0]  a_in,
    input  logic [25:10]       pl_a_in,        // the preload address's bank and row
    // refresh engine
    input  logic               rfsh_edge,
    input  logic [7:0]         rfsh_debt,
    input  logic               rfsh_chip,
    // the replaced values
    output logic [2:0][17:0]   u_word,         // l.376-377
    output logic [1:0][3:0]    inh_chip,       // l.384-391
    output logic               inh_cmd,
    output logic [7:0]         can_act,        // l.352-353
    output logic [7:0]         can_pre,
    output logic               all_closed,     // rfsh_all_closed, l.414-417
    output logic [11:0][1:0]   hit,            // m0, m1 of each slot, l.447-448
    output logic               pl_m,           // l.474
    output logic               rfsh_busy,      // l.412
    output logic [1:0]         ref_act,        // ref_act_c0, ref_act_c1, l.401-402
    output logic [12:0]        gr_row,         // req_addr[gr_slot][22:10] at a grant, l.566 and l.626
    output logic [9:0]         gr_col          // req_addr[gr_slot][9:0], l.567
);

/* verilator lint_off UNUSEDPARAM */
`include "ikautil_sdram_ucode.svh"
/* verilator lint_on UNUSEDPARAM */

localparam int NUNIT = 3;
localparam int NSLOT = 12;
localparam int NSRC  = 13;   // the slots and the preload port
localparam int PLIDX = 12;

// the upstream table in DQM_SHARED's variant (l.377)
function automatic logic [17:0] uc(input logic [8:0] a);
    return (DQM_SHARED != 0) ? UCODE_SHR[a] : UCODE_DED[a];
endfunction

// bank k (0: the named bank, 1: its mirror partner) of slot s
function automatic int bank_of(input int s, input int k);
    return int'(SLOT_BANKS[3*s +: 3]) ^ k;
endfunction

// source g can open, close or hit bank b: a slot's pair (an RW slot's own bank), the preload any bank
function automatic bit touch(input int g, input int b);
    if (g == PLIDX) return 1'b1;
    if (!SLOT_ENS[g]) return 1'b0;
    return b == bank_of(g, 0) || (g < 8 && b == bank_of(g, 1));
endfunction

// sources s and g (s != g) share a bank
function automatic bit share(input int s, input int g);
    for (int b = 0; b < 8; b++) if (touch(s, b) && touch(g, b)) return 1'b1;
    return 1'b0;
endfunction

// the next word of a unit at table address a (its counter + 1), and a load's first word, both elaboration constants
(* romstyle = "logic" *) logic [17:0] unext [0:511];
logic [17:0] w0 [0:15];
genvar a, w;
generate for (a = 0; a < 512; a = a + 1) begin : g_unext
    localparam logic [8:0] A = 9'(a);
    assign unext[a] = uc({A[8:5], 5'(A[4:0] + 5'd1)});
end endgenerate
generate for (w = 0; w < 16; w = w + 1) begin : g_w0
    assign w0[w] = uc({4'(w), 5'd0});
end endgenerate


//
//  L6: one-hot grant (RaizingMD gr_1h, c_below) and the granted row and column
//

logic [12:0] gr_1h;
logic [11:0] c_below;   // c_below[i] = |c_valid[i-1:0]
always_comb
    for (int g = 0; g < NSLOT; g++) c_below[g] = |(c_valid & ((12'd1 << g) - 12'd1));

always_comb begin
    gr_1h = '0;
    if (!rfsh_busy && init_done) begin
        if (pl_valid) gr_1h[PLIDX] = 1'b1;
        else for (int g = 0; g < NSLOT; g++) gr_1h[g] = c_valid[g] && !c_below[g];
    end
end

always_comb begin
    gr_row = '0;
    gr_col = '0;
    for (int g = 0; g < NSRC; g++) begin
        if (gr_1h[g]) begin
            gr_row = gr_row | req_addr[g][22:10];
            gr_col = gr_col | req_addr[g][9:0];
        end
    end
end

// each source's class and bank (index 12 the preload), and the grant's effect on each bank
logic [12:0][2:0] s_class, s_bank;
assign s_class = {pl_class, c_class};
assign s_bank  = {pl_bank, c_bank};

logic [7:0] act_b, col_b, pre_b;   // an ACT, a column op, a PRE granted on bank b this clock
always_comb begin
    act_b = '0;
    col_b = '0;
    pre_b = '0;
    for (int b = 0; b < 8; b++) begin
        for (int g = 0; g < NSRC; g++) begin
            if (touch(g, b) && gr_1h[g] && s_bank[g] == 3'(b)) begin
                if (s_class[g][2:1] == 2'b01) act_b[b] = 1'b1;
                if (s_class[g][2:1] == 2'b00) col_b[b] = 1'b1;
                if (s_class[g] == 3'd4)       pre_b[b] = 1'b1;
            end
        end
        // the refresh engine's PRE, outside the one-hot grant
        if (gr_valid && rfsh_busy && gr_class == 3'd4 && gr_bank == 3'(b)) pre_b[b] = 1'b1;
    end
end


//
//  L1: microcode words, one clock early
//

logic [2:0]       keep;   // the unit is still busy next clock (l.538-540)
logic [2:0]       load;   // the grant loads the unit (l.554, l.561)
logic [2:0][17:0] nxt;    // the word the unit runs next clock if it stays busy
always_comb begin
    for (int u = 0; u < NUNIT; u++) begin
        keep[u] = u_busy[u] && !u_word[u][8];
        load[u] = gr_valid && gr_class != 3'd4 && free_unit == 2'(u);
        nxt[u]  = unext[{u_chip[u], u_type[u], u_rw[u], u_ctr[u]}];
    end
end

// The grant already identifies the first microinstruction for L2. Load it
// here too, keeping first-word decode off the registered SDRAM pin paths.
logic [17:0] w0_gr;
always_comb
    w0_gr = w0[{gr_bank[2], (gr_class == 3'd5) ? 3'b100 : gr_class}];

always_ff @(posedge i_CLK) begin
    if (!i_RST_n) u_word <= '0;
    else for (int u = 0; u < NUNIT; u++) begin
        if (load[u]) u_word[u] <= w0_gr;
        else u_word[u] <= keep[u] ? nxt[u] : 18'd0;
    end
end


//
//  L2: merged inhibits, one clock early
//

wire gr_load = gr_valid && gr_class != 3'd4;  // PRE does not load an operation unit

logic [1:0][3:0] inh_d, w0inh_d;
logic            inhcmd_d, w0cmd_d;
always_comb begin
    inh_d    = '0;
    inhcmd_d = 1'b0;
    for (int u = 0; u < NUNIT; u++) begin
        if (keep[u]) begin
            for (int c = 0; c < 2; c++)
                inh_d[c] = inh_d[c] | ((u_chip[u] == 1'(c)) ? nxt[u][12:9] : nxt[u][16:13]);
            inhcmd_d = inhcmd_d | nxt[u][17];
        end
    end
    for (int c = 0; c < 2; c++)
        w0inh_d[c] = !gr_load ? 4'd0 : (gr_bank[2] == 1'(c)) ? w0_gr[12:9] : w0_gr[16:13];
    w0cmd_d = gr_load && w0_gr[17];
end

logic [1:0][3:0] inh_q;      // (b) the running units' inhibits for next clock
logic [1:0][3:0] w0inh_q;    // (b) the loaded unit's first-word inhibits
logic            inhcmd_q;   // (b)
logic            w0cmd_q;    // (b) constant 0 with the f95 table (INHCMD of every first word is 0)
always_ff @(posedge i_CLK) begin
    if (!i_RST_n) begin
        inh_q    <= '0;
        w0inh_q  <= '0;
        inhcmd_q <= 1'b0;
        w0cmd_q  <= 1'b0;
    end
    else begin
        inh_q    <= inh_d;
        w0inh_q  <= w0inh_d;
        inhcmd_q <= inhcmd_d;
        w0cmd_q  <= w0cmd_d;
    end
end

assign inh_chip[0] = inh_q[0] | w0inh_q[0];
assign inh_chip[1] = inh_q[1] | w0inh_q[1];
assign inh_cmd     = inhcmd_q | w0cmd_q;


//
//  L3: bank guards from the bank tracker's next state (l.580-634)
//

logic [7:0][1:0] r_b;        // units retiring on bank b this clock (l.586-587)
logic [7:0]      reload_b;   // a unit drives write data to bank b this clock (l.612-614)
always_comb begin
    r_b      = '0;
    reload_b = '0;
    for (int b = 0; b < 8; b++) begin
        for (int u = 0; u < NUNIT; u++) begin
            if (u_busy[u] && u_word[u][8] && u_type[u] != 2'd2 && u_bank[u] == 3'(b)) r_b[b] = r_b[b] + 2'd1;
            if (u_busy[u] && u_word[u][3] && u_bank[u] == 3'(b)) reload_b[b] = 1'b1;
        end
    end
end

logic [7:0] open_n, z0, z1, opsz_n, rc0_n, ras0_n, rp0_n, wr0_n;
logic [7:0] can_act_d, can_pre_d, closed_d;
always_comb begin
    for (int b = 0; b < 8; b++) begin
        open_n[b]    = act_b[b] || (!pre_b[b] && bk_open[b]);
        z0[b]        = 2'(bk_ops[b] - r_b[b]) == 2'd0;
        z1[b]        = 2'(bk_ops[b] - r_b[b] + 2'd1) == 2'd0;
        opsz_n[b]    = (act_b[b] || col_b[b]) ? z1[b] : z0[b];
        rc0_n[b]     = act_b[b]    ? (4'(UC_tRC)  == 4'd0) : (bk_rc[b]  <= 4'd1);
        ras0_n[b]    = act_b[b]    ? (4'(UC_tRAS) == 4'd0) : (bk_ras[b] <= 4'd1);
        rp0_n[b]     = pre_b[b]    ? (4'(UC_tRP)  == 4'd0) : (bk_rp[b]  <= 4'd1);
        wr0_n[b]     = reload_b[b] ? (4'(UC_tWR)  == 4'd0) : (bk_wr[b]  <= 4'd1);
        can_act_d[b] = !open_n[b] && opsz_n[b] && rc0_n[b] && rp0_n[b];
        can_pre_d[b] =  open_n[b] && opsz_n[b] && ras0_n[b] && wr0_n[b];
        closed_d[b]  = !open_n[b] && opsz_n[b] && rp0_n[b];
    end
end

logic [7:0] can_act_q;      // (b) bk_can_act
logic [7:0] can_pre_q;      // (b) bk_can_pre
logic [1:0] allclosed_q;    // (b) every bank of chip c closed, with no op in flight and tRP met
always_ff @(posedge i_CLK) begin
    if (!i_RST_n) begin
        can_act_q   <= 8'hFF;
        can_pre_q   <= 8'h00;
        allclosed_q <= 2'b11;
    end
    else begin
        can_act_q   <= can_act_d;
        can_pre_q   <= can_pre_d;
        allclosed_q <= {&closed_d[7:4], &closed_d[3:0]};
    end
end

assign can_act    = can_act_q;
assign can_pre    = can_pre_q;
assign all_closed = rfsh_chip ? allclosed_q[1] : allclosed_q[0];


//
//  L4: row hits with exact forwarding (a hit is consumed only while its slot is pending)
//

logic [11:0][22:0] nxt_addr;   // the address a slot would capture this clock (l.300, l.305)
logic [12:0][12:0] in_row;     // the row each source would capture this clock
logic [12:0][12:0] rq_row;     // the row each source holds
logic [12:0][12:0] cur_row;    // the row each source has next clock if it is pending then
always_comb begin
    for (int s = 0; s < NSLOT; s++) begin
        nxt_addr[s] = SLOT_SAS[23*s +: 23] + a_in[s];
        in_row[s]   = nxt_addr[s][22:10];
    end
    in_row[PLIDX] = pl_a_in[22:10];
    for (int s = 0; s < NSRC; s++) begin
        rq_row[s]  = req_addr[s][22:10];
        cur_row[s] = pending[s] ? rq_row[s] : in_row[s];
    end
end

// peq_q[s][g] (s < g): the rows of s and g are equal, exact whenever both are pending
logic [12:0][12:0] peq_q;      // (b) for the pairs that share a bank only
always_ff @(posedge i_CLK) begin
    for (int s = 0; s < NSRC; s++)
        for (int g = s + 1; g < NSRC; g++)
            if (share(s, g)) peq_q[s][g] <= cur_row[s] == cur_row[g];
end

logic [12:0][7:0] hit_q;       // (b) for each source and each bank it touches
logic [12:0][7:0] act_eq;      // an ACT granted on bank b opens a row equal to source s's
always_comb begin
    act_eq = '0;
    for (int s = 0; s < NSRC; s++)
        for (int b = 0; b < 8; b++)
            for (int g = 0; g < NSRC; g++)
                if (touch(s, b) && touch(g, b) && gr_1h[g] && s_bank[g] == 3'(b) && s_class[g][2:1] == 2'b01) begin
                    if (g == s)          act_eq[s][b] = 1'b1;
                    else if (pending[s]) act_eq[s][b] = act_eq[s][b] | ((s < g) ? peq_q[s][g] : peq_q[g][s]);
                    else                 act_eq[s][b] = act_eq[s][b] | (in_row[s] == rq_row[g]);
                end
end

logic [12:0][7:0] hit_d;
always_comb begin
    hit_d = '0;
    for (int s = 0; s < NSRC; s++)
        for (int b = 0; b < 8; b++)
            if (touch(s, b)) begin
                if (pre_b[b])        hit_d[s][b] = 1'b0;
                else if (act_b[b])   hit_d[s][b] = act_eq[s][b];
                else if (pending[s]) hit_d[s][b] = hit_q[s][b];
                else                 hit_d[s][b] = bk_open[b] && bk_row[b] == in_row[s];
            end
end

always_ff @(posedge i_CLK) begin
    if (!i_RST_n) begin
        for (int s = 0; s < NSRC; s++)
            for (int b = 0; b < 8; b++)
                if (touch(s, b)) hit_q[s][b] <= 1'b0;
    end
    else begin
        for (int s = 0; s < NSRC; s++)
            for (int b = 0; b < 8; b++)
                if (touch(s, b)) hit_q[s][b] <= hit_d[s][b];
    end
end

logic [7:0] pl_bank_1h;        // (b) the preload's bank, one-hot, loaded with its address
always_ff @(posedge i_CLK) begin
    if (!pending[PLIDX]) pl_bank_1h <= 8'd1 << pl_a_in[25:23];
end

always_comb begin
    for (int s = 0; s < NSLOT; s++) begin
        hit[s][0] = touch(s, bank_of(s, 0)) && hit_q[s][bank_of(s, 0)];
        hit[s][1] = s < 8 && touch(s, bank_of(s, 1)) && hit_q[s][bank_of(s, 1)];
    end
    pl_m = |(pl_bank_1h & hit_q[PLIDX]);
end


//
//  L5: refresh flags
//

logic       ref_gr;
logic       rfsh_busy_d;
logic [1:0] ref_act_d;
always_comb begin
    ref_gr = gr_valid && gr_class == 3'd5;
    // the debt's next value is 0 (l.545, l.557: a REF grant wins over the trigger edge)
    rfsh_busy_d = ref_gr    ? (rfsh_debt != 8'd1) :
                  rfsh_edge ? (8'(rfsh_debt + 8'(2 * RFSHCNT)) != 8'd0) : (rfsh_debt != 8'd0);
    for (int c = 0; c < 2; c++) begin
        ref_act_d[c] = ref_gr && gr_bank[2] == 1'(c);
        for (int u = 0; u < NUNIT; u++)
            if (keep[u] && u_type[u] == 2'd2 && u_chip[u] == 1'(c)) ref_act_d[c] = 1'b1;
    end
end

logic       rfsh_busy_q;   // (b) rfsh_debt != 0
logic [1:0] ref_act_q;     // (b) a refresh unit runs on chip c
always_ff @(posedge i_CLK) begin
    if (!i_RST_n) begin
        rfsh_busy_q <= 1'b0;
        ref_act_q   <= 2'b00;
    end
    else begin
        rfsh_busy_q <= rfsh_busy_d;
        ref_act_q   <= ref_act_d;
    end
end

assign rfsh_busy = rfsh_busy_q;
assign ref_act   = ref_act_q;


//
//  simulation self-checks: every shadow against the upstream expression it replaces, where that value is consumed
//

`ifdef SIMULATION
int unsigned chk_errs;              // differences seen (the bench reads this in report mode)
string       chk_first;             // the first difference: tag and time
int          chk_mode;              // 1 (default): $fatal at the first difference; 0: count only
bit          chk_armed;             // a reset has been seen (power-up values are not compared)
initial if (!$value$plusargs("w7_check=%d", chk_mode)) chk_mode = 1;

// each check's place in the checking order
localparam int CK_UWORD = 0, CK_INH = 3, CK_CAN = 4, CK_ALLC = 20, CK_RFSH = 21, CK_REF = 22, CK_HIT = 24,
               CK_PLHIT = 48, CK_GRANT = 49, CK_SPUR = 50, CK_BANK = 51, CK_LOAD = 75, NCHK = 76;

// the tag of check k
function automatic string chk_tag(input int k);
    if (k < CK_INH)   return "UWORD";
    if (k < CK_CAN)   return "INH";
    if (k < CK_ALLC)  return ((k - CK_CAN) % 2 == 0) ? "CAN_ACT" : "CAN_PRE";
    if (k < CK_RFSH)  return "ALL_CLOSED";
    if (k < CK_REF)   return "RFSH_BUSY";
    if (k < CK_HIT)   return "REF_ACT";
    if (k < CK_PLHIT) return "HIT";
    if (k < CK_GRANT) return "PL_HIT";
    if (k < CK_SPUR)  return "GRANT_ONEHOT";
    if (k < CK_BANK)  return "GRANT_ONEHOT_SPURIOUS";
    if (k < CK_LOAD)  return "BANK_DECODE";
    return "LOAD_IDLE";
endfunction

// the first check that differs
function automatic int chk_pos(input logic [NCHK-1:0] bad);
    for (int k = 0; k < NCHK; k++) if (bad[k]) return k;
    return 0;
endfunction

// mode 1: stop at the first difference
task automatic chk(input string tag);
    $fatal(1, "%m: SDRAM_W7_%s_MISMATCH at time %0t", tag, $time);
endtask

// the upstream expressions the shadows replace, and each shadow's difference from them this clock
logic [NCHK-1:0]  chk_bad;
logic [2:0][17:0] chk_uw;
logic [1:0][3:0]  chk_ih;
logic             chk_ic, chk_closed;
logic [1:0]       chk_ra;
always_comb begin
    chk_bad = '0;
    // l.376-377
    for (int u = 0; u < NUNIT; u++) begin
        chk_uw[u] = u_busy[u] ? uc({u_chip[u], u_type[u], u_rw[u], u_ctr[u]}) : 18'd0;
        chk_bad[CK_UWORD + u] = u_word[u] != chk_uw[u];
    end
    // l.384-391
    chk_ih = '0;
    chk_ic = 1'b0;
    for (int u = 0; u < NUNIT; u++) begin
        chk_ih[0] = chk_ih[0] | (u_chip[u] == 1'b0 ? chk_uw[u][12:9] : chk_uw[u][16:13]);
        chk_ih[1] = chk_ih[1] | (u_chip[u] == 1'b1 ? chk_uw[u][12:9] : chk_uw[u][16:13]);
        chk_ic    = chk_ic | chk_uw[u][17];
    end
    chk_bad[CK_INH] = inh_chip != chk_ih || inh_cmd != chk_ic;
    // l.352-353
    for (int b = 0; b < 8; b++) begin
        chk_bad[CK_CAN + 2 * b]     = can_act[b] != (!bk_open[b] && bk_ops[b] == 2'd0 && bk_rc[b] == 4'd0 && bk_rp[b] == 4'd0);
        chk_bad[CK_CAN + 2 * b + 1] = can_pre[b] != ( bk_open[b] && bk_ops[b] == 2'd0 && bk_ras[b] == 4'd0 && bk_wr[b] == 4'd0);
    end
    // l.414-417
    chk_closed = 1'b1;
    for (int b = 0; b < 4; b++)
        if (bk_open[{rfsh_chip, 2'(b)}] || bk_ops[{rfsh_chip, 2'(b)}] != 2'd0 || bk_rp[{rfsh_chip, 2'(b)}] != 4'd0) chk_closed = 1'b0;
    chk_bad[CK_ALLC] = all_closed != chk_closed;
    // l.412, l.401-402
    chk_bad[CK_RFSH] = rfsh_busy != (rfsh_debt != 8'd0);
    for (int c = 0; c < 2; c++) begin
        chk_ra[c] = 1'b0;
        for (int u = 0; u < NUNIT; u++) if (u_busy[u] && u_type[u] == 2'd2 && u_chip[u] == 1'(c)) chk_ra[c] = 1'b1;
        chk_bad[CK_REF + c] = ref_act[c] != chk_ra[c];
    end
    // l.447-448, consumed only while the slot is pending
    for (int s = 0; s < NSLOT; s++) begin
        if (SLOT_ENS[s] && pending[s]) begin
            chk_bad[CK_HIT + 2 * s]     = hit[s][0] != (bk_open[bank_of(s, 0)] && bk_row[bank_of(s, 0)] == rq_row[s]);
            chk_bad[CK_HIT + 2 * s + 1] = hit[s][1] != (s < 8 && bk_open[bank_of(s, 1)] && bk_row[bank_of(s, 1)] == rq_row[s]);
        end
    end
    // l.474
    if (pending[PLIDX]) chk_bad[CK_PLHIT] = pl_m != (bk_open[pl_bank] && bk_row[pl_bank] == rq_row[PLIDX]);
    // RaizingMD's SDRAM_GRANT_ONEHOT checks: slot and preload grants select gr_slot, refresh and idle none
    if (gr_valid && !rfsh_busy)
        chk_bad[CK_GRANT] = gr_1h != (13'd1 << gr_slot) || gr_row != req_addr[gr_slot][22:10] || gr_col != req_addr[gr_slot][9:0];
    else
        chk_bad[CK_SPUR] = gr_1h != 13'd0;
    // the grant's effect on each bank, as l.589-590 and l.616-631 decode it
    for (int b = 0; b < 8; b++) begin
        chk_bad[CK_BANK + 3 * b]     = act_b[b] != (gr_valid && gr_class[2:1] == 2'b01 && gr_bank == 3'(b));
        chk_bad[CK_BANK + 3 * b + 1] = col_b[b] != (gr_valid && gr_class[2:1] == 2'b00 && gr_bank == 3'(b));
        chk_bad[CK_BANK + 3 * b + 2] = pre_b[b] != (gr_valid && gr_class == 3'd4 && gr_bank == 3'(b));
    end
    // a load only goes to an idle unit (draft 2.2)
    if (gr_valid && gr_class != 3'd4) chk_bad[CK_LOAD] = u_busy[free_unit];
end

// armed by a reset
always_ff @(posedge i_CLK)
    if (!i_RST_n) chk_armed <= 1'b1;

// each armed clock's differences: counted, the first one named, and in mode 1 the run stopped
always_ff @(posedge i_CLK) begin
    if (i_RST_n && chk_armed && chk_bad != '0) begin
        chk_errs <= chk_errs + $countones(chk_bad);
        if (chk_first == "") chk_first <= $sformatf("SDRAM_W7_%s_MISMATCH at time %0t", chk_tag(chk_pos(chk_bad)), $time);
        if (chk_mode != 0) chk(chk_tag(chk_pos(chk_bad)));
    end
end
`endif

endmodule
`default_nettype wire
