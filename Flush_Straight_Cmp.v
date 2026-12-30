// ============================================================================
// Module: M3 - Flush_Straight_Cmp (順子、同花、同花順偵測與比大小)
// Description:
//   - 接收 M2 排序後 7 張牌與對子分類，利用 13-bit 點數遮罩偵測同花、順子
//     (含 A-2-3-4-5 最小順) 與同花順。
//   - 將牌型與踢腳牌壓縮為 24-bit 分數進行比較，分時鎖存 P1 / P2 分數。
//   - 收到 cmp_start 後固定等待 2 個 clk 週期，以對齊 M2 的 2-Stage Pipeline
//     延遲，確保鎖存到穩定且對應當前玩家的評分結果。
// ============================================================================
`include "poker_defs.vh"

module Flush_Straight_Cmp (
    input  wire        clk,             // 50 MHz 系統主時脈
    input  wire        rst_n,           // Active-low 重置訊號
    input  wire        cmp_start,       // From M1：開始計算與鎖存分數
    input  wire        eval_player_sel, // From M1：0=鎖存 P1, 1=鎖存 P2 並比較
    input  wire [41:0] sorted_cards_7,  // From M2：依點數降冪排序之 7 張牌
    input  wire [2:0]  pair_type,       // From M2：0:高牌..5:鐵支
    input  wire [3:0]  main_rank,       // From M2：主牌型點數
    input  wire [19:0] kickers,         // From M2：踢腳牌點數 (5 × 4-bit)

    output reg  [1:0]  winner,          // To M1, M5, M8：勝負結果
    output reg         cmp_done         // To M1：比牌完成單週期脈衝
);

    // ------------------------------------------------------------------------
    // 牌型等級常數 (4-bit, 數值越大牌型越強)
    // ------------------------------------------------------------------------
    localparam [3:0] CAT_HIGH_CARD      = 4'd0;
    localparam [3:0] CAT_ONE_PAIR       = 4'd1;
    localparam [3:0] CAT_TWO_PAIR       = 4'd2;
    localparam [3:0] CAT_THREE_KIND     = 4'd3;
    localparam [3:0] CAT_STRAIGHT       = 4'd4;
    localparam [3:0] CAT_FLUSH          = 4'd5;
    localparam [3:0] CAT_FULL_HOUSE     = 4'd6;
    localparam [3:0] CAT_FOUR_KIND      = 4'd7;
    localparam [3:0] CAT_STRAIGHT_FLUSH = 4'd8;

    // ------------------------------------------------------------------------
    // 順子偵測純函數：輸入 13-bit 點數遮罩 (bit 12=A .. bit 0=2)
    // 回傳 4-bit 順子最大點數 (5~14)；若無順子則回傳 4'd0
    // ------------------------------------------------------------------------
    function [3:0] find_straight_high;
        input [12:0] mask;
        begin
            if      (mask[12:8] == 5'b11111) find_straight_high = 4'd14; // A-K-Q-J-10
            else if (mask[11:7] == 5'b11111) find_straight_high = 4'd13; // K-Q-J-10-9
            else if (mask[10:6] == 5'b11111) find_straight_high = 4'd12; // Q-J-10-9-8
            else if (mask[9:5]  == 5'b11111) find_straight_high = 4'd11; // J-10-9-8-7
            else if (mask[8:4]  == 5'b11111) find_straight_high = 4'd10; // 10-9-8-7-6
            else if (mask[7:3]  == 5'b11111) find_straight_high = 4'd9;  // 9-8-7-6-5
            else if (mask[6:2]  == 5'b11111) find_straight_high = 4'd8;  // 8-7-6-5-4
            else if (mask[5:1]  == 5'b11111) find_straight_high = 4'd7;  // 7-6-5-4-3
            else if (mask[4:0]  == 5'b11111) find_straight_high = 4'd6;  // 6-5-4-3-2
            else if ((mask[3:0] == 4'b1111) && mask[12])
                                             find_straight_high = 4'd5;  // A-2-3-4-5 (Wheel)
            else                             find_straight_high = 4'd0;
        end
    endfunction

    // ========================================================================
    // 組合邏輯：建立花色計數、點數遮罩並計算當前 24-bit 最佳分數
    // ========================================================================
    reg [2:0]  suit_cnt [0:3];
    reg [12:0] suit_mask [0:3];
    reg [12:0] all_mask;

    reg        has_flush;
    reg [1:0]  flush_suit;
    reg [3:0]  straight_high;
    reg [3:0]  sf_high;
    reg [19:0] flush_kickers;
    reg [2:0]  fk_idx;
    reg [5:0]  c_tmp;
    reg [1:0]  c_suit;
    reg [3:0]  c_rank;

    reg [23:0] cur_score;
    integer i, s;

    always @(*) begin
        all_mask = 13'd0;
        for (s = 0; s < 4; s = s + 1) begin
            suit_cnt[s]  = 3'd0;
            suit_mask[s] = 13'd0;
        end

        // 掃描已排序之 7 張牌，累加花色數量與點數遮罩
        for (i = 0; i < 7; i = i + 1) begin
            c_tmp  = sorted_cards_7[i*6 +: 6];
            c_suit = c_tmp[5:4];
            c_rank = c_tmp[3:0];
            if (c_rank >= 4'd2 && c_rank <= 4'd14) begin
                all_mask[c_rank - 4'd2]            = 1'b1;
                suit_cnt[c_suit]                   = suit_cnt[c_suit] + 3'd1;
                suit_mask[c_suit][c_rank - 4'd2]   = 1'b1;
            end
        end

        // 判斷是否構成同花 (單一花色 >= 5 張)
        has_flush  = 1'b0;
        flush_suit = 2'd0;
        if (suit_cnt[0] >= 3'd5)      begin has_flush = 1'b1; flush_suit = 2'd0; end
        else if (suit_cnt[1] >= 3'd5) begin has_flush = 1'b1; flush_suit = 2'd1; end
        else if (suit_cnt[2] >= 3'd5) begin has_flush = 1'b1; flush_suit = 2'd2; end
        else if (suit_cnt[3] >= 3'd5) begin has_flush = 1'b1; flush_suit = 2'd3; end

        // 由於 sorted_cards_7 已依點數降冪排序，直接擷取前 5 張同花牌即為最大同花
        flush_kickers = 20'd0;
        fk_idx        = 3'd0;
        if (has_flush) begin
            for (i = 0; i < 7; i = i + 1) begin
                c_tmp  = sorted_cards_7[i*6 +: 6];
                c_suit = c_tmp[5:4];
                c_rank = c_tmp[3:0];
                if (fk_idx < 3'd5 && c_suit == flush_suit && c_rank >= 4'd2 && c_rank <= 4'd14) begin
                    flush_kickers[(4 - fk_idx)*4 +: 4] = c_rank;
                    fk_idx = fk_idx + 3'd1;
                end
            end
        end

        straight_high = find_straight_high(all_mask);
        sf_high       = has_flush ? find_straight_high(suit_mask[flush_suit]) : 4'd0;

        // 依德州撲克牌型優先權編碼為 24-bit 分數 {category[3:0], tiebreaker[19:0]}
        if (sf_high != 4'd0) begin
            cur_score = {CAT_STRAIGHT_FLUSH, sf_high, 16'd0};
        end else if (pair_type == 3'd5) begin
            // 鐵支: main_rank = 鐵支點數, kickers[19:16] = 單張踢腳
            cur_score = {CAT_FOUR_KIND, main_rank, kickers[19:16], 12'd0};
        end else if (pair_type == 3'd4) begin
            // 葫蘆: main_rank = 三條點數, kickers[19:16] = 對子點數
            cur_score = {CAT_FULL_HOUSE, main_rank, kickers[19:16], 12'd0};
        end else if (has_flush) begin
            // 同花: 前 5 大同花牌點數
            cur_score = {CAT_FLUSH, flush_kickers};
        end else if (straight_high != 4'd0) begin
            // 順子: 順子最高牌點數 (A-2-3-4-5 為 5)
            cur_score = {CAT_STRAIGHT, straight_high, 16'd0};
        end else if (pair_type == 3'd3) begin
            // 三條: main_rank + 2 踢腳
            cur_score = {CAT_THREE_KIND, main_rank, kickers[19:12], 8'd0};
        end else if (pair_type == 3'd2) begin
            // 兩對: 高對 + 低對 + 1 踢腳
            cur_score = {CAT_TWO_PAIR, main_rank, kickers[19:12], 8'd0};
        end else if (pair_type == 3'd1) begin
            // 一對: 對子 + 3 踢腳
            cur_score = {CAT_ONE_PAIR, main_rank, kickers[19:8], 4'd0};
        end else begin
            // 高牌: 前 5 大單張點數 (M2 kickers 已包含最大 5 張)
            cur_score = {CAT_HIGH_CARD, kickers};
        end
    end

    // ========================================================================
    // 循序邏輯：對齊 M2 延遲、分時鎖存 P1/P2 分數並產生勝負與 cmp_done
    // ========================================================================
    reg        busy;
    reg [1:0]  wait_cnt;
    reg        sel_latched;
    reg [23:0] p1_score;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            busy        <= 1'b0;
            wait_cnt    <= 2'd0;
            sel_latched <= 1'b0;
            p1_score    <= 24'd0;
            winner      <= `WIN_NONE;
            cmp_done    <= 1'b0;
        end else begin
            cmp_done <= 1'b0; // 預設單週期脈衝歸零

            if (cmp_start && !busy) begin
                busy        <= 1'b1;
                wait_cnt    <= 2'd1; // 第 1 個等待週期 (對齊 M2 Stage 1)
                sel_latched <= eval_player_sel;
            end else if (busy) begin
                if (wait_cnt == 2'd1) begin
                    wait_cnt <= 2'd2; // 第 2 個等待週期 (對齊 M2 Stage 2)
                end else begin
                    busy     <= 1'b0;
                    wait_cnt <= 2'd0;
                    if (sel_latched == 1'b0) begin
                        p1_score <= cur_score;
                    end else begin
                        if (p1_score > cur_score)      winner <= `WIN_P1;
                        else if (cur_score > p1_score) winner <= `WIN_P2;
                        else                           winner <= `WIN_TIE;
                        cmp_done <= 1'b1;
                    end
                end
            end
        end
    end

endmodule