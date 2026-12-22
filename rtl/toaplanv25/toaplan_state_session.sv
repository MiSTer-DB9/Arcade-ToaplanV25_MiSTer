// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
module toaplan_state_session (
    input  wire logic clk, rst,
    input  wire logic file_hold, file_load, file_done,
    input  wire logic cpu_held, cpu_busy, board_paused,
    input  wire logic sprite_sample, frame_end,
    output logic active, pause_request, cpu_start, cpu_resume,
    output logic file_held, restore_blank
);
    typedef enum logic [2:0] {IDLE, PARK, TRANSFER, FRAME, REJOIN} phase_t;
    phase_t phase;
    logic loading;
    wire parked = phase==PARK && cpu_held && board_paused;
    wire first_frame;

    assign active = !rst && phase!=IDLE;
    assign cpu_start = !rst && phase==IDLE && file_hold;
    assign pause_request = active || cpu_start;
    assign file_held = !rst && phase==TRANSFER;
    assign cpu_resume = !rst && phase==FRAME && (loading ? first_frame : frame_end);

    toaplan_state_frame picture (
        .clk(clk),.rst(rst),.restore_begin(parked && loading),
        .restore_end(file_held && file_done && loading),.sprite_sample(sprite_sample),
        .frame_end(frame_end),.blank(restore_blank),.first_frame(first_frame)
    );

    always_ff @(posedge clk) begin
        if (rst) phase <= IDLE;
        else case (phase)
            IDLE: if (cpu_start) begin
                loading <= file_load;
                phase <= PARK;
            end
            PARK: if (parked) phase <= TRANSFER;
            TRANSFER: if (file_done) phase <= FRAME;
            FRAME: if (cpu_resume) phase <= REJOIN;
            // The 68k has to finish its first ordinary bus transfer before
            // the board can honor a user pause again.
            REJOIN: if (!cpu_busy && board_paused) phase <= IDLE;
            default: phase <= IDLE;
        endcase
    end
endmodule
`default_nettype wire
