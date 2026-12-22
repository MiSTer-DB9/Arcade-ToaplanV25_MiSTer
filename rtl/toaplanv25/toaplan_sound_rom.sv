// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// TP-023's external V25 ROM must meet fixed-wait reads without SDRAM stalls.
module toaplan_sound_rom (
    input  wire logic        clk, loading, write_byte,
    input  wire logic [14:0] host_addr, read_addr,
    input  wire logic [7:0]  host_data,
    output logic [7:0]  read_data
);
    logic [7:0] memory [0:32767];
    logic [7:0] ram_data;
    wire [14:0] address = loading ? host_addr : read_addr;
    always_ff @(posedge clk) begin
        if (loading && write_byte) memory[address] <= host_data;
        else ram_data <= memory[address];
        // The V25 presents the address in T1, before its read strobe.
        read_data <= ram_data;
    end
endmodule
`default_nettype wire
