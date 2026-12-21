`timescale 1ns/1ps
// Retriggerable visible pulse
module pulse_led #(parameter integer CYCLES=5000000)(
    input wire clk, rst_n, pulse,
    output wire light
);
    localparam integer WIDTH = $clog2(CYCLES+1);
    logic [WIDTH-1:0] remaining;
    always_ff @(posedge clk) begin
        if (!rst_n) remaining <= 0;
        else if (pulse) remaining <= CYCLES[WIDTH-1:0];
        else if (remaining != 0) remaining <= remaining - 1'b1;
    end
    assign light = remaining != 0;
endmodule
