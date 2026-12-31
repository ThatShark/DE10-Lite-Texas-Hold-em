# M8 ｜ 按鍵去彈跳與板載 I/O 整合 (`UI_Board_IO_Ctrl`)

## 模組架構

M8 是遊戲邏輯與實體板子之間的介面，分成六段：

| 段落 | 輸入 | 輸出 | 做法 |
| :--- | :--- | :--- | :--- |
| 1. 按鍵 | `key_raw` | `key_fold_pulse`, `key_confirm_pulse` | 兩級同步器 + 20 ms 計數器 + 按下邊緣脈衝 |
| 2. 開關 | `sw_raw` | `bet_amt`, `peek_sw` | 兩級同步器 + `SW[8]` 歸屬判斷 |
| 3. BCD | 籌碼、Pot、加注額、秒數 | 內部數字暫存器 | 組合式 double dabble，結果存入暫存器 |
| 4. 七段 | 數字暫存器 | `hex0`～`hex5` | 兩頁輪播，每頁 2 秒 |
| 5. LED | `current_state`, `current_player` | `ledr` | 直接解碼 |
| 6. VGA 文字 | 數字暫存器、狀態、`h_cnt`/`v_cnt` | `ui_rgb`, `ui_en` | 40×15 文字格 + 字型 ROM |

Port 名稱與位寬完全依照 README，只多了兩個有預設值的參數（`DEBOUNCE_CYCLES`、`HEX_PAGE_CYCLES`），模擬時縮短用，整合時不必設定。

---

## RTL 取捨

### 1. 去彈跳：連續穩定 20 ms 才承認

- 輸入必須連續 1,000,000 拍（20 ms @ 50 MHz）都與目前穩定值不同才會改變，中途彈回就歸零重數。代價是每個按鍵 20-bit 計數器和 20 ms 延遲，玩家感覺不到。
- 這一局特別需要它：`S_TURN_SWITCH` 用 `KEY[0]` 確認就位，進入下注階段後 `KEY[0]` 變成棄牌。只要多出一個脈衝，玩家一就位就會直接棄牌。
- DE10-Lite 的按鍵有施密特觸發，能濾掉緩慢邊緣上的雜訊。接點真正的開合彈跳仍可能是完整的高低準位變化，所以保留數位去彈跳。
- 脈衝只在「放開 → 按下」時送出，長按與放開都不會再送。
- 重置初值是「按著」而不是「放開」。重置期間若手還壓在鍵上，放開重置後不會誤送脈衝。

### 2. 開關只同步、不去彈跳

`bet_amt` 只在 `KEY[1]` 的脈衝時被 M1、M5 使用，而那個脈衝本身已經過 20 ms，開關早就穩定了。每個開關只用兩級同步器避免亞穩態。

### 3. `SW[8]` 的衝突（需要全組知道）

README 原本的加注額是 `SW[5:0]`，12/23 改成 `SW[9:0]` 之後，`SW[8]` 同時代表加注 256 和透視開關。照字面直接接線會有兩個問題：加注 256～511 會讓螢幕翻開對手的牌；開著透視時按過牌會變成加注 256。

做法是用一個暫存器 `sw8_is_peek` 記住「這次撥上去算誰的」：

| 撥上 `SW[8]` 的時機 | 歸屬 | 維持到 |
| :--- | :--- | :--- |
| 下注階段（Preflop / Flop / Turn / River） | 加注額的 256 | 撥下來 |
| 其他階段（待機、換人、結算） | 透視，此時不計入加注額 | 撥下來 |

下注時加注額仍是完整的 `SW[9:0]`。透視開啟時螢幕會顯示紅色 `PEEK MODE`。若組內決定改用其他腳位或照字面接線，只要改 `peek_sw`、`bet_amt` 這兩行 `assign`。

### 4. Binary-to-BCD：double dabble，不用除法

| 做法（10-bit 轉 4 位數） | 4-input LUT | 邏輯層數 |
| :--- | :---: | :---: |
| double dabble（採用） | 42 | 6 |
| `/ 100`、`/ 10`、`% 10` | 523 | 43 |

