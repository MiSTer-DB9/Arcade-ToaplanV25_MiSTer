// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
module toaplan_fx68k_state (
    input  wire logic        clk, rst,
    input  wire logic        start, resume, private_entry, game_idle,
    output logic        nmi, owns_bus, held, fault,
    input  wire logic        as_n, uds_n, lds_n, rw_n,
    input  wire logic [2:0]  fc,
    input  wire logic [23:0] addr,
    input  wire logic [15:0] cpu_data,
    output logic        dtack_n, vpa_n,
    output logic [15:0] bus_data,
    input  wire logic [3:0]  word_index,
    input  wire logic        capture_request, restore_valid,
    input  wire logic [63:0] restore_word,
    output logic        capture_valid, restore_ready,
    output logic [63:0] capture_word
);
    localparam [23:0] CODE=24'he00000, RESTART=CODE+24'h40, IMAGE=24'he00200;
    // Stored words: D0-D7, A0-A6, SSP minus 6, USP, SR, resume PC.
    // The last three halfwords of the final file qword are zero.
    logic [31:0] usp, pc;
    logic [15:0] sr;
    logic [23:0] frame_address;
    logic stack_bad;
    logic [2:0] frame_seen;
    logic [5:0] image_count;
    logic served;
    typedef enum logic [2:0] {IDLE, ARMED, DRAIN, ACQUIRE, PARKED, RETURNING} phase_t;
    phase_t phase;
    wire bus_read = !as_n && rw_n && !(uds_n && lds_n);
    wire bus_access = !as_n && !(uds_n && lds_n);
    wire program_read = bus_read && fc[1:0]==2'b10;
    wire iack = !as_n && fc==3'b111;
    wire rejoin = phase==RETURNING && program_read && addr==pc[23:0];
    wire park_fetch = phase==ACQUIRE && program_read && addr==RESTART;
    wire read_image = addr>=IMAGE && addr<IMAGE+24'd68;
    wire [5:0] image_index = addr[6:1];
    wire slot_access = held && word_index<4'd10;
    assign nmi = phase==ARMED || phase==DRAIN;
    assign owns_bus = phase==ACQUIRE || phase==PARKED || (phase==RETURNING && !rejoin);
    assign held = phase==PARKED;
    assign dtack_n = !(owns_bus && bus_access && served);
    assign vpa_n = !(owns_bus && iack);
    assign restore_ready = slot_access && restore_valid;
    assign capture_valid = slot_access && capture_request;

    // MOVEM stores one halfword; the parked file port transfers all four.
    // Ownership selects the address, so neither port needs a new wait state.
    wire store = phase==ACQUIRE && !served && !as_n && !uds_n && !lds_n &&
                 !rw_n && !iack && (&frame_seen) && read_image && image_index==image_count;
    wire [2:0] row = held ? word_index[2:0] : image_index[4:2];
    wire [63:0] regs_q;
    genvar lane;
    generate for (lane=0; lane<4; lane=lane+1) begin : file_lane
        wire store_lane = store && !image_index[5] && image_index[1:0]==2'(lane);
        wire we = !rst && (store_lane || (restore_ready && !word_index[3]));
        wire [15:0] d = held ? restore_word[lane*16+:16] : cpu_data;
        toaplan_fx68k_lane bank (
            .clk(clk),.we(we),.data(d),.wa(held ? word_index[2:0] : image_count[4:2]),
            .ra(row),.q(regs_q[lane*16+:16])
        );
    end endgenerate
    assign capture_word = !slot_access ? 64'd0 : !word_index[3] ? regs_q :
                          word_index[0] ? {48'd0,pc[15:0]} : {pc[31:16],sr,usp[15:0],usp[31:16]};

    function automatic [15:0] bootstrap(input [6:1] index);
        case (index)
            0: return 16'h48f9; // MOVEM.L D0-D7/A0-A7,(IMAGE).L
            1: return 16'hffff;
            2,6: return {8'd0,IMAGE[23:16]};
            3: return IMAGE[15:0];
            4: return 16'h4e68; // MOVE USP,A0
            5: return 16'h23c8; // MOVE.L A0,(IMAGE+64).L
            7: return IMAGE[15:0]+16'd64;
            8: return 16'h4ef9; // JMP RESTART
            9: return {8'd0,RESTART[23:16]};
            10: return RESTART[15:0];
            32: return 16'h2079; // MOVEA.L (IMAGE+64).L,A0
            33,38,41: return {8'd0,IMAGE[23:16]};
            34: return IMAGE[15:0]+16'd64;
            35: return 16'h4e60; // MOVE A0,USP
            36: return 16'h4cf9; // MOVEM.L (IMAGE).L,D0-D7/A0-A6
            37: return 16'h7fff;
            39: return IMAGE[15:0];
            40: return 16'h2e79; // MOVEA.L (IMAGE+60).L,A7
            42: return IMAGE[15:0]+16'd60;
            43: return 16'h4e73; // RTE from private frame
            default: return 16'h4e71;
        endcase
    endfunction

    always_ff @(posedge clk) begin
        if (rst) begin
            phase <= IDLE;
            fault <= 0;
        end else case (phase)
            IDLE: if (start) begin
                frame_seen <= 0;
                stack_bad <= 0;
                image_count <= 0;
                fault <= 0;
                phase <= ARMED;
            end
            ARMED: if (private_entry) phase <= game_idle && as_n ? ACQUIRE : DRAIN;
            DRAIN: if (game_idle && as_n) phase <= ACQUIRE;
            ACQUIRE: if (park_fetch) begin
                if ((&frame_seen) && image_count==6'd34 && !stack_bad && !fault) phase <= PARKED;
                else fault <= 1;
            end
            PARKED: if (resume && !restore_valid) phase <= RETURNING;
            RETURNING: if (rejoin) phase <= IDLE;
            default: phase <= IDLE;
        endcase

        if (rst || !owns_bus || !bus_access || iack) served <= 0;
        else if (!served && !park_fetch && phase!=PARKED) begin
            served <= 1;
            if (rw_n) begin
                if (phase==ACQUIRE && addr==24'h00007c) bus_data <= {8'd0,CODE[23:16]};
                else if (phase==ACQUIRE && addr==24'h00007e) bus_data <= CODE[15:0];
                else if (phase==RETURNING && addr==frame_address) bus_data <= sr;
                else if (phase==RETURNING && addr==frame_address+24'd2) bus_data <= pc[31:16];
                else if (phase==RETURNING && addr==frame_address+24'd4) bus_data <= pc[15:0];
                else if (read_image && image_index[5]) bus_data <= image_index[0] ? usp[15:0] : usp[31:16];
                else if (read_image) bus_data <= regs_q[image_index[1:0]*16+:16];
                else if (addr>=CODE && addr<CODE+24'd128) bus_data <= bootstrap(addr[6:1]);
                else begin
                    bus_data <= 16'hffff;
                    fault <= 1;
                end
            end else if (phase!=ACQUIRE || uds_n || lds_n) fault <= 1;
            else if (!frame_seen[2]) begin
                // The interrupt microsequence pushes PC low *before* IACK.
                frame_address <= addr-24'd4;
                pc[15:0] <= cpu_data;
                frame_seen[2] <= 1;
            end else if (addr==frame_address && !frame_seen[0]) begin
                sr <= cpu_data;
                frame_seen[0] <= 1;
            end else if (addr==frame_address+24'd2 && !frame_seen[1]) begin
                pc[31:16] <= cpu_data;
                frame_seen[1] <= 1;
            end else if (store) begin
                // Check saved A7 as it arrives instead of adding a RAM read port.
                case (image_index)
                    6'd30: stack_bad <= cpu_data[7:0]!=frame_address[23:16];
                    6'd31: stack_bad <= stack_bad || cpu_data!=frame_address[15:0];
                    6'd32: usp[31:16] <= cpu_data;
                    6'd33: usp[15:0] <= cpu_data;
                    default: ;
                endcase
                image_count <= image_count+1'b1;
            end else fault <= 1;
        end
        if (!rst && restore_ready) begin
            case (word_index)
                4'd7: frame_address <= {restore_word[39:32],restore_word[63:48]};
                4'd8: {pc[31:16],sr,usp[15:0],usp[31:16]} <= restore_word;
                4'd9: pc[15:0] <= restore_word[15:0];
                default: ;
            endcase
        end
    end
endmodule

// Keep the array at module scope so Quartus 17 applies its RAM style.
module toaplan_fx68k_lane (
    input  wire logic clk, we,
    input  wire logic [2:0] wa, ra,
    input  wire logic [15:0] data,
    output wire logic [15:0] q
);
    (* ramstyle = "MLAB, no_rw_check" *) logic [15:0] words [0:7];
    always_ff @(posedge clk) if (we) words[wa] <= data;
    assign q = words[ra];
endmodule
`default_nettype wire
