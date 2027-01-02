`timescale 1ns/1ps
`include "poker_defs.vh"

module Main_Game_FSM_tb;
    reg        clk;
    reg        rst_n;
    reg        key_fold_pulse;
    reg        key_confirm_pulse;
    reg  [9:0] bet_amt;
    reg        deal_done;
    reg        cmp_done;
    reg        bet_equal;
    reg        all_in;
    reg        game_over;
    reg        timeout_fold;
    reg        dealer_flag;

    wire [3:0] current_state;
    wire       current_player;
    wire       new_hand_pulse;
    wire       deal_start;
    wire       cmp_start;
    wire       eval_player_sel;
    wire       pot_settle_en;
    wire       turn_start;
    wire       action_valid;
    wire [1:0] action_type;

    integer errors;

    Main_Game_FSM dut (
        .clk               (clk),
        .rst_n             (rst_n),
        .key_fold_pulse    (key_fold_pulse),
        .key_confirm_pulse (key_confirm_pulse),
        .bet_amt           (bet_amt),
        .deal_done         (deal_done),
        .cmp_done          (cmp_done),
        .bet_equal         (bet_equal),
        .all_in            (all_in),
        .game_over         (game_over),
        .timeout_fold      (timeout_fold),
        .dealer_flag       (dealer_flag),
        .current_state     (current_state),
        .current_player    (current_player),
        .new_hand_pulse    (new_hand_pulse),
        .deal_start        (deal_start),
        .cmp_start         (cmp_start),
        .eval_player_sel   (eval_player_sel),
        .pot_settle_en     (pot_settle_en),
        .turn_start        (turn_start),
        .action_valid      (action_valid),
        .action_type       (action_type)
    );

    initial clk = 1'b0;
    always #10 clk = ~clk; // 50 MHz

    task clear_inputs;
        begin
            key_fold_pulse    = 1'b0;
            key_confirm_pulse = 1'b0;
            bet_amt           = 10'd0;
            deal_done         = 1'b0;
            cmp_done          = 1'b0;
            bet_equal         = 1'b0;
            all_in            = 1'b0;
            game_over         = 1'b0;
            timeout_fold      = 1'b0;
        end
    endtask

    task step;
        begin
            @(posedge clk);
            #1;
        end
    endtask

    task expect_state;
        input [3:0] exp_state;
        input [255:0] label;
        begin
            if (current_state !== exp_state) begin
                $display("FAIL [%0s]: current_state=%0d, expected=%0d", label, current_state, exp_state);
                errors = errors + 1;
            end
        end
    endtask

    task expect_bit;
        input actual;
        input expected;
        input [255:0] label;
        begin
            if (actual !== expected) begin
                $display("FAIL [%0s]: got=%b, expected=%b", label, actual, expected);
                errors = errors + 1;
            end
        end
    endtask

    task expect_action;
        input       exp_valid;
        input [1:0] exp_type;
        input [255:0] label;
        begin
            if (action_valid !== exp_valid || action_type !== exp_type) begin
                $display("FAIL [%0s]: action_valid=%b action_type=%0d, expected valid=%b type=%0d",
                         label, action_valid, action_type, exp_valid, exp_type);
                errors = errors + 1;
            end
        end
    endtask

    task enter_turn_from_switch;
        input [3:0] exp_stage;
        input       exp_player;
        input [255:0] label;
        begin
            expect_state(`S_TURN_SWITCH, label);
            expect_bit(current_player, exp_player, label);
            key_fold_pulse = 1'b1;
            step();
            key_fold_pulse = 1'b0;
            expect_state(exp_stage, label);
            expect_bit(turn_start, 1'b1, label);
            // Verify turn_start is strictly 1-cycle pulse
            step();
            expect_bit(turn_start, 1'b0, label);
        end
    endtask

    task do_call_check;
        input eq_flag;
        input [255:0] label;
        begin
            bet_amt           = 10'd0;
            key_confirm_pulse = 1'b1;
            step();
            key_confirm_pulse = 1'b0;
            expect_action(1'b1, `ACT_CALL, label);

            // Second cycle: M5 feedback sampled (bet_wait_ack == 1)
            bet_equal = eq_flag;
            step();
            bet_equal = 1'b0;
            expect_bit(action_valid, 1'b0, label);
        end
    endtask

    task do_raise;
        input [9:0] amt;
        input [255:0] label;
        begin
            bet_amt           = amt;
            key_confirm_pulse = 1'b1;
            step();
            key_confirm_pulse = 1'b0;
            expect_action(1'b1, `ACT_RAISE, label);

            bet_equal = 1'b0;
            step();
            expect_bit(action_valid, 1'b0, label);
        end
    endtask

    task run_showdown_to_settle;
        input [255:0] label;
        begin
            expect_state(`S_SHOWDOWN, label);
            // eval_cnt 0 -> 1: eval_player_sel=0, cmp_start=1
            step();
            expect_bit(eval_player_sel, 1'b0, label);
            expect_bit(cmp_start, 1'b1, label);
            // eval_cnt 1 -> 2
            step();
            expect_bit(cmp_start, 1'b0, label);
            // eval_cnt 2 -> 3
            step();
            // eval_cnt 3 -> 4: eval_player_sel=1
            step();
            expect_bit(eval_player_sel, 1'b1, label);
            expect_bit(cmp_start, 1'b0, label);
            // eval_cnt 4 -> 5: cmp_start=1
            step();
            expect_bit(cmp_start, 1'b1, label);
            // eval_cnt 5: wait cmp_done
            cmp_done = 1'b1;
            step();
            cmp_done = 1'b0;
            expect_state(`S_SETTLE, label);
        end
    endtask

    task complete_settle;
        input go_flag;
        input [255:0] label;
        begin
            expect_state(`S_SETTLE, label);
            // settle_step 0 -> 1: pot_settle_en=1
            step();
            expect_bit(pot_settle_en, 1'b1, label);
            // settle_step 1 -> 2: pot_settle_en=0
            game_over = go_flag;
            step();
            expect_bit(pot_settle_en, 1'b0, label);
        end
    endtask

    initial begin
        errors      = 0;
        rst_n       = 1'b0;
        dealer_flag = 1'b0;
        clear_inputs();

        // ------------------------------------------------------------
        // Test 1: Async reset state & outputs
        // ------------------------------------------------------------
        #15;
        expect_state(`S_IDLE, "T1_reset_state");
        expect_bit(new_hand_pulse, 1'b0, "T1_reset_new_hand");
        expect_bit(deal_start,     1'b0, "T1_reset_deal_start");
        expect_bit(cmp_start,      1'b0, "T1_reset_cmp_start");
        expect_bit(pot_settle_en,  1'b0, "T1_reset_pot_settle");
        expect_bit(turn_start,     1'b0, "T1_reset_turn_start");
        expect_bit(action_valid,   1'b0, "T1_reset_act_valid");

        @(negedge clk);
        rst_n = 1'b1;
        step();
        expect_state(`S_IDLE, "T1_idle_hold");

        // ------------------------------------------------------------
        // Test 2: Full 4-street hand (Raise/Call -> Flop -> Turn -> River -> Showdown -> Settle)
        // ------------------------------------------------------------
        dealer_flag       = 1'b0; // P1 is dealer (SB)
        key_confirm_pulse = 1'b1;
        step();
        key_confirm_pulse = 1'b0;
        expect_state(`S_DEAL, "T2_enter_deal");
        expect_bit(new_hand_pulse, 1'b1, "T2_new_hand_pulse");
        expect_bit(deal_start,     1'b1, "T2_deal_start");

        // Pulses drop next cycle
        step();
        expect_bit(new_hand_pulse, 1'b0, "T2_new_hand_1clk");
        expect_bit(deal_start,     1'b0, "T2_deal_start_1clk");

        // Deal complete -> TURN_SWITCH, P1 acts first pre-flop
        deal_done = 1'b1;
        step();
        deal_done = 1'b0;
        enter_turn_from_switch(`S_PREFLOP, 1'b0, "T2_preflop_p1");

        // P1 raises 20 -> switches to P2
        do_raise(10'd20, "T2_preflop_p1_raise");
        enter_turn_from_switch(`S_PREFLOP, 1'b1, "T2_preflop_p2");

        // P2 calls (bet_equal=1) -> advances to Flop, non-dealer (P2) acts first
        do_call_check(1'b1, "T2_preflop_p2_call");
        enter_turn_from_switch(`S_FLOP, 1'b1, "T2_flop_p2");

        // Flop: P2 checks, P1 checks -> Turn (P2 first)
        do_call_check(1'b1, "T2_flop_p2_check");
        enter_turn_from_switch(`S_FLOP, 1'b0, "T2_flop_p1");
        do_call_check(1'b1, "T2_flop_p1_check");
        enter_turn_from_switch(`S_TURN, 1'b1, "T2_turn_p2");

        // Turn: P2 checks, P1 checks -> River (P2 first)
        do_call_check(1'b1, "T2_turn_p2_check");
        enter_turn_from_switch(`S_TURN, 1'b0, "T2_turn_p1");
        do_call_check(1'b1, "T2_turn_p1_check");
        enter_turn_from_switch(`S_RIVER, 1'b1, "T2_river_p2");

        // River: P2 checks, P1 checks -> Showdown
        do_call_check(1'b1, "T2_river_p2_check");
        enter_turn_from_switch(`S_RIVER, 1'b0, "T2_river_p1");
        do_call_check(1'b1, "T2_river_p1_check");

        // Showdown -> Settle
        run_showdown_to_settle("T2_showdown");
        complete_settle(1'b0, "T2_settle");

        // Start next hand from S_SETTLE (now dealer_flag=1, P2 is dealer)
        dealer_flag       = 1'b1;
        key_confirm_pulse = 1'b1;
        step();
        key_confirm_pulse = 1'b0;
        expect_state(`S_DEAL, "T2_next_hand_deal");
        expect_bit(new_hand_pulse, 1'b1, "T2_next_new_hand");
        expect_bit(deal_start,     1'b1, "T2_next_deal_start");

        // ------------------------------------------------------------
        // Test 3: Manual Fold in Pre-flop
        // ------------------------------------------------------------
        deal_done = 1'b1;
        step();
        deal_done = 1'b0;
        enter_turn_from_switch(`S_PREFLOP, 1'b1, "T3_preflop_p2");

        key_fold_pulse = 1'b1;
        step();
        key_fold_pulse = 1'b0;
        expect_action(1'b1, `ACT_FOLD, "T3_manual_fold");
        expect_state(`S_SETTLE, "T3_fold_to_settle");
        complete_settle(1'b0, "T3_settle");

        // Start next hand
        dealer_flag       = 1'b0;
        key_confirm_pulse = 1'b1;
        step();
        key_confirm_pulse = 1'b0;
        expect_state(`S_DEAL, "T3_to_T4_deal");

        // ------------------------------------------------------------
        // Test 4: Timeout Fold in Pre-flop
        // ------------------------------------------------------------
        deal_done = 1'b1;
        step();
        deal_done = 1'b0;
        enter_turn_from_switch(`S_PREFLOP, 1'b0, "T4_preflop_p1");

        timeout_fold = 1'b1;
        step();
        timeout_fold = 1'b0;
        expect_action(1'b1, `ACT_FOLD, "T4_timeout_fold");
        expect_state(`S_SETTLE, "T4_timeout_to_settle");
        complete_settle(1'b0, "T4_settle");

        // Start next hand
        key_confirm_pulse = 1'b1;
        step();
        key_confirm_pulse = 1'b0;
        expect_state(`S_DEAL, "T4_to_T5_deal");

        // ------------------------------------------------------------
        // Test 5: All-in during betting -> straight to Showdown
        // ------------------------------------------------------------
        deal_done = 1'b1;
        step();
        deal_done = 1'b0;
        enter_turn_from_switch(`S_PREFLOP, 1'b0, "T5_preflop_p1");

        bet_amt           = 10'd400;
        key_confirm_pulse = 1'b1;
        step();
        key_confirm_pulse = 1'b0;
        expect_action(1'b1, `ACT_RAISE, "T5_allin_raise");

        all_in = 1'b1;
        step();
        all_in = 1'b0;
        run_showdown_to_settle("T5_allin_showdown");
        complete_settle(1'b0, "T5_settle");

        // Start next hand
        key_confirm_pulse = 1'b1;
        step();
        key_confirm_pulse = 1'b0;
        expect_state(`S_DEAL, "T5_to_T6_deal");

        // ------------------------------------------------------------
        // Test 6: Blind All-in on Deal -> skip betting, straight to Showdown
        // ------------------------------------------------------------
        deal_done = 1'b1;
        all_in    = 1'b1;
        bet_equal = 1'b1;
        step();
        deal_done = 1'b0;
        all_in    = 1'b0;
        bet_equal = 1'b0;
        run_showdown_to_settle("T6_blind_allin_showdown");

        // ------------------------------------------------------------
        // Test 7: Bankruptcy lockout (S_GAMEOVER) & recovery via rst_n
        // ------------------------------------------------------------
        complete_settle(1'b1, "T7_settle_bankrupt");
        step();
        expect_state(`S_GAMEOVER, "T7_enter_gameover");

        // Confirm & fold keys must not unlock S_GAMEOVER
        key_confirm_pulse = 1'b1;
        key_fold_pulse    = 1'b1;
        step();
        key_confirm_pulse = 1'b0;
        key_fold_pulse    = 1'b0;
        expect_state(`S_GAMEOVER, "T7_gameover_locked");

        // Hardware reset restores S_IDLE
        rst_n = 1'b0;
        #5;
        expect_state(`S_IDLE, "T7_reset_recovery");

        if (errors == 0)
            $display("PASS: Main_Game_FSM_tb (all 7 scenarios passed)");
        else
            $display("FAIL: Main_Game_FSM_tb (%0d errors)", errors);

        $finish;
    end
endmodule
