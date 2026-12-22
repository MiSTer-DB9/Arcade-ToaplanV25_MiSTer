// Stores the canonical tile and sprite words for CPU, state, and renderer access.


// The first three 0x800-word windows each store 1024 attribute and code pairs.
// The next 0x400 words hold 256 four-word sprite entries mirrored at 0x1C00.
// The VRAM decode uses the low 13 pointer bits.




// Each tile region uses an even attribute bank and an odd code bank.

// Tile banks share port A with CPU and state access and use port B for renderer reads.
// Each of the four sprite banks stores one word from each entry.
// Sprite banks use port A for CPU and state access and port B for the capture copy.


// A tile read returns its descriptor on the following cycle and holds it until the next read.

// The descriptor packs the attribute into bits 31:16 and the code into bits 15:0.

// A sprite read returns the entry on the following cycle with word 0 in the low bits.

// Port A returns the requested word on the following cycle and holds it until the next access.


// License: GPL-3.0-or-later. New work, see rzgp_pkg.sv header.

`timescale 1ns/1ps
module rzgp_vram (
  input  logic        clk,
  input  logic        rst,             // resets valid flags only; RAM contents persist
  // Port A (CPU command owner, or state access while quiesced)
  input  logic        a_en,
  input  logic        a_we,
  input  logic [12:0] a_addr,
  input  logic [15:0] a_wdata,
  output logic [15:0] a_rdata,
  output logic        a_sprite_write,   // pulse: this cycle writes the sprite region
  // Renderer tile descriptor services (one per plane)
  input  logic        t0_en,
  input  logic [9:0]  t0_idx,
  output logic [31:0] t0_pair,
  output logic        t0_valid,
  input  logic        t1_en,
  input  logic [9:0]  t1_idx,
  output logic [31:0] t1_pair,
  output logic        t1_valid,
  input  logic        t2_en,
  input  logic [9:0]  t2_idx,
  output logic [31:0] t2_pair,
  output logic        t2_valid,
  // Sprite entry read service for the capture copy engine
  input  logic        s_en,
  input  logic [7:0]  s_entry,
  output logic [63:0] s_data,
  output logic        s_valid
);

  // ----- port A decode -------------------------------------------------
  logic [1:0] a_region;      // 0..2 tile, 3 sprite
  logic       a_is_sprite;
  logic       a_tile_bank;   // 0 attr (even), 1 code (odd)
  logic [9:0] a_tile_idx;
  logic [7:0] a_spr_entry;
  logic [1:0] a_spr_word;

  always_comb begin
    a_region    = a_addr[12:11];
    a_is_sprite = (a_region == 2'd3);
    a_tile_bank = a_addr[0];
    a_tile_idx  = a_addr[10:1];
    a_spr_entry = a_addr[9:2];   // bit 10 ignored: 0x1c00..0x1fff mirror
    a_spr_word  = a_addr[1:0];
    a_sprite_write = a_we & a_is_sprite;
  end

  // ----- tile banks ----------------------------------------------------
  logic [15:0] tile_a_q [0:2][0:1];
  logic [15:0] tile_b_q [0:2][0:1];
  logic        tile_a_en [0:2][0:1];
  logic        tile_a_we [0:2][0:1];
  logic        tile_b_en [0:2];
  logic [9:0]  tile_b_idx [0:2];

  always_comb begin
    tile_b_en[0]  = t0_en;  tile_b_idx[0] = t0_idx;
    tile_b_en[1]  = t1_en;  tile_b_idx[1] = t1_idx;
    tile_b_en[2]  = t2_en;  tile_b_idx[2] = t2_idx;
    for (int r = 0; r < 3; r++) begin
      for (int b = 0; b < 2; b++) begin
        tile_a_en[r][b] = a_en & ~a_is_sprite & (a_region == 2'(r)) & (a_tile_bank == 1'(b));
        tile_a_we[r][b] = a_we & ~a_is_sprite & (a_region == 2'(r)) & (a_tile_bank == 1'(b));
      end
    end
  end

  genvar gr, gb;
  generate
    for (gr = 0; gr < 3; gr++) begin : g_region
      for (gb = 0; gb < 2; gb++) begin : g_bank
        rzgp_tdp_ram #(.AW(10), .DW(16)) u_tile (
          .clk     (clk),
          .a_en    (tile_a_en[gr][gb]),
          .a_we    (tile_a_we[gr][gb]),
          .a_addr  (a_tile_idx),
          .a_wdata (a_wdata),
          .a_q     (tile_a_q[gr][gb]),
          .b_en    (tile_b_en[gr]),
          .b_addr  (tile_b_idx[gr]),
          .b_q     (tile_b_q[gr][gb])
        );
      end
    end
  endgenerate

  // ----- sprite banks --------------------------------------------------
  logic [15:0] spr_a_q [0:3];
  logic [15:0] spr_b_q [0:3];
  logic        spr_a_en [0:3];
  logic        spr_a_we [0:3];

  always_comb begin
    for (int w = 0; w < 4; w++) begin
      spr_a_en[w] = a_en & a_is_sprite & (a_spr_word == 2'(w));
      spr_a_we[w] = a_we & a_is_sprite & (a_spr_word == 2'(w));
    end
  end

  genvar gw;
  generate
    for (gw = 0; gw < 4; gw++) begin : g_sprbank
      rzgp_tdp_ram #(.AW(8), .DW(16)) u_spr (
        .clk     (clk),
        .a_en    (spr_a_en[gw]),
        .a_we    (spr_a_we[gw]),
        .a_addr  (a_spr_entry),
        .a_wdata (a_wdata),
        .a_q     (spr_a_q[gw]),
        .b_en    (s_en),
        .b_addr  (s_entry),
        .b_q     (spr_b_q[gw])
      );
    end
  endgenerate

  // ----- port A read-data mux (select registered with the read) -------
  logic       rd_is_sprite_q;
  logic [1:0] rd_region_q;
  logic       rd_bank_q;
  logic [1:0] rd_word_q;

  always_ff @(posedge clk) begin
    if (rst) begin
      rd_is_sprite_q <= 1'b0;
      rd_region_q    <= 2'd0;
      rd_bank_q      <= 1'b0;
      rd_word_q      <= 2'd0;
    end else if (a_en) begin
      rd_is_sprite_q <= a_is_sprite;
      rd_region_q    <= a_region;
      rd_bank_q      <= a_tile_bank;
      rd_word_q      <= a_spr_word;
    end
  end

  always_comb begin
    if (rd_is_sprite_q) a_rdata = spr_a_q[rd_word_q];
    else                a_rdata = tile_a_q[rd_region_q][rd_bank_q];
  end

  // ----- renderer outputs ----------------------------------------------
  always_comb begin
    t0_pair = {tile_b_q[0][0], tile_b_q[0][1]};
    t1_pair = {tile_b_q[1][0], tile_b_q[1][1]};
    t2_pair = {tile_b_q[2][0], tile_b_q[2][1]};
    s_data  = {spr_b_q[3], spr_b_q[2], spr_b_q[1], spr_b_q[0]};
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      t0_valid <= 1'b0;
      t1_valid <= 1'b0;
      t2_valid <= 1'b0;
      s_valid  <= 1'b0;
    end else begin
      t0_valid <= t0_en;
      t1_valid <= t1_en;
      t2_valid <= t2_en;
      s_valid  <= s_en;
    end
  end

endmodule
