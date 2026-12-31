// ============================================================================
// Module: M1 - Main_Game_FSM (主控狀態機 / Control Path)
// ============================================================================
`include "poker_defs.vh"

module Main_Game_FSM (
    input  wire       clk,               // 50 MHz 系統主時脈
    input  wire       rst_n,             // Active-low 重置訊號

    // 來自 Module 8 (已去彈跳之單週期正脈衝與開關)
    input  wire       key_fold_pulse,    // KEY[0]：棄牌 / 換人過渡確認
    input  wire       key_confirm_pulse, // KEY[1]：確認下注 / 開始新局
    input  wire [9:0] bet_amt,           // SW[9:0]：加注金額 (0=Check/Call, >0=Raise)

    // 來自各子模組之狀態回授
    input  wire       deal_done,         // From M4：發滿 9 張不重複牌完成
    input  wire       cmp_done,          // From M3：雙方比牌完成
    input  wire       bet_equal,         // From M5：雙方本輪下注金額一致
    input  wire       all_in,            // From M5：任一方 All-in
    input  wire       game_over,         // From M5：任一方籌碼歸零破產
    input  wire       timeout_fold,      // From M6：30 秒思考超時強制棄牌
    input  wire       dealer_flag,       // From M6：0=P1為莊家(小盲), 1=P2為莊家(小盲)

    // 系統全域狀態與握手輸出
    output reg  [3:0] current_state,     // 當前遊戲階段
    output reg        current_player,    // 當前行動玩家 (0=P1, 1=P2)
    output reg        new_hand_pulse,    // 新局開始單週期脈衝 (給 M5, M6)
    output reg        deal_start,        // 觸發發牌單週期脈衝 (給 M4)
    output reg        cmp_start,         // 觸發比牌單週期脈衝 (給 M3)
    output reg        eval_player_sel,   // 分時復用比牌選擇 (0=算P1, 1=算P2)
    output reg        pot_settle_en,     // 觸發底池結算單週期脈衝 (給 M5)
    output reg        turn_start,        // 重置 30 秒倒數單週期脈衝 (給 M6)
    output reg        action_valid,      // 玩家行動有效單週期脈衝 (給 M5)
    output reg  [1:0] action_type        // 玩家動作類型 (給 M5)
);

    // ------------------------------------------------------------------------
    // 內部控制暫存器
    // ------------------------------------------------------------------------
    reg [3:0] next_state;       // 次態 (組合邏輯計算)
    reg [3:0] return_stage;     // 記錄從 TURN_SWITCH 離開後要回到哪一圈下注
    reg       acted_p1;         // 記錄 P1 本輪是否已表態過
    reg       acted_p2;         // 記錄 P2 本輪是否已表態過
    reg       bet_wait_ack;     // 發出 action_valid 後等 1 cycle 讓 M5 更新籌碼狀態
    reg [2:0] eval_cnt;         // 攤牌分時復用計數器 (先算 P1，再算 P2)
    reg [1:0] settle_step;      // 結算子步驟 (0:發結算脈衝, 1:等M5更新, 2:判破產/下一局)

    // ========================================================================
    // 第一段 FSM (循序邏輯)：更新目前狀態 current_state
    // ========================================================================
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            current_state <= `S_IDLE;
        else
            current_state <= next_state;
    end

    // ========================================================================
    // 第二段 FSM (組合邏輯)：決定下一個狀態 next_state
    // ========================================================================
    always @(*) begin
        next_state = current_state; // 預設維持原狀態，防止合成出 Latch

        case (current_state)
            `S_IDLE: begin
                if (key_confirm_pulse)
                    next_state = `S_DEAL;
            end

            `S_DEAL: begin
                if (deal_done) begin
                    // 若盲注已迫使短籌碼 All-in 且雙方投入相等，無須下注直接攤牌
                    if (all_in && bet_equal)
                        next_state = `S_SHOWDOWN;
                    else
                        next_state = `S_TURN_SWITCH; // 發完牌先蓋牌過渡，避免偷看
                end
            end

            `S_TURN_SWITCH: begin
                // 等待下一位玩家坐定位按下 KEY[0] 確認翻開自己的手牌
                if (key_fold_pulse)
                    next_state = return_stage;
            end

            `S_PREFLOP,
            `S_FLOP,
            `S_TURN,
            `S_RIVER: begin
                if (!bet_wait_ack) begin
                    // 棄牌或 30 秒超時 -> 直接跳到結算狀態
                    if (key_fold_pulse || timeout_fold)
                        next_state = `S_SETTLE;
                end else begin
                    // M5 已更新完 bet_equal 與 all_in
                    if (all_in) begin
                        // 任一方 All-in -> 跳過剩餘下注，直接發完公牌攤牌
                        next_state = `S_SHOWDOWN;
                    end else if (acted_p1 && acted_p2 && bet_equal) begin
                        // 雙方皆已表態且本輪下注額一致 -> 本輪結束
                        if (current_state == `S_RIVER)
                            next_state = `S_SHOWDOWN;
                        else
                            next_state = `S_TURN_SWITCH; // 進入下一圈前先蓋牌換人
                    end else begin
                        // 本輪尚未結束 -> 換另一位玩家行動 (經過蓋牌過渡)
                        next_state = `S_TURN_SWITCH;
                    end
                end
            end

            `S_SHOWDOWN: begin
                // 等待 P1 與 P2 皆完成比牌，收到 M3 的 cmp_done 後進入結算
                if ((eval_cnt == 3'd5) && cmp_done)
                    next_state = `S_SETTLE;
            end

            `S_SETTLE: begin
                if (settle_step == 2'd2) begin
                    if (game_over)
                        next_state = `S_GAMEOVER; // 任一方籌碼歸零 -> 破產鎖定
                    else if (key_confirm_pulse)
                        next_state = `S_DEAL;     // 沒人破產且按確認 -> 開下一局
                end
            end

            `S_GAMEOVER: begin
                next_state = `S_GAMEOVER; // 破產鎖定，等硬體重置 (rst_n)
            end

            default: begin
                next_state = `S_IDLE;     // 異常狀態防卡死保護
            end
        endcase
    end

    // ========================================================================
    // 第三段 FSM (循序邏輯)：產生單週期控制脈衝與更新內部旗標
    // ========================================================================
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            current_player  <= 1'b0;
            return_stage    <= `S_PREFLOP;
            acted_p1        <= 1'b0;
            acted_p2        <= 1'b0;
            bet_wait_ack    <= 1'b0;
            eval_cnt        <= 3'd0;
            settle_step     <= 2'd0;

            new_hand_pulse  <= 1'b0;
            deal_start      <= 1'b0;
            cmp_start       <= 1'b0;
            eval_player_sel <= 1'b0;
            pot_settle_en   <= 1'b0;
            turn_start      <= 1'b0;
            action_valid    <= 1'b0;
            action_type     <= `ACT_NONE;
        end else begin
            // 預設將所有單週期脈衝歸零，確保每次觸發精準維持 1 個 Clock
            new_hand_pulse <= 1'b0;
            deal_start     <= 1'b0;
            cmp_start      <= 1'b0;
            pot_settle_en  <= 1'b0;
            turn_start     <= 1'b0;
            action_valid   <= 1'b0;
            action_type    <= `ACT_NONE;

            case (current_state)
                `S_IDLE: begin
                    if (key_confirm_pulse) begin
                        new_hand_pulse <= 1'b1; // 通知 M5/M6 新局開始並扣盲注
                        deal_start     <= 1'b1; // 通知 M4 開始發 9 張牌
                    end
                end

                `S_DEAL: begin
                    if (deal_done) begin
                        acted_p1       <= 1'b0;
                        acted_p2       <= 1'b0;
                        bet_wait_ack   <= 1'b0;
                        if (all_in && bet_equal) begin
                            // 盲注已結清且任一方 All-in -> 直接初始化比牌管線
                            eval_cnt        <= 3'd0;
                            eval_player_sel <= 1'b0;
                        end else begin
                            // 翻牌前 (Pre-flop) 由莊家 (小盲) 先行動
                            current_player <= dealer_flag;
                            return_stage   <= `S_PREFLOP;
                        end
                    end
                end

                `S_TURN_SWITCH: begin
                    if (key_fold_pulse) begin
                        // 下一位玩家已確認就位 -> 重置 30 秒思考倒數計時器
                        turn_start <= 1'b1;
                    end
                end

                `S_PREFLOP,
                `S_FLOP,
                `S_TURN,
                `S_RIVER: begin
                    if (!bet_wait_ack) begin
                        if (key_fold_pulse || timeout_fold) begin
                            // 棄牌或超時 -> 通知 M5 棄牌並準備進入結算
                            action_valid <= 1'b1;
                            action_type  <= `ACT_FOLD;
                            settle_step  <= 2'd0;
                        end else if (key_confirm_pulse) begin
                            // SW=0 為過牌/跟注，SW>0 為加注
                            action_valid <= 1'b1;
                            action_type  <= (bet_amt == 10'd0) ? `ACT_CALL : `ACT_RAISE;
                            bet_wait_ack <= 1'b1; // 下個週期檢查 M5 回傳的 bet_equal/all_in

                            // 更新雙方表態旗標 (有人加注時，將對方表態紀錄清零)
                            if (bet_amt == 10'd0) begin
                                if (current_player == 1'b0) acted_p1 <= 1'b1;
                                else                        acted_p2 <= 1'b1;
                            end else begin
                                if (current_player == 1'b0) begin
                                    acted_p1 <= 1'b1;
                                    acted_p2 <= 1'b0;
                                end else begin
                                    acted_p2 <= 1'b1;
                                    acted_p1 <= 1'b0;
                                end
                            end
                        end
                    end else begin
                        bet_wait_ack <= 1'b0;

                        if (all_in) begin
                            eval_cnt        <= 3'd0;
                            eval_player_sel <= 1'b0;
                        end else if (acted_p1 && acted_p2 && bet_equal) begin
                            if (current_state == `S_RIVER) begin
                                eval_cnt        <= 3'd0;
                                eval_player_sel <= 1'b0;
                            end else begin
                                // 進入下一圈公牌 (翻牌後由非莊家先行動)
                                acted_p1       <= 1'b0;
                                acted_p2       <= 1'b0;
                                current_player <= ~dealer_flag;
                                case (current_state)
                                    `S_PREFLOP: return_stage <= `S_FLOP;
                                    `S_FLOP:    return_stage <= `S_TURN;
                                    `S_TURN:    return_stage <= `S_RIVER;
                                    default:    return_stage <= `S_RIVER;
                                endcase
                            end
                        end else begin
                            // 本輪未結束 -> 換另一位玩家，回到同一圈下注
                            current_player <= ~current_player;
                            return_stage   <= current_state;
                        end
                    end
                end

                `S_SHOWDOWN: begin
                    // 分時復用比牌管線 (先算 P1，等 3 週期後切 P2 並比較)
                    case (eval_cnt)
                        3'd0: begin
                            eval_player_sel <= 1'b0;
                            cmp_start       <= 1'b1;
                            eval_cnt        <= 3'd1;
                        end
                        3'd1, 3'd2: begin
                            eval_cnt <= eval_cnt + 3'd1;
                        end
                        3'd3: begin
                            eval_player_sel <= 1'b1;
                            eval_cnt        <= 3'd4;
                        end
                        3'd4: begin
                            cmp_start <= 1'b1;
                            eval_cnt  <= 3'd5;
                        end
                        3'd5: begin
                            if (cmp_done)
                                settle_step <= 2'd0;
                        end
                        default: eval_cnt <= 3'd0;
                    endcase
                end

                `S_SETTLE: begin
                    case (settle_step)
                        2'd0: begin
                            pot_settle_en <= 1'b1; // 通知 M5 發放底池獎金
                            settle_step   <= 2'd1;
                        end
                        2'd1: begin
                            settle_step <= 2'd2;   // 等 1 cycle 讓 M5 更新 game_over
                        end
                        2'd2: begin
                            if (!game_over && key_confirm_pulse) begin
                                new_hand_pulse <= 1'b1; // 開下一局
                                deal_start     <= 1'b1;
                                settle_step    <= 2'd0;
                            end
                        end
                        default: settle_step <= 2'd0;
                    endcase
                end

                `S_GAMEOVER: ;
                default:     ;
            endcase
        end
    end

endmodule