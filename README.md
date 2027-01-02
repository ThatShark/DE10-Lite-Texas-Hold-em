# 基於 FPGA 之 VGA 視覺化德州撲克 PVP 對戰機台

本專案為數位系統實驗期末專題（DE10-Lite 組），以 **100% 純 Verilog RTL** 實作一套無 CPU 的雙人對戰（PVP）德州撲克機台，並整合板載按鈕、滑動開關、七段顯示器、LED 與進階 I/O（VGA 640×480 @ 60Hz 即時繪製）。

---

## 一、 系統核心設計規格

* **開發平台**：Intel DE10-Lite (MAX 10 FPGA)
* **時脈架構**：全系統單一 **50 MHz** 時脈（`clk`），VGA 繪圖以 25 MHz `pixel_enable` 訊號驅動，避免跨時脈域（CDC）問題。
* **顯示方式**：不使用 Frame Buffer，依掃描座標 `(h_cnt, v_cnt)` 搭配內部 M9K BRAM 點陣圖庫即時繪製。
* **牌型評估**：採用「排序網路 ＋ 13-bit 點數遮罩」直接抽取特徵，P1 與 P2 分時共用同一組評估電路。
* **極性統一**：DE10-Lite 實體按鍵（`KEY`）與七段顯示器（`HEX`）皆為 Active-low，統一由 **M8** 負責反相與去彈跳，內部模組一律使用正邏輯（`1` 代表有效／按下）。

---

## 二、 8 人模組分工表 (M1 – M8)

| 編號 | 組員 | 負責模組 (`*.v`) | 核心設計內容 | 難易度 | 獨立驗證方式 (Testbench / 上板) |
| :---: | :---: | :--- | :--- | :---: | :--- |
| **M1** | 組員 1 | `Main_Game_FSM` | 10 狀態流程控制、輪流行動權切換、握手訊號協調與比牌分時控制 | ★★★★☆ | 模擬完整回合跳轉、棄牌、超時、All-in 與破產鎖定 |
| **M2** | 組員 2 | `Card_Sorter_Pairs` | 2-Stage 7 輸入排序網路、鐵支/葫蘆/三條/兩對/一對與踢腳牌辨識 | ★★★★☆ | 輸入多組 7 張牌驗證排序與對子分類 |
| **M3** | 組員 3 | `Flush_Straight_Cmp` | 同花/順子（含 A-2-3-4-5）/同花順偵測、24-bit 分數編碼與比大小 | ★★★★☆ | 測試最小順、同花大於順子、平手等邊界條件 |
| **M4** | 組員 4 | `Deck_Shuffle_Deal` | 16-bit 自由運轉 LFSR ＋ 52-bit 已發牌遮罩，輸出 9 張不重複牌 | ★★★☆☆ | 連續模擬 100 局檢查遮罩精準亮 9 個 `1` |
| **M5** | 組員 5 | `Betting_Pot_Ctrl` | 籌碼與底池管理、All-in 限幅與退還、平手右移（`>>1`）分池 | ★★★☆☆ | 模擬多輪加注與平手，驗證籌碼總和守恆 |
| **M6** | 組員 6 | `Blind_Timer_Ctrl` | 莊家與大小盲注輪替、30 秒倒數計時（超時棄牌）、防偷看遮罩邏輯 | ★★★☆☆ | 驗證盲注切換、歸零觸發超時與 `TURN_SWITCH` 蓋牌 |
| **M7** | 組員 7 | `VGA_Card_Renderer` | 640×480 同步訊號、9 張牌座標 Hitbox、M9K 圖庫與三層圖層疊加 | ★★★★☆ | 固定 9 張假牌上板實測螢幕花色、點數與蓋牌顯示 |
| **M8** | 組員 8 | `UI_Board_IO_Ctrl` | 20ms 按鍵去彈跳、SW 解碼、Binary-to-BCD 七段/LED 與 VGA UI 文字層 | ★★★☆☆ | 實體上板驗證按鍵單週期脈衝與七段/VGA 數值同步 |

---

## 三、 全組共用編碼標準 (`poker_defs.vh`)