以上是用 Yosys 對兩種寫法各自合成的估計值。double dabble 只有「≥5 加 3」與移位，迴圈在合成時展開成純組合電路。五個數值各用一份而不是分時共用，因為每份很小，省下的面積不值得多寫一套控制。

七段與 VGA 讀的是同一組數字暫存器，兩邊數值必定相同。

### 5. 七段分兩頁輪播

六個位數放不下三個三位數。每個數值只給兩位的話，499 會變成 `99` 或 `49`，和 VGA 對不起來。因此改成每 2 秒換頁，位置仍維持左 P1、中 Pot、右 P2：

```
第 1 頁  [4][9][4] [4][8][9]    HEX5-3 = P1，HEX2-0 = P2
第 2 頁  [ ][-][ ] [1][5][-]    HEX3-1 = Pot，兩側的 - 表示底池頁
```

### 6. LED

`LEDR[9]` 是 P1 行動、`LEDR[0]` 是 P2 行動，換人階段會先亮下一位玩家。中間由左到右是 `[8]` 換人、`[7]` Preflop、`[6]` Flop、`[5]` Turn、`[4]` River、`[3]` 攤牌、`[2]` 結算、`[1]` 破產。待機與發牌時全滅。M1 的攤牌只有幾個時脈週期，所以 `LEDR[3]` 肉眼看不到是正常的。

### 7. VGA 文字：文字格 + 字型 ROM，不存整張畫面

- 每格 16×32 像素（8×16 字型放大兩倍），欄、列、字型座標都直接取 `h_cnt`、`v_cnt` 的位元，沒有乘除法。
- 字型 `m8_font.mem` 是自己畫的 64 字 × 16 列 × 8 點，共 8192 bits，用 1 個 M9K。每行 8 個 0/1 就是一列像素，第 `ASCII[5:0] × 16 + 1` 行開始是該字元（例如 `A` 在第 17 行），可以直接用文字編輯器修改。
- 時序對齊 M7。`h_cnt` 每兩拍前進一次，中間那一拍正好給同步 ROM 讀取：

| 上升緣 | `pixel_enable` | M7 | M8 |
| :---: | :---: | :--- | :--- |
| E0 | 1 | `h_cnt` 變成 x | |
| E1 | 0 | 不變 | 讀出 x 所在的字型列 |
| E2 | 1 | 取樣 `ui_en`/`ui_rgb`，畫出 x，`h_cnt` 變成 x+1 | |

- 「選出整列文字」先存一級暫存器，再「從中選一個字」，把長路徑切成兩段。晚的這一拍落在每個區塊開頭的空白格，畫面不受影響。
- 文字只畫筆畫，背景透明。所有文字都避開 M7 的牌與外框。

### 8. 棄牌時的勝方由 M8 自己判斷

棄牌與超時不經過攤牌，M3 的 `winner` 仍是上一局的值（M5 的 Design Log 也提到這點）。M8 用 `showdown_seen` 記錄本局有沒有進過 `S_SHOWDOWN`：有的話用 `winner`，沒有的話勝方就是 `current_player` 的對手。這樣 Top 不需要額外接線。

---

## 整合說明

```verilog
UI_Board_IO_Ctrl m8 (
    .clk(clk), .pixel_enable(pixel_enable), .rst_n(rst_n),
    .key_raw(KEY), .sw_raw(SW),
    .p1_chips(p1_chips), .p2_chips(p2_chips), .pot_val(pot_val),
    .timer_sec(timer_sec), .current_state(current_state),
    .current_player(current_player), .winner(winner),
    .h_cnt(h_cnt), .v_cnt(v_cnt),
    .key_fold_pulse(key_fold_pulse), .key_confirm_pulse(key_confirm_pulse),
    .bet_amt(bet_amt), .peek_sw(peek_sw),
    .hex0(HEX0), .hex1(HEX1), .hex2(HEX2), .hex3(HEX3), .hex4(HEX4), .hex5(HEX5),
    .ledr(LEDR), .ui_rgb(ui_rgb), .ui_en(ui_en)
);
```

