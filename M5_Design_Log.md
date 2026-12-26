# M5 Design Log

- M1 的手動棄牌與超時共用 `action_valid` 搭配 `ACT_FOLD`，當時的 `current_player` 是棄牌者。M5 鎖存對手勝出，於後續 `pot_settle_en` 優先使用該結果。攤牌使用 M3 的 `winner`，Top 可直接接線。M5 沒有勝方輸出，若 M8 要顯示棄牌勝者，Top 也需依同一組行動訊號取得結果。
- M5 累計本手雙方投入。每輪正常收尾時投入額相同，因此下一輪可直接以累計差額計算待跟注額，無須輪次輸入。將 `bet_amt` 解讀為跟平後再加注的金額。扣款不超過玩家籌碼，結算先退回未被對手跟到的差額，再分配等額投入形成的底池。雙方可競逐的底池必為偶數，平手以右移平分。
- README 未指定初始籌碼及盲注面額。目前預設每人 499、大小盲 5/10，提供參數調整。為維持 README 的顯示範圍，雙方初始籌碼合計必須在 999 以內。兩盲注依 `dealer_flag` 扣款，短籌碼只扣可支付額。
- 整合時需確認 M1 的下注回授取樣。目前 FSM 在發出註冊式 `action_valid` 後的下一個上升緣就轉態，該上升緣也是 M5 更新籌碼的時點，可能讀到更新前的 `bet_equal` 或 `all_in`。此外，M1 偵測任一方 All-in 時會直接前往攤牌，若投注尚待對方回應，需先完成跟注或棄牌的流程。棄牌結算使用獨立脈衝，沒有上述下注回授取樣問題。

## 模擬驗證

在 ModelSim 10.5b 執行 `Betting_Pot_Ctrl_tb`，結果為 `PASS: Betting_Pot_Ctrl`。測試台獨立驅動 M5 的輸入，涵蓋盲注輪替、跨輪下注、平手、按鍵和超時共用的棄牌介面、短籌碼跟注與退還、破產以及逐週期籌碼守恆。

```tcl
vlib work
vlog -sv Betting_Pot_Ctrl.v Betting_Pot_Ctrl_tb.v
vsim work.Betting_Pot_Ctrl_tb
run -all
```

## M1 與 M5 整合驗證

`M1_M5_Integration_tb` 使用現有 M1 和 M5，並模擬發牌完成、盲注、按鍵、超時與比牌結果。在 ModelSim 確認兩條棄牌路徑都先送 `ACT_FOLD`，下一拍送 `pot_settle_en`，再下一拍發放底池。起手籌碼全部加注、對手跟注的路徑可正常攤牌與結算。

現有 M1 有兩個可重現的時序問題：跟平後回到翻牌前，以及短籌碼跟注至零後進入換手。兩者都是 M1 在 M5 消化 `action_valid` 的同一拍讀取舊回授。修正時需等 M5 更新後再決定轉態，並區分需要對手回應的 All-in 加注與已結束下注的 All-in 跟注。`Main_Game_FSM.v` 未修改。

```tcl
vlib work
vlog -sv Main_Game_FSM.v Betting_Pot_Ctrl.v M1_M5_Integration_tb.v
vsim work.M1_M5_Integration_tb
run -all
```
