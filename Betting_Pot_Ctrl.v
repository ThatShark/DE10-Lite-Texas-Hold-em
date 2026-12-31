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
    // An opponent with no chips cannot respond to a further raise.
    wire [9:0] other_chips = current_player ? p1_chips : p2_chips;
    wire can_raise = (action_type == `ACT_RAISE) && (other_chips != 10'd0);
    wire [10:0] requested = {1'b0, to_call}
                          + (can_raise ? {1'b0, bet_amt} : 11'd0);
    wire [9:0] payment = (requested > {1'b0, acting_chips})
                        ? acting_chips : requested[9:0];

    wire [9:0] p1_blind = dealer_flag ? BIG_BLIND : SMALL_BLIND;
    wire [9:0] p2_blind = dealer_flag ? SMALL_BLIND : BIG_BLIND;
    wire [9:0] p1_blind_paid = (p1_chips < p1_blind) ? p1_chips : p1_blind;
    wire [9:0] p2_blind_paid = (p2_chips < p2_blind) ? p2_chips : p2_blind;

    // Return the uncallable part of a blind immediately. If the shorter
    // stack posted MORE, the other player still has a call/fold decision.
    wire [9:0] post1 = (p2_blind_paid == p2_chips && p2_blind_paid < p1_blind_paid)
                     ? p2_blind_paid : p1_blind_paid;
    wire [9:0] post2 = (p1_blind_paid == p1_chips && p1_blind_paid < p2_blind_paid)
                     ? p1_blind_paid : p2_blind_paid;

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
    // M1 samples feedback at the same edge at which M5 records payment.
    // Preview ordinary calls and calls that exhaust the player's stack.
    // Once a player is already all-in, M1 uses all_in, not bet_equal.
    wire stack_empty = (pot_val != 10'd0) && (p1_chips == 0 || p2_chips == 0);
    wire post_blinds = blind_deduct && (new_hand_pulse || !blinds_posted);
    wire pay_action = rst_n && !game_over && !pot_settle_en && !new_hand_pulse &&
                      !post_blinds && action_valid && (fold_winner == `WIN_NONE) &&
                      (action_type == `ACT_CALL || action_type == `ACT_RAISE);
    wire preview_call = pay_action && !stack_empty && (acting_committed <= other_committed)
                        && (payment <= to_call);

    assign bet_equal = preview_call ? (payment == to_call) : (p1_committed == p2_committed);
    // A shove above the call is only reported AFTER the payment edge,
    // so that M1 hands control to the opponent before considering showdown.
    assign all_in = stack_empty || (preview_call && payment == acting_chips);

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

            if (post_blinds) begin
                p1_chips <= p1_chips - post1;
                p2_chips <= p2_chips - post2;
                p1_committed <= post1;
                p2_committed <= post2;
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
