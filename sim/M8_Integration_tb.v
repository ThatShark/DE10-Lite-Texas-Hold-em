`timescale 1ns/1ps
`include "poker_defs.vh"

// ============================================================================
// Testbench: M8_Integration_tb
//   M8 接上現有的 M1 / M4 / M5 / M7，從「實體按鍵與開關」一路驗證到「VGA 輸出」。
//   M3 與 M6 尚未完成，這裡只用最小的行為模型代替，正式整合時請換成真正的模組。
//   平常只有 raise 那張畫面掃完整 480 列，其餘只掃要檢查的文字列以節省時間。
//   加上 +ppm 參數則每張都完整掃描，並存成 .ppm 圖檔方便觀看。
// ============================================================================
module M8_Integration_tb;

    localparam DEB = 40;

    reg        clk, pixel_enable, rst_n;
    reg  [1:0] key_raw;
    reg  [9:0] sw_raw;
    integer    err_cnt, rounds, i, x, y, k, fd;

    wire        key_fold_pulse, key_confirm_pulse, peek_sw;
    wire [9:0]  bet_amt, ledr, h_cnt, v_cnt, p1_chips, p2_chips, pot_val;
    wire [6:0]  hex0, hex1, hex2, hex3, hex4, hex5;
    wire [11:0] ui_rgb, rgb;
    wire        ui_en, vga_hs, vga_vs;
    wire [3:0]  current_state;
    wire        current_player, new_hand_pulse, deal_start, deal_done, cmp_start;
    wire        eval_player_sel, pot_settle_en, turn_start, action_valid;
    wire [1:0]  action_type;
    wire        bet_equal, all_in, game_over;
    wire [53:0] cards_9;

    initial clk = 1'b0;
    always #10 clk = ~clk;
    always @(posedge clk) pixel_enable <= ~pixel_enable;

    // ------------------------------------------------------------------------
    // M3 / M6 的最小行為模型
    // ------------------------------------------------------------------------
    reg [1:0] winner, next_winner;
    reg       cmp_done, dealer_flag, blind_deduct;
    reg [4:0] timer_sec;
    wire betting = current_state == `S_PREFLOP || current_state == `S_FLOP ||
                   current_state == `S_TURN    || current_state == `S_RIVER;
    wire p1_show = peek_sw || (betting && !current_player);
    wire p2_show = peek_sw || (betting &&  current_player);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            winner <= `WIN_NONE; cmp_done <= 0;
            dealer_flag <= 1; blind_deduct <= 0; timer_sec <= 30;
        end else begin
            cmp_done     <= cmp_start && eval_player_sel;
            blind_deduct <= new_hand_pulse;
            if (cmp_start && eval_player_sel) winner <= next_winner;
            if (new_hand_pulse) dealer_flag <= ~dealer_flag;
            if (turn_start)     timer_sec <= 30;
        end
    end

    // ------------------------------------------------------------------------
    // 真正的模組
    // ------------------------------------------------------------------------
    Main_Game_FSM m1 (
        .clk(clk), .rst_n(rst_n), .key_fold_pulse(key_fold_pulse),
        .key_confirm_pulse(key_confirm_pulse), .bet_amt(bet_amt),
        .deal_done(deal_done), .cmp_done(cmp_done), .bet_equal(bet_equal),
        .all_in(all_in), .game_over(game_over), .timeout_fold(1'b0),
        .dealer_flag(dealer_flag), .current_state(current_state),
        .current_player(current_player), .new_hand_pulse(new_hand_pulse),
        .deal_start(deal_start), .cmp_start(cmp_start),
        .eval_player_sel(eval_player_sel), .pot_settle_en(pot_settle_en),
        .turn_start(turn_start), .action_valid(action_valid), .action_type(action_type)
    );
    Deck_Shuffle_Deal m4 (
        .clk(clk), .rst_n(rst_n), .deal_start(deal_start),
        .cards_9_out(cards_9), .deal_done(deal_done)
    );
    Betting_Pot_Ctrl m5 (
        .clk(clk), .rst_n(rst_n), .new_hand_pulse(new_hand_pulse),
        .current_player(current_player), .action_valid(action_valid),
        .action_type(action_type), .bet_amt(bet_amt), .blind_deduct(blind_deduct),
        .dealer_flag(dealer_flag), .winner(winner), .pot_settle_en(pot_settle_en),
        .p1_chips(p1_chips), .p2_chips(p2_chips), .pot_val(pot_val),
        .bet_equal(bet_equal), .all_in(all_in), .game_over(game_over)
    );
    VGA_Card_Renderer m7 (
        .clk(clk), .pixel_enable(pixel_enable), .rst_n(rst_n),
        .cards_9_in(cards_9), .current_state(current_state),
        .p1_show(p1_show), .p2_show(p2_show), .ui_rgb(ui_rgb), .ui_en(ui_en),
        .vga_r(rgb[11:8]), .vga_g(rgb[7:4]), .vga_b(rgb[3:0]),
        .vga_hs(vga_hs), .vga_vs(vga_vs), .h_cnt(h_cnt), .v_cnt(v_cnt)
    );
    UI_Board_IO_Ctrl #(.DEBOUNCE_CYCLES(DEB), .HEX_PAGE_CYCLES(1000)) m8 (
        .clk(clk), .pixel_enable(pixel_enable), .rst_n(rst_n),
        .key_raw(key_raw), .sw_raw(sw_raw),
        .p1_chips(p1_chips), .p2_chips(p2_chips), .pot_val(pot_val),
        .timer_sec(timer_sec), .current_state(current_state),
        .current_player(current_player), .winner(winner),
        .h_cnt(h_cnt), .v_cnt(v_cnt),
        .key_fold_pulse(key_fold_pulse), .key_confirm_pulse(key_confirm_pulse),
        .bet_amt(bet_amt), .peek_sw(peek_sw),
        .hex0(hex0), .hex1(hex1), .hex2(hex2), .hex3(hex3), .hex4(hex4), .hex5(hex5),
        .ledr(ledr), .ui_rgb(ui_rgb), .ui_en(ui_en)
    );

    task check;
        input ok;
        input [8*48-1:0] name;
        begin
            if (ok !== 1'b1) begin
                err_cnt = err_cnt + 1;
                if (err_cnt <= 20)
                    $display("FAIL at %0t (state=%0d player=%0d): %0s",
                             $time, current_state, current_player, name);
            end
        end
    endtask

    task wait_clk;
        input integer cycles;
        begin
            repeat (cycles) @(posedge clk);
            #1;
        end
    endtask

    // 按一次帶有彈跳的按鍵 (k: 0=KEY0, 1=KEY1)，放開時同樣彈跳
    task press;
        input integer k;
        begin
            repeat (5) begin
                key_raw[k] = 0; wait_clk(6);
                key_raw[k] = 1; wait_clk(4);
            end
            key_raw[k] = 0; wait_clk(DEB * 4);
            repeat (5) begin
                key_raw[k] = 1; wait_clk(6);
                key_raw[k] = 0; wait_clk(4);
            end
            key_raw[k] = 1; wait_clk(DEB * 3);
        end
    endtask

    // ------------------------------------------------------------------------
    // 擷取第 first ~ last 條掃描線 (直接取 M7 送到 VGA 腳位的顏色)
    // ------------------------------------------------------------------------
    reg [11:0] frame [0:640*480-1];
    reg [7:0]  font  [0:1023];
    reg        on_card;

    task capture;
        input [8*12-1:0] name;
        input integer first, last;
        begin
            if ($test$plusargs("ppm")) begin first = 0; last = 479; end
            // 把 M7 的計數器撥到目標的前一點，省去等待掃描的時間
            @(posedge clk);
            while (!pixel_enable) @(posedge clk);
            #1 m7.h_cnt = 799; m7.v_cnt = (first == 0) ? 524 : first - 1;
            @(posedge clk);
            @(posedge clk);                      // M7 自然換行到 (0, first)
            for (y = first; y <= last; y = y + 1)
                for (x = 0; x < 800; x = x + 1) begin
                    @(posedge clk);
                    @(posedge clk);              // M7 在這一緣鎖存 (x, y) 的顏色
                    on_card = ((y >= 48 && y < 144) || (y >= 336 && y < 432))
                              ? ((x >= 248 && x < 312) || (x >= 328 && x < 392))
                              : (y >= 192 && y < 288 && x >= 128 && x < 512
                                 && ((x - 128) % 80) < 64);
                    if (ui_en && (on_card || x < 25 || x >= 615 || y < 25 || y >= 455))
                        check(0, "UI text overlaps card or border");
                    #1;
                    if (x < 640) frame[y*640 + x] = rgb;
                end
            if ($test$plusargs("ppm")) begin
                fd = $fopen({name, ".ppm"}, "w");
                $fwrite(fd, "P3\n640 480\n15\n");
                for (i = 0; i < 640*480; i = i + 1)
                    $fwrite(fd, "%0d %0d %0d\n", frame[i][11:8], frame[i][7:4], frame[i][3:0]);
                $fclose(fd);
            end
        end
    endtask

    // 檢查最終 VGA 畫面的 (row, col) 起是否為指定文字 (逐像素比對位置與顏色)
    task check_text;
        input integer row, col, len;
        input [8*20-1:0] str;
        input [11:0] color;
        reg [7:0] ch, bits;
        reg       same;
        begin
            same = 1;
            for (k = 0; k < len; k = k + 1) begin
                ch = str[(len-1-k)*8 +: 8];
                for (y = 0; y < 32; y = y + 1) begin
                    bits = font[{ch[5:0], y[4:1]}];
                    for (x = 0; x < 16; x = x + 1)
                        if ((frame[(row*32+y)*640 + (col+k)*16 + x] === color)
                            !== bits[7 - x/2]) same = 0;
                end
            end
            check(same, {"VGA text ", str});
        end
    endtask

    localparam [11:0] WHITE = 12'hfff, YELLOW = 12'hfd3;
    reg [9:0] chips_before;

    initial begin
        $readmemb("m8_font.mem", font);
        err_cnt = 0; pixel_enable = 0; rst_n = 0;
        key_raw = 2'b11; sw_raw = 0; next_winner = `WIN_P1;
        wait_clk(5); rst_n = 1; wait_clk(DEB * 3);

        // 待機
        check(current_state == `S_IDLE, "idle after reset");
        capture("m8_idle", 288, 319);
        check_text(9, 10, 19, "PRESS KEY1 TO START", YELLOW);

        // KEY1 開局 -> 發牌 -> 換人確認
        press(1); wait_clk(2000);
        check(current_state == `S_TURN_SWITCH, "KEY1 starts the hand");
        check(p1_chips + p2_chips == 983 && pot_val == 15, "blinds posted");
        capture("m8_switch", 288, 319);
        check_text(9, 10, 20, current_player ? "P2 READY? PRESS KEY0"
                                             : "P1 READY? PRESS KEY0", YELLOW);

        // 最重要的一項：帶彈跳的 KEY0 只能「確認就位」，不可以接著變成棄牌
        press(0);
        check(current_state == `S_PREFLOP, "bouncy KEY0 must not fold");

        // 加注 300 會用到 SW[8]，對手的牌必須維持蓋著
        chips_before = pot_val;
        sw_raw = 10'd300; wait_clk(5);
        check(bet_amt == 300 && !peek_sw, "raise 300 does not peek");
        check(current_player ? !p1_show : !p2_show, "opponent cards hidden");
        capture("m8_raise", 0, 479);
        check_text(current_player ? 2 : 11, 26, 10, "RAISE  300", YELLOW);
        check_text(current_player ? 12 : 3, 4, 9, "CHIPS 489", WHITE);
        check_text(7, 3, 3, " 15", WHITE);
        press(1);
        check(current_state == `S_TURN_SWITCH && pot_val >= chips_before + 300,
              "raise reaches M5 exactly once");
        sw_raw = 0; wait_clk(5);

        // 之後雙方一路過牌/跟注到攤牌
        rounds = 0;
        while (current_state != `S_SETTLE && rounds < 30) begin
            press(0);
            if (current_state == `S_RIVER) capture("m8_river", 288, 319);
            press(1);
            rounds = rounds + 1;
        end
        check(current_state == `S_SETTLE && winner == `WIN_P1, "reach showdown");
        capture("m8_settle", 288, 319);
        check_text(9, 10, 7, "P1 WINS", YELLOW);

        // 第二局：就位後立刻棄牌，此時 M3 的 winner 仍是上一局的 P1
        press(1); wait_clk(2000);
        press(0);
        if (current_player) begin            // 換成 P1 棄牌，才能和舊的 winner 區分
            press(1); press(0);
        end
        check(betting && !current_player, "P1 to act");
        chips_before = p2_chips;
        press(0);
        check(current_state == `S_SETTLE && p2_chips > chips_before, "M5 pays P2 on fold");
        capture("m8_fold", 288, 319);
        check_text(9, 10, 7, "P2 WINS", YELLOW);

        if (err_cnt == 0) $display("PASS: M8 integration with M1, M4, M5, M7");
        else              $display("FAIL: %0d errors", err_cnt);
        $finish;
    end
endmodule
