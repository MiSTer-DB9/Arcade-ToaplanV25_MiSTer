// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
module toaplan_state_controls (
    input  wire logic        clk, reset, available,
    input  wire logic [10:0] ps2_key,
    input  wire logic [2:0][31:0] buttons,
    input  wire logic        save_complete,
    input  wire logic [1:0]  menu_slot,
    input  wire logic        auto_next, menu_save, menu_load,
    output logic [1:0]  selected_slot,
    output logic        slot_update,
    output logic        command_valid, command_load,
    output logic [1:0]  command_slot
);
    logic last_key, left_alt, right_alt;
    logic [2:0][3:0] last_directions;
    logic [3:0] direction;
    logic advance_pending;
    logic [1:0] last_menu_slot, last_menu_action;
    always_comb begin
        direction = 0;
        for (int p=0; p<3; p++)
            if (buttons[p][13]) direction |= buttons[p][3:0] & ~last_directions[p];
    end
    wire event_edge = ps2_key[10]!=last_key;
    wire [1:0] action = {menu_load,menu_save} & ~last_menu_action;
    wire menu_change = menu_slot!=last_menu_slot;
    wire [1:0] current_slot = menu_change ? menu_slot : selected_slot;
    logic key_slot_valid;
    logic [1:0] key_slot;
    always_comb begin
        key_slot_valid = 1'b1;
        case (ps2_key[8:0])
            9'h005: key_slot=2'd0; // F1-F4 load, Alt+F1-F4 save.
            9'h006: key_slot=2'd1;
            9'h004: key_slot=2'd2;
            9'h00c: key_slot=2'd3;
            default: begin key_slot=2'd0; key_slot_valid=1'b0; end
        endcase
    end

    always_ff @(posedge clk) begin
        last_key <= ps2_key[10];
        for (int p=0; p<3; p++) last_directions[p] <= buttons[p][3:0];
        last_menu_slot <= menu_slot;
        last_menu_action <= {menu_load,menu_save};
        slot_update <= 1'b0;
        command_valid <= 1'b0;
        if (reset) begin
            {left_alt,right_alt} <= '0;
            selected_slot <= menu_slot;
            command_slot <= '0;
            command_load <= 1'b0;
            advance_pending <= 1'b0;
        end else begin
            if (event_edge && ps2_key[8:0]==9'h011) left_alt <= ps2_key[9];
            if (event_edge && ps2_key[8:0]==9'h111) right_alt <= ps2_key[9];
            if (menu_change || available || save_complete) advance_pending <= 1'b0;
            if (menu_change) selected_slot <= menu_slot;
            else if (save_complete && advance_pending) begin
                selected_slot <= command_slot+1'b1;
                slot_update <= 1'b1;
            end
            if (available) begin
                if (action==2'b01 || action==2'b10) begin
                    command_valid <= 1'b1;
                    command_load <= action[1];
                    command_slot <= current_slot;
                    advance_pending <= action[0] && auto_next;
                end else if (event_edge && ps2_key[9] && key_slot_valid) begin
                    command_valid <= 1'b1;
                    command_load <= !(left_alt || right_alt);
                    command_slot <= key_slot;
                    selected_slot <= key_slot;
                    slot_update <= 1'b1;
                end else begin
                    case (direction)
                        4'b1000,4'b0100: begin
                            command_valid <= 1'b1;
                            command_load <= direction[3];
                            command_slot <= current_slot;
                            advance_pending <= direction[2] && auto_next;
                        end
                        4'b0001: if (current_slot<3) begin
                            selected_slot <= current_slot+1'b1;
                            slot_update <= 1'b1;
                        end
                        4'b0010: if (current_slot>0) begin
                            selected_slot <= current_slot-1'b1;
                            slot_update <= 1'b1;
                        end
                        default: ;
                    endcase
                end
            end
        end
    end
endmodule
`default_nettype wire
