# Arty A7-100T revision D or E clock and controls
set_property -dict {PACKAGE_PIN E3 IOSTANDARD LVCMOS33} [get_ports CLK100MHZ]
set_property -dict {PACKAGE_PIN D9 IOSTANDARD LVCMOS33} [get_ports btn0]
set_property -dict {PACKAGE_PIN A8 IOSTANDARD LVCMOS33} [get_ports sw0]
set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]

# Green LEDs LD4 through LD7 and RGB LED 0
set_property -dict {PACKAGE_PIN H5 IOSTANDARD LVCMOS33} [get_ports led0]
set_property -dict {PACKAGE_PIN J5 IOSTANDARD LVCMOS33} [get_ports led5]
set_property -dict {PACKAGE_PIN T9 IOSTANDARD LVCMOS33} [get_ports led6]
set_property -dict {PACKAGE_PIN T10 IOSTANDARD LVCMOS33} [get_ports led7]
set_property -dict {PACKAGE_PIN G6 IOSTANDARD LVCMOS33} [get_ports fault_red]
set_property -dict {PACKAGE_PIN F6 IOSTANDARD LVCMOS33} [get_ports intent_green]

# PHY reference and active-low reset
set_property -dict {PACKAGE_PIN G18 IOSTANDARD LVCMOS33} [get_ports eth_ref_clk]
set_property -dict {PACKAGE_PIN C16 IOSTANDARD LVCMOS33} [get_ports eth_rstn]

# MII receiver
set_property -dict {PACKAGE_PIN F15 IOSTANDARD LVCMOS33} [get_ports eth_rx_clk]
set_property -dict {PACKAGE_PIN G16 IOSTANDARD LVCMOS33} [get_ports eth_rx_dv]
set_property -dict {PACKAGE_PIN C17 IOSTANDARD LVCMOS33} [get_ports eth_rxerr]
set_property -dict {PACKAGE_PIN D18 IOSTANDARD LVCMOS33} [get_ports {eth_rxd[0]}]
set_property -dict {PACKAGE_PIN E17 IOSTANDARD LVCMOS33} [get_ports {eth_rxd[1]}]
set_property -dict {PACKAGE_PIN E18 IOSTANDARD LVCMOS33} [get_ports {eth_rxd[2]}]
set_property -dict {PACKAGE_PIN G17 IOSTANDARD LVCMOS33} [get_ports {eth_rxd[3]}]

# MII transmitter
set_property -dict {PACKAGE_PIN H16 IOSTANDARD LVCMOS33} [get_ports eth_tx_clk]
set_property -dict {PACKAGE_PIN H15 IOSTANDARD LVCMOS33} [get_ports eth_tx_en]
set_property -dict {PACKAGE_PIN H14 IOSTANDARD LVCMOS33} [get_ports {eth_txd[0]}]
set_property -dict {PACKAGE_PIN J14 IOSTANDARD LVCMOS33} [get_ports {eth_txd[1]}]
set_property -dict {PACKAGE_PIN J13 IOSTANDARD LVCMOS33} [get_ports {eth_txd[2]}]
set_property -dict {PACKAGE_PIN H17 IOSTANDARD LVCMOS33} [get_ports {eth_txd[3]}]

# Clock definitions for 100 Mbps full duplex
create_clock -name sys_clk -period 10.000 [get_ports CLK100MHZ]
create_clock -name rx_clk -period 40.000 [get_ports eth_rx_clk]
create_clock -name tx_clk -period 40.000 [get_ports eth_tx_clk]
create_generated_clock -name phy_ref -source [get_pins phy_clock/C] -divide_by 1 [get_ports eth_ref_clk]

# PHY timing with a one nanosecond board allowance
set_input_delay -clock rx_clk -min 9.000 [get_ports {eth_rxd[*] eth_rx_dv eth_rxerr}]
set_input_delay -clock rx_clk -max 31.000 [get_ports {eth_rxd[*] eth_rx_dv eth_rxerr}]
set_output_delay -clock tx_clk -max 11.000 [get_ports {eth_txd[*] eth_tx_en}]
set_output_delay -clock tx_clk -min -1.000 [get_ports {eth_txd[*] eth_tx_en}]

# Independent domains with bounded FIFO crossing delays
set_max_delay -datapath_only -from [get_clocks sys_clk] -to [get_clocks rx_clk] 9.000
set_max_delay -datapath_only -from [get_clocks rx_clk] -to [get_clocks sys_clk] 9.000
set_max_delay -datapath_only -from [get_clocks sys_clk] -to [get_clocks tx_clk] 9.000
set_max_delay -datapath_only -from [get_clocks tx_clk] -to [get_clocks sys_clk] 9.000

# Unsampled status outputs and synchronized mechanical inputs
set_false_path -from [get_ports {btn0 sw0}]
set_false_path -to [get_ports {led0 led5 led6 led7 fault_red intent_green eth_rstn}]
