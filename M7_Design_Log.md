# M7 ｜ VGA 牌桌與撲克牌

M7 每次決定螢幕上一個像素的顏色。M4 給牌，M1 給遊戲階段，M6 決定誰能看手牌，M8 在同一個座標上加文字。發牌、比大小和籌碼計算都由其他模組處理。

## 接到全組 Top

正式專案加入 `VGA_Card_Renderer.v`，把 `m7_glyphs.mem` 放在專案根目錄，並讓編譯器找得到共用的 `poker_defs.vh`。M8 也需要自己的 `m8_font.mem`。MAX 10 的初始化 ROM 設定沿用 `M8_Demo.qsf` 裡的 `SINGLE IMAGE WITH ERAM`。

```verilog
// Top 只產生一份 pixel_enable，M7、M8 同時使用。clk 為 50 MHz。
reg pixel_enable;
always @(posedge clk or negedge rst_n)
    if (!rst_n) pixel_enable <= 1'b0;
    else        pixel_enable <= ~pixel_enable;

wire [9:0] h_cnt, v_cnt;
wire [11:0] ui_rgb;
wire ui_en;
VGA_Card_Renderer m7 (
    .clk(clk), .pixel_enable(pixel_enable), .rst_n(rst_n),
    .cards_9_in(cards_9_out), .current_state(current_state),
    .p1_show(p1_show), .p2_show(p2_show),
    .ui_rgb(ui_rgb), .ui_en(ui_en), .h_cnt(h_cnt), .v_cnt(v_cnt),
    .vga_r(VGA_R), .vga_g(VGA_G), .vga_b(VGA_B),
    .vga_hs(VGA_HS), .vga_vs(VGA_VS)
);
```

| 連線 | 怎麼用 |
|---|---|
| M4 → M7 | `cards_9_out[53:0]` 每 6 位一張。由低到高依序為 P1 兩張、P2 兩張、公牌五張。每張的 [5:4] 是花色、[3:0] 是點數，2～14 有效。 |
| M1 → M7 | `current_state` 讓 PREFLOP、FLOP、TURN、RIVER 分別翻開 0、3、4、5 張。IDLE、DEAL 畫空槽。 |
| M6 → M7 | 下注時讀 `p1_show`、`p2_show`。換人強制蓋住兩手，公牌維持上一圈。透視開關由 M8 經 M6 處理。 |
| M7 ↔ M8 | M7 輸出待畫的 `h_cnt`、`v_cnt`。M8 回傳 `ui_en` 和 `ui_rgb`。可視區先畫桌面，再疊牌，最後疊文字。消隱區一律黑色。 |

## 一個像素怎麼畫

1. 每行掃 800 點，每幀 525 行。左上 640×480 可見。HS 在 x=656～751 拉低，VS 在 y=490～491 拉低。25 MHz ÷ 800 ÷ 525 約 59.52 Hz。
2. 每張牌 64×96。P1 在下方 y=336，P2 在上方 y=48，兩排的 x 都是 248、328。公牌 y=192，x 為 128、208、288、368、448。
3. 例如 (280, 346) 落在 P1 第一張，減去左上角 (248, 336) 得到牌內座標 (32, 10)。從 `cards_9_in[5:0]` 取牌。若編碼是 `6'h0e`，就是黑桃 A。可見時查 A 的點陣，蓋牌時只畫藍色格紋。
4. `pixel_enable=0` 的上升緣讓 M7 和 M8 各讀一次同步 ROM。下一拍 `pixel_enable=1` 時一起送出這一點的 RGB、HS、VS，座標再往前走。用同一個 50 MHz 時脈即可。
5. 字庫每個圖案 16×16，最高位在左。點數用圖案 2～14 的第 4～11 列，放大 4 倍。黑桃、紅心、方塊、梅花依序為圖案 16～19，放大 2 倍。

## 為什麼要記住上一圈

M1 可能只在 SHOWDOWN 停幾個時脈，螢幕還來不及掃完一幀就已進入 SETTLE。M7 每拍記錄最近的遊戲階段，正常攤牌後的結算和 GAMEOVER 會繼續亮出九張牌。若在 FLOP 棄牌，結算時雙方手牌都蓋住，公牌仍只有三張。下一局 DEAL 清除上局記錄。

舊版在新階段的第一個輸出點可能還讀到前一拍的公牌數。新版只有換人和結算（含 GAMEOVER）才回看記錄，其餘時間直接解碼 M1。實體換人仍要等螢幕刷新完畢。

## 驗證與上板

在專案根目錄執行，讓兩份 ROM 都能用相對路徑載入。

```sh
iverilog -g2005 -s VGA_Card_Renderer_tb -o m7.vvp VGA_Card_Renderer.v VGA_Card_Renderer_tb.v
vvp m7.vvp
iverilog -g2005 -s M8_Integration_tb -o ui.vvp UI_Board_IO_Ctrl.v VGA_Card_Renderer.v Main_Game_FSM.v M4_LSFR.v Betting_Pot_Ctrl.v M8_Integration_tb.v
vvp ui.vvp
```

若使用 ModelSim，可直接在 Transcript 執行以下指令。本機 ModelSim 啟動時遇到 DLL 錯誤，本次模擬使用 Icarus Verilog。

```tcl
if {![file isdirectory work]} {vlib work}
vlog +incdir+. VGA_Card_Renderer.v VGA_Card_Renderer_tb.v
vsim work.VGA_Card_Renderer_tb
run -all
```

- Icarus Verilog 12 兩項皆通過。第一項檢查 800×525 全幀、換人與結算、翻牌首點、九個位置和 52 種牌面。第二項檢查按鍵、籌碼、狀態與最終 VGA 文字，這份 M8 測試以行為模型代替 M3、M6。
- 上板共用 `M8_Demo.qpf`，內含固定九張牌。SW 全下，按兩次 KEY1 進入翻牌前，KEY0 可切換玩家。繼續按 KEY1 依序看換人、翻牌、轉牌、河牌、攤牌與結算。Demo 只接 M7、M8，正式 Top 由組內整合。
- Quartus Prime Lite 18.1 編譯共用 Demo 通過，0 errors、9 warnings。M7 使用 1 顆 M9K（8192 bits）。警告涉及唯讀 ROM 未使用的寫入端、LogicLock 授權與 I/O 設定。內部 50 MHz 時序通過，外部 I/O 時序未完整約束，尚未實體上板。

## 全組整合檢查

以 main `db880b5` 加上本版 M7，在專案外用臨時 Top 接 M1～M8，沿用 M8 Demo 的腳位與時脈限制。另以 M8_Integration_tb 為基礎，把行為模型換成實際 M2、M3、M6，檢查 VGA 牌面與文字。Icarus Verilog 12 跑完兩局，換人、加注 300、河牌、攤牌結算、下一局棄牌皆通過。

Quartus 18.1 能完成編譯，但全組尚未通過 50 MHz 時序。以下是這次佈局的慢速 85°C 模型結果，換 Top 或重新佈局後需重跑。正數代表仍有餘裕，負數代表超時。

| 暫存器起點 → 終點 | 最差 setup slack |
|---|---:|
| M7 相關路徑（最慢為 `v_cnt[7]` → `rgb[10]`） | +1.175 ns |
| M2 → M2（`s1_cards[3]` → `kickers[19]`） | −13.807 ns |
| M2 → M3 | −8.980 ns |
| M1 → M2 | −5.349 ns |
| M1 → M1 | −0.215 ns |
