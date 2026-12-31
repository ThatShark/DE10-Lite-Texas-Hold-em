# M1 ｜ 德州撲克主控狀態機 (`Main_Game_FSM`)

## 模組架構與設計重點

本模組為整個德州撲克對戰機台的 **控制路徑（Control Path）核心**，負責統籌 10 個遊戲狀態的流程跳轉、雙人行動權切換、PVP 防偷看換手過渡、與各子模組之間的單週期握手脈衝，以及攤牌階段的分時復用比牌控制。

### 1. 三段式 FSM 架構（3-Always-Block FSM）

為確保時序乾淨、無組合邏輯毛刺（Glitch）且易於維護與合成，本模組採用標準三段式狀態機設計：

* **第一段（循序邏輯 — 狀態暫存器）**：在 `clk` 上升緣將 `next_state` 寫入 `current_state`；非同步低態重置（`!rst_n`）時回到 `S_IDLE`。
* **第二段（組合邏輯 — 次態解碼）**：依據 `current_state`、玩家按鍵脈衝與 M3～M6 回授旗標決定 `next_state`。區塊開頭預設 `next_state = current_state`，並加上 `default: next_state = S_IDLE`，避免合成出 Latch 與異常狀態卡死。
* **第三段（循序邏輯 — 控制輸出與內部旗標）**：所有輸出皆為暫存器輸出（Registered Outputs）。每個時脈週期開頭預設將所有單週期脈衝（`new_hand_pulse`、`deal_start`、`cmp_start`、`pot_settle_en`、`turn_start`、`action_valid`、`action_type`）清零，確保每次事件觸發皆**精準維持 1 個 `clk` 週期**。

### 2. 內部控制暫存器規劃

| 暫存器名稱 | 位寬 | 功能說明 |
| :--- | :---: | :--- |
| `next_state` | `[3:0]` | 組合邏輯計算之次態 |
| `return_stage` | `[3:0]` | 記錄離開 `S_TURN_SWITCH` 後要返回的下注圈（`S_PREFLOP` / `S_FLOP` / `S_TURN` / `S_RIVER`），讓四個下注圈共用同一個蓋牌換手狀態 |
| `acted_p1`, `acted_p2` | 各 `1` | 記錄 P1、P2 在本下注圈是否已表態；若有人加注（`bet_amt > 0`），立即將對手旗標清零以要求重新表態 |
| `bet_wait_ack` | `1` | 發出 `action_valid` 後等待 M5 更新 `bet_equal` / `all_in` 的握手旗標 |
| `eval_cnt` | `[2:0]` | `S_SHOWDOWN` 分時復用比牌管線計數器（`0`～`5`），依序完成 P1 與 P2 牌型評分 |
| `settle_step` | `[1:0]` | `S_SETTLE` 三步結算計數器（`0`：發結算脈衝、`1`：等 M5 更新破產狀態、`2`：判破產或開下一局） |

---

## 程式邏輯原理與狀態轉移流程

### 1. 狀態轉移圖

```mermaid
stateDiagram-v2
    [*] --> S_IDLE : rst_n = 0
    S_IDLE --> S_DEAL : key_confirm_pulse
    S_DEAL --> S_SHOWDOWN : deal_done && all_in && bet_equal
    S_DEAL --> S_TURN_SWITCH : deal_done (一般開局)

    S_TURN_SWITCH --> S_PREFLOP : key_fold_pulse (return_stage)
    S_TURN_SWITCH --> S_FLOP : key_fold_pulse (return_stage)
    S_TURN_SWITCH --> S_TURN : key_fold_pulse (return_stage)
    S_TURN_SWITCH --> S_RIVER : key_fold_pulse (return_stage)

    S_PREFLOP --> S_SETTLE : key_fold_pulse || timeout_fold
    S_FLOP --> S_SETTLE : key_fold_pulse || timeout_fold
    S_TURN --> S_SETTLE : key_fold_pulse || timeout_fold
    S_RIVER --> S_SETTLE : key_fold_pulse || timeout_fold

    S_PREFLOP --> S_TURN_SWITCH : 換人或進 Flop
    S_FLOP --> S_TURN_SWITCH : 換人或進 Turn
    S_TURN --> S_TURN_SWITCH : 換人或進 River
    S_RIVER --> S_TURN_SWITCH : 本輪未結束 (換人)

    S_PREFLOP --> S_SHOWDOWN : all_in
    S_FLOP --> S_SHOWDOWN : all_in
    S_TURN --> S_SHOWDOWN : all_in
    S_RIVER --> S_SHOWDOWN : all_in || (雙方表態且 bet_equal)

    S_SHOWDOWN --> S_SETTLE : eval_cnt == 5 && cmp_done
    S_SETTLE --> S_GAMEOVER : settle_step == 2 && game_over
    S_SETTLE --> S_DEAL : settle_step == 2 && !game_over && key_confirm_pulse
    S_GAMEOVER --> S_GAMEOVER : 破產鎖定 (待硬體重置)
```

