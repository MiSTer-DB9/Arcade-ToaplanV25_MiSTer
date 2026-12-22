// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// A fresh native frame is not visible until screen_rotate publishes its bank.
module toaplan_state_rotated (
    input  wire logic clk, rst, restore_blank, video_vs,
    input  wire logic video_write, video_drained, video_drop,
    input  wire logic [1:0] writer_bank, display_bank,
    output logic blank
);
    logic [2:0] fresh;
    logic last_vs, saw_pixels, lost_pixel;
    logic [1:0] completed_bank;
    wire end_frame = video_vs && !last_vs;
    assign blank = restore_blank || (display_bank<3 && !fresh[display_bank]);

    always_ff @(posedge clk) begin
        last_vs <= video_vs;
        // A dropped pixel invalidates this frame, not all subsequent frames.
        if (rst || restore_blank || end_frame) lost_pixel <= 0;
        else if (video_drop) lost_pixel <= 1;
        if (rst || restore_blank || end_frame) saw_pixels <= 0;
        else if (video_write) begin
            saw_pixels <= 1;
            completed_bank <= writer_bank;
        end
        if (rst) fresh <= '1;
        else if (restore_blank) fresh <= '0;
        else if (video_drop && writer_bank<3) fresh[writer_bank] <= 0;
        else if (end_frame && saw_pixels && video_drained && !lost_pixel && completed_bank<3)
            fresh[completed_bank] <= 1;
    end
endmodule
`default_nettype wire
