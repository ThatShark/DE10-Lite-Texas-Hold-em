# M2 ｜ 7 輸入排序網路與對子判斷 (`Card_Sorter_Pairs`)

## 模組架構與設計重點

本模組負責將 Top-Level 多工器傳入的 7 張牌（5 張公牌 + 當前評分玩家 2 張手牌）依點數由大到小排序，並分類出對子類牌型、主牌點數與踢腳牌，輸出給 **M3 (`Flush_Straight_Cmp`)**。

採用 **2-Stage Pipeline** 架構，固定延遲為 **2 個 `clk` 週期**：

* **Stage 1 — 排序網路 (`s1_cards`)**：
  * 使用 Knuth 最佳化 **16 比較器 / 6 層平行**的 7 輸入排序網路，以點數 `[3:0]` 降冪排序（`sorted_cards_7[5:0]` 為最大點數牌，`[41:36]` 為最小點數牌）。
  * 比較時僅看點數 `[3:0]`，交換時以純函數 `cswap` 整張 6-bit（含花色 `[5:4]`）一起搬移，無共用暫存變數且相容 Verilog-2001 / Quartus 18.1。
  * 已透過 Knuth 0-1 Principle 驗證所有 $2^7 = 128$ 種組合皆正確排序。
* **Stage 2 — 點數統計與對子分類 (`sorted_cards_7`, `pair_type`, `main_rank`, `kickers`)**：
  * 統計點數 `2～14` 出現次數（忽略空牌 `0` 與無效值）。
  * 由 `14`（A）往 `2` 掃描鐵支、三條、對子，自動保留最強組合（支援三對取最大兩對、雙三條組成葫蘆、三條＋兩對取最大對子、鐵支搭對子/三條取最大踢腳牌）。

---

## 輸出編碼與給 M1 / M3 的整合說明

### 1. `pair_type` / `main_rank` / `kickers` 格式

`kickers[19:0]` 由高至低分為 5 個 4-bit 欄位 `{k4, k3, k2, k1, k0}`，未使用欄位補 `4'd0`：

| `pair_type` | 牌型 | `main_rank` | `kickers[19:16]` | `kickers[15:12]` | `kickers[11:8]` | `kickers[7:4]` | `kickers[3:0]` |
| :---: | :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| `3'd0` | 高牌 | 最大單張 | 第 1 大 | 第 2 大 | 第 3 大 | 第 4 大 | 第 5 大 |
| `3'd1` | 一對 | 對子點數 | 踢腳 1 | 踢腳 2 | 踢腳 3 | `0` | `0` |
| `3'd2` | 兩對 | 高對點數 | 低對點數 | 踢腳 1 | `0` | `0` | `0` |
| `3'd3` | 三條 | 三條點數 | 踢腳 1 | 踢腳 2 | `0` | `0` | `0` |
| `3'd4` | 葫蘆 | 最大三條 | 次高對子/三條 | `0` | `0` | `0` | `0` |
| `3'd5` | 鐵支 | 鐵支點數 | 踢腳 1 | `0` | `0` | `0` | `0` |

### 2. Pipeline 時序提醒（對齊 M1 `Main_Game_FSM`）

* M2 從 `cards_7_in` 更新到輸出穩定需要 **2 個 `clk` 上升緣**。
* 檢視目前 [Main_Game_FSM.v](Main_Game_FSM.v) 的 `S_SHOWDOWN` 邏輯：
  * `eval_cnt == 0`：切換 `eval_player_sel <= 0`（P1）並同時拉高 `cmp_start <= 1`。
  * `eval_cnt == 3`：切換 `eval_player_sel <= 1`（P2），`eval_cnt == 4` 拉高 `cmp_start <= 1`。
* 因此整合時需與 M1 / M3 確認：收到 `cmp_start` 後應至少等待 **2 個週期**讓 M2 輸出穩定再鎖存分數（或由 M1 在切換 `eval_player_sel` 後多等 2 拍再發 `cmp_start`）。

---

## 驗證紀錄

* **Testbench**：[Card_Sorter_Pairs_tb.v](Card_Sorter_Pairs_tb.v) 涵蓋重置檢查與 13 組測試（亂序／反序高牌、一對、兩對、三對邊界、三條、葫蘆、三條＋兩對、雙三條、鐵支、鐵支＋對子、鐵支＋三條、全空牌），並檢查 2-cycle 延遲、降冪排序與 6-bit 花色完整保留。
* **演算法交叉驗證**：本機未安裝 ModelSim / Quartus / Icarus Verilog，故先以 Python 等價模型驗證：
  * 排序網路通過全部 128 組 0-1 Principle 測試（`0` errors）。
  * 隨機抽樣 **20,000 組** 7 張牌與獨立參考實作比對，排序、花色保留、`pair_type`、`main_rank`、`kickers` 皆為 **`0` errors**。
* **待辦（請於具備 EDA 工具之電腦執行）**：在 ModelSim 編譯 `Card_Sorter_Pairs.v` 與 `Card_Sorter_Pairs_tb.v` 並執行模擬確認 `ALL 13 TESTS PASSED!`，同時於 Quartus 確認合成無 Warning。