### 2. 核心控制原理說明

#### (1) 防偷看換手機制（`S_TURN_SWITCH` ＋ `return_stage`）
* 為避免同機雙人對戰時看到對方手牌，無論是剛發完牌（`S_DEAL`）、同一圈輪到對方行動，或進入下一圈公牌，FSM 都會先跳入 `S_TURN_SWITCH`，並把下一個要進入的下注圈存入 `return_stage`。
* 進入 `S_TURN_SWITCH` 後，M6 與 M7 會強制將雙方手牌蓋住；直到下一位玩家就位並按下 `KEY[0]`（`key_fold_pulse`），FSM 才跳轉至 `return_stage`，並同時送出單週期 `turn_start` 脈衝啟動 30 秒倒數計時。

#### (2) 雙人德州撲克（Heads-Up）先手規則
* **翻牌前（`S_PREFLOP`）**：發牌完成後設定 `current_player <= dealer_flag`，由莊家（小盲）率先行動。
* **翻牌後（`S_FLOP` / `S_TURN` / `S_RIVER`）**：每當上一圈收尾進入下一圈公牌時，清零 `acted_p1` 與 `acted_p2`，並設定 `current_player <= ~dealer_flag`，由非莊家（大盲）率先行動。

#### (3) 下注收斂與表態邏輯（`acted_p1` / `acted_p2` / `bet_wait_ack`）
在四個下注狀態中，動作分為兩拍處理：
1. **接收行動拍（`bet_wait_ack == 0`）**：
   * 若偵測到 `key_fold_pulse || timeout_fold`：立即送出 `action_valid <= 1`、`action_type <= ACT_FOLD`，初始化 `settle_step <= 0` 並直接跳轉 `S_SETTLE`。
   * 若偵測到 `key_confirm_pulse`：依 `bet_amt == 0` 判定為 `ACT_CALL`（過牌／跟注）或 `ACT_RAISE`（加注），送出 `action_valid <= 1` 並拉高 `bet_wait_ack <= 1`。同時更新表態旗標：
     * **Check / Call**：將當前行動者的 `acted` 旗標設為 `1`。
     * **Raise**：將當前行動者的 `acted` 設為 `1`，並將**對手**的 `acted` 清為 `0`，確保對手必須再次表態。
2. **回授判定拍（`bet_wait_ack == 1`）**：
   * 優先檢查 `all_in`：若為 `1`，跳過後續下注圈直接進入 `S_SHOWDOWN`（並初始化 `eval_cnt <= 0`、`eval_player_sel <= 0`）。
   * 其次檢查 `acted_p1 && acted_p2 && bet_equal`：表示雙方均已表態且本輪投入金額一致。若目前在 `S_RIVER`，進入 `S_SHOWDOWN`；否則將 `return_stage` 推進至下一圈並進入 `S_TURN_SWITCH`。
   * 否則本輪尚未結束：反相 `current_player <= ~current_player`，`return_stage <= current_state`，經 `S_TURN_SWITCH` 換對手行動。

