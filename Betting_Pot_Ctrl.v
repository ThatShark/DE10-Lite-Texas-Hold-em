// M5: heads-up betting, chip accounting, and pot settlement.
`include "poker_defs.vh"

module Betting_Pot_Ctrl #(
    parameter [9:0] INITIAL_CHIPS = 10'd499,
    parameter [9:0] SMALL_BLIND = 10'd5,
    parameter [9:0] BIG_BLIND = 10'd10
) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       new_hand_pulse,
    input  wire       current_player,
    input  wire       action_valid,
    input  wire [1:0] action_type,
    input  wire [9:0] bet_amt,
    input  wire       blind_deduct,
    input  wire       dealer_flag,
    input  wire [1:0] winner,
    input  wire       pot_settle_en,
    output reg  [9:0] p1_chips,
    output reg  [9:0] p2_chips,
    output wire [9:0] pot_val,
    output wire       bet_equal,
    output wire       all_in,
    output reg        game_over
);

    reg [9:0] p1_committed;
    reg [9:0] p2_committed;
    reg [1:0] fold_winner;
    reg       blinds_posted;

    wire [9:0] acting_chips = current_player ? p2_chips : p1_chips;
    wire [9:0] acting_committed = current_player ? p2_committed : p1_committed;
    wire [9:0] other_committed = current_player ? p1_committed : p2_committed;
    wire [9:0] to_call = (acting_committed < other_committed)
                       ? other_committed - acting_committed : 10'd0;
    wire [10:0] requested = {1'b0, to_call}
                          + ((action_type == `ACT_RAISE) ? {1'b0, bet_amt} : 11'd0);
    wire [9:0] payment = (requested > {1'b0, acting_chips})
                        ? acting_chips : requested[9:0];

    wire [9:0] p1_blind = dealer_flag ? BIG_BLIND : SMALL_BLIND;
    wire [9:0] p2_blind = dealer_flag ? SMALL_BLIND : BIG_BLIND;
    wire [9:0] p1_blind_paid = (p1_chips < p1_blind) ? p1_chips : p1_blind;
    wire [9:0] p2_blind_paid = (p2_chips < p2_blind) ? p2_chips : p2_blind;

    wire [1:0] settle_winner = (fold_winner == `WIN_NONE) ? winner : fold_winner;
    wire [9:0] matched = (p1_committed < p2_committed) ? p1_committed : p2_committed;
    wire [9:0] p1_refund = p1_committed - matched;
    wire [9:0] p2_refund = p2_committed - matched;
    wire [9:0] contestable_pot = pot_val - p1_refund - p2_refund;
    wire [9:0] split_share = contestable_pot >> 1;
    wire [9:0] p1_prize = (settle_winner == `WIN_TIE) ? split_share
                        : (settle_winner == `WIN_P1) ? contestable_pot : 10'd0;
    wire [9:0] p2_prize = (settle_winner == `WIN_TIE) ? contestable_pot - split_share
                        : (settle_winner == `WIN_P2) ? contestable_pot : 10'd0;
    wire [9:0] p1_settled = p1_chips + p1_refund + p1_prize;
    wire [9:0] p2_settled = p2_chips + p2_refund + p2_prize;

    assign pot_val = p1_committed + p2_committed;
    assign bet_equal = (p1_committed == p2_committed);
    assign all_in = (pot_val != 10'd0) && ((p1_chips == 10'd0) || (p2_chips == 10'd0));

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            p1_chips <= INITIAL_CHIPS;
            p2_chips <= INITIAL_CHIPS;
            p1_committed <= 10'd0;
            p2_committed <= 10'd0;
            fold_winner <= `WIN_NONE;
            blinds_posted <= 1'b0;
            game_over <= 1'b0;
        end else if (pot_settle_en && (settle_winner != `WIN_NONE) && (pot_val != 10'd0)) begin
            p1_chips <= p1_settled;
            p2_chips <= p2_settled;
            p1_committed <= 10'd0;
            p2_committed <= 10'd0;
            fold_winner <= `WIN_NONE;
            game_over <= (p1_settled == 10'd0) || (p2_settled == 10'd0);
        end else if (!game_over) begin
            // A hand starts after the preceding pot has been settled.
            if (new_hand_pulse) begin
                p1_committed <= 10'd0;
                p2_committed <= 10'd0;
                fold_winner <= `WIN_NONE;
                blinds_posted <= 1'b0;
            end

            if (blind_deduct && (new_hand_pulse || !blinds_posted)) begin
                p1_chips <= p1_chips - p1_blind_paid;
                p2_chips <= p2_chips - p2_blind_paid;
                p1_committed <= p1_blind_paid;
                p2_committed <= p2_blind_paid;
                blinds_posted <= 1'b1;
            end else if (!new_hand_pulse && action_valid && (fold_winner == `WIN_NONE)) begin
                case (action_type)
                    `ACT_FOLD: fold_winner <= current_player ? `WIN_P1 : `WIN_P2;
                    `ACT_CALL, `ACT_RAISE: begin
                        if (current_player) begin
                            p2_chips <= p2_chips - payment;
                            p2_committed <= p2_committed + payment;
                        end else begin
                            p1_chips <= p1_chips - payment;
                            p1_committed <= p1_committed + payment;
                        end
                    end
                    default: ;
                endcase
            end
        end
    end
endmodule
