`timescale 1ns/1ps
// ============================================================================
// Module: M8 - UI_Board_IO_Ctrl (按鍵去彈跳與板載 I/O 整合)
//   1. 按鍵：同步 + 20 ms 去彈跳，每按一次只送出一個單週期脈衝
//   2. 開關：同步，並判斷 SW[8] 這次算加注額還是透視
//   3. 數值：Binary-to-BCD，七段與 VGA 共用同一組數字暫存器
//   4. 七段：第 1 頁 P1 | P2，第 2 頁 Pot，自動輪播
//   5. LEDR：行動權與回合階段
//   6. VGA：40x15 文字格，每格 16x32 像素 (8x16 字型放大兩倍)
// ============================================================================
`include "poker_defs.vh"

module UI_Board_IO_Ctrl #(
    parameter DEBOUNCE_CYCLES = 1_000_000,   // 20 ms @ 50 MHz (上限 2^20)
    parameter HEX_PAGE_CYCLES = 100_000_000  // 七段每頁停留 2 秒 (上限 2^27)
) (
    input  wire       clk,               // 50 MHz 系統主時脈
    input  wire       pixel_enable,      // 25 MHz 像素致能 (每 2 拍有效 1 拍)
    input  wire       rst_n,             // Active-low 重置訊號

    // 實體輸入 (與 clk 不同步)
    input  wire [1:0] key_raw,           // KEY[1:0]，按下為 0
    input  wire [9:0] sw_raw,            // SW[9:0]

    // 來自其他模組的遊戲資訊
    input  wire [9:0] p1_chips,          // From M5
    input  wire [9:0] p2_chips,          // From M5
    input  wire [9:0] pot_val,           // From M5
    input  wire [4:0] timer_sec,         // From M6
    input  wire [3:0] current_state,     // From M1
    input  wire       current_player,    // From M1 (0=P1, 1=P2)
    input  wire [1:0] winner,            // From M3
    input  wire [9:0] h_cnt,             // From M7
    input  wire [9:0] v_cnt,             // From M7

    output wire       key_fold_pulse,    // KEY[0] 單週期正脈衝 (給 M1)
    output wire       key_confirm_pulse, // KEY[1] 單週期正脈衝 (給 M1)
    output wire [9:0] bet_amt,           // 加注金額 (給 M1, M5)
    output wire       peek_sw,           // 透視模式 (給 M6)
    output reg  [6:0] hex0, hex1, hex2, hex3, hex4, hex5, // Active-low {g,f,e,d,c,b,a}
    output wire [9:0] ledr,
    output reg  [11:0] ui_rgb,           // 文字顏色 (給 M7)
    output wire       ui_en              // 1=此像素是文字筆畫 (給 M7)
);

    // 下注階段：玩家可以棄牌、跟注、加注的四個狀態
    wire betting = (current_state == `S_PREFLOP) || (current_state == `S_FLOP) ||
                   (current_state == `S_TURN)    || (current_state == `S_RIVER);

    // ========================================================================
    // 1. 按鍵去彈跳
    // ========================================================================
    M8_Key_Debounce #(.CYCLES(DEBOUNCE_CYCLES)) u_key_fold (
        .clk(clk), .rst_n(rst_n), .key_n(key_raw[0]), .press_pulse(key_fold_pulse)
    );
    M8_Key_Debounce #(.CYCLES(DEBOUNCE_CYCLES)) u_key_confirm (
        .clk(clk), .rst_n(rst_n), .key_n(key_raw[1]), .press_pulse(key_confirm_pulse)
    );

    // ========================================================================
    // 2. 開關同步與 SW[8] 歸屬
    //    SW 不做去彈跳：M1/M5 只在確認鍵脈衝時取樣，那時開關早已穩定。
    // ========================================================================
    reg [9:0] sw_meta, sw;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sw_meta <= 10'd0;
            sw      <= 10'd0;
        end else begin
            sw_meta <= sw_raw;
            sw      <= sw_meta;
        end
    end

    // SW[8] 同時是加注額的 256 與透視開關，以「撥上去的時機」決定歸屬：
    // 下注階段撥上去算加注額，其他階段撥上去算透視，撥下來之前都不改變。
    reg sw8_is_peek;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            sw8_is_peek <= 1'b1;
        else if (!sw[8])
            sw8_is_peek <= !betting;
    end

    assign peek_sw = sw[8] && sw8_is_peek;
    assign bet_amt = {sw[9], sw[8] && !sw8_is_peek, sw[7:0]};

    // ========================================================================
    // 3. Binary-to-BCD
    //    結果先進暫存器，七段與 VGA 都讀同一份，兩邊的數值必定相同。
    // ========================================================================
    localparam [3:0] DIGIT_DASH  = 4'hA;
    localparam [3:0] DIGIT_BLANK = 4'hF;

    // Double dabble：每左移一位前，先把 >=5 的位數加 3，讓它正確進位到下一位。
    function [15:0] bin2bcd;
        input [9:0] bin;
        integer i;
        begin
            bin2bcd = 16'd0;
            for (i = 9; i >= 0; i = i - 1) begin
                if (bin2bcd[3:0]  >= 4'd5) bin2bcd[3:0]  = bin2bcd[3:0]  + 4'd3;
                if (bin2bcd[7:4]  >= 4'd5) bin2bcd[7:4]  = bin2bcd[7:4]  + 4'd3;
                if (bin2bcd[11:8] >= 4'd5) bin2bcd[11:8] = bin2bcd[11:8] + 4'd3;
                bin2bcd = {bin2bcd[14:0], bin[i]};
            end
        end
    endfunction

    // 把前導零換成空白，個位數一定保留 (0 要顯示 "0")。
    function [15:0] trim_zeros;
        input [15:0] bcd;
        begin
            trim_zeros = bcd;
            if (bcd[15:12] == 4'd0)  trim_zeros[15:12] = DIGIT_BLANK;
            if (bcd[15:8]  == 8'd0)  trim_zeros[11:8]  = DIGIT_BLANK;
            if (bcd[15:4]  == 12'd0) trim_zeros[7:4]   = DIGIT_BLANK;
        end
    endfunction

    reg [15:0] p1_digits, p2_digits, pot_digits, bet_digits, timer_digits;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            p1_digits    <= {4{DIGIT_BLANK}};
            p2_digits    <= {4{DIGIT_BLANK}};
            pot_digits   <= {4{DIGIT_BLANK}};
            bet_digits   <= {4{DIGIT_BLANK}};
            timer_digits <= {4{DIGIT_BLANK}};
        end else begin
            p1_digits    <= trim_zeros(bin2bcd(p1_chips));
            p2_digits    <= trim_zeros(bin2bcd(p2_chips));
            pot_digits   <= trim_zeros(bin2bcd(pot_val));
            bet_digits   <= trim_zeros(bin2bcd(bet_amt));
            timer_digits <= trim_zeros(bin2bcd({5'd0, timer_sec}));
        end
    end

    // ========================================================================
    // 4. 七段顯示器 (左 P1 / 中 Pot / 右 P2)
    //    六個位數放不下三個三位數，因此分兩頁輪播，每個數值都完整顯示。
    //      第 1 頁：HEX5-3 = P1 籌碼，HEX2-0 = P2 籌碼
    //      第 2 頁：HEX3-1 = Pot，左右各加一個 "-" 表示這是底池頁
    // ========================================================================
    reg [26:0] page_cnt;
    reg        pot_page;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            page_cnt <= 27'd0;
            pot_page <= 1'b0;
        end else if (page_cnt == HEX_PAGE_CYCLES - 1) begin
            page_cnt <= 27'd0;
            pot_page <= !pot_page;
        end else begin
            page_cnt <= page_cnt + 27'd1;
        end
    end

    // 正邏輯段碼 {g,f,e,d,c,b,a}，最後統一反相成 Active-low。
    function [6:0] seg7;
        input [3:0] digit;
        reg   [6:0] on;
        begin
            case (digit)
                4'd0:       on = 7'b0111111;
                4'd1:       on = 7'b0000110;
                4'd2:       on = 7'b1011011;
                4'd3:       on = 7'b1001111;
                4'd4:       on = 7'b1100110;
                4'd5:       on = 7'b1101101;
                4'd6:       on = 7'b1111101;
                4'd7:       on = 7'b0000111;
                4'd8:       on = 7'b1111111;
                4'd9:       on = 7'b1101111;
                DIGIT_DASH: on = 7'b1000000;
                default:    on = 7'b0000000;
            endcase
            seg7 = ~on;
        end
    endfunction

    wire [23:0] hex_digits = pot_page
        ? {DIGIT_BLANK, DIGIT_DASH, pot_digits[11:0], DIGIT_DASH}
        : {p1_digits[11:0], p2_digits[11:0]};

    always @(*) begin
        hex5 = seg7(hex_digits[23:20]);
        hex4 = seg7(hex_digits[19:16]);
        hex3 = seg7(hex_digits[15:12]);
        hex2 = seg7(hex_digits[11:8]);
        hex1 = seg7(hex_digits[7:4]);
        hex0 = seg7(hex_digits[3:0]);
    end

    // ========================================================================
    // 5. LEDR：兩端是行動權，中間八顆由左到右是牌局進度
    //    S_IDLE 與 S_DEAL 時全滅。換人階段會先亮「下一位」玩家的燈。
    // ========================================================================
    wire acting = betting || (current_state == `S_TURN_SWITCH);
    wire p1_act = acting && !current_player;
    wire p2_act = acting &&  current_player;

    assign ledr[9] = p1_act;
    assign ledr[8] = (current_state == `S_TURN_SWITCH);
    assign ledr[7] = (current_state == `S_PREFLOP);
    assign ledr[6] = (current_state == `S_FLOP);
    assign ledr[5] = (current_state == `S_TURN);
    assign ledr[4] = (current_state == `S_RIVER);
    assign ledr[3] = (current_state == `S_SHOWDOWN);
    assign ledr[2] = (current_state == `S_SETTLE);
    assign ledr[1] = (current_state == `S_GAMEOVER);
    assign ledr[0] = p2_act;

    // ========================================================================
    // 6. VGA 文字層
    // ========================================================================
    // 6-1. 這一局的勝方
    //   棄牌或超時不會經過攤牌，M3 的 winner 仍是舊值。沒經過攤牌就結算時，
    //   current_player 是棄牌的人，勝方就是另一位。
    reg showdown_seen;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            showdown_seen <= 1'b0;
        else if (current_state == `S_SHOWDOWN)
            showdown_seen <= 1'b1;
        else if (betting)
            showdown_seen <= 1'b0;
    end
    wire [1:0] hand_winner = showdown_seen  ? winner
                           : current_player ? `WIN_P1 : `WIN_P2;

    // 6-2. 文字內容 (字串長度固定，左邊的字元在高位元)
    localparam [7:0]  SP = 8'h20;        // 空白字元
    localparam [11:0] WHITE = 12'hfff, YELLOW = 12'hfd3, RED = 12'hf43;

    function [31:0] to_ascii;            // 4 個位數 -> 4 個 ASCII 字元
        input [15:0] digits;
        integer i;
        begin
            for (i = 0; i < 4; i = i + 1)
                to_ascii[i*8 +: 8] = (digits[i*4 +: 4] == DIGIT_BLANK)
                                   ? SP : {4'h3, digits[i*4 +: 4]};
        end
    endfunction

    wire [31:0] p1_text     = to_ascii(p1_digits);
    wire [31:0] p2_text     = to_ascii(p2_digits);
    wire [31:0] pot_text    = to_ascii(pot_digits);
    wire [31:0] timer_text  = to_ascii(timer_digits);
    wire [15:0] player_text = current_player ? "P2" : "P1";
    // 按下 KEY1 會送出的動作：開關全為 0 是過牌/跟注，否則是加注
    wire [79:0] action_text = (bet_amt == 10'd0) ? "CHECK/CALL"
                                                 : {"RAISE ", to_ascii(bet_digits)};

    reg [55:0] winner_text;
    always @(*) begin
        case (hand_winner)
            `WIN_P1:  winner_text = "P1 WINS";
            `WIN_P2:  winner_text = "P2 WINS";
            `WIN_TIE: winner_text = "  TIE  ";
            default:  winner_text = "  ---  ";
        endcase
    end

    reg [159:0] message;                 // 公牌下方的 20 字提示
    always @(*) begin
        case (current_state)
            `S_IDLE:        message = "PRESS KEY1 TO START ";
            `S_DEAL:        message = "      DEALING       ";
            `S_TURN_SWITCH: message = {player_text, " READY? PRESS KEY0"};
            `S_PREFLOP:     message = {"PRE-FLOP   ", player_text, " TO ACT"};
            `S_FLOP:        message = {"  FLOP     ", player_text, " TO ACT"};
            `S_TURN:        message = {"  TURN     ", player_text, " TO ACT"};
            `S_RIVER:       message = {"  RIVER    ", player_text, " TO ACT"};
            `S_SHOWDOWN:    message = "      SHOWDOWN      ";
            `S_SETTLE:      message = {winner_text, "   KEY1: NEXT"};
            `S_GAMEOVER:    message = {"GAME OVER    ", winner_text};
            default:        message = {20{SP}};
        endcase
    end

    // 6-3. 由掃描座標決定這一格要畫哪個字
    //   格子大小是 2 的次方，欄、列、字型座標都直接取位元，不需要乘除法。
    //   文字區塊寬 24 格，起始欄都是 8 的倍數：
    //     左側資訊從第 0 欄、提示列從第 8 欄、右側資訊從第 24 欄開始。
    //   字串前後補空白，讓實際筆畫避開 M7 的牌與外框。
    wire [5:0] col      = h_cnt[9:4];
    wire [4:0] row      = v_cnt[9:5];
    wire       left     = (col < 6'd16);
    wire       wide_row = (row == 5'd5) || (row == 5'd9);
    wire [5:0] idx      = col - (wide_row ? 6'd8 : left ? 6'd0 : 6'd24);

    // 先選出這一列的整條文字與顏色存進暫存器，下一拍再從中挑一個字。
    // 晚這一拍不影響畫面，因為每個區塊的第一格都是空白。
    // 好處是把「選列」和「選字」切成兩段，時序較寬鬆。
    reg [191:0] text;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            text   <= {24{SP}};
            ui_rgb <= WHITE;
        end else begin
            text   <= {24{SP}};
            ui_rgb <= WHITE;
            case (row)
                // P2 資訊 (牌在畫面上方)
                5'd2: begin
                    if (left)                   text <= {SP, SP, p2_act ? ">" : SP, " P2", {18{SP}}};
                    else if (betting && p2_act) text <= {SP, SP, action_text, {12{SP}}};
                    if (p2_act) ui_rgb <= YELLOW;
                end
                5'd3: begin
                    if (left)                   text <= {"    CHIPS ", p2_text[23:0], {11{SP}}};
                    if (p2_act) ui_rgb <= YELLOW;
                end
                // 公牌上下方的提示列
                5'd5: begin
                    if (peek_sw)                text <= "       PEEK MODE        ";
                    ui_rgb <= RED;
                end
                5'd9: begin
                    text   <= {SP, SP, message, SP, SP};
                    ui_rgb <= YELLOW;
                end
                // 公牌兩側：左邊 Pot，右邊倒數秒數 (剩 10 秒變紅)
                5'd6: begin
                    if (left)                   text <= {"   POT", {18{SP}}};
                    else if (betting)           text <= {"         TIME", {11{SP}}};
                    if (!left && timer_sec <= 5'd10) ui_rgb <= RED;
                end
                5'd7: begin
                    if (left)                   text <= {"   ", pot_text[23:0], {18{SP}}};
                    else if (betting)           text <= {"          ", timer_text[15:0], {12{SP}}};
                    if (!left && timer_sec <= 5'd10) ui_rgb <= RED;
                end
                // P1 資訊 (牌在畫面下方)
                5'd11: begin
                    if (left)                   text <= {SP, SP, p1_act ? ">" : SP, " P1", {18{SP}}};
                    else if (betting && p1_act) text <= {SP, SP, action_text, {12{SP}}};
                    if (p1_act) ui_rgb <= YELLOW;
                end
                5'd12: begin
                    if (left)                   text <= {"    CHIPS ", p1_text[23:0], {11{SP}}};
                    if (p1_act) ui_rgb <= YELLOW;
                end
                default: ;
            endcase
        end
    end

    wire [7:0] char_code = (idx < 6'd24) ? text[(23 - idx)*8 +: 8] : SP;

    // 6-4. 字型 ROM (64 字 x 16 列 x 8 點 = 8192 bits，1 個 M9K)
    //   h_cnt 每 2 拍才前進一次。中間那一拍 (pixel_enable=0) 讀 ROM，
    //   下一拍 M7 在 pixel_enable=1 取樣時，ui_en 剛好對應同一個 h_cnt。
    (* romstyle = "M9K" *) reg [7:0] font_rom [0:1023];
    reg [7:0] font_row;
    initial $readmemb("m8_font.mem", font_rom);
    always @(posedge clk) begin
        if (!pixel_enable)
            font_row <= font_rom[{char_code[5:0], v_cnt[4:1]}];
    end

    assign ui_en = font_row[~h_cnt[3:1]]; // bit 7 是最左邊的像素

endmodule

// ============================================================================
// 單一按鍵：兩級同步器 + 去彈跳計數器 + 按下邊緣脈衝
//   輸入必須連續 CYCLES 拍都與目前穩定值不同才會改變，中途彈回就重新計數。
// ============================================================================
module M8_Key_Debounce #(
    parameter CYCLES = 1_000_000
) (
    input  wire clk,
    input  wire rst_n,
    input  wire key_n,                   // 實體按鍵，按下為 0
    output reg  press_pulse              // 確認按下時為 1，只維持一個週期
);
    reg [1:0]  sync;                     // 已反相為正邏輯，1=按下
    reg        pressed;                  // 去彈跳後的穩定狀態
    reg [19:0] cnt;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            // 重置時先當作「按著」：若重置期間手還壓在按鍵上，
            // 放開重置後不會誤送脈衝，必須先放開再按才算數。
            sync        <= 2'b11;
            pressed     <= 1'b1;
            cnt         <= 20'd0;
            press_pulse <= 1'b0;
        end else begin
            sync        <= {sync[0], ~key_n};
            press_pulse <= 1'b0;
            if (sync[1] == pressed) begin
                cnt <= 20'd0;
            end else if (cnt == CYCLES - 1) begin
                cnt         <= 20'd0;
                pressed     <= sync[1];
                press_pulse <= sync[1];  // 只有「放開 -> 按下」才送脈衝
            end else begin
                cnt <= cnt + 20'd1;
            end
        end
    end
endmodule
