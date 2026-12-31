`timescale 1ns/1ps
`include "poker_defs.vh"
module VGA_Card_Renderer_tb;
    reg clk, ce, rst_n, p1, p2, ui;
    reg [3:0] state;
    reg [53:0] cards;
    wire [9:0] x,y;
    wire [11:0] rgb;
    wire hs,vs;
    integer errors,i,j,s,r,n;
    reg [15:0] font [0:511];
    reg [13:0] previous;
    VGA_Card_Renderer dut(
        .clk(clk),.pixel_enable(ce),.rst_n(rst_n),.cards_9_in(cards),
        .current_state(state),.p1_show(p1),.p2_show(p2),
        .ui_rgb(12'hfc3),.ui_en(ui),.vga_r(rgb[11:8]),
        .vga_g(rgb[7:4]),.vga_b(rgb[3:0]),.vga_hs(hs),.vga_vs(vs),
        .h_cnt(x),.v_cnt(y)
    );
    always #10 clk=~clk;
    task check;
        input ok;
        input [255:0] msg;
        begin
            if (ok!==1'b1) begin
                if (errors<10) $display("FAIL %0s x=%d y=%d rgb=%h",msg,x,y,rgb);
                errors=errors+1;
            end
        end
    endtask
    task step;
        begin
            previous={hs,vs,rgb};
            ce=0; @(posedge clk); #1;
            check({hs,vs,rgb}===previous,"pixel hold");
            ce=1; @(posedge clk); #1;
        end
    endtask
    // Deposit a coordinate between edges for directed checks after full scan.
    task sample;
        input [9:0] px,py;
        input [11:0] expected;
        begin
            dut.h_cnt=px; dut.v_cnt=py;
            step;
            check(rgb===expected,"pixel color");
        end
    endtask
    // 在讀完 ROM、即將送出像素時才收到 M1 新狀態，第一點就要翻開。
    task enter_flop;
        begin
            dut.h_cnt=136; dut.v_cnt=201;
            ce=0; @(posedge clk); #1;
            state=`S_FLOP;
            ce=1; @(posedge clk); #1;
            check(rgb===12'hffe,"first flop pixel");
        end
    endtask

    // 從 VGA 腳位檢查字庫的每個原始點，含左右方向、點數、花色與顏色。
    task check_card;
        input [9:0] left,top;
        input [5:0] code;
        integer row,col;
        reg [11:0] ink;
        reg [15:0] line;
        begin
            ink=(code[5:4]==1 || code[5:4]==2) ? 12'hd23 : 12'h123;
            for (row=0;row<16;row=row+1) begin
                line=font[16*(16+code[5:4])+row];
                for (col=0;col<16;col=col+1)
                    sample(left+16+2*col,top+50+2*row,line[15-col]?ink:12'hffe);
                if (row>=4 && row<12) begin
                    line=font[16*code[3:0]+row];
                    for (col=1;col<15;col=col+1)
                        sample(left+4*col,top+10+4*(row-4),line[15-col]?ink:12'hffe);
                end
            end
        end
    endtask

    initial begin
        $readmemh("m7_glyphs.mem",font);
        clk=0; rst_n=0; ce=0; errors=0; p1=0; p2=0; ui=1;
        cards={6'h15,6'h39,6'h27,6'h02,6'h1a,6'h3b,6'h2c,6'h1d,6'h0e};
        state=`S_PREFLOP;
        repeat(3) @(posedge clk); #1;
        check(x==0 && y==0 && hs && vs && rgb==0,"reset");
        rst_n=1;
        for (j=0;j<525;j=j+1) begin
            for (i=0;i<800;i=i+1) begin
                check(x==i && y==j,"coordinate");
                step;
                check(hs==!(i>=656 && i<752),"hsync");
                check(vs==!(j>=490 && j<492),"vsync");
                check(rgb===((i<640 && j<480)?12'hfc3:12'h000),"UI vs blanking");
            end
        end
        check(x==0 && y==0,"frame wrap");
        ui=0;
        sample(256,345,12'h236); sample(256,57,12'h236);
        p1=1; sample(256,345,12'hffe); sample(256,57,12'h236);
        p2=1; sample(256,57,12'hffe);
        sample(247,345,12'h054); sample(248,345,12'hdb9);
        sample(311,345,12'hdb9); sample(312,345,12'h054);
        sample(136,201,12'h236);
        enter_flop;
        for (n=0;n<5;n=n+1) sample(136+80*n,201,n<3?12'hffe:12'h236);
        state=`S_TURN_SWITCH;
        sample(256,345,12'h236); sample(256,57,12'h236);
        sample(296,201,12'hffe); sample(376,201,12'h236);
        state=`S_TURN; sample(376,201,12'hffe); sample(456,201,12'h236);
        state=`S_SETTLE; sample(456,201,12'h236); sample(256,57,12'h236);
        state=`S_RIVER; sample(456,201,12'hffe);
        p1=0; p2=0; state=`S_SHOWDOWN;
        sample(256,57,12'hffe); sample(256,345,12'hffe);
        state=`S_SETTLE;
        check_card(248,336,6'h0e); check_card(328,336,6'h1d);
        check_card(248,48,6'h2c);  check_card(328,48,6'h3b);
        for (n=0;n<5;n=n+1) check_card(128+80*n,192,cards[24+6*n +: 6]);
        state=`S_GAMEOVER; sample(256,345,12'hffe);
        state=`S_DEAL; sample(256,345,12'h043);
        state=`S_TURN_SWITCH; sample(256,345,12'h236); sample(136,201,12'h236);
        state=`S_PREFLOP; p1=1;
        sample(256,345,12'hffe); sample(256,57,12'h236);
        state=`S_SETTLE; sample(256,345,12'h236); sample(136,201,12'h236);
        state=`S_PREFLOP;
        for (s=0;s<4;s=s+1) begin
            for (r=2;r<=14;r=r+1) begin
                cards[5:0]={s[1:0],r[3:0]};
                check_card(248,336,cards[5:0]);
            end
        end
        cards[5:0]=6'h3f; sample(256,345,12'h043);
        cards[5:0]=6'h11; sample(256,345,12'h043);
        cards=0; sample(256,345,12'h043);
        if (errors==0) $display("PASS: VGA scan, UI, privacy, 9 slots, 52 cards");
        else $display("FAIL: %0d errors",errors);
        $finish;
    end
endmodule
