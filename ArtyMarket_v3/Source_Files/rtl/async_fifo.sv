`timescale 1ns/1ps
module async_fifo #(
    parameter integer WIDTH = 256,
    parameter integer A = 4
)(
    input wire wclk, wrst_n, push,
    input wire [WIDTH-1:0] din,
    output wire full,
    input wire rclk, rrst_n, pop,
    output wire [WIDTH-1:0] dout,
    output wire empty
);
    // Distributed dual-clock storage
    (* ram_style = "distributed" *) logic [WIDTH-1:0] ram [0:(1<<A)-1];
    logic [A:0] wp, rp;
    (* KEEP = "TRUE", DONT_TOUCH = "TRUE" *) logic [A:0] wgray, rgray;
    (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO", DONT_TOUCH = "TRUE" *) logic [A:0] rg1, rg2, wg1, wg2;

    // Gray pointer synchronization
    always_ff @(posedge wclk) begin
        if (!wrst_n) begin
            rg1 <= 0;
            rg2 <= 0;
        end else begin
            rg1 <= rgray;
            rg2 <= rg1;
        end
    end
    always_ff @(posedge rclk) begin
        if (!rrst_n) begin
            wg1 <= 0;
            wg2 <= 0;
        end else begin
            wg1 <= wgray;
            wg2 <= wg1;
        end
    end

    // Full and empty flags
    assign full = wgray == {~rg2[A:A-1], rg2[A-2:0]};
    assign empty = rgray == wg2;
    assign dout = ram[rp[A-1:0]];

    // Write port
    wire [A:0] wn = wp + 1'b1;
    always_ff @(posedge wclk) begin
        if (!wrst_n) begin
            wp <= 0;
            wgray <= 0;
        end else if (push && !full) begin
            ram[wp[A-1:0]] <= din;
            wp <= wn;
            wgray <= wn ^ (wn >> 1);
        end
    end

    // Read port
    wire [A:0] rn = rp + 1'b1;
    always_ff @(posedge rclk) begin
        if (!rrst_n) begin
            rp <= 0;
            rgray <= 0;
        end else if (pop && !empty) begin
            rp <= rn;
            rgray <= rn ^ (rn >> 1);
        end
    end
endmodule
