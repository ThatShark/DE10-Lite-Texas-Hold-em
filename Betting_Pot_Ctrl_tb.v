`timescale 1ns/1ps
`include "poker_defs.vh"

module Betting_Pot_Ctrl_tb;
    reg clk = 1'b0;
    reg rst_n = 1'b0;
    reg new_hand_pulse = 1'b0;
    reg current_player = 1'b0;
    reg action_valid = 1'b0;
    reg [1:0] action_type = `ACT_NONE;
    reg [9:0] bet_amt = 10'd0;
    reg blind_deduct = 1'b0;
    reg dealer_flag = 1'b0;
    reg [1:0] winner = `WIN_NONE;
    reg pot_settle_en = 1'b0;
    wire [9:0] p1_chips, p2_chips, pot_val;
    wire bet_equal, all_in, game_over;
    integer total_chips;

    Betting_Pot_Ctrl dut (
        .clk(clk), .rst_n(rst_n), .new_hand_pulse(new_hand_pulse),
        .current_player(current_player), .action_valid(action_valid),
        .action_type(action_type), .bet_amt(bet_amt), .blind_deduct(blind_deduct),
        .dealer_flag(dealer_flag), .winner(winner), .pot_settle_en(pot_settle_en),
        .p1_chips(p1_chips), .p2_chips(p2_chips), .pot_val(pot_val),
        .bet_equal(bet_equal), .all_in(all_in), .game_over(game_over)
    );

    always #10 clk = ~clk;

    // Check conservation after every clock, including cycles between commands.
    always @(posedge clk) begin
        #1;
        total_chips = {22'd0, p1_chips} + {22'd0, p2_chips} + {22'd0, pot_val};
        if (rst_n && (total_chips !== 998))
            $fatal(1, "Chip conservation failed at %0t: total=%0d", $time, total_chips);
    end

    task check_state;
        input [9:0] expected_p1, expected_p2, expected_pot;
        input expected_equal, expected_all_in, expected_game_over;
        begin
            if ({p1_chips, p2_chips, pot_val, bet_equal, all_in, game_over}
                !== {expected_p1, expected_p2, expected_pot,
                     expected_equal, expected_all_in, expected_game_over}) begin
                $fatal(1, "At %0t chips=%0d/%0d pot=%0d equal=%b all_in=%b game_over=%b",
                       $time, p1_chips, p2_chips, pot_val, bet_equal, all_in, game_over);
            end
        end
    endtask

    task start_hand;
        input dealer;
        input simultaneous_blinds;
        begin
            @(negedge clk);
            dealer_flag = dealer;
            new_hand_pulse = 1'b1;
            blind_deduct = simultaneous_blinds;
            @(negedge clk);
            new_hand_pulse = 1'b0;
            if (!simultaneous_blinds) begin
                blind_deduct = 1'b1;
                @(negedge clk);
            end
            blind_deduct = 1'b0;
        end
    endtask

    task act;
        input player;
        input [1:0] kind;
        input [9:0] amount;
        begin
            @(negedge clk);
            current_player = player;
            action_type = kind;
            bet_amt = amount;
            action_valid = 1'b1;
            @(negedge clk);
            action_valid = 1'b0;
            action_type = `ACT_NONE;
        end
    endtask

    task settle;
        input [1:0] result;
        begin
            @(negedge clk);
            winner = result;
            pot_settle_en = 1'b1;
            @(negedge clk);
            pot_settle_en = 1'b0;
        end
    endtask

    initial begin
        @(negedge clk);
        check_state(499, 499, 0, 1, 0, 0);
        rst_n = 1'b1;

        start_hand(0, 0);
        check_state(494, 489, 15, 0, 0, 0);
        act(0, `ACT_RAISE, 20);
        check_state(469, 489, 40, 0, 0, 0);
        act(1, `ACT_CALL, 0);
        check_state(469, 469, 60, 1, 0, 0);
        act(1, `ACT_CALL, 0); // Check on the next betting street.
        check_state(469, 469, 60, 1, 0, 0);
        act(0, `ACT_RAISE, 30);
        act(1, `ACT_CALL, 0);
        check_state(439, 439, 120, 1, 0, 0);
        settle(`WIN_NONE);
        check_state(439, 439, 120, 1, 0, 0);
        settle(`WIN_TIE);
        check_state(499, 499, 0, 1, 0, 0);
        settle(`WIN_TIE);
        check_state(499, 499, 0, 1, 0, 0);

        // M1 emits this ACT_FOLD for a P1 key press. Ignore a stale M3 winner.
        start_hand(0, 1);
        act(0, `ACT_FOLD, 0);
        check_state(494, 489, 15, 0, 0, 0);
        settle(`WIN_P1);
        check_state(494, 504, 0, 1, 0, 0);

        // A short call leaves 10 unmatched chips to return to P2.
        start_hand(1, 0);
        check_state(484, 499, 15, 0, 0, 0);
        act(1, `ACT_RAISE, 1023); // Call + raise exceeds the 10-bit amount range.
        check_state(484, 0, 514, 0, 1, 0);
        act(0, `ACT_CALL, 0);
        check_state(0, 0, 998, 0, 1, 0);
        settle(`WIN_P1);
        check_state(988, 10, 0, 1, 0, 0);

        // M1 sends the same ACT_FOLD for a P2 timeout; M3 has no result.
        start_hand(0, 0);
        check_state(983, 0, 15, 0, 1, 0);
        act(1, `ACT_FOLD, 0);
        settle(`WIN_NONE);
        check_state(993, 5, 0, 1, 0, 0);

        // P2 now owes the big blind but can post only five chips.
        start_hand(0, 0);
        check_state(988, 0, 10, 1, 1, 0);
        settle(`WIN_P1);
        check_state(998, 0, 0, 1, 0, 1);
        start_hand(1, 1);
        check_state(998, 0, 0, 1, 0, 1);

        rst_n = 1'b0;
        @(negedge clk);
        check_state(499, 499, 0, 1, 0, 0);
        $display("PASS: Betting_Pot_Ctrl");
        $finish;
    end
endmodule
