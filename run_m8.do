if {![file isdirectory work]} {vlib work}
vlog +incdir+. UI_Board_IO_Ctrl.v UI_Board_IO_Ctrl_tb.v
vsim work.UI_Board_IO_Ctrl_tb
onfinish stop
run -all
