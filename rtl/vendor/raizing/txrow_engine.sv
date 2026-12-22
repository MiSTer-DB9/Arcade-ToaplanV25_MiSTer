// Renders one external-text scanline using the captured selector and scroll words.








// Both tables use the physical output row, with scroll row selection checked on Garegga PCB A005-A11.
//   hx = output pixel 0..319
//   sel = select[p] : src_y = sel[8:0] ; pose = sel[15]
//   scr = scroll[p] : only scr[8:0] participates (sum is modulo 512)
// With pose bit 15 set, source X advances from scroll plus POSE1_XOFF.
// The default reverse pose walks backward from source X428 at scroll 0x1D4 (Garegga PCB A005-A11).
//   text word index = {src_y[8:3], src_x[8:3]} (4096 words, no aliasing)
//   glyph row       = src_y[2:0], pen index = src_x[2:0]
// Uses palette 0x400 + bank*16 + pen (Garegga PCB A33-P21), with pen zero transparent (A005-A05/A09).



// Captures the row context once per accepted job and fetches text and glyph data by cell.

// Emits 320 ordered pixels and then pulses line_done for one cycle.

// The pixel output has no backpressure.

// Drain blocks new jobs while an accepted job finishes.
// Flush cancels pixel output and drops outstanding responses before the worker returns to idle.


// Synchronous reset invalidates the job and pixel stream.

