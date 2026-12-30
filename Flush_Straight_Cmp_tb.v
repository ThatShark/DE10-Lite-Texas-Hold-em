`timescale 1ns/1ps
`include "poker_defs.vh"

module Flush_Straight_Cmp_tb;
    reg         clk = 1'b0;
    reg         rst_n = 1'b0;
    reg         cmp_start = 1'b0;
    reg         eval_player_sel = 1'b0;
    reg  [41:0] sorted_cards_7 = 42'd0;
    reg  [2:0]  pair_type = 3'd0;
    reg  [3:0]  main_rank = 4'd0;
    reg  [19:0] kickers = 20'd0;
    wire [1:0]  winner;
    wire        cmp_done;
    integer     err_cnt = 0;

    always #10 clk = ~clk;

    Flush_Straight_Cmp dut (
        .clk             (clk),
        .rst_n           (rst_n),
        .cmp_start       (cmp_start),
        .eval_player_sel (eval_player_sel),
        .sorted_cards_7  (sorted_cards_7),
        .pair_type       (pair_type),
        .main_rank       (main_rank),
        .kickers         (kickers),
        .winner          (winner),
        .cmp_done        (cmp_done)
    );

    function [5:0] card;
        input [1:0] s;
        input [3:0] r;
        begin
            card = {s, r};
        end
    endfunction

    task eval_player;
        input        sel;
        input [41:0] cards;
        input [2:0]  ptype;
        input [3:0]  mrank;
        input [19:0] kick;
        begin
            @(negedge clk);
            eval_player_sel = sel;
            cmp_start       = 1'b1;
            // 模擬 M2 延遲 1 拍後才穩定輸出
            sorted_cards_7  = 42'd0;
            @(negedge clk);
            cmp_start       = 1'b0;
            sorted_cards_7  = cards;
            pair_type       = ptype;
            main_rank       = mrank;
            kickers         = kick;
            @(negedge clk);
            @(negedge clk);
        end
    endtask

    task check_match;
        input [127:0] name;
        input [1:0]   exp_win;
        begin
            if (winner !== exp_win) begin
                $display("[FAIL] %0s: got winner=%0d, expected=%0d", name, winner, exp_win);
                err_cnt = err_cnt + 1;
            end else begin
                $display("[PASS] %0s: winner=%0d", name, winner);
            end
        end
    endtask

    initial begin
        repeat (2) @(negedge clk);
        rst_n = 1'b1;

        // 1. P1: 最小順 (A-2-3-4-5), P2: 6-高順 (6-5-4-3-2) -> P2 勝
        eval_player(0, {card(0,2),card(1,3),card(2,4),card(3,5),card(0,9),card(1,11),card(2,14)}, 3'd0, 4'd14, 20'he_b954);
        eval_player(1, {card(0,2),card(1,3),card(2,4),card(3,5),card(0,6),card(1,11),card(2,13)}, 3'd0, 4'd13, 20'hd_b654);
        check_match("Wheel_vs_6HighStraight", `WIN_P2);

        // 2. P1: 同花 (黑桃), P2: 順子 (A-K-Q-J-10) -> P1 勝
        eval_player(0, {card(0,2),card(0,5),card(0,7),card(0,9),card(0,12),card(1,3),card(2,4)}, 3'd0, 4'd12, 20'hc_9754);
        eval_player(1, {card(0,10),card(1,11),card(2,12),card(3,13),card(0,14),card(1,2),card(2,3)}, 3'd0, 4'd14, 20'he_dcba);
        check_match("Flush_vs_Straight", `WIN_P1);

        // 3. 偽同花順防護: P1 有紅心同花+雜色順子, P2 有鐵支 -> P2 勝
        eval_player(0, {card(1,2),card(1,3),card(1,4),card(1,5),card(0,6),card(1,9),card(1,13)}, 3'd0, 4'd13, 20'hd_9654);
        eval_player(1, {card(0,2),card(1,2),card(2,2),card(3,2),card(0,9),card(1,11),card(2,14)}, 3'd5, 4'd2,  20'he_0000);
        check_match("FakeSF_vs_FourKind", `WIN_P2);

        // 4. P1: 皇家同花順, P2: 鐵支 -> P1 勝
        eval_player(0, {card(0,2),card(0,3),card(0,10),card(0,11),card(0,12),card(0,13),card(0,14)}, 3'd0, 4'd14, 20'he_dcba);
        eval_player(1, {card(0,14),card(1,14),card(2,14),card(3,14),card(0,9),card(1,11),card(2,13)}, 3'd5, 4'd14, 20'hd_0000);
        check_match("RoyalFlush_vs_Quads", `WIN_P1);

        // 5. 平手分池 (相同高牌順子)
        eval_player(0, {card(0,10),card(1,11),card(2,12),card(3,13),card(0,14),card(1,2),card(2,3)}, 3'd0, 4'd14, 20'he_dcba);
        eval_player(1, {card(1,10),card(2,11),card(3,12),card(0,13),card(1,14),card(2,4),card(3,5)}, 3'd0, 4'd14, 20'he_dcba);
        check_match("Tie_Straight", `WIN_TIE);

        if (err_cnt == 0) $display("ALL TESTS PASSED! (0 errors)");
        else              $display("FAILED: %0d errors", err_cnt);
        $finish;
    end
endmodule