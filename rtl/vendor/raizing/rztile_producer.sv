// SPDX-License-Identifier: GPL-3.0-or-later
// Produces three ordered tile-plane pixel streams for one line job.

// The admission handshake captures the job inputs for three plane workers.
// Each plane has an independent descriptor port.
// A rotating arbiter gives the planes one shared graphics port with one outstanding request.
// Holds the completion record until it is consumed.
// Flush suppresses output and drains accepted requests before reporting cancellation.
// Quiesce blocks admission and idle reports that no work remains.
// Unsupported profiles reject jobs without issuing requests or pixels.
// Sticky faults record memory and producer protocol errors.



module rztile_producer #(
  parameter int PROFILE    = 2,     // 0 sorcer,1 kingdom,2 garegga,3 batrider,4 bakraid
  parameter int TAGW       = 8,     // caller-owned job tag width
  parameter bit CHECK_TAGS = 1'b1   // compare echoed response tags
) (
  input  logic              clk,
  input  logic              rst,       // synchronous, active high
  // job admission
  input  logic              job_valid,
  output logic              job_ready,
  input  logic [TAGW-1:0]   job_tag,
  input  logic [26:0]       job_x0,    // plane p at [9p+8:9p]
  input  logic [26:0]       job_y,
  input  logic [2:0]        job_dir,   // 1 = -1 per destination pixel
  input  logic [31:0]       job_banks, // eight 4-bit late-board bank values
  // descriptor services (plane p at slice p)
  output logic [2:0]        desc_req_valid,
  input  logic [2:0]        desc_req_ready,
  output logic [29:0]       desc_req_index,
  output logic [11:0]       desc_req_tag,
  input  logic [2:0]        desc_rsp_valid,
  output logic [2:0]        desc_rsp_ready,
  input  logic [95:0]       desc_rsp_pair,
  input  logic [11:0]       desc_rsp_tag,
  // shared graphics service
  output logic              gfx_req_valid,
  input  logic              gfx_req_ready,
  output logic [22:0]       gfx_req_addr,
  output logic [7:0]        gfx_req_tag,
  output logic [1:0]        gfx_req_plane,  // identity aid: plane that owns the request
  input  logic              gfx_rsp_valid,
  output logic              gfx_rsp_ready,
  input  logic [31:0]       gfx_rsp_data,
  input  logic [7:0]        gfx_rsp_tag,
  // pixel channels (plane p at slice p)
  output logic [2:0]        pix_valid,
  input  logic [2:0]        pix_ready,
  output logic [3*TAGW-1:0] pix_tag,
  output logic [5:0]        pix_plane,
  output logic [26:0]       pix_d,
  output logic [2:0]        pix_opaque,
  output logic [11:0]       pix_rank,
  output logic [32:0]       pix_index,
  // completion
  output logic              done_valid,
  input  logic              done_ready,
  output logic [TAGW-1:0]   done_tag,
  output logic [1:0]        done_status,
  output logic [26:0]       done_accepted,
  output logic              done_any_accepted,
  output logic              done_fault_seen,
  // control and status
  input  logic              flush,
  input  logic              quiesce,
  output logic              idle,
  output logic              busy,
  output logic [12:0]       fault,
  input  logic              fault_ack
);
  import rztile_pkg::*;

  localparam bit KNOWN = (PROFILE == PROFILE_SORCER)   || (PROFILE == PROFILE_KINGDOM) ||
                         (PROFILE == PROFILE_GAREGGA)  || (PROFILE == PROFILE_BATRIDER) ||
                         (PROFILE == PROFILE_BAKRAID);

  typedef enum logic [1:0] {S_IDLE = 2'd0, S_RUN = 2'd1, S_CANCEL = 2'd2, S_DONE = 2'd3} state_e;
  state_e state;

  // ------------------------------------------------------------ snapshot
  logic [8:0]      x0_q [3];
  logic [8:0]      y_q  [3];
  logic            dir_q[3];
  logic [31:0]     banks_q;
  logic [TAGW-1:0] tag_q;
  status_e         status_q;
  logic            start_q, accept_q, cancel_q, fault_seen_q;
  logic            job_fire, done_fire;
  logic [12:0]     fault_pulse;
  logic            jv_q, jr_q, f_job_drop;

  assign job_ready = (state == S_IDLE) && !quiesce;
  assign job_fire  = job_valid && job_ready;
  assign done_fire = done_valid && done_ready;

  // -------------------------------------------------------------- planes
  logic [2:0]  p_want, p_grant, p_rsp_fire, p_fetch_idle, p_line_done;
  logic [2:0]  p_f_stray, p_f_tag, p_f_edge, p_abort;
  logic [22:0] p_addr [3];
  logic [8:0]  p_acc  [3];

  genvar p;
  generate
    for (p = 0; p < 3; p++) begin : g_plane
      rztile_plane #(.PROFILE(PROFILE), .CHECK_TAGS(CHECK_TAGS)) u_plane (
        .clk            (clk),
        .rst            (rst),
        .clear          (accept_q),
        .start          (start_q),
        .cancel         (cancel_q),
        .x0             (x0_q[p]),
        .y              (y_q[p]),
        .dir            (dir_q[p]),
        .banks          (banks_q),
        .desc_req_valid (desc_req_valid[p]),
        .desc_req_ready (desc_req_ready[p]),
        .desc_req_index (desc_req_index[10*p +: 10]),
        .desc_req_tag   (desc_req_tag[4*p +: 4]),
        .desc_rsp_valid (desc_rsp_valid[p]),
        .desc_rsp_ready (desc_rsp_ready[p]),
        .desc_rsp_pair  (desc_rsp_pair[32*p +: 32]),
        .desc_rsp_tag   (desc_rsp_tag[4*p +: 4]),
        .gfx_want       (p_want[p]),
        .gfx_addr       (p_addr[p]),
        .gfx_grant      (p_grant[p]),
        .gfx_rsp_fire   (p_rsp_fire[p]),
        .gfx_rsp_data   (gfx_rsp_data),
        .pix_valid      (pix_valid[p]),
        .pix_ready      (pix_ready[p]),
        .pix_d          (pix_d[9*p +: 9]),
        .pix_opaque     (pix_opaque[p]),
        .pix_rank       (pix_rank[4*p +: 4]),
        .pix_index      (pix_index[11*p +: 11]),
        .fetch_idle     (p_fetch_idle[p]),
        .accepted       (p_acc[p]),
        .line_done      (p_line_done[p]),
        .f_desc_stray   (p_f_stray[p]),
        .f_desc_tag     (p_f_tag[p]),
        .f_desc_edge    (p_f_edge[p]),
        .abort_req      (p_abort[p])
      );
      assign pix_tag[TAGW*p +: TAGW] = tag_q;
      assign pix_plane[2*p +: 2]     = 2'(p);
      assign done_accepted[9*p +: 9] = p_acc[p];
    end
  endgenerate

  // ---------------------------------------------------- graphics arbiter
  logic        req_hold, gfx_out, gfx_req_fire, pick_valid;
  logic [1:0]  rr, pick, owner, hold_owner, req_owner;
  logic [22:0] hold_addr;
  logic [7:0]  out_tag, gfx_seq;
  logic        gtag_match, grsp_take, f_gfx_tag, f_gfx_stray, f_gfx_edge;

  // rotating priority starting at rr
  assign pick = (rr == 2'd0) ? (p_want[0] ? 2'd0 : (p_want[1] ? 2'd1 : 2'd2)) :
                (rr == 2'd1) ? (p_want[1] ? 2'd1 : (p_want[2] ? 2'd2 : 2'd0)) :
                               (p_want[2] ? 2'd2 : (p_want[0] ? 2'd0 : 2'd1));
  assign pick_valid    = |p_want;
  assign req_owner     = req_hold ? hold_owner : pick;
  assign gfx_req_valid = req_hold || (pick_valid && !gfx_out);
  assign gfx_req_addr  = req_hold ? hold_addr : p_addr[pick];
  assign gfx_req_tag   = gfx_seq;
  assign gfx_req_plane = req_owner;
  assign gfx_req_fire  = gfx_req_valid && gfx_req_ready;
  assign gfx_rsp_ready = 1'b1;
  assign gtag_match    = !CHECK_TAGS || (gfx_rsp_tag == out_tag);
  assign grsp_take     = gfx_rsp_valid && gfx_out && (gtag_match || cancel_q);
  assign f_gfx_tag     = gfx_rsp_valid && gfx_out && !gtag_match;
  assign f_gfx_stray   = gfx_rsp_valid && !gfx_out && !gfx_req_fire;
  assign f_gfx_edge    = gfx_rsp_valid && !gfx_out && gfx_req_fire;

  generate
    for (p = 0; p < 3; p++) begin : g_route
      assign p_grant[p]    = gfx_req_fire && (req_owner == 2'(p));
      assign p_rsp_fire[p] = grsp_take && (owner == 2'(p));
    end
  endgenerate

  always_ff @(posedge clk) begin
    if (rst) begin
      req_hold   <= 1'b0;
      gfx_out    <= 1'b0;
      rr         <= 2'd0;
      owner      <= 2'd0;
      hold_owner <= 2'd0;
      hold_addr  <= 23'd0;
      out_tag    <= 8'd0;
      gfx_seq    <= 8'd0;
    end else begin
      if (gfx_req_fire) begin
        gfx_seq  <= gfx_seq + 8'd1;
        req_hold <= 1'b0;
        rr       <= (req_owner == 2'd2) ? 2'd0 : (req_owner + 2'd1);
        if (!f_gfx_edge) begin
          gfx_out <= 1'b1;
          owner   <= req_owner;
          out_tag <= gfx_seq;
        end
      end else if (gfx_req_valid && !req_hold) begin
        req_hold   <= 1'b1;      // never retract an offered request
        hold_addr  <= gfx_req_addr;
        hold_owner <= req_owner;
      end
      if (grsp_take || f_gfx_tag) gfx_out <= 1'b0;   // retired, or retired by fault
    end
  end

  // ------------------------------------------------------------ job FSM
  logic abort_any, all_done, all_fetch_idle, drained;
  // same-edge or wrong-tag response on an outstanding request: abort (FAULTED)
  assign abort_any      = (|p_abort) || f_gfx_edge || (f_gfx_tag && !cancel_q);
  assign all_fetch_idle = &p_fetch_idle;
  assign drained        = all_fetch_idle && !gfx_out && !req_hold;
  // Evaluates completion after the plane workers consume the start pulse and clear their counts.

  assign all_done       = (&p_line_done) && drained && !start_q;

  always_ff @(posedge clk) begin
    if (rst) begin
      state        <= S_IDLE;
      start_q      <= 1'b0;
      accept_q     <= 1'b0;
      cancel_q     <= 1'b0;
      status_q     <= ST_COMPLETE;
      fault_seen_q <= 1'b0;
      tag_q        <= '0;
      banks_q      <= 32'd0;
      for (int j = 0; j < 3; j++) begin
        x0_q[j]  <= 9'd0;
        y_q[j]   <= 9'd0;
        dir_q[j] <= 1'b0;
      end
    end else begin
      start_q  <= 1'b0;
      accept_q <= 1'b0;
      case (state)
        S_IDLE: begin
          if (job_fire) begin
            accept_q <= 1'b1;        // planes clear their counters next cycle
            tag_q   <= job_tag;
            banks_q <= job_banks;
            for (int j = 0; j < 3; j++) begin
              x0_q[j]  <= job_x0[9*j +: 9];
              y_q[j]   <= job_y[9*j +: 9];
              dir_q[j] <= job_dir[j];
            end
            fault_seen_q <= 1'b0;
            if (!KNOWN) begin
              // The unsupported-profile cancel cycle clears the counters before completion is published.

              status_q <= ST_REJECTED;
              cancel_q <= 1'b1;
              state    <= S_CANCEL;
            end else if (flush) begin
              status_q <= ST_CANCELLED;
              cancel_q <= 1'b1;
              state    <= S_CANCEL;
            end else begin
              start_q <= 1'b1;
              state   <= S_RUN;
            end
          end
        end
        S_RUN: begin
          if (abort_any) begin
            status_q <= ST_FAULTED;
            cancel_q <= 1'b1;
            state    <= S_CANCEL;
          end else if (all_done) begin
            status_q <= ST_COMPLETE;
            state    <= S_DONE;
          end else if (flush) begin
            status_q <= ST_CANCELLED;
            cancel_q <= 1'b1;
            state    <= S_CANCEL;
          end
        end
        S_CANCEL: begin
          if (drained) begin
            cancel_q <= 1'b0;
            state    <= S_DONE;
          end
        end
        S_DONE: begin
          if (done_fire) state <= S_IDLE;
        end
        default: state <= S_IDLE;
      endcase
      if (fault_pulse != 13'd0) fault_seen_q <= 1'b1;
    end
  end

  assign done_valid        = (state == S_DONE);
  assign done_tag          = tag_q;
  assign done_status       = status_q;
  assign done_any_accepted = (p_acc[0] != 9'd0) || (p_acc[1] != 9'd0) || (p_acc[2] != 9'd0);
  assign done_fault_seen   = fault_seen_q;
  assign busy              = (state != S_IDLE);
  assign idle              = (state == S_IDLE) && drained;

  // ------------------------------------------------------------- faults
  always_ff @(posedge clk) begin
    if (rst) begin
      jv_q <= 1'b0;
      jr_q <= 1'b0;
    end else begin
      jv_q <= job_valid;
      jr_q <= job_ready;
    end
  end
  assign f_job_drop  = jv_q && !jr_q && !job_valid;
  assign fault_pulse = {f_job_drop, f_gfx_edge, f_gfx_tag, f_gfx_stray,
                        p_f_edge, p_f_tag, p_f_stray};

  always_ff @(posedge clk) begin
    if (rst) fault <= 13'd0;
    else     fault <= (fault_ack ? 13'd0 : fault) | fault_pulse;
  end
endmodule