#### (4) 盲注即 All-in 邊界處理
* 若短籌碼玩家在開局扣除盲注後已觸發 `all_in && bet_equal`，`S_DEAL` 在收到 `deal_done` 時會跳過所有下注圈，直接初始化比牌管線並轉入 `S_SHOWDOWN`。

#### (5) 攤牌分時復用比牌管線（`S_SHOWDOWN` ＋ `eval_cnt`）
為節省 FPGA 面積，全系統僅實作一套排序與比牌電路（M2 ＋ M3），由 M1 在 `S_SHOWDOWN` 中分時驅動：

| `eval_cnt` | M1 輸出動作 | M2 / M3 管線對應行為 |
| :---: | :--- | :--- |
| `0` | `eval_player_sel <= 0`，`cmp_start <= 1`，`eval_cnt <= 1` | Top MUX 切換為 P1（公牌 5 ＋ P1 手牌 2），啟動 M3 評分 P1 |
| `1`, `2` | `eval_cnt` 遞增 | 等待 M2 2-Stage Pipeline 穩定與 M3 鎖存 `p1_score` |
| `3` | `eval_player_sel <= 1`，`eval_cnt <= 4` | Top MUX 切換為 P2（公牌 5 ＋ P2 手牌 2） |
| `4` | `cmp_start <= 1`，`eval_cnt <= 5` | 啟動 M3 評分 P2 並與 `p1_score` 比較 |
| `5` | 等待 `cmp_done == 1` | M3 輸出 `winner` 與單週期 `cmp_done`，M1 歸零 `settle_step` 並跳轉 `S_SETTLE` |

#### (6) 三步底池結算與破產鎖定（`S_SETTLE` / `S_GAMEOVER`）
* `settle_step == 0`：拉高 `pot_settle_en <= 1` 一拍，通知 M5 分配底池獎金。
* `settle_step == 1`：空等 1 個時脈週期，讓 M5 完成籌碼更新並計算最新 `game_over` 狀態。
* `settle_step == 2`：若 `game_over == 1`，轉入 `S_GAMEOVER` 並永久鎖定至硬體重置（`rst_n`）；若無人破產，則停留在 `S_SETTLE` 展示結果，等待玩家按下 `KEY[1]`（`key_confirm_pulse`）後同步送出 `new_hand_pulse` 與 `deal_start` 開啟新局。

---

## 輸出編碼與其他模組（M2～M8 / Top）整合說明

### 1. 共用狀態與動作編碼（`poker_defs.vh`）

#### 遊戲狀態編碼 `current_state[3:0]`

| 巨集名稱 | 數值 | 階段說明 | 公牌翻開數（M7） | 手牌顯示（M6 / M7） |
| :--- | :---: | :--- | :---: | :--- |
| `S_IDLE` | `4'd0` | 待機等待開始 | 0 | 全蓋 |
| `S_DEAL` | `4'd1` | 洗牌與發牌 | 0 | 全蓋 |
| `S_PREFLOP` | `4'd2` | 翻牌前下注 | 0 | 僅行動者翻開 |
| `S_TURN_SWITCH` | `4'd3` | 換人過渡防偷看 | 維持當前 | 強制全蓋 |
| `S_FLOP` | `4'd4` | 翻牌圈下注 | 3 | 僅行動者翻開 |
| `S_TURN` | `4'd5` | 轉牌圈下注 | 4 | 僅行動者翻開 |
| `S_RIVER` | `4'd6` | 河牌圈下注 | 5 | 僅行動者翻開 |
| `S_SHOWDOWN` | `4'd7` | 攤牌比大小 | 5 | 雙方全開 |
| `S_SETTLE` | `4'd8` | 底池結算展示 | 攤牌全開／棄牌維持 | 攤牌全開／棄牌蓋牌 |
| `S_GAMEOVER` | `4'd9` | 任一方破產鎖定 | 同結算 | 同結算 |

#### 玩家動作與選擇編碼

