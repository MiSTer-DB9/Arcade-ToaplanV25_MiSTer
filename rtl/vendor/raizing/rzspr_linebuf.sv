// SPDX-License-Identifier: GPL-3.0-or-later
// Composes a 320-pixel sprite line in a double buffer with eight merge lanes.
// Pixel X modulo 8 selects the lane and all eight cell pixels can merge in one cycle.

// Each lane keeps occupancy and rank in registers and pixel payloads in registered-read RAM.



// A nonzero pen replaces a lower-ranked or earlier equal-ranked occupant.

module rzspr_linebuf (
  input  logic              clk,
  input  logic              rst,
  // build side
  input  logic              build_buf,
  input  logic              clear_build,   // pulse: all occupancy bits of build_buf cleared
  input  logic              cell_valid,
  input  logic signed [9:0] cell_sx,       // screen x of the cell's leftmost pixel (-7..319)
  input  logic              cell_fx,       // effective horizontal flip
  input  logic [3:0]        cell_rank,
  input  logic [5:0]        cell_bank,
  input  logic [31:0]       cell_pens,     // pens[4*k +: 4] = source pixel k (left to right)
  // emit side: registered read of entry rd_entry (x[8:3]) of buffer emit_buf
  input  logic              emit_buf,
  input  logic [5:0]        rd_entry,
  output wire  [7:0]        q_valid,       // per lane, one cycle after rd_entry
  output wire  [7:0][13:0]  q_sample       // per lane {rank[3:0], bank[5:0], pen[3:0]}
);
  genvar b;
  generate
    for (b = 0; b < 8; b++) begin : g_lane
      logic [2:0]         j;        // which source pixel of the cell lands in this lane
      logic signed [10:0] x;        // its destination x
      logic               in_range;
      logic [5:0]         e;        // entry = x[8:3]
      logic [2:0]         kk;       // source column after flip
      logic [3:0]         pen;
      logic               old_v, hit;
      logic [3:0]         old_rank;
      logic [39:0]        vld [0:1];
      logic [3:0]         rnk [0:39];
      logic [13:0]        mem [0:127];   // {buffer, entry}: entries 0..39 of each buffer are used
      logic [13:0]        q_s;
      logic               q_v;
      assign q_sample[b] = q_s;
      assign q_valid[b]  = q_v;

      assign j        = 3'(b) - cell_sx[2:0];
      assign x        = $signed({cell_sx[9], cell_sx}) + $signed({8'b0, j});
      assign in_range = (x >= 11'sd0) && (x <= 11'sd319);
      assign e        = x[8:3];
      assign kk       = cell_fx ? ~j : j;
      assign pen      = cell_pens[4*kk +: 4];
      assign old_v    = vld[build_buf][e];
      assign old_rank = rnk[e];
      assign hit      = cell_valid && in_range && (pen != 4'd0) && (!old_v || (cell_rank >= old_rank));

      always_ff @(posedge clk) begin
        if (rst) begin
          vld[0] <= '0;
          vld[1] <= '0;
        end else begin
          if (clear_build) vld[build_buf] <= '0;
          if (hit) begin
            vld[build_buf][e] <= 1'b1;
            rnk[e]            <= cell_rank;
          end
        end
      end

      // simple-dual-port payload RAM, registered read, old-data on collision
      always_ff @(posedge clk) begin
        if (hit) mem[{build_buf, e}] <= {cell_rank, cell_bank, pen};
        q_s <= mem[{emit_buf, rd_entry}];
        q_v <= vld[emit_buf][rd_entry];
      end
    end
  endgenerate
endmodule
