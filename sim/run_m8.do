if {![file isdirectory work]} {vlib work}
vlog +incdir+. M8_UI_BOARD_IO_CTRL.v sim/M8_UI_BOARD_IO_CTRL_tb.v
vsim work.UI_Board_IO_Ctrl_tb
onfinish stop
run -all
