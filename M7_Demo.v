`timescale 1ns/1ps
`include "poker_defs.vh"
module M7_Demo(
    input wire MAX10_CLK1_50, KEY0,
    input wire [6:0] SW,
    output wire [3:0] VGA_R,VGA_G,VGA_B,
    output wire VGA_HS,VGA_VS
);
    reg [1:0] reset_pipe;
    always @(posedge MAX10_CLK1_50 or negedge KEY0)
        if (!KEY0) reset_pipe <= 0;
        else reset_pipe <= {reset_pipe[0],1'b1};
    wire rst_n = reset_pipe[1];
    reg ce;
    reg [6:0] meta, sw;
    always @(posedge MAX10_CLK1_50 or negedge rst_n)
        if (!rst_n) begin ce<=0; meta<=0; sw<=0; end
        else begin ce<=~ce; meta<=SW; sw<=meta; end
    wire [9:0] x,y;
    // P1 As Kh, P2 Qd Jc, board 10h 2s 7d 9c 5h
    localparam [53:0] CARDS = {6'h15,6'h39,6'h27,6'h02,6'h1a,
                               6'h3b,6'h2c,6'h1d,6'h0e};
    reg [3:0] state;
    always @* case (sw[2:0])
        0: state=`S_PREFLOP;
        1: state=`S_FLOP;
        2: state=`S_TURN;
        3: state=`S_RIVER;
        4: state=`S_SHOWDOWN;
        5: state=`S_TURN_SWITCH;
        6: state=`S_SETTLE;
        default: state=`S_IDLE;
    endcase
    VGA_Card_Renderer renderer(
        .clk(MAX10_CLK1_50),.pixel_enable(ce),.rst_n(rst_n),
        .cards_9_in(sw[6] ? 54'd0 : CARDS),.current_state(state),
        .p1_show(sw[3]),.p2_show(sw[4]),
        .ui_en(sw[5] && x>=80 && x<560 && y>=234 && y<246),
        .ui_rgb(12'hfc3),.vga_r(VGA_R),.vga_g(VGA_G),.vga_b(VGA_B),
        .vga_hs(VGA_HS),.vga_vs(VGA_VS),.h_cnt(x),.v_cnt(y)
    );
endmodule
