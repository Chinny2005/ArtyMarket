# Gray pointer paths into the first synchronizer stage
set_bus_skew -from [get_cells -hier -filter {NAME =~ */input_queue/wgray_reg* && REF_NAME =~ FD*}] -to [get_cells -hier -filter {NAME =~ */input_queue/wg1_reg* && REF_NAME =~ FD*}] 8.000
set_bus_skew -from [get_cells -hier -filter {NAME =~ */input_queue/rgray_reg* && REF_NAME =~ FD*}] -to [get_cells -hier -filter {NAME =~ */input_queue/rg1_reg* && REF_NAME =~ FD*}] 8.000
set_bus_skew -from [get_cells -hier -filter {NAME =~ */output_queue/wgray_reg* && REF_NAME =~ FD*}] -to [get_cells -hier -filter {NAME =~ */output_queue/wg1_reg* && REF_NAME =~ FD*}] 8.000
set_bus_skew -from [get_cells -hier -filter {NAME =~ */output_queue/rgray_reg* && REF_NAME =~ FD*}] -to [get_cells -hier -filter {NAME =~ */output_queue/rg1_reg* && REF_NAME =~ FD*}] 8.000