所有模組開頭皆須 `` `include "poker_defs.vh" ``，嚴格遵守以下位元定義：

### 1. 撲克牌 6-bit 編碼與 9 張牌匯流排 (`cards_9[53:0]`)
* **單張牌 6-bit**：
  * `[5:4]` **花色**：`2'b00` 黑桃、`2'b01` 紅心、`2'b10` 方塊、`2'b11` 梅花
  * `[3:0]` **點數**：`4'd2` ～ `4'd14`（`11`=J, `12`=Q, `13`=K, `14`=A；`4'd0` 為空牌）
* **9 張牌排列順序 (`cards_9[53:0]`)**：
  * `[5:0]`：P1 手牌 1 ｜ `[11:6]`：P1 手牌 2
  * `[17:12]`：P2 手牌 1 ｜ `[23:18]`：P2 手牌 2
  * `[53:24]`：中央公牌 5 張（每張 6-bit）

### 2. 共用常數巨集
```verilog
// 遊戲狀態編碼 (current_state[3:0])
`define S_IDLE        4'd0
`define S_DEAL        4'd1
`define S_PREFLOP     4'd2
`define S_TURN_SWITCH 4'd3  // PVP 換人過渡防偷看狀態
`define S_FLOP        4'd4
`define S_TURN        4'd5
`define S_RIVER       4'd6
`define S_SHOWDOWN    4'd7
`define S_SETTLE      4'd8
`define S_GAMEOVER    4'd9

// 玩家動作編碼 (action_type[1:0])
`define ACT_NONE      2'd0
`define ACT_FOLD      2'd1
`define ACT_CALL      2'd2  // 包含 Check / Call
`define ACT_RAISE     2'd3

// 勝負編碼 (winner[1:0])
`define WIN_NONE      2'd0
`define WIN_P1        2'd1
`define WIN_P2        2'd2
`define WIN_TIE       2'd3  // 平手分池
```

---

## 四、 各模組標準變數與 Port 接口定義

> **開發守則**：請勿擅自更改以下訊號名稱與 Bit 寬度；若需微調請先於組內同步並更新本文件。

### M1. `Main_Game_FSM`（組員 1：主控狀態機）
| 方向 | 變數名稱 | 寬度 | 來源 / 去向 | 功能說明 |
| :---: | :--- | :---: | :--- | :--- |
| `input` | `clk` | 1 | Top | 50 MHz 系統時脈 |
| `input` | `rst_n` | 1 | Top | Active-low 系統重置 |
| `input` | `key_fold_pulse` | 1 | M8 | `KEY[0]` 去彈跳單週期脈衝（棄牌 / 換人確認） |
| `input` | `key_confirm_pulse` | 1 | M8 | `KEY[1]` 去彈跳單週期脈衝（確認下注） |
| `input` | `bet_amt` | `[9:0]` | M8 | `SW[9:0]` 加注額（`0`=Check/Call, `>0`=Raise） |
| `input` | `deal_done` | 1 | M4 | 發牌完成通知 |
| `input` | `cmp_done` | 1 | M3 | 雙方比牌完成通知 |
| `input` | `bet_equal` | 1 | M5 | 雙方本輪下注額一致 |
| `input` | `all_in` | 1 | M5 | 任一方 All-in |
| `input` | `game_over` | 1 | M5 | 任一方籌碼歸零（破產） |
| `input` | `timeout_fold` | 1 | M6 | 30 秒倒數歸零強制棄牌 |
| `input` | `dealer_flag` | 1 | M6 | `0`=P1 為莊家、`1`=P2 為莊家 |
| `output` | `current_state` | `[3:0]` | M6, M7, M8 | 當前遊戲階段（見 `poker_defs.vh`） |
| `output` | `current_player` | 1 | M5, M6, M8 | 當前行動玩家（`0`=P1, `1`=P2） |
| `output` | `new_hand_pulse` | 1 | M5, M6 | 新局開始單週期脈衝 |
| `output` | `deal_start` | 1 | M4 | 觸發發牌單週期脈衝 |
| `output` | `cmp_start` | 1 | M3 | 觸發比牌計算 |
| `output` | `eval_player_sel` | 1 | Top, M3 | 分時復用比牌選擇（`0`=算 P1, `1`=算 P2） |
| `output` | `pot_settle_en` | 1 | M5 | 觸發底池獎金結算 |
| `output` | `turn_start` | 1 | M6 | 重置 30 秒倒數計時 |
| `output` | `action_valid` | 1 | M5 | 玩家行動有效脈衝 |
| `output` | `action_type` | `[1:0]` | M5 | 玩家動作類型（`ACT_FOLD` / `CALL` / `RAISE`） |

