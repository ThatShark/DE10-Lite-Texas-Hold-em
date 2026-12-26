`timescale 1ns/1ps
`include "poker_defs.vh"

// ============================================================================
// Testbench: Card_Sorter_Pairs_tb
// Description:
//   驗證 M2 (Card_Sorter_Pairs) 之 2-Stage Pipeline 延遲 (2 cycles)、
//   7 張牌降冪排序與花色保留、六種牌型分類與邊界條件。
// ============================================================================
module Card_Sorter_Pairs_tb;

    reg         clk;
    reg         rst_n;
    reg  [41:0] cards_7_in;

    wire [41:0] sorted_cards_7;
    wire [2:0]  pair_type;
    wire [3:0]  main_rank;
    wire [19:0] kickers;

    integer err_cnt;
    integer test_cnt;

    // 50 MHz 時脈 (週期 20 ns)
    initial clk = 1'b0;
    always #10 clk = ~clk;

    // 待測模組實例化 (DUT)
    Card_Sorter_Pairs dut (
        .clk            (clk),
        .rst_n          (rst_n),
        .cards_7_in     (cards_7_in),
        .sorted_cards_7 (sorted_cards_7),
        .pair_type      (pair_type),
        .main_rank      (main_rank),
        .kickers        (kickers)
    );

    // 組合單張 6-bit 撲克牌 (suit: 0=黑桃,1=紅心,2=方塊,3=梅花; rank: 2~14, 0=空)
    function [5:0] card;
        input [1:0] s;
        input [3:0] r;
        begin
            card = {s, r};
        end
    endfunction

    // 單組測試驗證 Task：送入 7 張牌，等待 2 個 clk 上升緣後比對結果
    task check_hand;
        input [5:0]  c0, c1, c2, c3, c4, c5, c6;
        input [2:0]  exp_type;
        input [3:0]  exp_main;
        input [19:0] exp_kickers;
        input [127:0] name;

        reg [5:0] in_arr  [0:6];
        reg [5:0] out_arr [0:6];
        reg [6:0] used;
        integer   a, b;
        reg       found;
        reg       ok;
        begin
            test_cnt = test_cnt + 1;
            ok = 1'b1;

            in_arr[0] = c0; in_arr[1] = c1; in_arr[2] = c2;
            in_arr[3] = c3; in_arr[4] = c4; in_arr[5] = c5;
            in_arr[6] = c6;

            @(negedge clk);
            cards_7_in = {c6, c5, c4, c3, c2, c1, c0};

            // 等待精準 2 個上升緣 (對應 2-Stage Pipeline Latency)
            @(posedge clk);
            @(posedge clk);
            #1;

            for (a = 0; a < 7; a = a + 1) begin
                out_arr[a] = sorted_cards_7[a*6 +: 6];
            end

            // 1. 檢查是否為降冪排序 (rank[a] >= rank[a+1])
            for (a = 0; a < 6; a = a + 1) begin
                if (out_arr[a][3:0] < out_arr[a+1][3:0]) begin
                    $display("[FAIL] %0s: sort order error at idx %0d (%0d < %0d)",
                             name, a, out_arr[a][3:0], out_arr[a+1][3:0]);
                    ok = 1'b0;
                end
            end

            // 2. 檢查所有 6-bit 牌 (含花色與點數) 是否完整保留無遺失/竄改
            used = 7'b0;
            for (a = 0; a < 7; a = a + 1) begin
                found = 1'b0;
                for (b = 0; b < 7; b = b + 1) begin
                    if (!found && !used[b] && out_arr[b] == in_arr[a]) begin
                        used[b] = 1'b1;
                        found   = 1'b1;
                    end
                end
                if (!found) begin
                    $display("[FAIL] %0s: card 6'b%06b missing after sort", name, in_arr[a]);
                    ok = 1'b0;
                end
            end

            // 3. 檢查 pair_type / main_rank / kickers
            if (pair_type !== exp_type || main_rank !== exp_main || kickers !== exp_kickers) begin
                $display("[FAIL] %0s: got type=%0d main=%0d kick=%05h | exp type=%0d main=%0d kick=%05h",
                         name, pair_type, main_rank, kickers, exp_type, exp_main, exp_kickers);
                ok = 1'b0;
            end

            if (ok) begin
                $display("[PASS] %0s: type=%0d main=%0d kick=%05h",
                         name, pair_type, main_rank, kickers);
            end else begin
                err_cnt = err_cnt + 1;
            end
        end
    endtask

    // ------------------------------------------------------------------------
    // 測試主流程
    // ------------------------------------------------------------------------
    initial begin
        err_cnt    = 0;
        test_cnt   = 0;
        rst_n      = 1'b0;
        cards_7_in = 42'd0;

        // 重置檢查
        repeat (2) @(posedge clk);
        #1;
        if (sorted_cards_7 !== 42'd0 || pair_type !== 3'd0 ||
            main_rank !== 4'd0 || kickers !== 20'd0) begin
            $display("[FAIL] Reset state not zero!");
            err_cnt = err_cnt + 1;
        end else begin
            $display("[PASS] Reset state verified.");
        end

        @(negedge clk);
        rst_n = 1'b1;

        // 1. 高牌 (亂序)：A, K, Q, J, 9, 5, 2
        check_hand(
            card(2'd2, 4'd5),  card(2'd0, 4'd14), card(2'd3, 4'd2),
            card(2'd1, 4'd11), card(2'd0, 4'd9),  card(2'd2, 4'd13),
            card(2'd1, 4'd12),
            3'd0, 4'd14, {4'd14, 4'd13, 4'd12, 4'd11, 4'd9},
            "HighCard_Unsort"
        );

        // 2. 高牌 (升冪反序輸入)：2, 4, 6, 8, 10, Q, A
        check_hand(
            card(2'd0, 4'd2),  card(2'd1, 4'd4),  card(2'd2, 4'd6),
            card(2'd3, 4'd8),  card(2'd0, 4'd10), card(2'd1, 4'd12),
            card(2'd2, 4'd14),
            3'd0, 4'd14, {4'd14, 4'd12, 4'd10, 4'd8, 4'd6},
            "HighCard_Rev"
        );

        // 3. 一對 (一對 10，踢腳 A, K, 7)
        check_hand(
            card(2'd0, 4'd10), card(2'd3, 4'd3),  card(2'd1, 4'd14),
            card(2'd2, 4'd10), card(2'd0, 4'd7),  card(2'd1, 4'd13),
            card(2'd2, 4'd5),
            3'd1, 4'd10, {4'd14, 4'd13, 4'd7, 4'd0, 4'd0},
            "OnePair"
        );

        // 4. 兩對 (K 與 7，踢腳 A)
        check_hand(
            card(2'd0, 4'd7),  card(2'd1, 4'd13), card(2'd2, 4'd2),
            card(2'd3, 4'd13), card(2'd0, 4'd14), card(2'd2, 4'd7),
            card(2'd1, 4'd9),
            3'd2, 4'd13, {4'd7, 4'd14, 4'd0, 4'd0, 4'd0},
            "TwoPair"
        );

        // 5. 三對邊界 (Q, 9, 4 三對 + 單張 K -> 取 Q, 9 兩對，踢腳 K)
        check_hand(
            card(2'd0, 4'd4),  card(2'd1, 4'd9),  card(2'd2, 4'd12),
            card(2'd3, 4'd4),  card(2'd0, 4'd13), card(2'd2, 4'd9),
            card(2'd1, 4'd12),
            3'd2, 4'd12, {4'd9, 4'd13, 4'd0, 4'd0, 4'd0},
            "ThreePairs_Edge"
        );

        // 6. 三條 (三個 8，踢腳 A, J)
        check_hand(
            card(2'd0, 4'd8),  card(2'd1, 4'd8),  card(2'd2, 4'd14),
            card(2'd3, 4'd2),  card(2'd0, 4'd11), card(2'd2, 4'd8),
            card(2'd1, 4'd5),
            3'd3, 4'd8, {4'd14, 4'd11, 4'd0, 4'd0, 4'd0},
            "ThreeKind"
        );

        // 7. 葫蘆 (三個 6 + 一對 A)
        check_hand(
            card(2'd0, 4'd6),  card(2'd1, 4'd14), card(2'd2, 4'd6),
            card(2'd3, 4'd3),  card(2'd0, 4'd14), card(2'd2, 4'd9),
            card(2'd1, 4'd6),
            3'd4, 4'd6, {4'd14, 4'd0, 4'd0, 4'd0, 4'd0},
            "FullHouse"
        );

        // 8. 葫蘆邊界 (三條 5 + 兩對 K, 9 -> 應取 K 當對子)
        check_hand(
            card(2'd0, 4'd5),  card(2'd1, 4'd9),  card(2'd2, 4'd13),
            card(2'd3, 4'd5),  card(2'd0, 4'd13), card(2'd2, 4'd9),
            card(2'd1, 4'd5),
            3'd4, 4'd5, {4'd13, 4'd0, 4'd0, 4'd0, 4'd0},
            "FullHouse_2P"
        );

        // 9. 葫蘆邊界 (雙三條: 3 張 J + 3 張 A + 2 -> 應取 A 為主、J 為副)
        check_hand(
            card(2'd0, 4'd11), card(2'd1, 4'd14), card(2'd2, 4'd11),
            card(2'd3, 4'd14), card(2'd0, 4'd2),  card(2'd2, 4'd14),
            card(2'd1, 4'd11),
            3'd4, 4'd14, {4'd11, 4'd0, 4'd0, 4'd0, 4'd0},
            "FullHouse_2T"
        );

        // 10. 鐵支 (四個 9，最大單張 A)
        check_hand(
            card(2'd0, 4'd9),  card(2'd1, 4'd9),  card(2'd2, 4'd9),
            card(2'd3, 4'd9),  card(2'd0, 4'd14), card(2'd1, 4'd7),
            card(2'd2, 4'd3),
            3'd5, 4'd9, {4'd14, 4'd0, 4'd0, 4'd0, 4'd0},
            "FourKind"
        );

        // 11. 鐵支邊界 (四個 2 + 一對 K + 5 -> 踢腳應取 K)
        check_hand(
            card(2'd0, 4'd2),  card(2'd1, 4'd13), card(2'd2, 4'd2),
            card(2'd3, 4'd2),  card(2'd0, 4'd5),  card(2'd1, 4'd2),
            card(2'd2, 4'd13),
            3'd5, 4'd2, {4'd13, 4'd0, 4'd0, 4'd0, 4'd0},
            "FourKind_Pair"
        );

        // 12. 鐵支邊界 (四個 7 + 三條 Q -> 踢腳應取 Q)
        check_hand(
            card(2'd0, 4'd7),  card(2'd1, 4'd12), card(2'd2, 4'd7),
            card(2'd3, 4'd7),  card(2'd0, 4'd12), card(2'd1, 4'd7),
            card(2'd2, 4'd12),
            3'd5, 4'd7, {4'd12, 4'd0, 4'd0, 4'd0, 4'd0},
            "FourKind_Trip"
        );

        // 13. 空牌輸入保護
        check_hand(
            card(2'd0, 4'd0),  card(2'd0, 4'd0),  card(2'd0, 4'd0),
            card(2'd0, 4'd0),  card(2'd0, 4'd0),  card(2'd0, 4'd0),
            card(2'd0, 4'd0),
            3'd0, 4'd0, 20'd0,
            "AllEmpty"
        );

        $display("------------------------------------------------------------");
        if (err_cnt == 0)
            $display("ALL %0d TESTS PASSED! (0 errors)", test_cnt);
        else
            $display("FAILED: %0d errors out of %0d tests.", err_cnt, test_cnt);
        $display("------------------------------------------------------------");
        $stop;
    end

endmodule
