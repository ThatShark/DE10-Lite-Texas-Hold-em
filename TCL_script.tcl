## This file is a pin assignment tcl file for the DE10-Lite board 
## To use it in a project:
## - uncomment the lines corresponding to used pins
## - rename the used ports (in each line, after "to") according to the top level signal names in the project

## Set clock (50Mhz)
set_location_assignment PIN_P11 -to clk;

## Set reset (uses SW[9] / PIN_F15, active-low)
set_location_assignment PIN_F15 -to rst_n;

## Set buttons
set_location_assignment PIN_B8 -to key_raw[0];
set_location_assignment PIN_A7 -to key_raw[1];

## Set switches (SW[9] / PIN_F15 reserved for rst_n)
set_location_assignment PIN_C10 -to sw_raw[0];
set_location_assignment PIN_C11 -to sw_raw[1];
set_location_assignment PIN_D12 -to sw_raw[2];
set_location_assignment PIN_C12 -to sw_raw[3];
set_location_assignment PIN_A12 -to sw_raw[4];
set_location_assignment PIN_B12 -to sw_raw[5];
set_location_assignment PIN_A13 -to sw_raw[6];
set_location_assignment PIN_A14 -to sw_raw[7];
set_location_assignment PIN_B14 -to sw_raw[8];
#set_location_assignment PIN_F15 -to sw_raw[9];

## Set LEDs
set_location_assignment PIN_A8 -to ledr[0];
set_location_assignment PIN_A9 -to ledr[1];
set_location_assignment PIN_A10 -to ledr[2];
set_location_assignment PIN_B10 -to ledr[3];
set_location_assignment PIN_D13 -to ledr[4];
set_location_assignment PIN_C13 -to ledr[5];
set_location_assignment PIN_E14 -to ledr[6];
set_location_assignment PIN_D14 -to ledr[7];
set_location_assignment PIN_A11 -to ledr[8];
set_location_assignment PIN_B11 -to ledr[9];

## Set Keypad row
#set_location_assignment PIN_AB2 -to keypad_row[0];
#set_location_assignment PIN_AB3 -to keypad_row[1];
#set_location_assignment PIN_AA5 -to keypad_row[2];
#set_location_assignment PIN_AA6 -to keypad_row[3];

## Set Keypad col
#set_location_assignment PIN_Y5 -to keypad_col[0];
#set_location_assignment PIN_Y4 -to keypad_col[1];
#set_location_assignment PIN_Y3 -to keypad_col[2];
#set_location_assignment PIN_AA2 -to keypad_col[3];

## Set dot matrix row
#set_location_assignment PIN_AA8 -to dot_row[0];
#set_location_assignment PIN_AA10 -to dot_row[1];
#set_location_assignment PIN_W10 -to dot_row[2];
#set_location_assignment PIN_Y8 -to dot_row[3];
#set_location_assignment PIN_V7 -to dot_row[4];
#set_location_assignment PIN_W9 -to dot_row[5];
#set_location_assignment PIN_V8 -to dot_row[6];
#set_location_assignment PIN_W7 -to dot_row[7];

## Set dot matrix col_0
#set_location_assignment PIN_AB13 -to dot_col_0[0];
#set_location_assignment PIN_AA14 -to dot_col_0[1];
#set_location_assignment PIN_W5 -to dot_col_0[2];
#set_location_assignment PIN_Y11 -to dot_col_0[3];
#set_location_assignment PIN_W6 -to dot_col_0[4];
#set_location_assignment PIN_AB12 -to dot_col_0[5];
#set_location_assignment PIN_W12 -to dot_col_0[6];
#set_location_assignment PIN_W13 -to dot_col_0[7];

## Set dot matrix col_1
#set_location_assignment PIN_AB10 -to dot_col_1[0];
#set_location_assignment PIN_AA15 -to dot_col_1[1];
#set_location_assignment PIN_V5 -to dot_col_1[2];
#set_location_assignment PIN_Y7 -to dot_col_1[3];
#set_location_assignment PIN_W8 -to dot_col_1[4];
#set_location_assignment PIN_AA9 -to dot_col_1[5];
#set_location_assignment PIN_AB11 -to dot_col_1[6];
#set_location_assignment PIN_W11 -to dot_col_1[7];