---

### M2. `Card_Sorter_Pairs`（組員 2：排序與對子判斷）
| 方向 | 變數名稱 | 寬度 | 來源 / 去向 | 功能說明 |
| :---: | :--- | :---: | :--- | :--- |
| `input` | `clk` | 1 | Top | 50 MHz 系統時脈 |
| `input` | `rst_n` | 1 | Top | Active-low 重置 |
| `input` | `cards_7_in` | `[41:0]` | Top MUX | 7 張 × 6-bit（公牌 5 張 ＋ 當前評分玩家手牌 2 張） |
| `output` | `sorted_cards_7` | `[41:0]` | M3 | 依點數由大到小排序後的 7 張牌 |
| `output` | `pair_type` | `[2:0]` | M3 | `0`:高牌, `1`:一對, `2`:兩對, `3`:三條, `4`:葫蘆, `5`:鐵支 |
| `output` | `main_rank` | `[3:0]` | M3 | 最大對子／三條／鐵支之點數（2～14） |
| `output` | `kickers` | `[19:0]` | M3 | 依序排列之 5 張踢腳牌點數（5 × 4-bit） |

---

### M3. `Flush_Straight_Cmp`（組員 3：順花與比大小）
| 方向 | 變數名稱 | 寬度 | 來源 / 去向 | 功能說明 |
| :---: | :--- | :---: | :--- | :--- |
| `input` | `clk` | 1 | Top | 50 MHz 系統時脈 |
| `input` | `rst_n` | 1 | Top | Active-low 重置 |
| `input` | `cmp_start` | 1 | M1 | 開始計算與鎖存分數 |
| `input` | `eval_player_sel` | 1 | M1 | `0`=鎖存至 P1 分數暫存器, `1`=鎖存至 P2 並比較 |
| `input` | `sorted_cards_7` | `[41:0]` | M2 | 已排序之 7 張牌 |
| `input` | `pair_type` | `[2:0]` | M2 | 對子類牌型代碼 |
| `input` | `main_rank` | `[3:0]` | M2 | 主牌型點數 |
| `input` | `kickers` | `[19:0]` | M2 | 踢腳牌點數 |
| `output` | `winner` | `[1:0]` | M1, M5, M8 | 勝負結果（`WIN_P1` / `WIN_P2` / `WIN_TIE`） |
| `output` | `cmp_done` | 1 | M1 | 比牌完成單週期脈衝 |

---

### M4. `Deck_Shuffle_Deal`（組員 4：洗牌與無重複發牌）
| 方向 | 變數名稱 | 寬度 | 來源 / 去向 | 功能說明 |
| :---: | :--- | :---: | :--- | :--- |
| `input` | `clk` | 1 | Top | 50 MHz 系統時脈（驅動自由運轉 LFSR） |
| `input` | `rst_n` | 1 | Top | Active-low 重置（僅上電時重置 LFSR 種子） |
| `input` | `deal_start` | 1 | M1 | 開始新局發牌（清空 52-bit 遮罩，不重置 LFSR） |
| `output` | `cards_9_out` | `[53:0]` | Top MUX, M7 | 9 張不重複 6-bit 撲克牌資料 |
| `output` | `deal_done` | 1 | M1 | 發滿 9 張牌後拉高 1 個週期 |

---

