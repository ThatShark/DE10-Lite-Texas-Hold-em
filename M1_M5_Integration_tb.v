`timescale 1ns/1ps
`include "poker_defs.vh"

module M1_M5_Integration_tb;
    reg clk = 0;
    reg rst_n = 0;
    reg key_fold_pulse = 0, key_confirm_pulse = 0;
    reg [9:0] bet_amt = 0;
    reg deal_done = 0, cmp_done = 0, timeout_fold = 0;
    reg blind_deduct = 0, dealer_flag = 0;
    reg [1:0] winner = `WIN_NONE;
    wire [3:0] current_state;
    wire current_player, new_hand_pulse, pot_settle_en, action_valid;
    wire [1:0] action_type;
    wire [9:0] p1_chips, p2_chips, pot_val;
    wire bet_equal, all_in, game_over;
    wire deal_start, cmp_start, eval_player_sel, turn_start;
    integer findings = 0;

    Main_Game_FSM m1 (
        .clk(clk), .rst_n(rst_n), .key_fold_pulse(key_fold_pulse),
        .key_confirm_pulse(key_confirm_pulse), .bet_amt(bet_amt),
        .deal_done(deal_done), .cmp_done(cmp_done), .bet_equal(bet_equal),
        .all_in(all_in), .game_over(game_over), .timeout_fold(timeout_fold),
        .dealer_flag(dealer_flag), .current_state(current_state),
        .current_player(current_player), .new_hand_pulse(new_hand_pulse),
        .deal_start(deal_start), .cmp_start(cmp_start),
        .eval_player_sel(eval_player_sel), .pot_settle_en(pot_settle_en),
        .turn_start(turn_start), .action_valid(action_valid), .action_type(action_type)
    );

    Betting_Pot_Ctrl m5 (
        .clk(clk), .rst_n(rst_n), .new_hand_pulse(new_hand_pulse),
        .current_player(current_player), .action_valid(action_valid),
        .action_type(action_type), .bet_amt(bet_amt), .blind_deduct(blind_deduct),
        .dealer_flag(dealer_flag), .winner(winner), .pot_settle_en(pot_settle_en),
        .p1_chips(p1_chips), .p2_chips(p2_chips), .pot_val(pot_val),
        .bet_equal(bet_equal), .all_in(all_in), .game_over(game_over)
    );

    always #10 clk = ~clk;

    always @(posedge clk) begin
        #1;
        if (rst_n && (({22'd0, p1_chips} + {22'd0, p2_chips} + {22'd0, pot_val}) !== 32'd998))
            $fatal(1, "Chip conservation failed at %0t", $time);
    end

    task start_preflop;
        input dealer;
        input reset_game;
        begin
            if (reset_game) begin
                rst_n = 0;
                @(negedge clk);
                rst_n = 1;
            end
            dealer_flag = dealer;
            winner = `WIN_NONE;
            bet_amt = 0;
            key_confirm_pulse = 1;
            @(negedge clk);
            key_confirm_pulse = 0;
            if (current_state !== `S_DEAL || new_hand_pulse !== 1'b1)
                $fatal(1, "Expected new hand and S_DEAL");
            blind_deduct = 1;
            @(negedge clk);
            blind_deduct = 0;
            deal_done = 1;
            @(negedge clk);
            deal_done = 0;
            if (current_state !== `S_TURN_SWITCH || current_player !== dealer)
                $fatal(1, "Expected dealer to act first");
            key_fold_pulse = 1; // Acknowledge the handoff.
            @(negedge clk);
            key_fold_pulse = 0;
            if (current_state !== `S_PREFLOP || turn_start !== 1'b1 || pot_val !== 10'd15)
                $fatal(1, "Expected preflop with both blinds posted");
        end
    endtask

    task check_fold;
        input by_timeout;
        input [9:0] expected_p1, expected_p2;
        reg folding_player;
        begin
            folding_player = current_player;
            key_fold_pulse = !by_timeout;
            timeout_fold = by_timeout;
            @(negedge clk);
            key_fold_pulse = 0;
            timeout_fold = 0;
            if (current_state !== `S_SETTLE || action_valid !== 1'b1 ||
                action_type !== `ACT_FOLD || current_player !== folding_player ||
                pot_settle_en !== 1'b0 || cmp_start !== 1'b0)
                $fatal(1, "Expected ACT_FOLD before settlement");
            @(negedge clk);
            if (action_valid !== 1'b0 || pot_settle_en !== 1'b1 || pot_val !== 10'd15)
                $fatal(1, "Expected a settlement pulse one cycle after ACT_FOLD");
            @(negedge clk);
            if ({pot_settle_en, pot_val, p1_chips, p2_chips}
                !== {1'b0, 10'd0, expected_p1, expected_p2})
                $fatal(1, "Fold payout failed, timeout=%b", by_timeout);
            $display("PASS: fold path timeout=%b, ACT_FOLD -> settle pulse -> payout", by_timeout);
        end
    endtask

    task send_action;
        input [9:0] amount;
        input [1:0] expected_action;
        begin
            bet_amt = amount;
            key_confirm_pulse = 1;
            @(negedge clk);
            key_confirm_pulse = 0;
            if (action_valid !== 1'b1 || action_type !== expected_action)
                $fatal(1, "M1 did not emit the expected action");
        end
    endtask

    task complete_showdown;
        begin
            wait (cmp_start && eval_player_sel);
            @(negedge clk);
            winner = `WIN_P2;
            cmp_done = 1;
            @(negedge clk);
            cmp_done = 0;
            if (current_state !== `S_SETTLE)
                $fatal(1, "Expected settlement after showdown");
            @(negedge clk);
            if (pot_settle_en !== 1'b1)
                $fatal(1, "Expected showdown settlement pulse");
            @(negedge clk);
            if ({pot_val, p1_chips, p2_chips, game_over} !== {10'd0, 10'd0, 10'd998, 1'b1})
                $fatal(1, "Incorrect all-in showdown payout");
            @(negedge clk);
            if (current_state !== `S_GAMEOVER)
                $fatal(1, "M1 failed to enter game over after settlement");
            $display("PASS: all-in call -> showdown -> payout -> game over");
        end
    endtask

    initial begin
        @(negedge clk);
        start_preflop(0, 1);
        winner = `WIN_P1; // Stale M3 result must not override P1 folding.
        check_fold(0, 494, 504);

        start_preflop(1, 1);
        check_fold(1, 504, 494);

        start_preflop(0, 1);
        send_action(1023, `ACT_RAISE);
        if (all_in !== 1'b0 || pot_val !== 10'd15)
            $fatal(1, "M5 updated before consuming action_valid");
        @(negedge clk);
        if ({all_in, bet_equal, p1_chips, p2_chips, pot_val}
            !== {1'b1, 1'b0, 10'd0, 10'd489, 10'd509})
            $fatal(1, "M5 failed to apply the all-in raise");
        if (current_state !== `S_TURN_SWITCH || current_player !== 1'b1)
            $fatal(1, "All-in raiser must give the opponent a chance to respond");
        $display("PASS: unmatched all-in raise -> opponent may act");
        key_fold_pulse = 1;
        @(negedge clk);
        key_fold_pulse = 0;
        send_action(0, `ACT_CALL);
        if (bet_equal !== 1'b0)
            $fatal(1, "Call effect became visible before M5 sampled the action");
        @(negedge clk);
        if (current_state !== `S_SHOWDOWN || bet_equal !== 1'b1 || pot_val !== 10'd998)
            $fatal(1, "Expected matched all-in showdown");
        complete_showdown;

        // A normal call isolates the stale bet_equal path, without all_in masking it.
        start_preflop(0, 1);
        send_action(20, `ACT_RAISE);
        @(negedge clk);
        key_fold_pulse = 1;
        @(negedge clk);
        key_fold_pulse = 0;
        send_action(0, `ACT_CALL);
        @(negedge clk);
        if (current_state !== `S_TURN_SWITCH || bet_equal !== 1'b1)
            $fatal(1, "Unexpected state after matched preflop call");
        key_fold_pulse = 1;
        @(negedge clk);
        key_fold_pulse = 0;
        case (current_state)
            `S_FLOP: $display("PASS: matched call advances to flop");
            `S_PREFLOP: begin
                findings = findings + 1;
                $display("FAIL: matched call returns to preflop because M1 sampled stale bet_equal");
            end
            default: $fatal(1, "Unexpected betting round after handoff");
        endcase

        // After P1 folds, P2 has the larger stack and can force a short call.
        start_preflop(0, 1);
        check_fold(0, 494, 504);
        start_preflop(1, 0);
        send_action(489, `ACT_RAISE);
        @(negedge clk);
        if ({all_in, p1_chips, p2_chips, pot_val} !== {1'b0, 10'd484, 10'd5, 10'd509})
            $fatal(1, "Expected a large raise with neither player all-in yet");
        key_fold_pulse = 1;
        @(negedge clk);
        key_fold_pulse = 0;
        send_action(0, `ACT_CALL);
        @(negedge clk);
        if ({all_in, p1_chips, p2_chips, pot_val} !== {1'b1, 10'd0, 10'd5, 10'd993})
            $fatal(1, "Expected the short call to create an all-in");
        case (current_state)
            `S_SHOWDOWN: $display("PASS: short all-in call advances to showdown");
            `S_TURN_SWITCH: begin
                findings = findings + 1;
                $display("FAIL: short all-in call enters handoff because M1 sampled stale all_in");
            end
            default: $fatal(1, "Unexpected state after short all-in call");
        endcase
        $display("Integration complete: %0d timing failure(s)", findings);
        $finish;
    end

    initial begin
        #10000;
        $fatal(1, "Integration test timed out");
    end
endmodule
