// ============================================================================
// File: poker_defs.vh
// Description: DE10-Lite 德州撲克 PVP 專題全組共用巨集定義
// ============================================================================
`ifndef POKER_DEFS_VH
`define POKER_DEFS_VH

// 1. 遊戲狀態編碼 (current_state[3:0])
`define S_IDLE        4'd0  // 等待開始
`define S_DEAL        4'd1  // 洗牌與發牌
`define S_PREFLOP     4'd2  // 翻牌前下注
`define S_TURN_SWITCH 4'd3  // PVP 換人過渡防偷看 (雙方蓋牌)
`define S_FLOP        4'd4  // 翻牌圈 (3 張公牌)
`define S_TURN        4'd5  // 轉牌圈 (4 張公牌)
`define S_RIVER       4'd6  // 河牌圈 (5 張公牌)
`define S_SHOWDOWN    4'd7  // 攤牌比大小
`define S_SETTLE      4'd8  // 底池獎金結算
`define S_GAMEOVER    4'd9  // 任一方破產，賽局結束

// 2. 玩家動作編碼 (action_type[1:0])
`define ACT_NONE      2'd0
`define ACT_FOLD      2'd1  // 棄牌 / 超時棄牌
`define ACT_CALL      2'd2  // 過牌 (Check) 或 跟注 (Call)
`define ACT_RAISE     2'd3  // 加注 (Raise)

// 3. 勝負編碼 (winner[1:0])
`define WIN_NONE      2'd0
`define WIN_P1        2'd1  // 玩家一獲勝
`define WIN_P2        2'd2  // 玩家二獲勝
`define WIN_TIE       2'd3  // 平手分池

`endif