`default_nettype none

module txrow_engine #(
  parameter logic [8:0] POSE1_XOFF       = 9'd40,   // Sets the forward-pose X offset to 40 (Garegga PCB A33-P22).
  parameter logic [8:0] POSE0_XOFF       = 9'd472,  // Reverse-pose horizontal offset.
  parameter logic       POSE0_SCROLL_ADD = 1'b1     // Selects addition instead of subtraction of reverse-pose scroll.
) (
  input  logic        clk,
  input  logic        rst,

  // control / status
  input  logic        drain,
  input  logic        flush,
  output logic        idle,
  output logic        busy,
  output logic        proto_err,       // sticky: a response arrived with nothing outstanding

  // line job
  input  logic        line_valid,
  output logic        line_ready,
  input  logic [8:0]  line_y,
  input  logic [15:0] line_job,

  // Reads the selector at line_y and uses its pose bit and low nine row bits.

  output logic        sel_req_valid,
  input  logic        sel_req_ready,
  output logic [8:0]  sel_req_addr,
  input  logic        sel_rsp_valid,
  /* verilator lint_off UNUSEDSIGNAL */
  input  logic [15:0] sel_rsp_data,
  /* verilator lint_on UNUSEDSIGNAL */

  // Reads the low nine scroll bits at line_y.
  output logic        scr_req_valid,
  input  logic        scr_req_ready,
  output logic [8:0]  scr_req_addr,
  input  logic        scr_rsp_valid,
  /* verilator lint_off UNUSEDSIGNAL */
  input  logic [15:0] scr_rsp_data,
  /* verilator lint_on UNUSEDSIGNAL */

  // text-word port
  output logic        txt_req_valid,
  input  logic        txt_req_ready,
  output logic [11:0] txt_req_addr,
  input  logic        txt_rsp_valid,
  input  logic [15:0] txt_rsp_data,

  // glyph-row port
  output logic        gly_req_valid,
  input  logic        gly_req_ready,
  output logic [9:0]  gly_req_code,
  output logic [2:0]  gly_req_row,
  input  logic        gly_rsp_valid,
  input  logic [31:0] gly_rsp_data,

  // pixel stream
  output logic        pix_valid,
  output logic [15:0] pix_job,
  output logic [8:0]  pix_x,
  output logic [10:0] pix_pal,
  output logic        pix_opaque,
  output logic        line_done
);

  typedef enum logic [1:0] { StIdle, StCtx, StRun, StFlush } state_e;
  state_e state_q, state_d;


  // job capture
  // Latches the accepted row and job identity.
  logic [8:0]  y_q;
  logic [15:0] job_q;
  logic        accept;

  assign line_ready = (state_q == StIdle) && !drain && !flush;
  assign accept     = line_valid && line_ready;

  always_ff @(posedge clk) begin
    if (rst) begin
      y_q   <= 9'd0;
      job_q <= 16'd0;
    end else if (accept) begin
      y_q   <= line_y;
      job_q <= line_job;
    end
  end


  // row-context fetch: one select and one scroll request per job
  // Tracks one outstanding request on each context port.
  logic sel_pend_q, scr_pend_q, sel_sent_q, scr_sent_q, sel_got_q, scr_got_q;
  // Holds the pose, low nine selector bits, and low nine scroll bits for the accepted job.



  logic        pose_q;
  logic [8:0]  srcy_q;
  logic [8:0]  scr9_q;
  logic sel_fire, scr_fire, sel_take, scr_take, ctx_clear;

  assign ctx_clear     = (state_q == StFlush) || (state_q == StIdle);
  assign sel_req_valid = (state_q == StCtx) && !sel_sent_q;
  assign scr_req_valid = (state_q == StCtx) && !scr_sent_q;
  assign sel_req_addr  = y_q;
  assign scr_req_addr  = y_q;
  assign sel_fire      = sel_req_valid && sel_req_ready;
  assign scr_fire      = scr_req_valid && scr_req_ready;
  assign sel_take      = sel_rsp_valid && sel_pend_q && (state_q == StCtx);
  assign scr_take      = scr_rsp_valid && scr_pend_q && (state_q == StCtx);

  always_ff @(posedge clk) begin
    if (rst) begin
      sel_pend_q <= 1'b0; scr_pend_q <= 1'b0;
    end else begin
      if (sel_fire) sel_pend_q <= 1'b1; else if (sel_rsp_valid) sel_pend_q <= 1'b0;
      if (scr_fire) scr_pend_q <= 1'b1; else if (scr_rsp_valid) scr_pend_q <= 1'b0;
    end
  end

  always_ff @(posedge clk) begin
    if (rst || ctx_clear) begin
      sel_sent_q <= 1'b0; scr_sent_q <= 1'b0; sel_got_q <= 1'b0; scr_got_q <= 1'b0;
    end else begin
      if (sel_fire) sel_sent_q <= 1'b1;
      if (scr_fire) scr_sent_q <= 1'b1;
      if (sel_take) sel_got_q  <= 1'b1;
      if (scr_take) scr_got_q  <= 1'b1;
    end
  end

  always_ff @(posedge clk) begin
    if (sel_take) begin
      pose_q <= sel_rsp_data[15];
      srcy_q <= sel_rsp_data[8:0];
    end
    if (scr_take) scr9_q <= scr_rsp_data[8:0];
  end


  // row geometry (combinational from the captured context)
  logic [8:0]  x0, pose0_base;
  logic [2:0]  sub0, o0;
  logic [5:0]  cell0, ncell;

  assign pose0_base = POSE0_SCROLL_ADD ? (POSE0_XOFF + scr9_q) : (POSE0_XOFF - scr9_q);
  assign x0         = pose_q ? (scr9_q + POSE1_XOFF) : pose0_base;  // source X at output x = 0
  assign cell0      = x0[8:3];
  assign sub0       = x0[2:0];
  assign o0         = pose_q ? sub0 : ~sub0;                       // pixels skipped in the first cell
  assign ncell      = (o0 == 3'd0) ? 6'd40 : 6'd41;                // ceil((o0 + 320) / 8)


  // sequencing
  logic ctx_ready, start, emit_done;
  logic txt_pend, gly_pend, fetch_err;
  logic any_pend;

  assign ctx_ready = sel_got_q && scr_got_q;
  assign any_pend  = sel_pend_q || scr_pend_q || txt_pend || gly_pend;
  assign start     = (state_q == StCtx) && ctx_ready && !flush;

  always_comb begin
    state_d = state_q;
    unique case (state_q)
      StIdle:  if (flush) state_d = StFlush; else if (accept) state_d = StCtx;
      StCtx:   if (flush) state_d = StFlush; else if (ctx_ready) state_d = StRun;
      StRun:   if (flush) state_d = StFlush; else if (emit_done) state_d = StIdle;
      StFlush: if (!flush && !any_pend) state_d = StIdle;
      default: state_d = StIdle;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) state_q <= StIdle;
    else     state_q <= state_d;
  end

  logic clear;
  assign clear = (state_q == StFlush) || flush;

  logic        cell_valid, cell_pop;
  logic [31:0] cell_pens;
  logic [5:0]  cell_bank;

  txrow_fetch u_fetch (
    .clk, .rst, .clear,
    .start,
    .start_srcy   (srcy_q),
    .start_cell0  (cell0),
    .start_inc    (pose_q),
    .start_ncell  (ncell),
    .txt_req_valid, .txt_req_ready, .txt_req_addr, .txt_rsp_valid, .txt_rsp_data,
    .gly_req_valid, .gly_req_ready, .gly_req_code, .gly_req_row, .gly_rsp_valid, .gly_rsp_data,
    .cell_valid (cell_valid),
    .cell_pens  (cell_pens),
    .cell_bank  (cell_bank),
    .cell_pop   (cell_pop),
    .txt_pend, .gly_pend,
    .proto_err  (fetch_err)
  );

  txrow_emit u_emit (
    .clk, .rst, .clear,
    .start,
    .start_sub0 (sub0),
    .start_inc  (pose_q),
    .start_job  (job_q),
    .cell_valid, .cell_pens, .cell_bank, .cell_pop,
    .pix_valid, .pix_job, .pix_x, .pix_pal, .pix_opaque,
    .done       (emit_done)
  );

  assign line_done = emit_done && (state_q == StRun);


  // status
  logic ctx_err_q;
  always_ff @(posedge clk) begin
    if (rst) ctx_err_q <= 1'b0;
    else if ((sel_rsp_valid && !sel_pend_q) || (scr_rsp_valid && !scr_pend_q)) ctx_err_q <= 1'b1;
  end

  assign idle      = (state_q == StIdle);
  assign busy      = !idle;
  assign proto_err = ctx_err_q || fetch_err;

endmodule

`default_nettype wire

