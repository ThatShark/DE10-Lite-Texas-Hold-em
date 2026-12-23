`timescale 1ns/1ps
`include "poker_defs.vh"
module VGA_Card_Renderer(
    input wire clk, pixel_enable, rst_n,
    input wire [53:0] cards_9_in,
    input wire [3:0] current_state,
    input wire p1_show, p2_show,
    input wire [11:0] ui_rgb,
    input wire ui_en,
    output wire [3:0] vga_r, vga_g, vga_b,
    output reg vga_hs, vga_vs,
    output reg [9:0] h_cnt, v_cnt
);
    // Coordinates request the pixel presented on the next enabled edge.
    wire [9:0] x = h_cnt, y = v_cnt;
    wire active = x < 640 && y < 480;
    reg [2:0] board;
    reg shown;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin board <= 0; shown <= 0; end
        else case (current_state)
            `S_IDLE, `S_DEAL, `S_PREFLOP: begin board <= 0; shown <= 0; end
            `S_FLOP: board <= 3;
            `S_TURN: board <= 4;
            `S_RIVER: board <= 5;
            `S_SHOWDOWN: begin board <= 5; shown <= 1; end
            default: ; // retain street on handoff, settlement and game over
        endcase
    end

    // Slots 0..1 P1 (bottom), 2..3 P2 (top), 4..8 community.
    reg [3:0] slot;
    reg [5:0] u;
    reg [6:0] v;
    always @* begin
        slot=15; u=0; v=0;
        if ((y>=48 && y<144) || (y>=336 && y<432)) begin
            v = y<144 ? y[6:0]-7'd48 : y[6:0]-7'd80;
            if (x>=248 && x<312) begin slot=y<144 ? 4'd2 : 4'd0; u=x[5:0]-6'd56; end
            if (x>=328 && x<392) begin slot=y<144 ? 4'd3 : 4'd1; u=x[5:0]-6'd8; end
        end else if (y>=192 && y<288) begin
            v=y[6:0]-7'd64;
            if (x>=128 && x<192) begin slot=4; u=x[5:0]-6'd0; end
            if (x>=208 && x<272) begin slot=5; u=x[5:0]-6'd16; end
            if (x>=288 && x<352) begin slot=6; u=x[5:0]-6'd32; end
            if (x>=368 && x<432) begin slot=7; u=x[5:0]-6'd48; end
            if (x>=448 && x<512) begin slot=8; u=x[5:0]-6'd0; end
        end
    end
    wire [5:0] card = slot<9 ? cards_9_in[slot*6 +: 6] : 6'b0;
    wire [3:0] rank = card[3:0];
    wire [1:0] suit = card[5:4];
    wire valid = rank>=2 && rank<=14;
    wire playing = current_state!=`S_IDLE && current_state!=`S_DEAL;
    wire reveal = current_state==`S_SHOWDOWN ||
                  (shown && (current_state==`S_SETTLE || current_state==`S_GAMEOVER));
    wire hand = current_state!=`S_TURN_SWITCH &&
                (reveal || ((current_state==`S_PREFLOP || current_state==`S_FLOP ||
                current_state==`S_TURN || current_state==`S_RIVER) &&
                (slot<2 ? p1_show : p2_show)));
    wire face = playing && valid && (slot<4 ? hand : (slot<4+board || reveal));

    // Each glyph has sixteen rows. Bit 15 is the leftmost pixel.
    // All glyph windows use 2x nearest-neighbour scaling.
    wire rank_area = u>=16 && u<48 && v>=4 && v<36;
    wire suit_area = u>=16 && u<48 && v>=44 && v<76;
    wire [6:0] row_offset = rank_area ? v-7'd4 : v-7'd44;
    wire [4:0] glyph = rank_area ? {1'b0,rank} : {3'b100,suit};
    wire [8:0] address = {glyph,row_offset[4:1]};
    (* romstyle = "M9K" *) reg [15:0] glyph_rom [0:511];
    reg [15:0] bits;
    initial $readmemh("m7_glyphs.mem",glyph_rom);
    always @(posedge clk) bits <= glyph_rom[address];
    wire [5:0] col_offset = u-6'd16;
    wire ink = (rank_area || suit_area) && bits[15-col_offset[4:1]];
    wire red = suit==1 || suit==2;
    wire outer = u<2 || u>=62 || v<2 || v>=94;
    wire inset = u<5 || u>=59 || v<5 || v>=91;
    wire corner = (u<3 || u>60) && (v<3 || v>92);
    wire [3:0] diag1 = u[3:0]+v[3:0], diag2 = u[3:0]-v[3:0];
    wire lattice = diag1==0 || diag2==0;
    wire rail = (x>=24 && x<616 && (y==24 || y==455)) ||
                (y>=24 && y<456 && (x==24 || x==615));
    wire [11:0] felt = rail ? 12'hca7 :
                       (x<24 || x>=616 || y<24 || y>=456) ? 12'h123 :
                       (y>=168 && y<312) ? 12'h064 : 12'h054;
    reg [11:0] color;
    always @* begin
        color = felt;
        if (slot<9 && !corner) begin
            if (!playing || !valid) color = outer ? 12'h498 : 12'h043;
            else if (outer) color = 12'hdb9;
            else if (!face) color = inset ? 12'hfff : lattice ? 12'h69b : 12'h236;
            else if (ink) color = red ? 12'hd23 : 12'h123;
            else color = 12'hffe;
        end
        if (ui_en) color = ui_rgb;
        if (!active) color = 0;
    end

    reg [11:0] rgb;
    assign {vga_r,vga_g,vga_b} = rgb;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            h_cnt<=0; v_cnt<=0; vga_hs<=1; vga_vs<=1; rgb<=0;
        end else if (pixel_enable) begin
            rgb <= color;
            vga_hs <= !(x>=656 && x<752);
            vga_vs <= !(y>=490 && y<492);
            if (x==799) begin
                h_cnt<=0;
                v_cnt<=y==524 ? 10'd0 : y+1'b1;
            end else h_cnt<=x+1'b1;
        end
    end
endmodule
