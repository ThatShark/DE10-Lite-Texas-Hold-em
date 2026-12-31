// M6: 莊家輪替、盲注通知、行動倒數與手牌顯示。
`timescale 1ns/1ps
`include "poker_defs.vh"

module Blind_Timer_Ctrl #(
    parameter integer CLK_HZ = 50_000_000
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       new_hand_pulse,
    input  wire       turn_start,
    input  wire [3:0] current_state,
    input  wire       current_player,
    input  wire       peek_sw,
    output reg        dealer_flag,
    output reg        blind_deduct,
    output reg  [4:0] timer_sec,
    output wire       timeout_fold,
    output wire       p1_show,
    output wire       p2_show
);
    localparam integer DIV_BITS = (CLK_HZ > 1) ? $clog2(CLK_HZ) : 1;
    localparam [DIV_BITS-1:0] LAST_TICK = CLK_HZ - 1;
    reg [DIV_BITS-1:0] subsecond;
    reg expired;

    wire betting = (current_state == `S_PREFLOP) ||
                   (current_state == `S_FLOP)    ||
                   (current_state == `S_TURN)    ||
                   (current_state == `S_RIVER);

    // 先切換莊家，M5 在下一個上升緣看到新莊家與扣款脈衝。
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dealer_flag  <= 1'b1;  // 第一局收到 new_hand_pulse 後由 P1 當莊
            blind_deduct <= 1'b0;
        end else begin
            blind_deduct <= new_hand_pulse;
            if (new_hand_pulse)
                dealer_flag <= ~dealer_flag;
        end
    end

    // 使用原時脈計數。離開下注階段就取消倒數，等 M1 確認下一位玩家。
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            subsecond <= 0;
            timer_sec <= 5'd0;
            expired   <= 1'b0;
        end else begin
            expired <= 1'b0;
            if (new_hand_pulse || !betting) begin
                subsecond <= 0;
                timer_sec <= 5'd0;
            end else if (turn_start) begin
                subsecond <= 0;
                timer_sec <= 5'd30;
            end else if (timer_sec != 0) begin
                if (subsecond == LAST_TICK) begin
                    subsecond <= 0;
                    timer_sec <= timer_sec - 1'b1;
                    expired   <= (timer_sec == 5'd1);
                end else begin
                    subsecond <= subsecond + 1'b1;
                end
            end
        end
    end

    // 若 M1 同拍已離開下注階段，丟棄舊回合的超時事件。
    assign timeout_fold = betting && expired;

    // 透視僅限下注階段。換人一律蓋牌，攤牌一律翻開。
    wire showdown = (current_state == `S_SHOWDOWN);
    assign p1_show = rst_n && (showdown || (betting && (peek_sw || !current_player)));
    assign p2_show = rst_n && (showdown || (betting && (peek_sw ||  current_player)));
endmodule