// Fetches text words and glyph rows for one accepted line job.





// Issues one text read per cell and one glyph read per text word.

// Each memory port supports one outstanding request.
// A two-entry FIFO forwards each cell's pens and palette bank in order.


// A memory request transfers when valid and ready are both high.
// The response belongs to the one pending request and arrives at least one cycle later.
// Responses without a pending request are ignored and flagged.


// Clear abandons the job but leaves each accepted request pending until its response is dropped.


`default_nettype none

module txrow_fetch (
  input  logic        clk,
  input  logic        rst,            // synchronous, active high
  input  logic        clear,          // level: flush in progress

  // job start (one-cycle pulse, only when nothing is in flight)
  input  logic        start,
  input  logic [8:0]  start_srcy,     // 9-bit source Y of this line
  input  logic [5:0]  start_cell0,    // first source cell column
  input  logic        start_inc,      // 1: columns increase (pose 1), 0: decrease (pose 0)
  input  logic [5:0]  start_ncell,    // cells to fetch (40 or 41)

  // text-word port (word index = {srcY[8:3], col[5:0]})
  output logic        txt_req_valid,
  input  logic        txt_req_ready,
  output logic [11:0] txt_req_addr,
  input  logic        txt_rsp_valid,
  input  logic [15:0] txt_rsp_data,   // {bank[5:0], code[9:0]}

  // glyph-row port (code[9:0], row[2:0]) -> 8 ordered pens, pen 0 in [31:28]
  output logic        gly_req_valid,
  input  logic        gly_req_ready,
  output logic [9:0]  gly_req_code,
  output logic [2:0]  gly_req_row,
  input  logic        gly_rsp_valid,
  input  logic [31:0] gly_rsp_data,

  // cell stream to the emitter
  output logic        cell_valid,
  output logic [31:0] cell_pens,
  output logic [5:0]  cell_bank,
  input  logic        cell_pop,

  // status
  output logic        txt_pend,       // a text request is outstanding
  output logic        gly_pend,       // a glyph request is outstanding
  output logic        proto_err       // sticky: response seen with nothing outstanding
);


  // cell address generator
  // Advances the source column once per accepted text-word request.
  logic [5:0] gen_rem_q;      // cells still to request
  logic [5:0] gen_col_q;      // next column to request
  logic       gen_inc_q;
  logic [8:0] srcy_q;

  logic txt_fire, gly_fire, txt_take, gly_take;

  always_ff @(posedge clk) begin
    if (rst || clear) begin
      gen_rem_q <= 6'd0;
      gen_col_q <= 6'd0;
      gen_inc_q <= 1'b1;
      srcy_q    <= 9'd0;
    end else if (start) begin
      gen_rem_q <= start_ncell;
      gen_col_q <= start_cell0;
      gen_inc_q <= start_inc;
      srcy_q    <= start_srcy;
    end else if (txt_fire) begin
      gen_rem_q <= gen_rem_q - 6'd1;
      gen_col_q <= gen_inc_q ? (gen_col_q + 6'd1) : (gen_col_q - 6'd1);
    end
  end


  // text port: one outstanding, one-entry holding register for the response

  logic        tbuf_valid_q;
  logic [5:0]  tbuf_bank_q;
  logic [9:0]  tbuf_code_q;
  logic        txt_pend_q;

  assign txt_req_valid = (gen_rem_q != 6'd0) && !txt_pend_q && !tbuf_valid_q && !clear;
  assign txt_req_addr  = {srcy_q[8:3], gen_col_q};
  assign txt_fire      = txt_req_valid && txt_req_ready;
  assign txt_take      = txt_rsp_valid && txt_pend_q;

  always_ff @(posedge clk) begin
    if (rst) begin
      txt_pend_q <= 1'b0;
    end else if (txt_fire) begin
      txt_pend_q <= 1'b1;
    end else if (txt_rsp_valid) begin
      txt_pend_q <= 1'b0;
    end
  end

  always_ff @(posedge clk) begin
    if (rst || clear) begin
      tbuf_valid_q <= 1'b0;
    end else if (txt_take) begin
      tbuf_valid_q <= 1'b1;
    end else if (gly_fire) begin
      tbuf_valid_q <= 1'b0;
    end
  end

  always_ff @(posedge clk) begin
    if (txt_take) begin
      tbuf_bank_q <= txt_rsp_data[15:10];
      tbuf_code_q <= txt_rsp_data[9:0];
    end
  end


  // The glyph port issues a single outstanding request only when its response has a reserved slot.

  logic        gly_pend_q;
  logic [5:0]  gly_bank_q;      // bank travelling with the in-flight glyph request
  logic [1:0]  fifo_count_q;

  assign gly_req_valid = tbuf_valid_q && !gly_pend_q && (fifo_count_q != 2'd2) && !clear;
  assign gly_req_code  = tbuf_code_q;
  assign gly_req_row   = srcy_q[2:0];
  assign gly_fire      = gly_req_valid && gly_req_ready;
  assign gly_take      = gly_rsp_valid && gly_pend_q && !clear;

  always_ff @(posedge clk) begin
    if (rst) begin
      gly_pend_q <= 1'b0;
    end else if (gly_fire) begin
      gly_pend_q <= 1'b1;
    end else if (gly_rsp_valid) begin
      gly_pend_q <= 1'b0;
    end
  end

  always_ff @(posedge clk) begin
    if (gly_fire) gly_bank_q <= tbuf_bank_q;
  end


  // Two registers buffer glyph cells until the emitter accepts them.


  logic [37:0] slot0_q, slot1_q;
  logic        fifo_wr_q, fifo_rd_q;
  logic        pop_fire;

  assign pop_fire   = cell_pop && cell_valid;
  assign cell_valid = (fifo_count_q != 2'd0) && !clear;
  assign cell_pens  = fifo_rd_q ? slot1_q[31:0]  : slot0_q[31:0];
  assign cell_bank  = fifo_rd_q ? slot1_q[37:32] : slot0_q[37:32];

  always_ff @(posedge clk) begin
    if (rst || clear) begin
      fifo_count_q <= 2'd0;
      fifo_wr_q    <= 1'b0;
      fifo_rd_q    <= 1'b0;
    end else begin
      if (gly_take) fifo_wr_q <= ~fifo_wr_q;
      if (pop_fire) fifo_rd_q <= ~fifo_rd_q;
      unique case ({gly_take, pop_fire})
        2'b10:   fifo_count_q <= fifo_count_q + 2'd1;
        2'b01:   fifo_count_q <= fifo_count_q - 2'd1;
        default: fifo_count_q <= fifo_count_q;
      endcase
    end
  end

  always_ff @(posedge clk) begin
    if (gly_take && !fifo_wr_q) slot0_q <= {gly_bank_q, gly_rsp_data};
    if (gly_take &&  fifo_wr_q) slot1_q <= {gly_bank_q, gly_rsp_data};
  end


  // status
  logic proto_err_q;
  always_ff @(posedge clk) begin
    if (rst) proto_err_q <= 1'b0;
    else if ((txt_rsp_valid && !txt_pend_q) || (gly_rsp_valid && !gly_pend_q)) proto_err_q <= 1'b1;
  end

  assign txt_pend  = txt_pend_q;
  assign gly_pend  = gly_pend_q;
  assign proto_err = proto_err_q;

endmodule

`default_nettype wire

