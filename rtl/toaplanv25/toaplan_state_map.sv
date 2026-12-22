// SPDX-License-Identifier: GPL-3.0-or-later
`default_nettype none
module toaplan_state_map (
    input  wire logic clk, rst,
    input  wire logic [14:0] index,
    input  var toaplan_profiles::board_t board_id,
    output logic [14:0] words,
    output logic [6:0]  select_owner,
    output logic [13:0] owner_index
);
    import toaplan_profiles::*;
    // Restore EEPROM and audio before the V25 commit. Owner bits remain
    // CPU, main RAM/control, GP, text, V25, EEPROM, audio.
    localparam [14:0] RAM=15'd10;
    localparam [14:0] MAIN_RAM={1'b0,main_state_words(GRIND_STORMER)},
                      BAT_RAM={1'b0,main_state_words(BATSUGUN)},
                      KB_RAM={1'b0,main_state_words(KNUCKLE_BASH)},
                      GP=15'd1792+15'd5;
    // Calculate these only for constant arguments, not on the request path.
    function automatic [89:0] layout(input board_t board, input [14:0] ram, gp, text, eeprom);
        logic [14:0] gpu_base, text_base, sound_base, eep_base, audio_base;
        gpu_base=RAM+ram;
        text_base=gpu_base+gp;
        eep_base=text_base+text;
        audio_base=eep_base+eeprom;
        sound_base=audio_base+(has_oki(board) ? 15'd44 : 15'd30);
        return {sound_base+15'(SOUND_CPU_WORDS),audio_base,eep_base,sound_base,text_base,gpu_base};
    endfunction
    logic [14:0] gp_start,text_start,sound_start,eeprom_start,audio_start;
    // A profile is fixed for the entire run. Decode its boundaries during
    // reset, before the host can issue a command; keep the word index live.
    logic [89:0] bounds;
    always_ff @(posedge clk) if (rst) begin
        case (board_id)
            BATSUGUN:      bounds <= layout(BATSUGUN,     BAT_RAM, GP+GP,15'd0,15'd0);
            GRIND_STORMER: bounds <= layout(GRIND_STORMER,MAIN_RAM,GP,   15'd0,15'd0);
            DOGYUUN:       bounds <= layout(DOGYUUN,      MAIN_RAM,GP+GP,15'd0,15'd0);
            FIXEIGHT:      bounds <= layout(FIXEIGHT,     MAIN_RAM,GP,15'd9344,15'd18);
            KNUCKLE_BASH:  bounds <= layout(KNUCKLE_BASH, KB_RAM,  GP,   15'd0,15'd0);
            default:       bounds <= '0;
        endcase
    end
    assign {words,audio_start,eeprom_start,sound_start,text_start,gp_start}=bounds;
    always_comb begin
        select_owner='0;
        owner_index='0;
        if (index<words) begin
            if (index<RAM) begin select_owner[0]=1; owner_index=index[13:0]; end
            else if (index<gp_start) begin select_owner[1]=1; owner_index=14'(index-RAM); end
            else if (index<text_start) begin select_owner[2]=1; owner_index=14'(index-gp_start); end
            else if (index<eeprom_start) begin select_owner[3]=1; owner_index=14'(index-text_start); end
            else if (index<audio_start) begin select_owner[5]=1; owner_index=14'(index-eeprom_start); end
            else if (index<sound_start) begin select_owner[6]=1; owner_index=14'(index-audio_start); end
            else begin select_owner[4]=1; owner_index=14'(index-sound_start); end
        end
    end
endmodule
`default_nettype wire
