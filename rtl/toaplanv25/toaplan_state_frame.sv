// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
module toaplan_state_frame (
    input  wire logic clk, rst,
    input  wire logic restore_begin, restore_end,
    input  wire logic sprite_sample, frame_end,
    output logic blank, first_frame
);
    typedef enum logic [1:0] {LIVE, WRITING, WAIT_SAMPLE, WAIT_FRAME} phase_t;
    phase_t phase;
    assign blank = !rst && (restore_begin || phase!=LIVE);
    assign first_frame = !rst && phase==WAIT_FRAME && frame_end;
    always_ff @(posedge clk) begin
        if (rst) phase <= LIVE;
        else if (restore_begin) phase <= WRITING;
        else case (phase)
            WRITING: if (restore_end) phase <= WAIT_SAMPLE;
            // A sample coincident with the last write is not a fresh copy.
            WAIT_SAMPLE: if (sprite_sample) phase <= WAIT_FRAME;
            WAIT_FRAME: if (frame_end) phase <= LIVE;
            default: ;
        endcase
    end
endmodule
`default_nettype wire