// Emits 320 ordered pixels for one accepted text line.




// The emitter consumes the fetched cells in order.
// The source X low three bits select the pen within the cell.
// Source X increases in pose 1 and decreases in pose 0.
// Releases the cell after its last needed pen or the sample at X319.
// A missing cell leaves pix_valid low without advancing X.

`default_nettype none

module txrow_emit (
  input  logic        clk,
  input  logic        rst,
  input  logic        clear,

  input  logic        start,          // one-cycle pulse
  input  logic [2:0]  start_sub0,     // source X low bits at x = 0
  input  logic        start_inc,      // 1: source X increases with x
  input  logic [15:0] start_job,

  input  logic        cell_valid,
  input  logic [31:0] cell_pens,
  input  logic [5:0]  cell_bank,
  output logic        cell_pop,

  output logic        pix_valid,
  output logic [15:0] pix_job,
  output logic [8:0]  pix_x,
  output logic [10:0] pix_pal,        // 0x400 + bank*16 + pen
  output logic        pix_opaque,
  output logic        done            // one-cycle pulse after x = 319 was emitted
);

  // Holds the active job's output position and cell offset.
  logic        active_q;
  logic [8:0]  x_q;
  logic [2:0]  sub_q;
  logic        inc_q;
  logic [15:0] job_q;
  logic        done_q;

  logic [3:0]  pen;
  logic        last_in_cell, last_px, emit;

  always_comb begin
    unique case (sub_q)
      3'd0:    pen = cell_pens[31:28];
      3'd1:    pen = cell_pens[27:24];
      3'd2:    pen = cell_pens[23:20];
      3'd3:    pen = cell_pens[19:16];
      3'd4:    pen = cell_pens[15:12];
      3'd5:    pen = cell_pens[11:8];
      3'd6:    pen = cell_pens[7:4];
      default: pen = cell_pens[3:0];
    endcase
  end

  assign emit         = active_q && cell_valid && !clear;
  assign last_in_cell = inc_q ? (sub_q == 3'd7) : (sub_q == 3'd0);
  assign last_px      = (x_q == 9'd319);
  assign cell_pop     = emit && (last_in_cell || last_px);

  always_ff @(posedge clk) begin
    if (rst || clear) begin
      active_q <= 1'b0;
      x_q      <= 9'd0;
      sub_q    <= 3'd0;
      inc_q    <= 1'b1;
    end else if (start) begin
      active_q <= 1'b1;
      x_q      <= 9'd0;
      sub_q    <= start_sub0;
      inc_q    <= start_inc;
    end else if (emit) begin
      x_q   <= x_q + 9'd1;
      sub_q <= inc_q ? (sub_q + 3'd1) : (sub_q - 3'd1);
      if (last_px) active_q <= 1'b0;
    end
  end

  always_ff @(posedge clk) begin
    if (rst) job_q <= 16'd0;
    else if (start) job_q <= start_job;
  end

  always_ff @(posedge clk) begin
    if (rst || clear) done_q <= 1'b0;
    else             done_q <= emit && last_px;
  end

  assign pix_valid  = emit;
  assign pix_job    = job_q;
  assign pix_x      = x_q;
  assign pix_pal    = {1'b1, cell_bank, pen};
  assign pix_opaque = (pen != 4'd0);
  assign done       = done_q;

endmodule

`default_nettype wire
