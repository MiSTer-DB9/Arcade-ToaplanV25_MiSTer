// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
module toaplan_host_cdc (
    input  wire logic clk, refclk,
    input  wire logic reset_async, reset_local, led_status,
    output logic reset_sys = 1'b1,
    output logic led_ref
);
    (* preserve, altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION \"FORCED IF ASYNCHRONOUS\"" *)
    logic [1:0] reset_sync = '1;
    logic [1:0] local_pipe = '1;
    logic led_src = 1'b0;
    (* preserve, altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION \"FORCED IF ASYNCHRONOUS\"" *)
    logic [1:0] led_sync = '0;

    always_ff @(posedge clk) begin
        reset_sync <= {reset_sync[0],reset_async};
        local_pipe <= {local_pipe[0],reset_local};
        reset_sys <= reset_sync[1] || local_pipe[1];
        led_src <= led_status;
    end

    always_ff @(posedge refclk) led_sync <= {led_sync[0],led_src};
    assign led_ref = led_sync[1];
endmodule
`default_nettype wire
