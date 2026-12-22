// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
// TP-023 component values, provisionally shared with the other four boards.
// Q3.24 taps: 47k/47k, 1n/390p Sallen-Key, R20/R21 and R20/R22,
// then the loaded R19/C8 network. Prewarped for 81 MHz / 384.
module toaplan_output_stage #(
    parameter logic signed [26:0] OKI_B0  =  27'sd99217,
    parameter logic signed [26:0] OKI_B1  =  27'sd198434,
    parameter logic signed [26:0] OKI_B2  =  27'sd99217,
    parameter logic signed [26:0] OKI_NA1 =  27'sd30095274,
    parameter logic signed [26:0] OKI_NA2 = -27'sd13714926,
    parameter logic signed [26:0] FM_GAIN =  27'sd9637975,
    parameter logic signed [26:0] AD_GAIN =  27'sd16777216,
    parameter logic signed [26:0] OUT_B   =  27'sd3697797,
    parameter logic signed [26:0] OUT_NA  =  27'sd9381622
) (
    input  wire logic clk, rst, hold, ym_tick, fm_pair,
    input  wire logic signed [15:0] left, right,
    input  wire logic signed [13:0] adpcm,
    output logic signed [15:0] mono,
    output logic sample
);
    typedef logic signed [26:0] level_t;
    // YM3014 midpoint of the 10-bit mantissa interval, +/- VDD/4.
    // The four-voice ADPCM sum is assumed to span +/- VDD/2.
    function automatic level_t dac(input logic signed [15:0] s);
        logic [5:0] mag;
        level_t base;
        mag = s[14:9] ^ {6{s[15]}};
        base = {s[15],s,10'b0};
        casez (mag)
            6'b1?????: return {base[26:16],16'h8000};
            6'b01????: return {base[26:15],15'h4000};
            6'b001???: return {base[26:14],14'h2000};
            6'b0001??: return {base[26:13],13'h1000};
            6'b00001?: return {base[26:12],12'h0800};
            6'b000001: return {base[26:11],11'h0400};
            default:   return {base[26:10],10'h200};
        endcase
    endfunction

    wire signed [27:0] pair_sum = 28'(dac(left)) + 28'(dac(right));
    level_t fm_pair_q, fm, x, x1, x2, y1, y2, mix, mix1, out1;
    logic [3:0] divider;
    logic [5:0] step;
    localparam [5:0] IDLE = 6'd40;
    wire [3:0] tap = step[5:2];
    level_t coeff, term, c, d;
    always_comb begin
        case (tap)
            0: begin coeff=OKI_B0;  term=x;    end
            1: begin coeff=OKI_B1;  term=x1;   end
            2: begin coeff=OKI_B2;  term=x2;   end
            3: begin coeff=OKI_NA1; term=y1;   end
            4: begin coeff=OKI_NA2; term=y2;   end
            5: begin coeff=FM_GAIN; term=fm;   end
            6: begin coeff=AD_GAIN; term=y1;   end
            7: begin coeff=OUT_B;   term=mix;  end
            8: begin coeff=OUT_B;   term=mix1; end
            default: begin coeff=OUT_NA; term=out1; end
        endcase
    end

    // One DSP, four clocks per tap. The first term of each sum includes
    // the rounding bias; clamp before feeding the delay lines.
    logic signed [53:0] product;
    logic signed [56:0] acc;
    wire first = tap==0 || tap==5 || tap==7;
    wire signed [32:0] rounded = acc[56:24];
    wire signed [26:0] result = rounded > 33'sd67108863 ? 27'sd67108863 :
                                rounded < -33'sd67108864 ? 27'sh4000000 : rounded[26:0];
    wire signed [27:0] scaled = 28'(result) + 28'sd1024;
    always_ff @(posedge clk) begin
        sample <= 1'b0;
        if (rst) begin
            divider <= 0;
            step <= IDLE;
            {fm_pair_q,x1,x2,y1,y2,mix1,out1,mono} <= '0;
        end else if (!hold) begin
            if (fm_pair) fm_pair_q <= pair_sum[27:1];
            if (ym_tick) divider <= divider + 1'b1;
            if (ym_tick && &divider) begin
                x <= {adpcm,13'd0};
                fm <= fm_pair_q;
                step <= 0;
            end else if (step!=IDLE) begin
                step <= step + 1'b1;
                case (step[1:0])
                    0: begin c <= coeff; d <= term; end
                    1: product <= c * d;
                    2: acc <= (first ? 57'sd8388608 : acc) + 57'(product);
                    3: case (tap)
                        4: begin x2 <= x1; x1 <= x; y2 <= y1; y1 <= result; end
                        6: mix <= result;
                        9: begin
                            mix1 <= mix;
                            out1 <= result;
                            mono <= scaled[27:26]==2'b01 ? 16'sh7fff : scaled[26:11];
                            sample <= 1'b1;
                        end
                        default: ;
                    endcase
                endcase
            end
        end
    end
endmodule
`default_nettype wire