## Set seven segment display_0
set_location_assignment PIN_C14 -to hex0[0];
set_location_assignment PIN_E15 -to hex0[1];
set_location_assignment PIN_C15 -to hex0[2];
set_location_assignment PIN_C16 -to hex0[3];
set_location_assignment PIN_E16 -to hex0[4];
set_location_assignment PIN_D17 -to hex0[5];
set_location_assignment PIN_C17 -to hex0[6];
# set_location_assignment PIN_D15 -to DP[0];

## Set seven segment display_1
set_location_assignment PIN_C18 -to hex1[0];
set_location_assignment PIN_D18 -to hex1[1];
set_location_assignment PIN_E18 -to hex1[2];
set_location_assignment PIN_B16 -to hex1[3];
set_location_assignment PIN_A17 -to hex1[4];
set_location_assignment PIN_A18 -to hex1[5];
set_location_assignment PIN_B17 -to hex1[6];
# set_location_assignment PIN_A16 -to DP[1];

## Set seven segment display_2
set_location_assignment PIN_B20 -to hex2[0];
set_location_assignment PIN_A20 -to hex2[1];
set_location_assignment PIN_B19 -to hex2[2];
set_location_assignment PIN_A21 -to hex2[3];
set_location_assignment PIN_B21 -to hex2[4];
set_location_assignment PIN_C22 -to hex2[5];
set_location_assignment PIN_B22 -to hex2[6];
# set_location_assignment PIN_A19 -to DP[2];

## Set seven segment display_3
set_location_assignment PIN_F21 -to hex3[0];
set_location_assignment PIN_E22 -to hex3[1];
set_location_assignment PIN_E21 -to hex3[2];
set_location_assignment PIN_C19 -to hex3[3];
set_location_assignment PIN_C20 -to hex3[4];
set_location_assignment PIN_D19 -to hex3[5];
set_location_assignment PIN_E17 -to hex3[6];
# set_location_assignment PIN_D22 -to DP[3];

## Set seven segment display_4
set_location_assignment PIN_F18 -to hex4[0];
set_location_assignment PIN_E20 -to hex4[1];
set_location_assignment PIN_E19 -to hex4[2];
set_location_assignment PIN_J18 -to hex4[3];
set_location_assignment PIN_H19 -to hex4[4];
set_location_assignment PIN_F19 -to hex4[5];
set_location_assignment PIN_F20 -to hex4[6];
# set_location_assignment PIN_F17 -to DP[4];

## Set seven segment display_5
set_location_assignment PIN_J20 -to hex5[0];
set_location_assignment PIN_K20 -to hex5[1];
set_location_assignment PIN_L18 -to hex5[2];
set_location_assignment PIN_N18 -to hex5[3];
set_location_assignment PIN_M20 -to hex5[4];
set_location_assignment PIN_N19 -to hex5[5];
set_location_assignment PIN_N20 -to hex5[6];
# set_location_assignment PIN_L19 -to DP[5];

## Set VGA
set_location_assignment PIN_N3 -to vga_hs;
set_location_assignment PIN_N1 -to vga_vs;
set_location_assignment PIN_AA1 -to vga_r[0];
set_location_assignment PIN_V1 -to vga_r[1];
set_location_assignment PIN_Y2 -to vga_r[2];
set_location_assignment PIN_Y1 -to vga_r[3];
set_location_assignment PIN_W1 -to vga_b[0];
set_location_assignment PIN_T2 -to vga_b[1];
set_location_assignment PIN_R2 -to vga_b[2];
set_location_assignment PIN_R1 -to vga_b[3];
set_location_assignment PIN_P1 -to vga_g[0];
set_location_assignment PIN_T1 -to vga_g[1];
set_location_assignment PIN_P4 -to vga_g[2];
set_location_assignment PIN_N2 -to vga_g[3];