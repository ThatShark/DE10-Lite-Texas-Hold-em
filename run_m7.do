if {![file isdirectory work]} {vlib work}
vlog +incdir+. VGA_Card_Renderer.v VGA_Card_Renderer_tb.v
vsim work.VGA_Card_Renderer_tb
onfinish stop
run -all
