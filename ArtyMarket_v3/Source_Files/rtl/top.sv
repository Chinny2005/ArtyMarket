`timescale 1ns/1ps
module top(
    input wire CLK100MHZ, btn0, sw0,
    input wire eth_rx_clk, eth_rx_dv, eth_rxerr, eth_tx_clk,
    input wire [3:0] eth_rxd,
    output wire eth_ref_clk, eth_rstn, eth_tx_en,
    output wire [3:0] eth_txd,
    output wire led0, led5, led6, led7,
    output wire fault_red, intent_green
);
    // Buffered board and PHY clocks
    wire osc, sys, rx_pin, tx_pin, rx_clk, tx_clk;
    IBUF sys_ibuf(.I(CLK100MHZ),.O(osc));
    BUFG sys_buf(.I(osc),.O(sys));
    IBUF rx_ibuf(.I(eth_rx_clk),.O(rx_pin));
    IBUF tx_ibuf(.I(eth_tx_clk),.O(tx_pin));
    BUFG rx_buf(.I(rx_pin),.O(rx_clk));
    BUFG tx_buf(.I(tx_pin),.O(tx_clk));

    // Fixed 100 MHz to 25 MHz MMCM and forwarded PHY clock
    wire feedback, fb, ref_raw, clk25, locked;
    MMCME2_BASE #(
        .CLKIN1_PERIOD(10.0),.DIVCLK_DIVIDE(1),.CLKFBOUT_MULT_F(10.0),
        .CLKOUT0_DIVIDE_F(40.0),.CLKOUT0_DUTY_CYCLE(0.5)
    ) mmcm(
        .CLKIN1(sys),.CLKFBIN(fb),.CLKFBOUT(feedback),.CLKOUT0(ref_raw),
        .RST(1'b0),.PWRDWN(1'b0),.LOCKED(locked)
    );
    BUFG fb_buf(.I(feedback),.O(fb));
    BUFG ref_buf(.I(ref_raw),.O(clk25));
    ODDR #(.DDR_CLK_EDGE("SAME_EDGE"),.INIT(1'b0),.SRTYPE("SYNC")) phy_clock(
        .C(clk25),.CE(1'b1),.D1(1'b1),.D2(1'b0),.R(1'b0),.S(1'b0),.Q(eth_ref_clk)
    );

    // Physical controls and 20 ms PHY startup delay
    (* ASYNC_REG = "TRUE" *) logic [1:0] lock_pipe=0, button_pipe=0, kill_pipe=0;
    logic [20:0] startup=0;
    logic run=0;
    always_ff @(posedge sys) begin
        lock_pipe <= {lock_pipe[0],locked};
        button_pipe <= {button_pipe[0],btn0};
        kill_pipe <= {kill_pipe[0],sw0};
        if (!lock_pipe[1] || button_pipe[1]) begin
            startup <= 0;
            run <= 0;
        end else if (startup != 21'd2000000) begin
            startup <= startup + 1'b1;
            run <= 0;
        end else run <= 1;
    end
    assign eth_rstn = run;

    // Asynchronous assertion with synchronous reset release in each PHY domain
    (* ASYNC_REG = "TRUE" *) logic [3:0] rx_pipe=0, tx_pipe=0;
    always_ff @(posedge rx_clk or negedge run)
        if (!run) rx_pipe <= 0;
        else rx_pipe <= {rx_pipe[2:0],1'b1};
    always_ff @(posedge tx_clk or negedge run)
        if (!run) tx_pipe <= 0;
        else tx_pipe <= {tx_pipe[2:0],1'b1};

    // Trading accelerator datapath
    wire activity, sof, accepted, dropped, initialized, halted, overflow;
    wire [31:0] updates, rejections, intents;
    accelerator core(
        .clk(sys),.rst_n(run),.kill(kill_pipe[1]),
        .rx_clk(rx_clk),.rx_rst_n(rx_pipe[3]),.rx_dv(eth_rx_dv),.rx_er(eth_rxerr),
        .rxd(eth_rxd),.tx_clk(tx_clk),.tx_rst_n(tx_pipe[3]),
        .txd(eth_txd),.tx_en(eth_tx_en),.activity(activity),.sof(sof),
        .accepted(accepted),.dropped(dropped),.initialized(initialized),
        .halted(halted),.overflow(overflow),.update_count(updates),
        .reject_count(rejections),.intent_count(intents)
    );

    // Receive indicators in the recovered clock domain
    assign led0 = run && initialized;
    pulse_led #(.CYCLES(5000000)) ld5(.clk(rx_clk),.rst_n(rx_pipe[3]),.pulse(activity),.light(led5));
    pulse_led #(.CYCLES(5000000)) ld6(.clk(rx_clk),.rst_n(rx_pipe[3]),.pulse(sof),.light(led6));
    pulse_led #(.CYCLES(5000000)) ld7(.clk(rx_clk),.rst_n(rx_pipe[3]),.pulse(accepted),.light(led7));

    // Dim RGB status for interlocks and simulated intents
    logic [7:0] pwm=0;
    logic [31:0] previous=0;
    wire flash;
    always_ff @(posedge sys) begin
        pwm <= pwm + 1'b1;
        previous <= intents;
    end
    pulse_led #(.CYCLES(20000000)) signal_led(.clk(sys),.rst_n(run),.pulse(previous != intents),.light(flash));
    assign fault_red = run && (halted || kill_pipe[1]) && pwm < 16;
    assign intent_green = run && flash && pwm < 16;
endmodule

