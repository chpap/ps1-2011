## Constraints for the video of boards/nexys_a7_top.sv. Builds with VIDEO = 0 have no such
## clocks and leave this file out.

## The two clocks of the picture, of which one runs at a time. The registers of the VGA go
## over to them as they are, and the status bits come back through two flip-flops.
set dot_25 [get_clocks -of_objects [get_pins u_mmcm/CLKOUT2]]
set dot_28 [get_clocks -of_objects [get_pins u_mmcm/CLKOUT0]]
set_clock_groups -logically_exclusive -group $dot_25 -group $dot_28
set_max_delay -datapath_only -from [get_clocks -of_objects [get_pins u_mmcm/CLKOUT3]] -to $dot_25 20.0
set_max_delay -datapath_only -from [get_clocks -of_objects [get_pins u_mmcm/CLKOUT3]] -to $dot_28 20.0
set_max_delay -datapath_only -from $dot_25 -to [get_clocks -of_objects [get_pins u_mmcm/CLKOUT3]] 20.0
set_max_delay -datapath_only -from $dot_28 -to [get_clocks -of_objects [get_pins u_mmcm/CLKOUT3]] 20.0
