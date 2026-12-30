`timescale 1ns/1ps
`include "poker_defs.vh"
// ============================================================================
// M8 上板測試用 Top (不是正式 Top)。只需要 M8 與 M7，用來確認：
//   1. 按一次鍵只前進一步 (單週期脈衝)   2. 七段與 VGA 的數值相同
//   KEY1：依編號前進到下一個遊戲狀態，下注階段會把 SW 的金額移到 Pot
//   KEY0：切換目前行動的玩家
// ============================================================================
module M8_Demo (
    input  wire       MAX10_CLK1_50,
    input  wire [1:0] KEY,
    input  wire [9:0] SW,
    output wire [6:0] HEX0, HEX1, HEX2, HEX3, HEX4, HEX5,
    output wire [9:0] LEDR,
    output wire [3:0] VGA_R, VGA_G, VGA_B,
    output wire       VGA_HS, VGA_VS
);
    wire clk = MAX10_CLK1_50;

    // 兩顆按鍵都是待測物，因此改用上電重置：載入後 4 拍自動放開
    reg [3:0] por = 4'd0;
    always @(posedge clk) por <= {por[2:0], 1'b1};
    wire rst_n = por[3];

    reg pixel_enable;
    always @(posedge clk or negedge rst_n)
        if (!rst_n) pixel_enable <= 1'b0;
        else        pixel_enable <= ~pixel_enable;

    wire        key_fold_pulse, key_confirm_pulse, peek_sw, ui_en;
    wire [9:0]  bet_amt, h_cnt, v_cnt;
    wire [11:0] ui_rgb;
    reg  [3:0]  state;
    reg         player;
    reg  [1:0]  winner;
    reg  [9:0]  p1_chips, p2_chips, pot_val;
    reg  [4:0]  timer_sec;
    reg  [25:0] sec_cnt;

    wire betting = (state == `S_PREFLOP) || (state == `S_FLOP) ||
                   (state == `S_TURN)    || (state == `S_RIVER);
    wire [9:0] chips = player ? p2_chips : p1_chips;
    wire [9:0] pay   = (bet_amt > chips) ? chips : bet_amt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= `S_IDLE; player <= 1'b0; winner <= `WIN_P1;
            p1_chips <= 10'd499; p2_chips <= 10'd499; pot_val <= 10'd0;
        end else begin
            if (key_fold_pulse) player <= ~player;
            if (key_confirm_pulse) begin
                if (state == `S_GAMEOVER) begin  // 走完一輪：恢復籌碼並換一種勝負
                    state    <= `S_IDLE;
                    winner   <= (winner == `WIN_TIE) ? `WIN_P1 : winner + 2'd1;
                    p1_chips <= 10'd499; p2_chips <= 10'd499; pot_val <= 10'd0;
                end else begin
                    state <= state + 4'd1;
                end
                if (betting) begin
                    pot_val <= pot_val + pay;
                    if (player) p2_chips <= p2_chips - pay;
                    else        p1_chips <= p1_chips - pay;
                end
            end
        end
    end

    // 每秒減 1 的倒數，30 -> 0 後重新開始
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sec_cnt <= 26'd0; timer_sec <= 5'd30;
        end else if (sec_cnt == 26'd49_999_999) begin
            sec_cnt   <= 26'd0;
            timer_sec <= (timer_sec == 5'd0) ? 5'd30 : timer_sec - 5'd1;
        end else begin
            sec_cnt <= sec_cnt + 26'd1;
        end
    end

    UI_Board_IO_Ctrl m8 (
        .clk(clk), .pixel_enable(pixel_enable), .rst_n(rst_n),
        .key_raw(KEY), .sw_raw(SW),
        .p1_chips(p1_chips), .p2_chips(p2_chips), .pot_val(pot_val),
        .timer_sec(timer_sec), .current_state(state),
        .current_player(player), .winner(winner),
        .h_cnt(h_cnt), .v_cnt(v_cnt),
        .key_fold_pulse(key_fold_pulse), .key_confirm_pulse(key_confirm_pulse),
        .bet_amt(bet_amt), .peek_sw(peek_sw),
        .hex0(HEX0), .hex1(HEX1), .hex2(HEX2), .hex3(HEX3), .hex4(HEX4), .hex5(HEX5),
        .ledr(LEDR), .ui_rgb(ui_rgb), .ui_en(ui_en)
    );

    // 固定牌組沿用 M7_Demo：P1 As Kh，P2 Qd Jc，公牌 10h 2s 7d 9c 5h
    VGA_Card_Renderer m7 (
        .clk(clk), .pixel_enable(pixel_enable), .rst_n(rst_n),
        .cards_9_in({6'h15, 6'h39, 6'h27, 6'h02, 6'h1a, 6'h3b, 6'h2c, 6'h1d, 6'h0e}),
        .current_state(state),
        .p1_show(peek_sw || (betting && !player)),
        .p2_show(peek_sw || (betting &&  player)),
        .ui_rgb(ui_rgb), .ui_en(ui_en),
        .vga_r(VGA_R), .vga_g(VGA_G), .vga_b(VGA_B),
        .vga_hs(VGA_HS), .vga_vs(VGA_VS), .h_cnt(h_cnt), .v_cnt(v_cnt)
    );
endmodule
