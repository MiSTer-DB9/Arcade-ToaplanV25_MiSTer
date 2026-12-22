// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
module toaplan_state_hps (
    input  wire logic clk, rst, media_ready, inhibit,
    input  wire logic [10:0] keys,
    input  wire logic [2:0][31:0] buttons,
    input  wire logic [1:0] menu_slot,
    input  wire logic auto_next, menu_save, menu_load,
    output logic claim, slot_update, info_req,
    output logic [1:0] selected_slot,
    output logic [7:0] info,

    input  wire logic cpu_held, cpu_busy, board_paused, sprite_sample, frame_end,
    output logic cpu_start, cpu_resume, pause_request, restore_blank, stream_owns,
    input  wire logic [14:0] stream_words,
    input  wire logic [31:0] game_id,
    output logic [14:0] stream_index,
    output logic stream_capture, stream_restore,
    output logic [63:0] stream_data,
    input  wire logic stream_valid, stream_ready,
    input  wire logic [63:0] stream_q,

    output logic mem_request, mem_write,
    output logic [28:0] mem_addr,
    output logic [63:0] mem_data,
    input  wire logic mem_ready, mem_response,
    input  wire logic [63:0] mem_result
);
    wire command_valid, command_load, file_busy, file_done, rejected, file_load, active, file_held;
    wire [1:0] command_slot;
    wire [18:0] file_index;
    assign stream_index = file_index[14:0];
    logic pending, request_load;
    logic [1:0] request_slot;
    wire launch = pending && media_ready && !inhibit;
    wire modifier = buttons[0][13] || buttons[1][13] || buttons[2][13];
    assign claim = pending || command_valid || file_busy || active;

    toaplan_state_controls controls (
        .clk(clk),.reset(rst),.available(media_ready && !claim),.ps2_key(keys),.buttons(buttons),
        .save_complete(file_done && !request_load),
        .menu_slot(menu_slot),.auto_next(auto_next),.menu_save(menu_save),.menu_load(menu_load),
        .selected_slot(selected_slot),.slot_update(slot_update),.command_valid(command_valid),
        .command_load(command_load),.command_slot(command_slot)
    );
    logic [24:0] help_time;
    always_ff @(posedge clk) begin
        info_req <= 0;
        if (rst || !media_ready) begin
            pending <= 0;
            help_time <= 0;
        end else begin
            if (command_valid) begin
                pending <= 1;
                request_slot <= command_slot;
                request_load <= command_load;
            end else if (launch) pending <= 0;
            if (!modifier || claim || slot_update || &help_time) help_time <= 0;
            else help_time <= help_time+1'b1;
            if (rejected || file_done || (slot_update && !claim) || (&help_time && modifier)) begin
                info_req <= 1;
                if (rejected) info <= 8'd14;
                else if (file_done) info <= 8'd6+{5'd0,request_slot,request_load};
                else if (slot_update) info <= 8'd2+{6'd0,selected_slot};
                else info <= 8'd1;
            end
        end
    end

    toaplan_state_session session (
        .clk(clk),.rst(rst),.file_hold(stream_owns),.file_load(file_load),.file_done(file_done),
        .cpu_held(cpu_held),.cpu_busy(cpu_busy),.board_paused(board_paused),.sprite_sample(sprite_sample),.frame_end(frame_end),
        .active(active),.pause_request(pause_request),.cpu_start(cpu_start),.cpu_resume(cpu_resume),
        .file_held(file_held),.restore_blank(restore_blank)
    );
    toaplan_state_file #(.SCHEMA(toaplan_profiles::STATE_LAYOUT)) slots (
        .clk(clk),.reset(rst),.command(launch),.save(!request_load),.slot(request_slot),.game_id(game_id),
        .payload_words({4'd0,stream_words}),.busy(file_busy),.hold_request(stream_owns),.load_active(file_load),
        .held(file_held),.done(file_done),.rejected(rejected),.state_index(file_index),
        .capture_request(stream_capture),.capture_valid(stream_valid),.capture_word(stream_q),
        .restore_valid(stream_restore),.restore_word(stream_data),.restore_ready(stream_ready),
        .mem_request(mem_request),.mem_write(mem_write),.mem_addr(mem_addr),.mem_data(mem_data),
        .mem_ready(mem_ready),.mem_response(mem_response),.mem_result(mem_result)
    );
endmodule
`default_nettype wire
