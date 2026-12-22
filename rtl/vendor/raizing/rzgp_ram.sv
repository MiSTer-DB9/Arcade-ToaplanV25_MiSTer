// Provides a registered read-write port and a separate registered read-only port.









// Port A returns the old word when it writes and reads the same address.
// Port B returns the old word when port A writes its read address.



// All words start at zero on power-up.
// A game reset does not clear the memory.

// License: GPL-3.0-or-later. New work, see rzgp_pkg.sv header.

`timescale 1ns/1ps
module rzgp_tdp_ram #(
  parameter int AW = 10,
  parameter int DW = 16
) (
  input  logic          clk,
  // Port A: read/write, output register loads only when a_en is high
  input  logic          a_en,
  input  logic          a_we,
  input  logic [AW-1:0] a_addr,
  input  logic [DW-1:0] a_wdata,
  output logic [DW-1:0] a_q,
  // Port B: read-only, output register loads only when b_en is high
  input  logic          b_en,
  input  logic [AW-1:0] b_addr,
  output logic [DW-1:0] b_q
);

  logic [DW-1:0] mem [0:(1<<AW)-1];

  initial begin
    for (int i = 0; i < (1<<AW); i++) mem[i] = '0;
  end

  always @(posedge clk) begin
    if (a_we) mem[a_addr] <= a_wdata;
    if (a_en) a_q <= mem[a_addr];
  end

  always_ff @(posedge clk) begin
    if (b_en) b_q <= mem[b_addr];
  end

endmodule

// Stores the retained sprite descriptors with separate write and registered read ports.
// A simultaneous read and write of the same word returns its old value.





// All words start at zero on power-up.

// License: GPL-3.0-or-later. New work, see rzgp_pkg.sv header.

`timescale 1ns/1ps
module rzgp_sdp_ram #(
  parameter int AW    = 10,
  parameter int DW    = 64,
  parameter int DEPTH = 768
) (
  input  logic          clk,
  input  logic          w_en,
  input  logic [AW-1:0] w_addr,
  input  logic [DW-1:0] w_data,
  input  logic          r_en,
  input  logic [AW-1:0] r_addr,
  output logic [DW-1:0] r_q
);

  logic [DW-1:0] mem [0:DEPTH-1];

  initial begin
    for (int i = 0; i < DEPTH; i++) mem[i] = '0;
  end

  always @(posedge clk) begin
    if (w_en) mem[w_addr] <= w_data;
  end

  always_ff @(posedge clk) begin
    if (r_en) r_q <= mem[r_addr];
  end

endmodule
