// SPDX-License-Identifier: GPL-3.0-or-later
// Expands a visible sprite row into cells in descriptor order.
// Advances the graphics code for each cell, including a skipped offscreen cell.
// A fully offscreen cell issues no memory request.
// A visible cell queues its placement when the graphics-row request is accepted.

module rzspr_cellgen
  import rzspr_pkg::*;
#(
  parameter int PROFILE    = PROFILE_GAREGGA,
  parameter int DEPTH_LOG2 = 2
) (
  input  logic                clk,
  input  logic                rst,
  input  logic                cancel,
  // work item from the scanner
  input  logic                w_valid,
  output logic                w_ready,
  input  logic [46:0]         w_data,
  // graphics row request (one outstanding slot per meta entry)
  output logic                g_valid,
  input  logic                g_ready,
  output logic [22:0]         g_addr,
  // placement of the requested cell: {sx[9:0], fx, rank[3:0], bank[5:0]}
  output logic                m_valid,
  output logic [20:0]         m_data,
  input  logic [DEPTH_LOG2:0] m_count,
  output logic                idle
);
  localparam int  CB = code_bits(PROFILE);
  localparam logic [18:0] CODE_MASK = (CB == 0) ? 19'd0 : ((19'd1 << CB) - 19'd1);

  logic              busy;
  logic [3:0]        remaining;   // cells still to issue after the current one
  logic signed [9:0] sx_cur;
  logic [18:0]       code_cur;
  logic [2:0]        k_q;
  logic              fx_q;
  logic [3:0]        rank_q;
  logic [5:0]        bank_q;

  logic              visible, credit_ok, step, last, load;
  logic [18:0]       code_next;
  logic              hold_q;      // the request offered last cycle was not accepted yet

  assign visible   = (sx_cur >= -10'sd7) && (sx_cur <= 10'sd319);
  assign credit_ok = !m_count[DEPTH_LOG2];
  // under cancel only a request that was already offered stays valid (no retraction, nothing new)
  assign g_valid   = busy && visible && credit_ok && (!cancel || hold_q);
  assign g_addr    = {code_cur, k_q, 1'b0};        // half-byte address 16*code + 2*row
  assign m_valid   = g_valid && g_ready;
  assign m_data    = {sx_cur, fx_q, rank_q, bank_q};
  assign step      = busy && (!visible || (g_valid && g_ready));
  assign last      = step && (remaining == 4'd0);
  assign w_ready   = !busy || last;
  assign load      = w_valid && w_ready;
  assign idle      = !busy;
  assign code_next = (code_cur + 19'd1) & CODE_MASK;

  always_ff @(posedge clk) begin
    if (rst) hold_q <= 1'b0;
    else     hold_q <= g_valid && !g_ready;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      busy <= 1'b0;
    end else if (cancel) begin
      // an offered request is never retracted: wait for its acceptance, then stop
      if (!g_valid || g_ready) busy <= 1'b0;
    end else begin
      if (load) begin
        busy      <= 1'b1;
        code_cur  <= w_data[46:28];
        k_q       <= w_data[27:25];
        sx_cur    <= w_data[24:15];
        fx_q      <= w_data[14];
        remaining <= w_data[13:10];
        rank_q    <= w_data[9:6];
        bank_q    <= w_data[5:0];
      end else if (step) begin
        if (last) busy <= 1'b0;
        remaining <= remaining - 1'b1;
        sx_cur    <= fx_q ? (sx_cur - 10'sd8) : (sx_cur + 10'sd8);
        code_cur  <= code_next;
      end
    end
  end
endmodule
