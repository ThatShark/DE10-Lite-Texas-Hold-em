`timescale 1ns/1ps
`include "poker_defs.vh"

module Deck_Shuffle_Deal_tb;
    reg         clk;
    reg         rst_n;
    reg         deal_start;
    wire [53:0] cards_9_out;
    wire        deal_done;

    integer errors;
    integer hand;
    integer idx;
    integer cycles;
    integer idle_gap;
    integer same_hand_cnt;

    reg [51:0] check_mask;
    reg [51:0] overall_seen_mask;
    reg [53:0] prev_hand;
    reg [53:0] saved_hand;
    reg [5:0]  card_i;
    reg [1:0]  suit_i;
    reg [3:0]  rank_i;
    reg [5:0]  cid;
    integer    popcount;
    integer    b;

    Deck_Shuffle_Deal dut (
        .clk         (clk),
        .rst_n       (rst_n),
        .deal_start  (deal_start),
        .cards_9_out (cards_9_out),
        .deal_done   (deal_done)
    );

    initial clk = 1'b0;
    always #10 clk = ~clk; // 50 MHz

    task step;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    task deal_and_verify;
        input integer hand_num;
        input         retrigger_mid_deal;
        begin
            deal_start = 1'b1;
            step();
            deal_start = 1'b0;

            cycles = 0;
            while (!deal_done && cycles < 500) begin
                if (retrigger_mid_deal && cycles == 2) begin
                    // Mid-deal deal_start must be ignored
                    deal_start = 1'b1;
                    step();
                    deal_start = 1'b0;
                end else begin
                    step();
                end
                cycles = cycles + 1;
            end

            if (!deal_done) begin
                $display("FAIL [hand %0d]: timeout waiting for deal_done", hand_num);
                errors = errors + 1;
            end else begin
                saved_hand = cards_9_out;

                // Validate all 9 cards: valid rank (2..14) and no duplicates
                check_mask = 52'd0;
                for (idx = 0; idx < 9; idx = idx + 1) begin
                    card_i = saved_hand[idx * 6 +: 6];
                    suit_i = card_i[5:4];
                    rank_i = card_i[3:0];

                    if (rank_i < 4'd2 || rank_i > 4'd14) begin
                        $display("FAIL [hand %0d, slot %0d]: invalid rank %0d (card=0x%02h)",
                                 hand_num, idx, rank_i, card_i);
                        errors = errors + 1;
                    end else begin
                        cid = suit_i * 6'd13 + {2'b00, rank_i} - 6'd2;
                        if (check_mask[cid]) begin
                            $display("FAIL [hand %0d, slot %0d]: duplicate card suit=%0d rank=%0d",
                                     hand_num, idx, suit_i, rank_i);
                            errors = errors + 1;
                        end
                        check_mask[cid]        = 1'b1;
                        overall_seen_mask[cid] = 1'b1;
                    end
                end

                // Count set bits in check_mask (must be exactly 9)
                popcount = 0;
                for (b = 0; b < 52; b = b + 1)
                    popcount = popcount + check_mask[b];

                if (popcount !== 9) begin
                    $display("FAIL [hand %0d]: unique card count=%0d, expected 9", hand_num, popcount);
                    errors = errors + 1;
                end

                // Verify deal_done is strictly a 1-cycle pulse and cards_9_out stays stable
                step();
                if (deal_done !== 1'b0) begin
                    $display("FAIL [hand %0d]: deal_done stayed high > 1 cycle", hand_num);
                    errors = errors + 1;
                end
                if (cards_9_out !== saved_hand) begin
                    $display("FAIL [hand %0d]: cards_9_out changed while idle", hand_num);
                    errors = errors + 1;
                end
            end
        end
    endtask

    initial begin
        errors            = 0;
        same_hand_cnt     = 0;
        overall_seen_mask = 52'd0;
        prev_hand         = 54'd0;
        rst_n             = 1'b0;
        deal_start        = 1'b0;

        // ------------------------------------------------------------
        // Test 1: Reset check
        // ------------------------------------------------------------
        #15;
        if (cards_9_out !== 54'd0 || deal_done !== 1'b0) begin
            $display("FAIL [reset]: cards_9_out=0x%014h deal_done=%b", cards_9_out, deal_done);
            errors = errors + 1;
        end

        @(negedge clk);
        rst_n = 1'b1;
        step();

        // ------------------------------------------------------------
        // Test 2: 100 consecutive hands (validity, uniqueness, diversity)
        // ------------------------------------------------------------
        for (hand = 1; hand <= 100; hand = hand + 1) begin
            // Vary idle gap so free-running LFSR advances between hands
            for (idle_gap = 0; idle_gap < (hand % 7); idle_gap = idle_gap + 1)
                step();

            deal_and_verify(hand, 1'b0);

            if (hand > 1 && saved_hand === prev_hand)
                same_hand_cnt = same_hand_cnt + 1;
            prev_hand = saved_hand;
        end

        if (same_hand_cnt > 0) begin
            $display("FAIL [diversity]: %0d consecutive identical hands in 100 deals", same_hand_cnt);
            errors = errors + 1;
        end

        // Check that all 52 cards of the deck appeared at least once across 100 hands (900 draws)
        popcount = 0;
        for (b = 0; b < 52; b = b + 1)
            popcount = popcount + overall_seen_mask[b];
        if (popcount !== 52) begin
            $display("FAIL [coverage]: only %0d/52 distinct cards observed across 100 hands", popcount);
            errors = errors + 1;
        end

        // ------------------------------------------------------------
        // Test 3: Mid-deal deal_start pulse is safely ignored
        // ------------------------------------------------------------
        deal_and_verify(101, 1'b1);

        if (errors == 0)
            $display("PASS: Deck_Shuffle_Deal_tb (101 hands verified, 52/52 cards covered, 0 duplicates)");
        else
            $display("FAIL: Deck_Shuffle_Deal_tb (%0d errors)", errors);

        $finish;
    end
endmodule
