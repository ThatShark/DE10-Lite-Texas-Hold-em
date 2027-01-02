`timescale 1ns/1ps
`include "poker_defs.vh"

module Blind_Timer_Ctrl_tb;
    // 只縮短每個模擬秒的拍數，倒數仍是完整的 30 秒。
    parameter integer TEST_HZ = 7;
    reg clk, rst_n, new_hand_pulse, turn_start, current_player, peek_sw;
    reg [3:0] current_state;
    wire dealer_flag, blind_deduct, timeout_fold, p1_show, p2_show;
    wire [4:0] timer_sec;
    integer hand, state_id, cycle, errors;

    Blind_Timer_Ctrl #(.CLK_HZ(TEST_HZ)) dut (
        .clk(clk), .rst_n(rst_n), .new_hand_pulse(new_hand_pulse),
        .turn_start(turn_start), .current_state(current_state),
        .current_player(current_player), .peek_sw(peek_sw),
        .dealer_flag(dealer_flag), .blind_deduct(blind_deduct),
        .timer_sec(timer_sec), .timeout_fold(timeout_fold),
        .p1_show(p1_show), .p2_show(p2_show)
    );

    always #10 clk = ~clk;

    task tick;
        begin
            @(posedge clk);
            #1; // 等待非阻塞賦值生效
        end
    endtask

    task check;
        input ok;
        input [8*64-1:0] what;
        begin
            if (ok !== 1'b1) begin
                errors = errors + 1;
                $display("FAIL at %0t: %0s (state=%d player=%b peek=%b sec=%d)",
                         $time, what, current_state, current_player, peek_sw, timer_sec);
            end
        end
    endtask

    task start_turn;
        begin
            turn_start = 1;
            tick;
            turn_start = 0;
            check(timer_sec == 30 && !timeout_fold, "load 30");
        end
    endtask

    // 每個狀態都檢查兩個玩家及兩種透視開關位置。
    task check_visibility;
        input [1:0] for_p1, for_p2, for_peek;
        begin
            current_player = 0; peek_sw = 0; #1;
            check({p1_show, p2_show} == for_p1, "P1 view");
            current_player = 1; #1;
            check({p1_show, p2_show} == for_p2, "P2 view");
            peek_sw = 1; #1;
            check({p1_show, p2_show} == for_peek, "P2 peek");
            current_player = 0; #1;
            check({p1_show, p2_show} == for_peek, "P1 peek");
            peek_sw = 0;
        end
    endtask

    initial begin
        errors = 0;
        clk = 0; rst_n = 0;
        new_hand_pulse = 0; turn_start = 0;
        current_player = 0; peek_sw = 0; current_state = `S_IDLE;
        repeat (2) tick;
        check(!blind_deduct && !timeout_fold && timer_sec == 0, "reset");
        rst_n = 1;

        current_state = `S_DEAL;
        for (hand = 0; hand < 4; hand = hand + 1) begin
            new_hand_pulse = 1;
            tick;
            check(blind_deduct && dealer_flag == hand[0], "dealer and blind pulse");
            new_hand_pulse = 0;
            repeat (3) begin
                tick;
                check(!blind_deduct && dealer_flag == hand[0], "single blind per hand");
            end
        end

        for (state_id = 0; state_id < 16; state_id = state_id + 1) begin
            current_state = state_id[3:0];
            case (current_state)
                `S_PREFLOP, `S_FLOP, `S_TURN, `S_RIVER:
                    check_visibility(2'b10, 2'b01, 2'b11);
                `S_SHOWDOWN:
                    check_visibility(2'b11, 2'b11, 2'b11);
                default:
                    check_visibility(2'b00, 2'b00, 2'b00);
            endcase
        end

        current_state = `S_PREFLOP;
        repeat (2*TEST_HZ) tick;
        check(timer_sec == 0 && !timeout_fold, "wait for turn_start");
        start_turn;
        repeat (2*TEST_HZ-1) tick;
        start_turn; // 在下一秒到達前重啟，測試秒內計數器有沒有清零。
        for (cycle = 1; cycle <= 30*TEST_HZ; cycle = cycle + 1) begin
            tick;
            check(timer_sec == 30 - cycle/TEST_HZ, "second boundary");
            check(timeout_fold == (cycle == 30*TEST_HZ), "exact timeout cycle");
        end
        repeat (2*TEST_HZ) begin
            tick;
            check(timer_sec == 0 && !timeout_fold, "one timeout, no underflow");
        end

        current_state = `S_FLOP;
        start_turn;
        repeat (30*TEST_HZ-1) tick;
        current_state = `S_TURN_SWITCH;
        peek_sw = 1;
        repeat (31*TEST_HZ) begin
            tick;
            check(!p1_show && !p2_show && !timeout_fold && timer_sec == 0,
                  "handoff cancels countdown and hides both hands");
        end

        current_state = `S_TURN;
        start_turn;
        repeat (TEST_HZ) tick;
        check(timer_sec == 29, "turn after handoff");
        current_state = `S_SHOWDOWN;
        tick;
        check(timer_sec == 0 && !timeout_fold && p1_show && p2_show, "showdown");

        current_state = `S_RIVER;
        start_turn;
        @(negedge clk);
        rst_n = 0; #1;
        check(!p1_show && !p2_show && !timeout_fold && !blind_deduct && timer_sec == 0,
              "asynchronous reset during betting");
        current_state = `S_DEAL; rst_n = 1; new_hand_pulse = 1;
        tick;
        check(blind_deduct && !dealer_flag, "P1 starts again after reset");

        if (errors == 0)
            $display("PASS Blind_Timer_Ctrl_tb (TEST_HZ=%0d)", TEST_HZ);
        else begin
            $display("FAIL Blind_Timer_Ctrl_tb: %0d errors", errors);
            $stop;
        end
        $finish;
    end
endmodule
