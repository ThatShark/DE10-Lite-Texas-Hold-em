`include "poker_defs.vh"

module Deck_Shuffle_Deal (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        deal_start,
    output reg  [53:0] cards_9_out,
    output reg         deal_done
);

    reg [15:0] lfsr;
    reg [51:0] used_mask;    // 每種花色佔 13 位，1 代表已發出
    reg [3:0]  card_count;   // 本局已發張數
    reg        dealing;

    // 16-bit Galois LFSR。
    // 每拍前進 8 步，避免相鄰候選牌共用移位的 5 個位元。
    function [15:0] advance_lfsr;
        input [15:0] state;
        integer i;
        reg [15:0] s;
        begin
            s = state;
            for (i = 0; i < 8; i = i + 1)
                s = (s >> 1) ^ (s[0] ? 16'hB400 : 16'h0000);
            advance_lfsr = s;
        end
    endfunction

    // 只有系統重置才載入種子，等待玩家操作時仍持續運轉。
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            lfsr <= 16'hACE1;
        else
            lfsr <= advance_lfsr(lfsr);
    end

    // 直接使用專案的 6-bit 編碼。略過點數 0、1、15。
    wire [5:0] card = lfsr[5:0];
    wire [1:0] suit = card[5:4];
    wire [3:0] rank = card[3:0];
    wire valid_rank = (rank >= 4'd2) && (rank <= 4'd14);

    // 將 {花色, 點數} 壓成 0~51 的遮罩索引，
    // 無效牌不讀寫越界位置。
    wire [5:0] card_id = valid_rank ?
                         (suit * 6'd13 + {2'b00, rank} - 6'd2)
                         : 6'd0;

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        used_mask   <= 52'd0;
        card_count  <= 4'd0;
        dealing     <= 1'b0;
        cards_9_out <= 54'd0;
        deal_done   <= 1'b0;
    end
    else begin
        deal_done <= 1'b0;

        if (!dealing) begin
            if (deal_start) begin
                used_mask   <= 52'd0;
                card_count  <= 4'd0;
                cards_9_out <= 54'd0;
                dealing     <= 1'b1;
            end
        end
        else if (valid_rank && !used_mask[card_id]) begin
            cards_9_out[card_count * 6 +: 6] <= card;
            used_mask[card_id] <= 1'b1;
            card_count <= card_count + 4'd1;

            if (card_count == 4'd8) begin
                dealing   <= 1'b0;
                deal_done <= 1'b1;
            end
        end
    end
end
endmodule
