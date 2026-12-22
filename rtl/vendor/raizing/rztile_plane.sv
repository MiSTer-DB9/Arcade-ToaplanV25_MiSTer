// SPDX-License-Identifier: GPL-3.0-or-later
// Fetches and emits one tile plane's 320-pixel line.


// The worker uses the parent's captured coordinates, direction, and banks for the whole job.
// The source X coordinate walks in the selected direction modulo 512 at a fixed source Y.
// The fetcher reads a descriptor for each newly visited map cell.
// One graphics request supplies each visited group of up to eight pixels.
// A two-entry FIFO holds fetched groups for the emitter.
// The emitter decodes each group and forwards one ordered sample per output handshake.


// Each descriptor packs the attribute in the low half and the code in the high half.
// The palette bank comes from attribute bits 6:0 and the raw rank comes from bits 11:8.
// Pen zero is transparent for every palette bank.


module rztile_plane #(
  parameter int PROFILE    = 2,
  parameter bit CHECK_TAGS = 1'b1
) (
  input  logic        clk,
  input  logic        rst,
  // job snapshot and control
  input  logic        clear,          // one-cycle pulse: a job was accepted (counts reset)
  input  logic        start,          // one-cycle pulse: begin the line (snapshot stable)
  input  logic        cancel,         // level: suppress output, retire, go idle
  input  logic [8:0]  x0,
  input  logic [8:0]  y,
  input  logic        dir,            // 0: +1 per destination pixel, 1: -1
  input  logic [31:0] banks,
  // descriptor service (this plane's port, one outstanding)
  output logic        desc_req_valid,
  input  logic        desc_req_ready,
  output logic [9:0]  desc_req_index,
  output logic [3:0]  desc_req_tag,
  input  logic        desc_rsp_valid,
  output logic        desc_rsp_ready,
  input  logic [31:0] desc_rsp_pair,
  input  logic [3:0]  desc_rsp_tag,
  // graphics request through the parent's arbiter
  output logic        gfx_want,
  output logic [22:0] gfx_addr,
  input  logic        gfx_grant,      // this plane's request fired this cycle
  input  logic        gfx_rsp_fire,   // this plane's response is on gfx_rsp_data now
  input  logic [31:0] gfx_rsp_data,
  // pixel output channel
  output logic        pix_valid,
  input  logic        pix_ready,
  output logic [8:0]  pix_d,
  output logic        pix_opaque,
  output logic [3:0]  pix_rank,
  output logic [10:0] pix_index,
  // status
  output logic        fetch_idle,     // fetch FSM idle, no descriptor outstanding
  output logic [8:0]  accepted,
  output logic        line_done,      // accepted == 320
  output logic        f_desc_stray,   // pulses
  output logic        f_desc_tag,
  output logic        f_desc_edge,
  output logic        abort_req       // same-edge response: parent must fault the job
);
  import rztile_pkg::*;

  // ---------------------------------------------------------------- fetch
  typedef enum logic [2:0] {
    F_IDLE  = 3'd0,
    F_NEXT  = 3'd1,
    F_DESC  = 3'd2,
    F_DWAIT = 3'd3,
    F_GFX   = 3'd4,
    F_GWAIT = 3'd5,
    F_PUSH  = 3'd6
  } fstate_e;

  fstate_e     fstate;
  logic [8:0]  sx;          // source x of the current group's first pixel
  logic [8:0]  rem;         // destination pixels still to fetch (320..0)
  logic [8:0]  dst;         // destination position of the current group
  logic [9:0]  cur_cell;
  logic        have_desc;
  logic [6:0]  bank_q;      // attr[6:0]
  logic [3:0]  rank_q;      // attr[11:8], raw
  logic [15:0] code_q;      // pair[31:16]
  logic        desc_out;
  logic [3:0]  desc_out_tag, desc_seq;

  // per-group combinational values
  logic [9:0]  cell_idx;
  logic [2:0]  p0;
  logic [3:0]  span, count;
  logic [8:0]  sx_next;
  logic        need_desc;
  // The descriptor index wraps at 32 columns and rows within each plane (Garegga PCB A33-P15/P16).
  assign cell_idx  = {y[8:4], sx[8:4]};
  assign p0        = sx[2:0];
  assign span      = dir ? ({1'b0, p0} + 4'd1) : (4'd8 - {1'b0, p0});
  assign count     = (rem < {5'd0, span}) ? rem[3:0] : span;
  assign sx_next   = dir ? (sx - {5'd0, count}) : (sx + {5'd0, count});
  assign need_desc = !have_desc || (cell_idx != cur_cell);

  rztile_gfxaddr #(.PROFILE(PROFILE)) u_addr (
    .code  (code_q),
    .qx    (sx[3]),
    .qy    (y[3]),
    .row   (y[2:0]),
    .banks (banks),
    .addr  (gfx_addr)
  );
  assign gfx_want = (fstate == F_GFX) && !cancel;

  // descriptor port: request held until accepted; response always consumable
  logic desc_req_fire, dtag_match, drsp_take;
  assign desc_req_valid = (fstate == F_DESC);
  assign desc_req_index = cell_idx;
  assign desc_req_tag   = desc_seq;
  assign desc_rsp_ready = 1'b1;
  assign desc_req_fire  = desc_req_valid && desc_req_ready;
  assign dtag_match     = !CHECK_TAGS || (desc_rsp_tag == desc_out_tag);
  assign drsp_take      = desc_rsp_valid && desc_out && (dtag_match || cancel);
  assign f_desc_tag     = desc_rsp_valid && desc_out && !dtag_match;
  assign f_desc_stray   = desc_rsp_valid && !desc_out && !desc_req_fire;
  assign f_desc_edge    = desc_rsp_valid && !desc_out && desc_req_fire;
  // A same-edge or wrong-tag response can retire the descriptor request and fault the job.


  assign abort_req      = f_desc_edge || (f_desc_tag && !cancel);
  assign fetch_idle     = (fstate == F_IDLE) && !desc_out;

  // The worker ignores attribute bits 15:12 and 7.



  /* verilator lint_off UNUSEDSIGNAL */
  logic [4:0] attr_unmodeled;
  assign attr_unmodeled = {desc_rsp_pair[15:12], desc_rsp_pair[7]};
  /* verilator lint_on UNUSEDSIGNAL */

  // FIFO entry: {data[31:0], bank[6:0], rank[3:0], p0[2:0], count[3:0], dst[8:0]}
  localparam int EW = 32 + 7 + 4 + 3 + 4 + 9;
  logic          fin_valid, fin_ready, fout_valid, fout_ready;
  logic [EW-1:0] fin_data, fout_data, entry_now, entry_hold;

  assign entry_now = {gfx_rsp_data, bank_q, rank_q, p0, count, dst};
  assign fin_valid = !cancel && (((fstate == F_GWAIT) && gfx_rsp_fire) || (fstate == F_PUSH));
  assign fin_data  = (fstate == F_PUSH) ? entry_hold : entry_now;

  rztile_fifo2 #(.W(EW)) u_fifo (
    .clk       (clk),
    .rst       (rst),
    .clear     (cancel || clear),
    .in_valid  (fin_valid),
    .in_ready  (fin_ready),
    .in_data   (fin_data),
    .out_valid (fout_valid),
    .out_ready (fout_ready),
    .out_data  (fout_data)
  );

  always_ff @(posedge clk) begin
    if (rst) begin
      fstate       <= F_IDLE;
      desc_out     <= 1'b0;
      desc_out_tag <= 4'd0;
      desc_seq     <= 4'd0;
      have_desc    <= 1'b0;
      sx           <= 9'd0;
      rem          <= 9'd0;
      dst          <= 9'd0;
      cur_cell     <= 10'd0;
      bank_q       <= 7'd0;
      rank_q       <= 4'd0;
      code_q       <= 16'd0;
      entry_hold   <= '0;
    end else begin
      // descriptor outstanding bookkeeping
      if (desc_req_fire) begin
        desc_seq <= desc_seq + 4'd1;
        if (!f_desc_edge) begin
          desc_out     <= 1'b1;
          desc_out_tag <= desc_seq;
        end
      end
      if (drsp_take || f_desc_tag) desc_out <= 1'b0;

      case (fstate)
        F_IDLE: begin
          if (start) begin
            sx        <= x0;
            rem       <= 9'(PIXELS_PER_PLANE);
            dst       <= 9'd0;
            have_desc <= 1'b0;
            fstate    <= F_NEXT;
          end
        end
        F_NEXT: begin
          if (cancel)           fstate <= F_IDLE;
          else if (rem == 9'd0) fstate <= F_IDLE;
          else if (need_desc)   fstate <= F_DESC;
          else                  fstate <= F_GFX;
        end
        F_DESC: begin
          // the request is never retracted, even under cancel
          if (desc_req_fire) begin
            if (f_desc_edge) fstate <= F_IDLE;
            else             fstate <= F_DWAIT;
          end
        end
        F_DWAIT: begin
          if (drsp_take) begin
            bank_q    <= desc_rsp_pair[6:0];
            rank_q    <= desc_rsp_pair[11:8];
            code_q    <= desc_rsp_pair[31:16];
            cur_cell  <= cell_idx;
            have_desc <= 1'b1;
            if (cancel) fstate <= F_IDLE;
            else        fstate <= F_GFX;
          end else if (f_desc_tag) begin
            fstate <= F_IDLE;             // retired by fault; parent aborts
          end
        end
        F_GFX: begin
          if (cancel)         fstate <= F_IDLE;
          else if (gfx_grant) fstate <= F_GWAIT;
        end
        F_GWAIT: begin
          if (cancel) fstate <= F_IDLE;      // the arbiter retires the response
          else if (gfx_rsp_fire) begin
            if (fin_ready) begin
              sx     <= sx_next;
              rem    <= rem - {5'd0, count};
              dst    <= dst + {5'd0, count};
              fstate <= F_NEXT;
            end else begin
              entry_hold <= entry_now;
              fstate     <= F_PUSH;
            end
          end
        end
        F_PUSH: begin
          if (cancel) fstate <= F_IDLE;
          else if (fin_ready) begin
            sx     <= sx_next;
            rem    <= rem - {5'd0, count};
            dst    <= dst + {5'd0, count};
            fstate <= F_NEXT;
          end
        end
        default: fstate <= F_IDLE;
      endcase
    end
  end

  // ----------------------------------------------------------------- emit
  logic [31:0] e_data, pens;
  logic [6:0]  e_bank;
  logic [3:0]  e_rank, e_count, pen;
  logic [2:0]  e_p0, i, k;
  logic [8:0]  e_dst, acc;
  logic        pix_fire, last;

  assign e_dst   = fout_data[8:0];
  assign e_count = fout_data[12:9];
  assign e_p0    = fout_data[15:13];
  assign e_rank  = fout_data[19:16];
  assign e_bank  = fout_data[26:20];
  assign e_data  = fout_data[58:27];

  rztile_rowdec u_dec (.raw(e_data), .pens(pens));

  assign k          = dir ? (e_p0 - i) : (e_p0 + i);
  assign pen        = pens[4*k +: 4];
  assign pix_valid  = fout_valid && !cancel;
  assign pix_d      = e_dst + {6'd0, i};
  assign pix_opaque = (pen != 4'd0);
  assign pix_rank   = e_rank;
  assign pix_index  = {e_bank, pen};
  assign pix_fire   = pix_valid && pix_ready;
  assign last       = ({1'b0, i} == (e_count - 4'd1));
  assign fout_ready = pix_fire && last;

  always_ff @(posedge clk) begin
    if (rst) begin
      i   <= 3'd0;
      acc <= 9'd0;
    end else if (clear) begin
      i   <= 3'd0;
      acc <= 9'd0;
    end else if (cancel) begin
      i   <= 3'd0;
    end else if (pix_fire) begin
      i   <= last ? 3'd0 : (i + 3'd1);
      acc <= acc + 9'd1;
    end
  end

  assign accepted  = acc;
  assign line_done = (acc == 9'(PIXELS_PER_PLANE));
endmodule

// SPDX-License-Identifier: GPL-3.0-or-later
// Buffers two entries in registers with ready and valid on both ports.
// Clear discards both entries and neither entry is serialized.

module rztile_fifo2 #(
  parameter int W = 8
) (
  input  logic         clk,
  input  logic         rst,
  input  logic         clear,
  input  logic         in_valid,
  output logic         in_ready,
  input  logic [W-1:0] in_data,
  output logic         out_valid,
  input  logic         out_ready,
  output logic [W-1:0] out_data
);
  logic [W-1:0] d0, d1;
  logic         v0, v1;
  logic         push, pop;

  assign out_valid = v0;
  assign out_data  = d0;
  assign in_ready  = !v1;
  assign push      = in_valid && in_ready;
  assign pop       = out_valid && out_ready;

  always_ff @(posedge clk) begin
    if (rst || clear) begin
      v0 <= 1'b0;
      v1 <= 1'b0;
    end else begin
      if (push && pop) begin
        d0 <= in_data;            // v1 is 0 whenever push is possible
      end else if (push) begin
        if (!v0) begin d0 <= in_data; v0 <= 1'b1; end
        else     begin d1 <= in_data; v1 <= 1'b1; end
      end else if (pop) begin
        if (v1) begin d0 <= d1; v1 <= 1'b0; end
        else     v0 <= 1'b0;
      end
    end
  end
endmodule
