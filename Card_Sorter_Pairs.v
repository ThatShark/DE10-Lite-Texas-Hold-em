// ============================================================================
// Module: M2 - Card_Sorter_Pairs (7 輸入排序網路與對子類牌型判斷)
// Description:
//   - Stage 1: 最佳化 16-比較器 / 6-層平行 7 輸入排序網路 (依點數由大到小排序，
//              交換時保留完整 6-bit 花色與點數)。
//   - Stage 2: 統計點數出現次數，辨識高牌 / 一對 / 兩對 / 三條 / 葫蘆 / 鐵支，
//              並輸出 main_rank 與 kickers (由高到低排列，未用欄位補 0)。
//   - Pipeline Latency: 固定 2 個 clk 週期。
// ============================================================================
`include "poker_defs.vh"

module Card_Sorter_Pairs (
    input  wire        clk,             // 50 MHz 系統主時脈
    input  wire        rst_n,           // Active-low 重置訊號
    input  wire [41:0] cards_7_in,      // 7 張 × 6-bit (公牌 5 張 + 手牌 2 張)

    output reg  [41:0] sorted_cards_7,  // 依點數由大到小排序之 7 張牌 (含花色)
    output reg  [2:0]  pair_type,       // 0:高牌, 1:一對, 2:兩對, 3:三條, 4:葫蘆, 5:鐵支
    output reg  [3:0]  main_rank,       // 最大主牌型點數 (2~14；無有效牌時為 0)
    output reg  [19:0] kickers          // 依序排列之 5 張踢腳牌點數 (5 × 4-bit)
);

    // ------------------------------------------------------------------------
    // pair_type 編碼常數 (與 README 規格一致)
    // ------------------------------------------------------------------------
    localparam [2:0] PT_HIGH_CARD   = 3'd0;
    localparam [2:0] PT_ONE_PAIR    = 3'd1;
    localparam [2:0] PT_TWO_PAIR    = 3'd2;
    localparam [2:0] PT_THREE_KIND  = 3'd3;
    localparam [2:0] PT_FULL_HOUSE  = 3'd4;
    localparam [2:0] PT_FOUR_KIND   = 3'd5;

    // ========================================================================
    // Stage 1: 7 輸入排序網路 (16 Comparators, 6 Layers, 降冪排序)
    //   依 Knuth 0-1 Principle 驗證所有 2^7=128 種輸入組合皆可正確排序
    // ========================================================================
    reg [5:0] sort_tmp [0:6];
    reg [41:0] s1_cards;
    integer i;

    // 比較並交換純函數：回傳 {大點數牌, 小點數牌}，無共用暫存變數且相容 Verilog-2001
    function [11:0] cswap;
        input [5:0] a;
        input [5:0] b;
        begin
            cswap = (b[3:0] > a[3:0]) ? {b, a} : {a, b};
        end
    endfunction

    always @(*) begin
        for (i = 0; i < 7; i = i + 1) begin
            sort_tmp[i] = cards_7_in[i*6 +: 6];
        end

        // Layer 1: (1,2), (3,4), (5,6)
        {sort_tmp[1], sort_tmp[2]} = cswap(sort_tmp[1], sort_tmp[2]);
        {sort_tmp[3], sort_tmp[4]} = cswap(sort_tmp[3], sort_tmp[4]);
        {sort_tmp[5], sort_tmp[6]} = cswap(sort_tmp[5], sort_tmp[6]);

        // Layer 2: (0,2), (4,6), (3,5)
        {sort_tmp[0], sort_tmp[2]} = cswap(sort_tmp[0], sort_tmp[2]);
        {sort_tmp[4], sort_tmp[6]} = cswap(sort_tmp[4], sort_tmp[6]);
        {sort_tmp[3], sort_tmp[5]} = cswap(sort_tmp[3], sort_tmp[5]);

        // Layer 3: (2,6), (1,5), (0,4)
        {sort_tmp[2], sort_tmp[6]} = cswap(sort_tmp[2], sort_tmp[6]);
        {sort_tmp[1], sort_tmp[5]} = cswap(sort_tmp[1], sort_tmp[5]);
        {sort_tmp[0], sort_tmp[4]} = cswap(sort_tmp[0], sort_tmp[4]);

        // Layer 4: (2,5), (0,3)
        {sort_tmp[2], sort_tmp[5]} = cswap(sort_tmp[2], sort_tmp[5]);
        {sort_tmp[0], sort_tmp[3]} = cswap(sort_tmp[0], sort_tmp[3]);

        // Layer 5: (2,4), (1,3)
        {sort_tmp[2], sort_tmp[4]} = cswap(sort_tmp[2], sort_tmp[4]);
        {sort_tmp[1], sort_tmp[3]} = cswap(sort_tmp[1], sort_tmp[3]);

        // Layer 6: (0,1), (2,3), (4,5)
        {sort_tmp[0], sort_tmp[1]} = cswap(sort_tmp[0], sort_tmp[1]);
        {sort_tmp[2], sort_tmp[3]} = cswap(sort_tmp[2], sort_tmp[3]);
        {sort_tmp[4], sort_tmp[5]} = cswap(sort_tmp[4], sort_tmp[5]);
    end

    // Stage 1 Pipeline Register
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s1_cards <= 42'd0;
        end else begin
            for (i = 0; i < 7; i = i + 1) begin
                s1_cards[i*6 +: 6] <= sort_tmp[i];
            end
        end
    end

    // ========================================================================
    // Stage 2: 點數統計、對子類牌型分類、main_rank 與 kickers 提取
    // ========================================================================
    reg [3:0] s1_rank [0:6];
    reg [2:0] rank_cnt [0:15];

    reg       quad_found;
    reg [3:0] quad_rank;
    reg       trip1_found, trip2_found;
    reg [3:0] trip1_rank, trip2_rank;
    reg       pair1_found, pair2_found;
    reg [3:0] pair1_rank, pair2_rank;

    reg [2:0]  s2_pair_type;
    reg [3:0]  s2_main_rank;
    reg [19:0] s2_kickers;

    reg [3:0]  k_buf [0:2];
    reg [1:0]  k_idx;
    reg [3:0]  fh_pair_rank;
    integer    r, j;

    always @(*) begin
        // 拆解 Stage 1 排序後之 7 張牌點數
        for (j = 0; j < 7; j = j + 1) begin
            s1_rank[j] = s1_cards[j*6 +: 4];
        end

        // 統計點數 2~14 出現次數 (忽略空牌 0 與無效值)
        for (r = 0; r < 16; r = r + 1) begin
            rank_cnt[r] = 3'd0;
        end
        for (j = 0; j < 7; j = j + 1) begin
            if (s1_rank[j] >= 4'd2 && s1_rank[j] <= 4'd14) begin
                rank_cnt[s1_rank[j]] = rank_cnt[s1_rank[j]] + 3'd1;
            end
        end

        // 由高點數 (14=A) 向低點數 (2) 掃描鐵支、三條、對子
        quad_found  = 1'b0;
        quad_rank   = 4'd0;
        trip1_found = 1'b0;
        trip1_rank  = 4'd0;
        trip2_found = 1'b0;
        trip2_rank  = 4'd0;
        pair1_found = 1'b0;
        pair1_rank  = 4'd0;
        pair2_found = 1'b0;
        pair2_rank  = 4'd0;

        for (r = 14; r >= 2; r = r - 1) begin
            if (rank_cnt[r] >= 3'd4) begin
                if (!quad_found) begin
                    quad_found = 1'b1;
                    quad_rank  = r[3:0];
                end
            end else if (rank_cnt[r] == 3'd3) begin
                if (!trip1_found) begin
                    trip1_found = 1'b1;
                    trip1_rank  = r[3:0];
                end else if (!trip2_found) begin
                    trip2_found = 1'b1;
                    trip2_rank  = r[3:0];
                end
            end else if (rank_cnt[r] == 3'd2) begin
                if (!pair1_found) begin
                    pair1_found = 1'b1;
                    pair1_rank  = r[3:0];
                end else if (!pair2_found) begin
                    pair2_found = 1'b1;
                    pair2_rank  = r[3:0];
                end
            end
        end

        // 預設值初始化
        s2_pair_type = PT_HIGH_CARD;
        s2_main_rank = 4'd0;
        s2_kickers   = 20'd0;
        fh_pair_rank = 4'd0;
        k_buf[0]     = 4'd0;
        k_buf[1]     = 4'd0;
        k_buf[2]     = 4'd0;
        k_idx        = 2'd0;

        // 牌型判定 (優先權由高至低)
        if (quad_found) begin
            // 鐵支: main_rank = 鐵支點數, kickers[19:16] = 最大單張踢腳牌
            s2_pair_type = PT_FOUR_KIND;
            s2_main_rank = quad_rank;
            for (j = 0; j < 7; j = j + 1) begin
                if (k_idx == 2'd0 && s1_rank[j] != 4'd0 && s1_rank[j] != quad_rank) begin
                    k_buf[0] = s1_rank[j];
                    k_idx    = 2'd1;
                end
            end
            s2_kickers = {k_buf[0], 16'd0};

        end else if (trip1_found && (trip2_found || pair1_found)) begin
            // 葫蘆: 支援「雙三條」與「三條+一對/兩對」
            // main_rank = 最大三條點數, kickers[19:16] = 次高對子/三條點數
            s2_pair_type = PT_FULL_HOUSE;
            s2_main_rank = trip1_rank;
            if (trip2_found && pair1_found)
                fh_pair_rank = (trip2_rank > pair1_rank) ? trip2_rank : pair1_rank;
            else if (trip2_found)
                fh_pair_rank = trip2_rank;
            else
                fh_pair_rank = pair1_rank;
            s2_kickers = {fh_pair_rank, 16'd0};

        end else if (trip1_found) begin
            // 三條: main_rank = 三條點數, kickers[19:12] = 最大兩張踢腳牌
            s2_pair_type = PT_THREE_KIND;
            s2_main_rank = trip1_rank;
            for (j = 0; j < 7; j = j + 1) begin
                if (k_idx < 2'd2 && s1_rank[j] != 4'd0 && s1_rank[j] != trip1_rank) begin
                    k_buf[k_idx] = s1_rank[j];
                    k_idx        = k_idx + 2'd1;
                end
            end
            s2_kickers = {k_buf[0], k_buf[1], 12'd0};

        end else if (pair1_found && pair2_found) begin
            // 兩對 (若有三對已自動取最大兩對):
            // main_rank = 高對點數, kickers[19:16] = 低對點數, kickers[15:12] = 最大單張踢腳牌
            s2_pair_type = PT_TWO_PAIR;
            s2_main_rank = pair1_rank;
            for (j = 0; j < 7; j = j + 1) begin
                if (k_idx == 2'd0 && s1_rank[j] != 4'd0 &&
                    s1_rank[j] != pair1_rank && s1_rank[j] != pair2_rank) begin
                    k_buf[0] = s1_rank[j];
                    k_idx    = 2'd1;
                end
            end
            s2_kickers = {pair2_rank, k_buf[0], 12'd0};

        end else if (pair1_found) begin
            // 一對: main_rank = 對子點數, kickers[19:8] = 最大三張踢腳牌
            s2_pair_type = PT_ONE_PAIR;
            s2_main_rank = pair1_rank;
            for (j = 0; j < 7; j = j + 1) begin
                if (k_idx < 2'd3 && s1_rank[j] != 4'd0 && s1_rank[j] != pair1_rank) begin
                    k_buf[k_idx] = s1_rank[j];
                    k_idx        = k_idx + 2'd1;
                end
            end
            s2_kickers = {k_buf[0], k_buf[1], k_buf[2], 8'd0};

        end else begin
            // 高牌: main_rank = 最大單張, kickers = 最大 5 張點數 (由高到低)
            s2_pair_type = PT_HIGH_CARD;
            s2_main_rank = s1_rank[0];
            s2_kickers   = {s1_rank[0], s1_rank[1], s1_rank[2], s1_rank[3], s1_rank[4]};
        end
    end

    // Stage 2 Pipeline Register (輸出暫存器)
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sorted_cards_7 <= 42'd0;
            pair_type      <= PT_HIGH_CARD;
            main_rank      <= 4'd0;
            kickers        <= 20'd0;
        end else begin
            sorted_cards_7 <= s1_cards;
            pair_type      <= s2_pair_type;
            main_rank      <= s2_main_rank;
            kickers        <= s2_kickers;
        end
    end

endmodule
