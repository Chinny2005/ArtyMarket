`timescale 1ns/1ps
module accelerator #(
    parameter integer STALE_CYCLES = 500000000
)(
    input wire clk, rst_n, kill,
    input wire rx_clk, rx_rst_n, rx_dv, rx_er,
    input wire [3:0] rxd,
    input wire tx_clk, tx_rst_n,
    output wire [3:0] txd,
    output wire tx_en,
    output wire activity, sof, accepted, dropped,
    output wire initialized, halted, overflow,
    output wire [31:0] update_count, reject_count, intent_count
);
    // Frame acquisition and validation in the receive domain
    wire octet_valid, eof, bad;
    wire [7:0] octet;
    wire [255:0] decoded;
    mii_rx ingress(
        .clk(rx_clk),.rst_n(rx_rst_n),.dv(rx_dv),.er(rx_er),.rxd(rxd),
        .activity(activity),.sof(sof),.valid(octet_valid),.eof(eof),.bad(bad),.data(octet)
    );
    packet_rx parser(
        .clk(rx_clk),.rst_n(rx_rst_n),.sof(sof),.valid(octet_valid),.eof(eof),
        .bad(bad),.data(octet),.accepted(accepted),.dropped(dropped),.command_word(decoded)
    );

    // Ingress queue and latched overflow interlock
    wire rx_full, rx_empty, take_cmd;
    wire [255:0] request;
    async_fifo input_queue(
        .wclk(rx_clk),.wrst_n(rx_rst_n),.push(accepted),.din(decoded),.full(rx_full),
        .rclk(clk),.rrst_n(rst_n),.pop(take_cmd),.dout(request),.empty(rx_empty)
    );
    logic lost;
    (* ASYNC_REG = "TRUE" *) logic [1:0] lost_sync;
    always_ff @(posedge rx_clk) begin
        if (!rx_rst_n) lost <= 0;
        else if (accepted && rx_full) lost <= 1;
    end
    always_ff @(posedge clk) begin
        if (!rst_n) lost_sync <= 0;
        else lost_sync <= {lost_sync[0],lost};
    end
    assign overflow = lost_sync[1];

    // Single-writer market state at 100 MHz
    wire reply_valid, tx_full, tx_empty, take_tx;
    wire [255:0] reply, packet;
    book_engine #(.STALE_CYCLES(STALE_CYCLES)) engine(
        .clk(clk),.rst_n(rst_n),.kill(kill),.overflow(overflow),
        .request(request),.request_valid(!rx_empty),.reply_ready(!tx_full),.take(take_cmd),
        .initialized(initialized),.response(reply),.reply_valid(reply_valid),.halted(halted),
        .update_count(update_count),.reject_count(reject_count),.intent_count(intent_count)
    );

    // Egress queue and PHY-clocked reply serializer
    async_fifo output_queue(
        .wclk(clk),.wrst_n(rst_n),.push(reply_valid),.din(reply),.full(tx_full),
        .rclk(tx_clk),.rrst_n(tx_rst_n),.pop(take_tx),.dout(packet),.empty(tx_empty)
    );
    packet_tx egress(
        .clk(tx_clk),.rst_n(tx_rst_n),.word_in(packet),.valid(!tx_empty),.take(take_tx),
        .txd(txd),.tx_en(tx_en)
    );
endmodule
