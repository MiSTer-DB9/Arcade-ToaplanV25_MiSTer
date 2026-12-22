// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// GP9001 raster: 864 GP clocks x 263 lines, the 0x4200 stub, interrupt, status bit 0, board syncs and the TP-023 port.
// Derived from t2_raster.sv and t2_rasterport.sv in Arcade-Toaplan2_MiSTer.
module toaplan_raster (
    input  wire logic        clk, rst,       // platform reset: the raster runs through board resets
    input  wire logic        irq_clear,      // board reset: clears the interrupt latch
    input  wire logic        frame_long,      // chip 1 register 0x0E bit 9: 68 extra GP clocks at VSYNC start
    input  wire logic        gp0_irq_ack,
    input  wire logic        irq_hold, irq_restore, saved_irq,
    output logic        gp_ce,               // 13.5 MHz GP clock enable
    output logic        pixel_ce,            // every second GP clock, on even g
    output logic [9:0]  g,                   // GP clock in the line, 0 at the HSYNC fall, held in the stub
    output logic [8:0]  line,                // GP line, 0 the first active line
    output logic        stub,                // inside the 68-clock stub before line 242
    output logic        hs_n, vs_n, fblank_n, // board syncs and active window, GP-clock resolution
    output logic        frame_start,         // one clock as the raster enters line 0, g 0
    output logic [8:0]  x, y,                // pixel position: x 0 the first active pixel, held in the stub
    output logic        visible, hsync_n, vsync_n,
    output logic        vblank_start,        // with the pixel enable that ends x 431 of y 239
    output logic        irq4,
    output logic [15:0] gp_status, vdp_count
);
    localparam logic [9:0] LINE_G   = 10'd864;
    localparam logic [9:0] HS_END   = 10'd65;
    localparam logic [9:0] ACT_G0   = 10'd172;
    localparam logic [9:0] ACT_G1   = 10'd812;
    localparam logic [9:0] VB_G     = 10'd65;
    localparam logic [8:0] LINES    = 9'd263;
    localparam logic [8:0] ACT_L    = 9'd240;
    localparam logic [8:0] VS_L0    = 9'd242;
    localparam logic [8:0] VS_L1    = 9'd246;
    localparam logic [6:0] STUB_LEN = 7'd68;

    // Enables from one counter, registered one clock ahead.
    logic [3:0] div;
    always_ff @(posedge clk) begin
        if (rst) begin
            div <= 4'd0;
            gp_ce <= 1'b0;
            pixel_ce <= 1'b0;
        end else begin
            div <= div==4'd11 ? 4'd0 : div+4'd1;
            gp_ce <= div==4'd5 || div==4'd11;
            pixel_ce <= div==4'd11;
        end
    end

    // Next raster position.
    logic [6:0] sc, sc_nx;
    logic [9:0] g_nx;
    logic [8:0] l_nx;
    logic       stub_nx, hs_n_nx, vs_n_nx;
    always_comb begin
        g_nx = g + 10'd1;
        l_nx = line;
        sc_nx = sc;
        stub_nx = stub;
        if (stub) begin
            g_nx = g;
            sc_nx = sc + 7'd1;
            if (sc == STUB_LEN - 7'd1) begin
                sc_nx = 7'd0;
                stub_nx = 1'b0;
            end
        end else if (g == LINE_G - 10'd1) begin
            g_nx = 10'd0;
            l_nx = line == LINES - 9'd1 ? 9'd0 : line + 9'd1;
            if (line == VS_L0 - 9'd1 && frame_long) stub_nx = 1'b1;
        end
        hs_n_nx = !((stub_nx ? {3'd0, sc_nx} : g_nx) < HS_END);
        vs_n_nx = !(!stub_nx && l_nx >= VS_L0 && l_nx < VS_L1);
    end

    // Raster counters and the board signals for the position they hold.
    logic status0;
    always_ff @(posedge clk) begin
        if (rst) begin
            g <= 10'd0;
            line <= 9'd0;
            sc <= 7'd0;
            stub <= 1'b0;
            hs_n <= 1'b0;
            vs_n <= 1'b1;
            fblank_n <= 1'b0;
            status0 <= 1'b1;
        end else if (gp_ce) begin
            g <= g_nx;
            line <= l_nx;
            sc <= sc_nx;
            stub <= stub_nx;
            hs_n <= hs_n_nx;
            vs_n <= vs_n_nx;
            fblank_n <= l_nx < ACT_L && g_nx >= ACT_G0 && g_nx < ACT_G1;
            status0 <= l_nx > ACT_L || (l_nx == ACT_L && g_nx >= VB_G) || (l_nx == 9'd0 && g_nx < VB_G);
        end
    end

    // Interrupt: set at g 65 of line 240, cleared by the acknowledge; a set wins.
    always_ff @(posedge clk) begin
        if (rst || irq_clear) irq4 <= 1'b0;
        else if (irq_restore) irq4 <= saved_irq;
        else if (!irq_hold) begin
            if (gp_ce && l_nx == ACT_L && g_nx == VB_G) irq4 <= 1'b1;
            else if (gp0_irq_ack) irq4 <= 1'b0;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) frame_start <= 1'b0;
        else frame_start <= gp_ce && !stub && g == LINE_G - 10'd1 && line == LINES - 9'd1;
    end

    // Pixel position and display syncs, stepped by the pixel enable.
    always_ff @(posedge clk) begin
        if (rst) begin
            x <= 9'd346;
            y <= 9'd262;
            hsync_n <= 1'b0;
            vsync_n <= 1'b1;
            vblank_start <= 1'b0;
        end else begin
            vblank_start <= div==4'd11 && !stub && x==9'd431 && y==9'd239;
            if (pixel_ce) begin
                hsync_n <= hs_n_nx;
                vsync_n <= vs_n_nx;
                if (!stub) begin
                    if (x==9'd431) begin
                        x <= 9'd0;
                        y <= y==LINES-9'd1 ? 9'd0 : y+9'd1;
                    end else x <= x+9'd1;
                end
            end
        end
    end
    assign visible = x<9'd320 && y<ACT_L;

    // TP-023 raster port: step one clock after each HSYNC fall; load EF if VSYNC was already low.
    logic hs_q, vs_q;
    logic [7:0] count;
    always_ff @(posedge clk) begin
        if (rst) begin
            hs_q <= 1'b1;
            vs_q <= 1'b1;
            count <= 8'hff;
        end else begin
            hs_q <= hs_n;
            vs_q <= vs_n;
            if (hs_q && !hs_n) count <= vs_q ? count+8'd1 : 8'hef;
        end
    end
    assign gp_status = {15'd0, status0};
    assign vdp_count = {hs_n, vs_n, 5'b11111, fblank_n, count};
endmodule
`default_nettype wire
