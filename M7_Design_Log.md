# M7 ｜ VGA 撲克牌繪圖

## 如何上板

1. 保留根目錄全部檔案。在 Quartus 18.1 開啟 M7_Demo.qpf，固定裝置 10M50DAF484C7G。執行 Start Compilation，完成後使用 output_files/M7_Demo.sof。
2. 將 DE10-Lite 接上 VGA 螢幕和 USB-Blaster。Quartus Programmer 選 JTAG，選取 .sof 並勾選 Program/Configure，按 Start。此檔供暫時載入，不寫入開機 Flash。
3. SW 全下，按放 KEY0 重置。先檢查九張藍色牌背。開 SW3，再依序把 SW[2:0] 設為 001、010、011，應看見 3、4、5 張公牌。只開 SW3、SW1、SW0 可查看 P1 手牌和全部公牌。

| 開關 | Demo 效果 |
|---|---|
| SW[2:0] | 000 Preflop、001 Flop、010 Turn、011 River |
| SW[2:0] | 100 攤牌、101 換人、110 結算、111 待機 |
| SW3 / SW4 | 下注階段顯示下方 P1 / 上方 P2 |
| SW5 | 用金黃色橫條遮住公牌中段測試 UI 優先權 |
| SW6 | 將九張牌清空，檢查空牌槽 |

固定手牌為 P1 黑桃 A、紅心 K，P2 方塊 Q、梅花 J。公牌從左到右為紅心 10、黑桃 2、方塊 7、梅花 9、紅心 5。手動切換多位開關可能短暫經過其他狀態，驗收特定流程請用 Testbench。

## 交給組長與 M8

整合沿用 main 92d4ed4 的 poker_defs.vh。只需將 VGA_Card_Renderer.v 加入正式專案，m7_glyphs.mem 放在 Quartus 專案根目錄，標頭放 include 搜尋路徑。不要把 Demo 當作正式 Top。MAX 10 若使用預設不支援初始化的模式，字庫會轉成一般邏輯。正式 .qsf 也請加入以下設定並確認與組長開機配置相容。

```tcl
set_global_assignment -name INTERNAL_FLASH_UPDATE_MODE "SINGLE IMAGE WITH ERAM"
```

```verilog
VGA_Card_Renderer m7 (
    .clk(clk), .pixel_enable(pixel_enable), .rst_n(rst_n),
    .cards_9_in(cards_9_out), .current_state(current_state),
    .p1_show(p1_show), .p2_show(p2_show),
    .ui_rgb(ui_rgb), .ui_en(ui_en),
    .vga_r(VGA_R), .vga_g(VGA_G), .vga_b(VGA_B),
    .vga_hs(VGA_HS), .vga_vs(VGA_VS), .h_cnt(h_cnt), .v_cnt(v_cnt)
);
```

- 50 MHz 單時脈。pixel_enable 每兩拍有效一次，中間一拍供同步 ROM 讀取。h_cnt、v_cnt 是待繪座標。在 enable 有效的上升緣，M7 一起鎖存該座標的 RGB 和同步訊號，計數器同時前進。M8 的 ui_en 和 ui_rgb 須在該上升緣前對應此座標，不可在同一上升緣才更新。若 UI 用同步 ROM，請在中間一拍讀取。
- 640×480 可視，水平前肩/同步/後肩 16/96/48，垂直 10/2/33。HS、VS 低有效。25 MHz ÷ 800 ÷ 525 約 59.52 Hz。消隱強制黑色，其次是 UI、撲克牌、桌面。
- 每張 64×96，左上角為座標原點。P1 左上角 (248,336)、(328,336)，P2 (248,48)、(328,48)。公牌 y=192，x=128、208、288、368、448。可把玩家資訊放兩側，公牌區左右各保留 128 像素。文字和籌碼由 M8 負責。
- M4 最低 6 位為 P1 第一張，每張 [5:4] 花色、[3:0] 點數。無效點數為空槽。字庫使用 512×16 位元，地址高五位 2–14 代表點數、16–19 代表黑桃至梅花，低四位為列號。每列最高位靠左，畫面放大兩倍。
- 換人強制蓋住兩手牌，保留公牌。SHOWDOWN 即使只有數拍亦會被記住，結算及破產可繼續展示。若棄牌直接結算則遮住手牌、不補翻公牌。IDLE / DEAL / PREFLOP 清除攤牌紀錄。這是本版的隱私選擇，換人時優先於 M6 透視。狀態直接生效，實體螢幕仍需一幀刷新，換人前應等畫面蓋好。

## 驗證紀錄

- Quartus Prime Lite 18.1 完整編譯 Demo 通過，0 errors、6 warnings。第一次預設模式為 0 memory bits，改為 Single Image with ERAM 後 Fitter 確認 1 M9K、8192 bits、286 logic elements。逐列比對 512 列初始化內容相符。
- 警告含唯讀 ROM 未用的寫入端三項、LogicLock 授權、I/O 驅動強度採預設值及電壓介面提醒。內部 clk50 時序檢查通過。此結果不涵蓋實際螢幕或全組 Top。
- 在 ModelSim 將工作目錄切至專案根目錄，執行 `do run_m7.do`。測試掃描完整 800×525，之後抽測牌框、翻牌、遮罩與 52 組花色點數。預期 PASS。此環境的 ModelSim 因 Windows DLL 錯誤未能啟動，尚未跑 RTL 模擬或上板。
- 參照 [專案 README](https://github.com/ThatShark/DE10-Lite-Texas-Hold-em/blob/92d4ed4bf2f009702c83d0fc155a4a734c8c5db1/README.md) 與 [DE10-Lite User Manual](https://digsys.upc.edu/csd/units/DE10_Lite/DE10-Lite_User_Manual.pdf) 第 3 章。
