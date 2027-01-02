`timescale 1ns/1ps
`include "poker_defs.vh"

// ============================================================================
// Testbench: UI_Board_IO_Ctrl_tb
//   單獨驗證 M8，不需要其他組員的模組。
//   去彈跳與七段換頁時間用參數縮短，其餘電路與上板版本完全相同。
//   VGA 文字的檢查方式：依 M7 的時序逐點讀回 ui_en，再和字型檔比對成文字。
// ============================================================================
module UI_Board_IO_Ctrl_tb;

    localparam DEB  = 50;                // 縮短後的去彈跳拍數
    localparam PAGE = 200;               // 縮短後的七段換頁拍數

    reg         clk, pixel_enable, rst_n;
    reg  [1:0]  key_raw;
    reg  [9:0]  sw_raw;
    reg  [9:0]  p1_chips, p2_chips, pot_val;
    reg  [4:0]  timer_sec;
    reg  [3:0]  current_state;
    reg         current_player;
    reg  [1:0]  winner;
    reg  [9:0]  h_cnt, v_cnt;
    wire        key_fold_pulse, key_confirm_pulse;
    wire [9:0]  bet_amt;
    wire        peek_sw;
    wire [6:0]  hex0, hex1, hex2, hex3, hex4, hex5;
    wire [9:0]  ledr;
    wire [11:0] ui_rgb;
    wire        ui_en;

    integer err_cnt, i, j, n;
    integer fold_cycles, confirm_cycles; // 兩個脈衝為 1 的總拍數

    UI_Board_IO_Ctrl #(.DEBOUNCE_CYCLES(DEB), .HEX_PAGE_CYCLES(PAGE)) dut (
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

    // 50 MHz 時脈，pixel_enable 每兩拍有效一次
    initial clk = 1'b0;
    always #10 clk = ~clk;
    always @(posedge clk) pixel_enable <= ~pixel_enable;

    always @(posedge clk) begin
        if (key_fold_pulse)    fold_cycles    = fold_cycles + 1;
        if (key_confirm_pulse) confirm_cycles = confirm_cycles + 1;
    end

    task check;
        input ok;
        input [8*40-1:0] name;
        begin
            if (ok !== 1'b1) begin
                err_cnt = err_cnt + 1;
                if (err_cnt <= 20) $display("FAIL at %0t: %0s", $time, name);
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

    task clear_count;
        begin
            fold_cycles = 0;
            confirm_cycles = 0;
        end
    endtask

    // 模擬接點彈跳：快速來回數次，最後停在 level
    task bounce;
        input integer k;
        input level;
        begin
            for (n = 0; n < 6; n = n + 1) begin
                key_raw[k] = level;  wait_clk(3 + n);
                key_raw[k] = ~level; wait_clk(7 - n);
            end
            key_raw[k] = level;
        end
    endtask

    // ------------------------------------------------------------------------
    // 七段解碼 (Active-low 標準段碼 -> 數字，10="-"，15=空白)
    // ------------------------------------------------------------------------
    function [3:0] seg_value;
        input [6:0] seg;
        begin
            case (seg)
                7'h40: seg_value = 4'd0;   7'h79: seg_value = 4'd1;
                7'h24: seg_value = 4'd2;   7'h30: seg_value = 4'd3;
                7'h19: seg_value = 4'd4;   7'h12: seg_value = 4'd5;
                7'h02: seg_value = 4'd6;   7'h78: seg_value = 4'd7;
                7'h00: seg_value = 4'd8;   7'h10: seg_value = 4'd9;
                7'h3f: seg_value = 4'd10;  7'h7f: seg_value = 4'd15;
                default: seg_value = 4'd14; // 不該出現的圖樣
            endcase
        end
    endfunction

    wire [23:0] hex_seen = {seg_value(hex5), seg_value(hex4), seg_value(hex3),
                            seg_value(hex2), seg_value(hex1), seg_value(hex0)};

    // 參考答案用除法算，和 DUT 的 double dabble 是不同做法
    function [11:0] ref_digits;
        input integer value;
        begin
            ref_digits[11:8] = (value >= 100) ? (value / 100) % 10 : 4'd15;
            ref_digits[7:4]  = (value >= 10)  ? (value / 10)  % 10 : 4'd15;
            ref_digits[3:0]  = value % 10;
        end
    endfunction

    // ------------------------------------------------------------------------
    // VGA 文字讀回
    // ------------------------------------------------------------------------
    reg [7:0]   font [0:1023];
    reg [127:0] cell_bits [0:39];
    reg [127:0] glyph [32:95];           // 每個 ASCII 字元的 8x16 點陣
    reg [319:0] row_seen;                // 讀回的一整列 40 個字
    reg [11:0]  ink_color;               // 這一列最後一個筆畫像素的顏色
    integer     c, fx, fy, g;

    task read_row;
        input integer r;
        begin
            ink_color = 12'h000;
            for (c = 0; c < 40; c = c + 1) cell_bits[c] = 128'd0;
            // 對齊到 pixel_enable=1 的上升緣，之後每個像素固定兩拍
            @(posedge clk);
            while (!pixel_enable) @(posedge clk);
            for (fy = 0; fy < 16; fy = fy + 1)
                for (c = 0; c < 40; c = c + 1)
                    for (fx = 0; fx < 8; fx = fx + 1) begin
                        h_cnt <= c*16 + fx*2;   // 與 M7 相同，在 enable 緣換座標
                        v_cnt <= r*32 + fy*2;
                        @(posedge clk);         // pixel_enable=0：M8 讀字型 ROM
                        @(posedge clk);         // pixel_enable=1：M7 在這一緣取樣
                        cell_bits[c] = {cell_bits[c][126:0], ui_en};
                        if (ui_en) ink_color = ui_rgb;
                    end
            for (c = 0; c < 40; c = c + 1) begin
                row_seen[(39-c)*8 +: 8] = "#";  // 對不到任何字型就顯示 #
                for (g = 95; g >= 32; g = g - 1)
                    if (cell_bits[c] === glyph[g]) row_seen[(39-c)*8 +: 8] = g;
            end
            #1;
        end
    endtask

    task check_row;
        input integer r;
        input [319:0] expected;
        input [11:0]  color;
        begin
            read_row(r);
            if (row_seen !== expected || (expected != {40{8'h20}} && ink_color !== color)) begin
                err_cnt = err_cnt + 1;
                $display("FAIL text row %0d state=%0d color=%h", r, current_state, ink_color);
                $display("  expected [%s]", expected);
                $display("  got      [%s]", row_seen);
            end
        end
    endtask

    localparam [11:0] WHITE = 12'hfff, YELLOW = 12'hfd3, RED = 12'hf43;

    // ------------------------------------------------------------------------
    // 測試流程
    // ------------------------------------------------------------------------
    initial begin
        $readmemb("m8_font.mem", font);
        for (g = 32; g < 96; g = g + 1)
            for (fy = 0; fy < 16; fy = fy + 1)
                glyph[g] = {glyph[g][119:0], font[(g % 64)*16 + fy]};
        err_cnt = 0; clear_count;
        pixel_enable = 0; rst_n = 0;
        key_raw = 2'b10;                 // 重置期間 KEY[0] 一直被按著
        sw_raw = 10'd0;
        p1_chips = 499; p2_chips = 499; pot_val = 0; timer_sec = 30;
        current_state = `S_IDLE; current_player = 0; winner = `WIN_NONE;
        h_cnt = 0; v_cnt = 0;
        wait_clk(5);
        rst_n = 1;

        // --- 1. 按鍵 ---------------------------------------------------------
        wait_clk(DEB * 3);
        check(fold_cycles == 0, "key held through reset is ignored");
        key_raw = 2'b11; wait_clk(DEB * 3);
        check(fold_cycles == 0 && confirm_cycles == 0, "release gives no pulse");

        for (i = 0; i < 2; i = i + 1) begin
            clear_count;
            bounce(i, 1'b0); wait_clk(DEB * 5);  // 彈跳後長按
            check(fold_cycles == (i == 0) && confirm_cycles == (i == 1),
                  "bouncy long press = one 1-cycle pulse");
            bounce(i, 1'b1); wait_clk(DEB * 3);  // 放開時也會彈跳
            check(fold_cycles + confirm_cycles == 1, "bouncy release gives no pulse");
        end

        clear_count;
        key_raw[1] = 0; wait_clk(DEB - 1);       // 比門檻短一拍的雜訊
        key_raw[1] = 1; wait_clk(DEB * 3);
        check(confirm_cycles == 0, "glitch shorter than threshold");
        for (n = 0; n < 20; n = n + 1) begin     // 雜訊累加超過門檻，但每次都彈回
            key_raw[1] = 0; wait_clk(DEB / 2);
            key_raw[1] = 1; wait_clk(DEB / 2);
        end
        wait_clk(DEB * 3);
        check(confirm_cycles == 0, "repeated glitches do not add up");
        key_raw[1] = 0; wait_clk(DEB);           // 剛好達到門檻
        key_raw[1] = 1; wait_clk(DEB * 3);
        check(confirm_cycles == 1, "press at threshold");

        // --- 2. 開關與 SW[8] 歸屬 ---------------------------------------------
        current_state = `S_PREFLOP; wait_clk(3);
        for (i = 0; i < 1024; i = i + 1) begin
            sw_raw = 10'd0; wait_clk(3);
            sw_raw = i;     wait_clk(3);
            check(bet_amt == i && !peek_sw, "bet_amt = SW[9:0] while betting");
        end
        // SW[8] 從下注階段留到換人，不可變成透視
        sw_raw = 10'd300; wait_clk(3);
        current_state = `S_TURN_SWITCH; wait_clk(3);
        check(bet_amt == 300 && !peek_sw, "leftover SW8 bet is not peek");
        // 換人時重新撥上去才是透視，進入下注階段後仍維持，且不算加注
        sw_raw = 10'd0;   wait_clk(3);
        sw_raw = 10'd256; wait_clk(3);
        check(bet_amt == 0 && peek_sw, "SW8 raised outside betting = peek");
        current_state = `S_FLOP; wait_clk(3);
        check(bet_amt == 0 && peek_sw, "peek stays on while betting");
        sw_raw = 10'd276; wait_clk(3);
        check(bet_amt == 20 && peek_sw, "other switches still bet during peek");
        sw_raw = 10'd0;   wait_clk(3);
        check(bet_amt == 0 && !peek_sw, "SW8 down turns peek off");

        // --- 3. BCD 與七段：0~999 全部走過，兩頁都檢查 -------------------------
        n = 0;
        for (j = 0; j < 2; j = j + 1) begin
            while (dut.pot_page != j) wait_clk(1);
            for (i = 0; i < 1000; i = i + 1) begin
                p1_chips = i; p2_chips = 999 - i; pot_val = (i * 7) % 1000;
                wait_clk(1);
                if (dut.pot_page)
                    check(hex_seen == {4'd15, 4'd10, ref_digits((i*7) % 1000), 4'd10},
                          "HEX pot page");
                else
                    check(hex_seen == {ref_digits(i), ref_digits(999 - i)},
                          "HEX chips page");
            end
        end
        // 換頁週期
        while (dut.pot_page != 0) wait_clk(1);
        while (dut.pot_page != 1) wait_clk(1);
        n = 0;
        while (hex4 == 7'h3f && hex0 == 7'h3f) begin wait_clk(1); n = n + 1; end
        check(n == PAGE, "HEX page length");

        // --- 4. LEDR：10 個狀態 x 2 位玩家 -------------------------------------
        for (i = 0; i < 10; i = i + 1) begin
            for (j = 0; j < 2; j = j + 1) begin
                current_state = i; current_player = j; #1;
                case (i)
                    `S_TURN_SWITCH: check(ledr[8:1] == 8'b1000_0000, "LEDR switch");
                    `S_PREFLOP:     check(ledr[8:1] == 8'b0100_0000, "LEDR preflop");
                    `S_FLOP:        check(ledr[8:1] == 8'b0010_0000, "LEDR flop");
                    `S_TURN:        check(ledr[8:1] == 8'b0001_0000, "LEDR turn");
                    `S_RIVER:       check(ledr[8:1] == 8'b0000_1000, "LEDR river");
                    `S_SHOWDOWN:    check(ledr[8:1] == 8'b0000_0100, "LEDR showdown");
                    `S_SETTLE:      check(ledr[8:1] == 8'b0000_0010, "LEDR settle");
                    `S_GAMEOVER:    check(ledr[8:1] == 8'b0000_0001, "LEDR gameover");
                    default:        check(ledr[8:1] == 8'b0000_0000, "LEDR idle/deal");
                endcase
                if (i >= `S_PREFLOP && i <= `S_RIVER)
                    check({ledr[9], ledr[0]} == (j ? 2'b01 : 2'b10), "LEDR player");
                else
                    check({ledr[9], ledr[0]} == 2'b00, "LEDR player off");
            end
        end

        // --- 5. VGA 文字 -----------------------------------------------------
        p1_chips = 499; p2_chips = 75; pot_val = 0; sw_raw = 0;
        current_state = `S_IDLE; current_player = 0; wait_clk(3);
        check_row(9,  "          PRESS KEY1 TO START           ", YELLOW);
        check_row(2,  "    P2                                  ", WHITE);
        check_row(3,  "    CHIPS  75                           ", WHITE);
        check_row(11, "    P1                                  ", WHITE);
        check_row(12, "    CHIPS 499                           ", WHITE);
        check_row(6,  "   POT                                  ", WHITE);
        check_row(7,  "     0                                  ", WHITE);
        check_row(5,  "                                        ", RED);

        current_state = `S_DEAL; wait_clk(3);
        check_row(9,  "                DEALING                 ", YELLOW);
        current_state = `S_TURN_SWITCH; wait_clk(3);
        check_row(9,  "          P1 READY? PRESS KEY0          ", YELLOW);
        check_row(11, "  > P1                                  ", YELLOW);
        check_row(7,  "     0                                  ", WHITE);

        current_state = `S_PREFLOP; pot_val = 998; wait_clk(3);
        check_row(9,  "          PRE-FLOP   P1 TO ACT          ", YELLOW);
        check_row(11, "  > P1                    CHECK/CALL    ", YELLOW);
        check_row(2,  "    P2                                  ", WHITE);
        check_row(7,  "   998                            30    ", WHITE);
        timer_sec = 9; wait_clk(3);
        check_row(6,  "   POT                           TIME   ", RED);
        check_row(7,  "   998                             9    ", RED);

        current_player = 1; sw_raw = 10'd1023; current_state = `S_FLOP; wait_clk(5);
        check_row(9,  "            FLOP     P2 TO ACT          ", YELLOW);
        check_row(2,  "  > P2                    RAISE 1023    ", YELLOW);
        check_row(11, "    P1                                  ", WHITE);
        sw_raw = 10'd20; wait_clk(5);
        check_row(2,  "  > P2                    RAISE   20    ", YELLOW);
        current_state = `S_TURN;  wait_clk(3);
        check_row(9,  "            TURN     P2 TO ACT          ", YELLOW);
        current_state = `S_RIVER; wait_clk(3);
        check_row(9,  "            RIVER    P2 TO ACT          ", YELLOW);

        // 棄牌：P2 棄牌直接結算，winner 還留著上一局的 WIN_P2，必須顯示 P1 贏
        winner = `WIN_P2; current_state = `S_SETTLE; wait_clk(3);
        check_row(9,  "          P1 WINS   KEY1: NEXT          ", YELLOW);
        current_state = `S_RIVER; current_player = 0; wait_clk(3);
        winner = `WIN_P1; current_state = `S_SETTLE; wait_clk(3);
        check_row(9,  "          P2 WINS   KEY1: NEXT          ", YELLOW);

        // 攤牌：採用 M3 的 winner
        current_state = `S_RIVER;    wait_clk(3);
        current_state = `S_SHOWDOWN; wait_clk(3);
        check_row(9,  "                SHOWDOWN                ", YELLOW);
        winner = `WIN_TIE; current_state = `S_SETTLE; wait_clk(3);
        check_row(9,  "            TIE     KEY1: NEXT          ", YELLOW);
        winner = `WIN_P1; current_state = `S_GAMEOVER; wait_clk(3);
        check_row(9,  "          GAME OVER    P1 WINS          ", YELLOW);

        sw_raw = 0;       wait_clk(5);
        sw_raw = 10'd256; wait_clk(5);
        check_row(5,  "               PEEK MODE                ", RED);

        if (err_cnt == 0) $display("PASS: UI_Board_IO_Ctrl (keys, switches, HEX, LEDR, VGA text)");
        else              $display("FAIL: %0d errors", err_cnt);
        $finish;
    end
endmodule
