// SPDX-License-Identifier: GPL-3.0-or-later
// Publishes completed external-text rows to the palette pipeline.



// One dual-port RAM stores two 512-entry banks of 11-bit pixels.
// The producer writes the bank that scanout is not reading.
// Publication swaps banks on an edge that accepts no write.



// A producer sample can arrive starting one edge after row reservation.
// The line completes on the edge immediately after the sample at X319.
// Publication accepts a complete matching row including one completing on that edge.
// Scanout reads the new bank starting on the edge after publication.
// The RAM reads the selected bank and scan column each edge.
// The registered word becomes the output on an active pixel enable.

module rztext_scanout (
  input  logic        clk,
  input  logic        reset,
  input  logic        drain,
  // reservation
  input  logic        row_valid,
  input  logic [15:0] row_tag,
  input  logic [8:0]  row_y,
  output logic        row_ready,
  // producer stream (no backpressure)
  input  logic        pix_valid,
  input  logic [15:0] pix_tag,
  input  logic [8:0]  pix_x,
  input  logic [10:0] pix_pal,
  input  logic        pix_opaque,
  input  logic        line_done,
  input  logic        producer_fault,
  // publication
  input  logic        publish,
  input  logic [8:0]  publish_y,
  // display
  input  logic [8:0]  scan_y,
  input  logic [8:0]  scan_x,
  input  logic        active,
  input  logic        pixel_ce,
  output logic [10:0] text_pixel,
  // status
  output logic        idle,
  output logic        fault
);
  localparam logic [8:0] LAST_X = 9'd319;
  localparam logic [8:0] WIDTH  = 9'd320;

  // ------------------------------------------------------------------ write-side state
  logic        busy;        // reservation outstanding (until line_done or reset)
  logic        bad;         // the current job is malformed; its row is discarded
  logic        need_done;   // the sample with x=319 was accepted at the previous edge
  logic [8:0]  exp_x;       // next expected column
  logic [15:0] tag_q;
  logic [8:0]  y_q;
  logic        pending;     // a complete good row waits for publication

  // ------------------------------------------------------------------ read-side state
  logic        rd_bank;     // bank being displayed
  logic        rd_valid;    // the displayed bank holds the published row rd_y
  logic [8:0]  rd_y;

  // ------------------------------------------------------------------ classification of this edge
  logic accept, pix_good, done_good, malformed, stray, discard_pending, complete_now;
  logic publish_hit, publish_wrong_row, deadline_miss;

  assign row_ready = !reset && !busy && !pending && !drain && !publish;
  assign accept    = row_valid && row_ready;

  // a sample is good when it continues the current job exactly
  assign pix_good  = pix_valid && busy && !bad && !need_done && !line_done
                     && (pix_tag == tag_q) && (pix_x == exp_x) && (exp_x != WIDTH);
  // a completion is good on the edge right after x=319, without a sample on that edge
  assign done_good = line_done && busy && !bad && need_done && !pix_valid;
  // anything else from the producer during a healthy job is malformed
  assign malformed = busy && !bad && ((pix_valid && !pix_good)          // wrong tag, x, extra sample
                                      || (need_done && !line_done)      // late or missing completion
                                      || (line_done && !done_good)      // early completion
                                      || producer_fault);
  // Activity without a reservation flags a fault and discards an unpublished row.
  assign stray           = !busy && (pix_valid || line_done || producer_fault);
  assign discard_pending = pending && stray;

  assign complete_now      = (pending && !discard_pending) || done_good;
  assign publish_hit       = publish && complete_now && (y_q == publish_y);
  assign publish_wrong_row = publish && complete_now && (y_q != publish_y);
  // a reservation that has not completed by its publication edge misses its deadline
  assign deadline_miss     = publish && busy && !done_good;

  always_ff @(posedge clk) begin
    if (reset) begin
      busy      <= 1'b0;
      bad       <= 1'b0;
      need_done <= 1'b0;
      exp_x     <= 9'd0;
      tag_q     <= 16'd0;
      y_q       <= 9'd0;
      pending   <= 1'b0;
      rd_bank   <= 1'b0;
      rd_valid  <= 1'b0;
      rd_y      <= 9'd0;
      fault     <= 1'b0;
    end else begin
      // reservation (only when nothing is reserved or pending)
      if (accept) begin
        busy      <= 1'b1;
        bad       <= 1'b0;
        need_done <= 1'b0;
        exp_x     <= 9'd0;
        tag_q     <= row_tag;
        y_q       <= row_y;
      end
      // job progress
      if (busy) begin
        if (pix_good) exp_x <= exp_x + 9'd1;
        need_done <= pix_good && (exp_x == LAST_X);
        if (malformed || deadline_miss) bad <= 1'b1;
        if (line_done) begin
          busy <= 1'b0;                       // the reservation retires at line_done, good or bad
          if (done_good && !publish) pending <= 1'b1;
        end
      end
      if (discard_pending) pending <= 1'b0;
      // publication
      if (publish) begin
        pending  <= 1'b0;
        rd_valid <= publish_hit;              // never reuse the old row
        if (publish_hit) begin
          rd_bank <= ~rd_bank;
          rd_y    <= y_q;
        end
      end
      if (malformed || stray || deadline_miss || publish_wrong_row) fault <= 1'b1;
    end
  end

  assign idle = !busy && !pending;

  // ------------------------------------------------------------------ row storage (simple dual port)
  logic        we;
  logic [9:0]  wa, ra;
  logic [10:0] wd, q;
  logic        v_q;

  assign we = pix_good && !reset;
  assign wa = {~rd_bank, pix_x};
  assign wd = pix_opaque ? pix_pal : 11'd0;   // transparency writes zero
  assign ra = {rd_bank, scan_x};

  (* ramstyle = "M10K" *) logic [10:0] mem [0:1023];

  always_ff @(posedge clk) begin
    if (we) mem[wa] <= wd;
    q <= mem[ra];
  end

  // validity travels with the fetched word: same edge, same scan coordinates
  always_ff @(posedge clk) begin
    if (reset) v_q <= 1'b0;
    else       v_q <= rd_valid && (rd_y == scan_y) && (scan_x < WIDTH);
  end

  // ------------------------------------------------------------------ output (the only CE stage)
  always_ff @(posedge clk) begin
    if (reset)                    text_pixel <= 11'd0;
    else if (pixel_ce && active)  text_pixel <= v_q ? q : 11'd0;
  end
endmodule
