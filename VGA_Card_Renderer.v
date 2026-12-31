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
    // 1. M7、M8 共用待畫座標。每兩拍輸出一點，RGB 和同步訊號同拍更新。
    wire [9:0] x = h_cnt, y = v_cnt;
    wire active = x < 640 && y < 480;
    reg [11:0] color, rgb;
    assign {vga_r, vga_g, vga_b} = rgb;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            h_cnt <= 0;
            v_cnt <= 0;
            vga_hs <= 1;
            vga_vs <= 1;
            rgb <= 0;
        end else if (pixel_enable) begin
            rgb <= color;
            vga_hs <= !(x >= 656 && x < 752);
            vga_vs <= !(y >= 490 && y < 492);
            if (x == 799) begin
                h_cnt <= 0;
                v_cnt <= (y == 524) ? 10'd0 : y + 1'b1;
            end else h_cnt <= x + 1'b1;
        end
    end

    // 2. M1 可能只在 SHOWDOWN 停幾拍。只在換人和結算時沿用上一圈。
    // 每拍記錄，不能等 pixel_enable。直接棄牌仍保留當時的公牌數。
    reg [3:0] last_stage;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            last_stage <= `S_IDLE;
        else case (current_state)
            `S_TURN_SWITCH, `S_SETTLE, `S_GAMEOVER: ;
            default: last_stage <= current_state;
        endcase
    end

    wire settling = current_state == `S_SETTLE || current_state == `S_GAMEOVER;
    wire switching = current_state == `S_TURN_SWITCH;
    wire [3:0] stage = (settling || switching) ? last_stage : current_state;
    wire showdown = stage == `S_SHOWDOWN;
    wire playing = current_state != `S_IDLE && current_state != `S_DEAL;
    reg [2:0] board_count;
    always @* begin
        case (stage)
            `S_FLOP:               board_count = 3;
            `S_TURN:               board_count = 4;
            `S_RIVER, `S_SHOWDOWN: board_count = 5;
            default:               board_count = 0;
        endcase
    end

    // 3. 每張 64 x 96。先選牌槽，再用左上角求牌內座標 (u,v)。
    // slot 0,1 是下方 P1，2,3 是上方 P2，4..8 是中間五張公牌。
    localparam [3:0] NO_CARD = 4'd15;
    reg [3:0] slot;
    reg [9:0] left, top;
    wire upper = y >= 48 && y < 144;
    wire lower = y >= 336 && y < 432;
    always @* begin
        slot = NO_CARD;
        left = 0;
        top = 0;
        if (upper || lower) begin
            top = upper ? 10'd48 : 10'd336;
            if (x >= 248 && x < 312) begin
                slot = upper ? 4'd2 : 4'd0;
                left = 248;
            end else if (x >= 328 && x < 392) begin
                slot = upper ? 4'd3 : 4'd1;
                left = 328;
            end
        end else if (y >= 192 && y < 288) begin
            top = 192;
            if      (x >= 128 && x < 192) begin slot = 4; left = 128; end
            else if (x >= 208 && x < 272) begin slot = 5; left = 208; end
            else if (x >= 288 && x < 352) begin slot = 6; left = 288; end
            else if (x >= 368 && x < 432) begin slot = 7; left = 368; end
            else if (x >= 448 && x < 512) begin slot = 8; left = 448; end
        end
    end
    wire [9:0] u = x - left, v = y - top;

    // M4 從最低 6 bits 開始放牌。下注時由 M6 決定誰可以看手牌。
    wire [5:0] card = (slot == NO_CARD) ? 6'd0 : cards_9_in[slot*6 +: 6];
    wire [3:0] rank = card[3:0];
    wire [1:0] suit = card[5:4];
    wire valid = rank >= 2 && rank <= 14;
    wire show_hand = !switching && (showdown || (!settling && (slot < 2 ? p1_show : p2_show)));
    wire face = (slot < 4) ? show_hand : (slot < 4 + board_count);

    // 4. M9K 每列 16 點，bit 15 在左。點數放大 4 倍，花色放大 2 倍。
    // 點數原圖的筆畫只佔第 4..10 列。取第 4..11 列，畫在 v=10..41。
    wire rank_area = v >= 10 && v < 42;
    wire suit_area = u >= 16 && u < 48 && v >= 50 && v < 82;
    wire [9:0] rank_y = v - 10'd10;
    wire [9:0] suit_y = v - 10'd50;
    wire [9:0] suit_x = u - 10'd16;
    wire [4:0] glyph = rank_area ? {1'b0, rank} : {3'b100, suit};
    wire [3:0] row = rank_area ? (4'd4 + rank_y[5:2]) : suit_y[4:1];
    wire [3:0] col = rank_area ? u[5:2] : suit_x[4:1];
    (* romstyle = "M9K" *) reg [15:0] glyph_rom [0:511];
    reg [15:0] bits;
    initial $readmemh("m7_glyphs.mem", glyph_rom);
    always @(posedge clk)
        if (!pixel_enable)
            bits <= glyph_rom[{glyph, row}];

    wire ink = (rank_area || suit_area) && bits[15-col];
    wire red = suit == 1 || suit == 2;

    // 5. 先畫牌桌，再疊牌和 M8 文字。消隱期間一律輸出黑色。
    wire outer = u < 2 || u >= 62 || v < 2 || v >= 94;
    wire inset = u < 5 || u >= 59 || v < 5 || v >= 91;
    wire corner = (u < 3 || u > 60) && (v < 3 || v > 92);
    wire [3:0] diag = u[3:0] + v[3:0];
    wire lattice = (diag == 0) || (u[3:0] == v[3:0]);
    wire rail = (x >= 24 && x < 616 && (y == 24 || y == 455)) ||
                (y >= 24 && y < 456 && (x == 24 || x == 615));
    wire [11:0] felt = rail ? 12'hca7 :
                       (x < 24 || x >= 616 || y < 24 || y >= 456) ? 12'h123 :
                       (y >= 168 && y < 312) ? 12'h064 : 12'h054;
    always @* begin
        color = felt;
        if (slot != NO_CARD && !corner) begin
            if (!playing || !valid) color = outer ? 12'h498 : 12'h043;
            else if (outer) color = 12'hdb9;
            else if (!face) color = inset ? 12'hfff : lattice ? 12'h69b : 12'h236;
            else if (ink) color = red ? 12'hd23 : 12'h123;
            else color = 12'hffe;
        end
        if (ui_en) color = ui_rgb;
        if (!active) color = 0;
    end
endmodule