### M5. `Betting_Pot_Ctrl`（組員 5：下注與籌碼結算）
| 方向 | 變數名稱 | 寬度 | 來源 / 去向 | 功能說明 |
| :---: | :--- | :---: | :--- | :--- |
| `input` | `clk` | 1 | Top | 50 MHz 系統時脈 |
| `input` | `rst_n` | 1 | Top | Active-low 重置（恢復雙方初始籌碼） |
| `input` | `new_hand_pulse` | 1 | M1 | 新局開始，重置本輪下注額 |
| `input` | `current_player` | 1 | M1 | `0`=P1, `1`=P2 |
| `input` | `action_valid` | 1 | M1 | 行動有效脈衝 |
| `input` | `action_type` | `[1:0]` | M1 | `ACT_FOLD` / `ACT_CALL` / `ACT_RAISE` |
| `input` | `bet_amt` | `[9:0]` | M8 | 加注金額 |
| `input` | `blind_deduct` | 1 | M6 | 開局扣除大小盲注脈衝 |
| `input` | `dealer_flag` | 1 | M6 | 決定誰扣小盲／大盲 |
| `input` | `winner` | `[1:0]` | M3 | 勝負結果（平手執行 `>>1` 分池） |
| `input` | `pot_settle_en` | 1 | M1 | 執行底池獎金發放 |
| `output` | `p1_chips` | `[9:0]` | M8 | P1 剩餘籌碼（0～999） |
| `output` | `p2_chips` | `[9:0]` | M8 | P2 剩餘籌碼（0～999） |
| `output` | `pot_val` | `[9:0]` | M8 | 底池總籌碼（0～999） |
| `output` | `bet_equal` | 1 | M1 | 雙方本輪下注額相同 |
| `output` | `all_in` | 1 | M1 | 任一方籌碼歸零且底池進行中 |
| `output` | `game_over` | 1 | M1 | 結算後任一方破產 |

---

### M6. `Blind_Timer_Ctrl`（組員 6：盲注、倒數計時與防偷看遮罩）
| 方向 | 變數名稱 | 寬度 | 來源 / 去向 | 功能說明 |
| :---: | :--- | :---: | :--- | :--- |
| `input` | `clk` | 1 | Top | 50 MHz 系統時脈 |
| `input` | `rst_n` | 1 | Top | Active-low 重置 |
| `input` | `new_hand_pulse` | 1 | M1 | 每局開始切換莊家並觸發盲注扣除 |
| `input` | `turn_start` | 1 | M1 | 換人時重置 30 秒倒數 |
| `input` | `current_state` | `[3:0]` | M1 | 判斷 `S_TURN_SWITCH` 與 `S_SHOWDOWN` |
| `input` | `current_player` | 1 | M1 | `0`=P1, `1`=P2 |
| `input` | `peek_sw` | 1 | M8 | `SW[8]` Demo 強制透視開關 |
| `output` | `dealer_flag` | 1 | M1, M5 | `0`=P1 為莊家(小盲), `1`=P2 為莊家(小盲) |
| `output` | `blind_deduct` | 1 | M5 | 通知 M5 扣除盲注之單週期脈衝 |
| `output` | `timer_sec` | `[4:0]` | M8 | 剩餘思考秒數（0～30） |
| `output` | `timeout_fold` | 1 | M1 | 倒數歸零時發出強制棄牌脈衝 |
| `output` | `p1_show` | 1 | M7 | `1`=VGA 翻開 P1 手牌, `0`=蓋牌 |
| `output` | `p2_show` | 1 | M7 | `1`=VGA 翻開 P2 手牌, `0`=蓋牌 |

---

### M7. `VGA_Card_Renderer`（組員 7：VGA 同步與撲克牌繪製）
| 方向 | 變數名稱 | 寬度 | 來源 / 去向 | 功能說明 |
| :---: | :--- | :---: | :--- | :--- |
| `input` | `clk` | 1 | Top | 50 MHz 系統時脈 |
| `input` | `pixel_enable` | 1 | Top | 25 MHz 像素致能訊號（每 2 個 50MHz 週期拉高 1 次） |
| `input` | `rst_n` | 1 | Top | Active-low 重置 |
| `input` | `cards_9_in` | `[53:0]` | M4 | 9 張牌 6-bit 編碼 |
| `input` | `current_state` | `[3:0]` | M1 | 決定中央公牌翻開張數（0 / 3 / 4 / 5 張） |
| `input` | `p1_show` | 1 | M6 | P1 手牌正面／牌背顯示控制 |
| `input` | `p2_show` | 1 | M6 | P2 手牌正面／牌背顯示控制 |
| `input` | `ui_rgb` | `[11:0]` | M8 | UI 文字圖層顏色 `{R[3:0], G[3:0], B[3:0]}` |
| `input` | `ui_en` | 1 | M8 | `1`=優先顯示 UI 圖層, `0`=顯示牌桌與撲克牌 |
| `output` | `vga_r`, `vga_g`, `vga_b` | 各 `[3:0]` | Pin | 輸出至 DE10-Lite VGA 12-bit 色彩腳位 |
| `output` | `vga_hs`, `vga_vs` | 各 1 | Pin | 640×480 @ 60Hz 水平／垂直同步訊號 |
| `output` | `h_cnt`, `v_cnt` | 各 `[9:0]` | M8 | 當前掃描座標（X: 0～799, Y: 0～524） |

