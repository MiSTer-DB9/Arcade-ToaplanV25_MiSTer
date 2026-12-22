// Owns the GP register requests and retains one response until it is consumed.





// A VRAM data write captures the entire input word regardless of the enabled lanes.









// Accepts commands on the ready/valid edge and publishes a response on the following edge.
// Issues the VRAM access and advances the pointer on the accept edge.
// Holds the response until the router accepts it.
// Reopens admission after the response handshake clears the outstanding command.

// License: GPL-3.0-or-later. New work, see rzgp_pkg.sv header.

`timescale 1ns/1ps
module rzgp_cmd
  import rzgp_pkg::*;
(
  input  logic        clk,
  input  logic        rst,
  input  logic        profile_ok,
  // ---- CPU request (from the independent bus router) ----
  input  logic        req_valid,
  output logic        req_ready,
  input  logic        req_write,
  /* verilator lint_off UNUSEDSIGNAL */
  input  logic [2:0]  req_offset,   // bit 0 is a public-model address alias
  /* verilator lint_on UNUSEDSIGNAL */
  input  logic [15:0] req_data,     // the 16 data wires, not a merged value
  input  logic [1:0]  req_lanes,    // [1] = D15:8 (even/upper), [0] = D7:0 (odd/lower)
  input  logic [7:0]  req_tag,
  // ---- CPU response ----
  output logic        rsp_valid,
  input  logic        rsp_ready,
  output logic [15:0] rsp_data,
  output logic        rsp_fault,
  output logic [7:0]  rsp_tag,
  // ---- external status / interrupt ack ----
  input  logic [15:0] status_word,  // supplied by the status/IRQ timing owner
  output logic        irq_ack,      // one-cycle pulse per accepted ack write
  // ---- VRAM port A (muxed with the state port at the top) ----
  output logic        va_en,
  output logic        va_we,
  output logic [12:0] va_addr,
  output logic [15:0] va_wdata,
  input  logic [15:0] va_rdata,
  // ---- quiesce ----
  input  logic        quiesce_req,
  output logic        cmd_idle,     // no accepted command outstanding
  // ---- live register views ----
  output logic [15:0]  voffs,
  output logic [15:0]  sel_raw,
  output logic [255:0] reg_raw_flat, // [16*i +: 16] = raw register i
  output logic [15:0]  reg_flip,     // selector bit 7 at the last write to i
  output logic [15:0]  reg_written,  // register i written since reset
  // ---- state restore (driven only while quiesced) ----
  input  logic        st_reg_we,
  input  logic [4:0]  st_reg_idx,    // 0 pointer, 1 selector, 16..31 registers
  /* verilator lint_off UNUSEDSIGNAL */
  input  logic [31:0] st_reg_wdata   // [15:0] value, [16] flip, [17] written
  /* verilator lint_on UNUSEDSIGNAL */
);


  // helpers

  function automatic logic [15:0] merge_lanes(input logic [15:0] old_v,
                                              input logic [15:0] new_v,
                                              input logic [1:0]  lanes);
    merge_lanes = {lanes[1] ? new_v[15:8] : old_v[15:8],
                   lanes[0] ? new_v[7:0]  : old_v[7:0]};
  endfunction


  // state

  logic        req_ready_q;
  logic        busy_q;          // == response outstanding
  logic [15:0] voffs_q;
  logic [15:0] sel_raw_q;
  logic [15:0] reg_raw_q [0:15];
  logic [15:0] reg_flip_q;
  logic [15:0] reg_written_q;
  logic [15:0] rsp_data_q;
  logic        rsp_src_vram_q;
  logic        rsp_fault_q;
  logic [7:0]  rsp_tag_q;
  logic        irq_ack_q;


  // decode of the request presented this cycle

  logic        accept;
  logic        fault;
  logic [1:0]  op;
  logic        do_pointer_w, do_vram_w, do_vram_r, do_select_w, do_data_w, do_status_r, do_unhandled_r;
  logic [3:0]  sel_idx;
  logic        busy_d;

  always_comb begin
    accept  = req_valid & req_ready_q & ~rst;
    fault   = (req_lanes == 2'b00) | ~profile_ok;
    op      = req_offset[2:1];                 // bit 0 is an address alias
    sel_idx = sel_raw_q[3:0];                   // The selector decode ignores bits 6:4.
    do_pointer_w   = accept & ~fault &  req_write & (op == OFF_POINTER);
    do_vram_w      = accept & ~fault &  req_write & (op == OFF_VRAM);
    do_vram_r      = accept & ~fault & ~req_write & (op == OFF_VRAM);
    do_select_w    = accept & ~fault &  req_write & (op == OFF_SELECT);
    do_data_w      = accept & ~fault &  req_write & (op == OFF_DATA);
    do_status_r    = accept & ~fault & ~req_write & (op == OFF_DATA);
    do_unhandled_r = accept & ~fault & ~req_write & ((op == OFF_POINTER) | (op == OFF_SELECT));
    busy_d  = accept | (busy_q & ~rsp_ready);   // cleared by the response handshake
  end

  // Captures the full VRAM write word on either byte strobe (Garegga PCB A004-A02 and A005-A02).
  always_comb begin
    va_en    = do_vram_r;
    va_we    = do_vram_w;
    va_addr  = voffs_q[POINTER_DECODE_BITS-1:0];
    va_wdata = req_data;
  end


  // admission / response bookkeeping

  always_ff @(posedge clk) begin
    if (rst) begin
      busy_q      <= 1'b0;
      req_ready_q <= 1'b0;
    end else begin
      busy_q      <= busy_d;
      req_ready_q <= ~quiesce_req & ~busy_d;
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      rsp_data_q     <= '0;
      rsp_src_vram_q <= 1'b0;
      rsp_fault_q    <= 1'b0;
      rsp_tag_q      <= '0;
    end else if (accept) begin
      rsp_tag_q      <= req_tag;
      rsp_fault_q    <= fault;
      rsp_src_vram_q <= do_vram_r;
      if (fault)             rsp_data_q <= FAULT_READ_DATA;
      else if (do_status_r)  rsp_data_q <= status_word;        // explicit sample at accept
      else if (do_unhandled_r) rsp_data_q <= UNHANDLED_READ_DATA;
      else                   rsp_data_q <= 16'h0000;           // writes / vram (unused)
    end
  end

  always_comb begin
    req_ready = req_ready_q;
    rsp_valid = busy_q;
    rsp_fault = rsp_fault_q;
    rsp_tag   = rsp_tag_q;
    rsp_data  = rsp_src_vram_q ? va_rdata : rsp_data_q;
    cmd_idle  = ~busy_q;
    irq_ack   = irq_ack_q;
  end


  // Advances the 16-bit pointer once per accepted VRAM access (Garegga PCB A005-A03 tested both data ports).

  always_ff @(posedge clk) begin
    if (rst)                                           voffs_q <= '0;
    else if (st_reg_we && st_reg_idx == 5'(ST_REG_POINTER)) voffs_q <= st_reg_wdata[15:0];
    else if (do_pointer_w)                             voffs_q <= merge_lanes(voffs_q, req_data, req_lanes);
    else if (do_vram_w | do_vram_r)                    voffs_q <= voffs_q + 16'd1;
  end


  // Merges enabled selector bytes without rewriting the stored scroll controls.

  always_ff @(posedge clk) begin
    if (rst)                                            sel_raw_q <= '0;
    else if (st_reg_we && st_reg_idx == 5'(ST_REG_SELECT)) sel_raw_q <= st_reg_wdata[15:0];
    else if (do_select_w)                               sel_raw_q <= merge_lanes(sel_raw_q, req_data, req_lanes);
  end


  // sixteen raw scroll/control words with per-register flip metadata

  genvar gi;
  generate
    for (gi = 0; gi < 16; gi++) begin : g_reg
      always_ff @(posedge clk) begin
        if (rst) begin
          reg_raw_q[gi]     <= '0;
          reg_flip_q[gi]    <= 1'b0;
          reg_written_q[gi] <= 1'b0;
        end else if (st_reg_we && st_reg_idx == 5'(ST_REG_SCROLL0 + gi)) begin
          reg_raw_q[gi]     <= st_reg_wdata[15:0];
          reg_flip_q[gi]    <= st_reg_wdata[16];
          reg_written_q[gi] <= st_reg_wdata[17];
        end else if (do_data_w && sel_idx == 4'(gi)) begin
          reg_raw_q[gi]     <= merge_lanes(reg_raw_q[gi], req_data, req_lanes); // Merge the enabled bytes.
          reg_flip_q[gi]    <= sel_raw_q[7];                                    // Sample the flip bit from the selector.
          reg_written_q[gi] <= 1'b1;
        end
      end
      always_comb reg_raw_flat[16*gi +: 16] = reg_raw_q[gi];
    end
  endgenerate

  // A write with selector 0x0E or 0x0F pulses the video interrupt acknowledge.
  always_ff @(posedge clk) begin
    if (rst) irq_ack_q <= 1'b0;
    else     irq_ack_q <= do_data_w & ((sel_idx == 4'(REG_CTRL_0E)) | (sel_idx == 4'(REG_CTRL_0F)));
  end

  always_comb begin
    voffs       = voffs_q;
    sel_raw     = sel_raw_q;
    reg_flip    = reg_flip_q;
    reg_written = reg_written_q;
  end

endmodule