| 訊號名稱 | 位寬 | 編碼說明 |
| :--- | :---: | :--- |
| `action_type` | `[1:0]` | `2'd0` (`ACT_NONE`)：無動作、`2'd1` (`ACT_FOLD`)：棄牌／超時、`2'd2` (`ACT_CALL`)：過牌／跟注、`2'd3` (`ACT_RAISE`)：加注 |
| `current_player` | `1` | `1'b0`：P1、`1'b1`：P2 |
| `eval_player_sel` | `1` | `1'b0`：評分 P1（公牌 ＋ P1 手牌）、`1'b1`：評分 P2（公牌 ＋ P2 手牌） |

### 2. 輸出控制訊號與接收模組對照

| 輸出訊號 | 型態 | 觸發時機 | 接收模組 | 整合用途 |
| :--- | :--- | :--- | :--- | :--- |
| `current_state[3:0]` | 準位保持 | 狀態轉移時更新 | M6, M7, M8 | 控制公牌翻開張數、防偷看遮罩、LED 燈號與 VGA 階段文字 |
| `current_player` | 準位保持 | 開局、換人、換圈時更新 | M5, M6, M8 | 指定扣款／棄牌對象、決定翻開哪一方手牌、驅動 `LEDR[9]`/`LEDR[0]` |
| `new_hand_pulse` | 1 clk 脈衝 | `S_IDLE` 或 `S_SETTLE` 開新局 | M5, M6 | M5 重置本局投入紀錄；M6 切換 `dealer_flag` 並拉高 `blind_deduct` |
| `deal_start` | 1 clk 脈衝 | 與 `new_hand_pulse` 同步 | M4 | 清空 52-bit 已發牌遮罩並開始抽出 9 張不重複牌 |
| `turn_start` | 1 clk 脈衝 | `S_TURN_SWITCH` 按下 `KEY[0]` | M6 | 重置並啟動 30 秒思考倒數計時器 |
| `action_valid` | 1 clk 脈衝 | 下注階段確認下注、棄牌或超時 | M5 | 搭配 `action_type`、`current_player`、`bet_amt` 更新籌碼與底池 |
| `action_type[1:0]` | 1 clk 有效 | 與 `action_valid` 同步 | M5 | 區分 `ACT_FOLD` / `ACT_CALL` / `ACT_RAISE` |
| `eval_player_sel` | 準位保持 | `S_SHOWDOWN` 分時切換 | Top MUX, M3 | 選擇進入 M2 的 7 張牌組，並指示 M3 鎖存 P1 或比較 P2 |
| `cmp_start` | 1 clk 脈衝 | `S_SHOWDOWN`（`eval_cnt` 0 與 4） | M3 | 觸發 M3 等待 M2 管線並鎖存評分／計算勝負 |
| `pot_settle_en` | 1 clk 脈衝 | `S_SETTLE`（`settle_step == 0`） | M5 | 依棄牌紀錄或 M3 `winner` 發放底池獎金並更新 `game_over` |

### 3. 各模組（M2～M8 與 Top）接線與協作細節

* **Top-Level (`poker`)**：
  * 正式 Top 以 50 MHz 除頻產生的 **12.5 MHz `game_clk`** 驅動 M1～M6，提供 M2/M3 組合路徑 80 ns 時序餘裕；並將 M8 於 50 MHz 產生的單週期 `key_fold_pulse`、`key_confirm_pulse` 與 `bet_amt` 透過 pending 暫存器跨頻對齊至 `game_clk`（`fold_req`、`confirm_req`、`confirmed_amt`）。
  * Top 透過 `eval_player_sel` 實作 7 張牌分時多工器送入 M2：
    ```verilog
    wire [11:0] hole = eval_player_sel ? cards_9[23:12] : cards_9[11:0];
    wire [41:0] eval_cards_7 = {cards_9[53:24], hole};
    ```
  * M1 實例化介面：
    ```verilog
    Main_Game_FSM m1 (
        .clk(game_clk), .rst_n(rst_n),
        .key_fold_pulse(fold_req), .key_confirm_pulse(confirm_req), .bet_amt(confirmed_amt),
        .deal_done(deal_done), .cmp_done(cmp_done),
        .bet_equal(bet_equal), .all_in(all_in), .game_over(game_over),
        .timeout_fold(timeout_fold), .dealer_flag(dealer_flag),
        .current_state(state), .current_player(player),
        .new_hand_pulse(new_hand), .deal_start(deal_start),
        .cmp_start(cmp_start), .eval_player_sel(eval_player_sel),
        .pot_settle_en(pot_settle_en), .turn_start(turn_start),
        .action_valid(action_valid), .action_type(action_type)
    );
    ```
