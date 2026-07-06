puts "=== Opening project ==="
open_project /home/tangrui/ZYNQ_project/19_pl_read_write_ps_ddr/vivado/pl_read_write_ps_ddr.xpr

puts "=== Resetting runs ==="
reset_run synth_1
reset_run impl_1

puts "=== Synthesis ==="
launch_runs synth_1 -jobs 8
wait_on_run synth_1

puts "=== Implementation ==="
launch_runs impl_1 -jobs 8
wait_on_run impl_1

puts "=== Bitstream ==="
launch_runs impl_1 -to_step write_bitstream
wait_on_run impl_1

puts "=== Exporting XSA ==="
write_hw_platform -fixed -include_bit -force -file /home/tangrui/ZYNQ_project/19_pl_read_write_ps_ddr/vivado/top.xsa

puts "=== ALL DONE ==="
