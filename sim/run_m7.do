if {![file isdirectory work]} {vlib work}
vlog +incdir+. M7_VGA_CARD_RENDERER.v sim/M7_VGA_CARD_RENDERER_tb.v
vsim work.VGA_Card_Renderer_tb
onfinish stop
run -all