正式專案加入 `UI_Board_IO_Ctrl.v`，並把 `m8_font.mem` 放在 Quartus 專案根目錄。M7 要求的 `INTERNAL_FLASH_UPDATE_MODE "SINGLE IMAGE WITH ERAM"` 對 M8 的字型 ROM 同樣需要。HEX、LEDR、KEY、SW 的腳位可從 `M8_Demo.qsf` 複製。

需要和組員確認的事：

1. **全組**：`SW[8]` 的歸屬規則（見取捨 3）。
2. **組長（Top）**：兩顆按鍵和十個開關都已被遊戲用掉，`rst_n` 沒有實體按鍵可接，而 M1 的 `S_GAMEOVER` 只能靠重置離開。例如可以在 Top 做「兩鍵同按 2 秒觸發重置」。
3. **M3**：`winner` 在比牌完成後要保持到下一次比牌，M8 在整個結算畫面都會讀它。

---

## 上板測試

開啟 `M8_Demo.qpf`，編譯後燒錄 `output_files/M8_Demo.sof`。這個 Demo 只用到 M8 和 M7，不是正式 Top。載入後會自動重置。

| 步驟 | 操作 | 預期結果 |
| :---: | :--- | :--- |
| 1 | 不按任何鍵 | VGA 顯示 `PRESS KEY1 TO START`，七段輪流顯示 `499499` 與 `-  0-` |
| 2 | 按 KEY1 兩次 | 每按一次只前進一個狀態，第二次後 `LEDR[7]`、`LEDR[9]` 亮，顯示 `PRE-FLOP` |
| 3 | 按住 KEY1 不放 | 只前進一次 |
| 4 | 連按 KEY0 | 每按一次，行動玩家與 `LEDR[9]`/`LEDR[0]` 切換一次 |
| 5 | 下注階段撥 SW 為 100 後按 KEY1 | 按之前顯示 `RAISE 100`，按之後籌碼少 100、Pot 多 100，七段與 VGA 相同 |
| 6 | 下注階段撥上 `SW[8]` | 顯示 `RAISE 256`，不出現 `PEEK MODE` |
| 7 | 待機時撥上 `SW[8]`，再進入下注階段 | 顯示 `PEEK MODE`，雙方手牌都翻開，動作顯示 `CHECK/CALL` |

---

## 驗證紀錄

| 項目 | 狀態 |
| :--- | :--- |
| 獨立測試 `UI_Board_IO_Ctrl_tb`（Icarus Verilog 12） | 通過 |
| 整合測試 `M8_Integration_tb`，接真正的 M1、M4、M5、M7（Icarus 12、Verilator 5.020） | 通過 |
| 在 M8 植入 15 種錯誤，確認獨立測試會失敗 | 15 種都抓到 |
| 合成檢查（Yosys 0.33）：無 latch，約 880 個 4-input LUT、270 個暫存器、1 塊 8192-bit ROM | 估計值 |
| ModelSim 模擬 | 尚未執行 |
| Quartus 編譯、時序與實際資源用量 | 尚未執行 |
| 實體上板 | 尚未執行 |

- 獨立測試涵蓋：帶彈跳的按下與放開、長按、短雜訊、重置期間按住；1024 種開關組合與 `SW[8]` 歸屬；0～999 的七段輸出；10 個狀態 × 2 位玩家的 LED；以 M7 的時序逐點讀回 VGA 文字並比對字型。
- 整合測試從帶彈跳的實體按鍵開始，走完開局、就位、加注 300、攤牌、棄牌兩局，最後比對 M7 輸出到 VGA 腳位的像素。M3、M6 尚未完成，測試檔裡用最小行為模型代替。

ModelSim 執行方式（工作目錄切到專案根目錄）：

```tcl
do run_m8.do
```

```tcl
vlog +incdir+. UI_Board_IO_Ctrl.v VGA_Card_Renderer.v Main_Game_FSM.v M4_LSFR.v Betting_Pot_Ctrl.v M8_Integration_tb.v
vsim work.M8_Integration_tb
run -all
```

整合測試在 `vsim` 後面加上 `+ppm` 會輸出每個檢查點的畫面圖檔。
