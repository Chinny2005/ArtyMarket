`timescale 1ns/1ps
module md_payload_decoder(
    input wire [191:0] payload,
    output wire format_ok
);
    // Fixed-width market message envelope
    wire [15:0] magic = payload[191:176];
    wire [7:0] version = payload[175:168];
    wire [7:0] kind = payload[167:160];
    wire [7:0] side = payload[159:152];
    wire [7:0] venue = payload[151:144];
    wire venue_ok = (version == 1 && venue == 0) || (version == 2 && venue < 2);
    assign format_ok = magic == 16'h4D44 && venue_ok &&
                       kind >= 1 && kind <= 3 && side <= 1;
endmodule