---

### M8. `UI_Board_IO_Ctrl`（組員 8：按鍵去彈跳與板載 I/O 整合）
| 方向 | 變數名稱 | 寬度 | 來源 / 去向 | 功能說明 |
| :---: | :--- | :---: | :--- | :--- |
| `input` | `clk` | 1 | Top | 50 MHz 系統時脈 |
| `input` | `pixel_enable` | 1 | Top | 25 MHz 像素致能訊號（同步 VGA UI ROM） |
| `input` | `rst_n` | 1 | Top | Active-low 重置 |
| `input` | `key_raw` | `[1:0]` | Pin | DE10-Lite 實體按鈕 `KEY[1:0]`（按下為 `0`） |
| `input` | `sw_raw` | `[9:0]` | Pin | DE10-Lite 實體滑動開關 `SW[9:0]` |
| `input` | `p1_chips`, `p2_chips`, `pot_val` | 各 `[9:0]` | M5 | 雙方剩餘籌碼與底池金額 |
| `input` | `timer_sec` | `[4:0]` | M6 | 剩餘倒數秒數 |
| `input` | `current_state` | `[3:0]` | M1 | 當前遊戲階段（顯示換人提示／勝負字樣） |
| `input` | `current_player` | 1 | M1 | 當前行動玩家（驅動 `LEDR` 與 VGA 指標） |
| `input` | `winner` | `[1:0]` | M3 | 勝負結果 |
| `input` | `h_cnt`, `v_cnt` | 各 `[9:0]` | M7 | VGA 當前掃描座標 |
| `output` | `key_fold_pulse` | 1 | M1 | `KEY[0]` 去彈跳後單週期正脈衝 |
| `output` | `key_confirm_pulse` | 1 | M1 | `KEY[1]` 去彈跳後單週期正脈衝 |
| `output` | `bet_amt` | `[9:0]` | M1, M5 | `SW[9:0]` 加注籌碼金額 |
| `output` | `peek_sw` | 1 | M6 | `SW[8]` 透視模式開關 |
| `output` | `hex0` ～ `hex5` | 各 `[6:0]` | Pin | 七段顯示器（Active-low，左 P1 / 中 Pot / 右 P2） |
| `output` | `ledr` | `[9:0]` | Pin | 行動權（`LEDR[9]`, `LEDR[0]`）與回合階段燈號 |
| `output` | `ui_rgb` | `[11:0]` | M7 | VGA 文字／數字圖層顏色 |
| `output` | `ui_en` | 1 | M7 | VGA 文字／數字圖層有效旗標 |

---

## 五、 Top-Level 整合與 Git 協作規範

1. **Top-Level 分時比牌多工器**：
   ```verilog
   wire [41:0] eval_cards_7 = (eval_player_sel == 1'b0)
                            ? {cards_9_out[53:24], cards_9_out[11:0]}   // 公牌 5 張 + P1 手牌 2 張
                            : {cards_9_out[53:24], cards_9_out[23:12]}; // 公牌 5 張 + P2 手牌 2 張
   ```
2. **Git Branch 與 Commit 規範**：
   * 每位組員請於自己的獨立分支開發（命名格式：`feat/m1-fsm` ～ `feat/m8-io`）。
   * 每個模組須附上對應的獨立測試檔（`*_tb.v`），並在開發過程中**持續分次 Commit**，禁止於期末一次上傳。
   * 請於每次重大架構或 RTL 實作取捨時記錄至 Design Log，以利期末 Q&A 說明。