* **M2 (`Card_Sorter_Pairs`) 與 M3 (`Flush_Straight_Cmp`)**：M2 固定延遲 2 拍；M3 收到 `cmp_start` 後會內部等待 2 個時脈週期再鎖存分數，使 P1 與 P2 的輸入牌組皆在管線輸出穩定後才被擷取，最後由 M3 回傳 `winner` 與單週期 `cmp_done`。
* **M4 (`Deck_Shuffle_Deal`)**：收到 `deal_start` 後由自由運轉 LFSR 抽出 9 張不重複牌，完成後拉高 `deal_done` 一拍讓 M1 離開 `S_DEAL`。
* **M5 (`Betting_Pot_Ctrl`)**：手動棄牌與超時棄牌在 M1 端統一透過 `action_valid` ＋ `ACT_FOLD` 通知 M5 鎖存對手勝出，後續再由 `pot_settle_en` 結算；一般攤牌則由 M5 直接讀取 M3 的 `winner`。
* **M6 (`Blind_Timer_Ctrl`)**：收到 `new_hand_pulse` 後翻轉 `dealer_flag` 並於下一拍輸出 `blind_deduct` 給 M5 扣盲注；收到 `turn_start` 才開始 30 秒倒數，歸零時回傳單週期 `timeout_fold` 給 M1。
* **M7 (`VGA_Card_Renderer`) 與 M8 (`UI_Board_IO_Ctrl`)**：讀取 `current_state` 與 `current_player` 繪製牌面、LED 與文字介面。由於棄牌不經 `S_SHOWDOWN`，M7 與 M8 均各自鎖存「本局曾進入 `S_SHOWDOWN`」旗標，用以區分攤牌結算與棄牌結算的顯示行為。

---

## 整合注意事項與待優化項目

依據全組整合驗證與其他模組 Design Log 之交叉檢查，列出以下實作細節供後續微調參考：

1. **M1 與 M5 下注回授取樣時序（詳見 [M5_Design_Log.md](M5_Design_Log.md)）**：
   * 目前 M1 在發出暫存器輸出 `action_valid <= 1` 的同一拍將 `bet_wait_ack <= 1`，下一個上升緣 M5 才取樣到 `action_valid` 並開始更新籌碼，而 M1 在同一上升緣即讀取 `bet_equal` 與 `all_in` 決定次態，可能讀到更新前的舊回授。若後續修正，可將 `bet_wait_ack` 改為等待 2 拍再判定轉態。
   * 目前任一方 `all_in == 1` 時即直接跳轉 `S_SHOWDOWN`；若屬於「主動加注至 All-in」且對手尚未回應，實務上應待對手跟注或棄牌後再攤牌（條件可收斂為 `all_in && bet_equal`）。
2. **`S_GAMEOVER` 重置方式**：
   * 破產鎖定後 FSM 僅接受 `rst_n` 解除；因 DE10-Lite 兩顆實體按鍵（`KEY[1:0]`）皆已作為遊戲操作鍵，正式 Top 目前採用開機 Power-On Reset（POR），若需免重燒重新開局，可於 Top 加入雙鍵長按觸發 `rst_n` 邏輯。
3. **`S_SHOWDOWN` 持續時間**：
   * `S_SHOWDOWN` 僅持續數個時脈週期即轉入 `S_SETTLE`，`LEDR[3]` 肉眼不可見屬正常現象，牌面與勝負文字皆於 `S_SETTLE` 期間持續顯示。
