`timescale 1ns/1ps
module packet_tx(
    input wire clk, rst_n,
    input wire [255:0] word_in,
    input wire valid,
    output wire take,
    output wire [3:0] txd,
    output wire tx_en
);
    `include "crc32.svh"

    // Reply address and header constants
    localparam [47:0] MAC = 48'h020000000002;
    localparam [159:0] IP = 160'h450000340000400040115565C0A83202C0A83201;
    wire [47:0] peer_mac = word_in[255:208];
    wire [15:0] peer_port = word_in[207:192];
    wire [191:0] message = word_in[191:0];
    logic [527:0] body;
    logic active;
    logic [7:0] n;
    logic [4:0] gap;
    assign take = valid && !active && gap == 0 && rst_n;

    // UDP checksum during the preamble
    logic [191:0] words;
    logic [20:0] acc;
    logic [16:0] fold;
    logic [15:0] check_word;
    always_ff @(posedge clk) begin
        if (take) begin
            acc <= 21'h1F931 + {5'b0,peer_port};
            words <= message;
        end else if (active) begin
            if (n < 12) begin
                acc <= acc + {5'd0,words[191:176]};
                words <= {words[175:0],16'd0};
            end else if (n == 12) fold <= {1'b0,acc[15:0]} + {12'd0,acc[20:16]};
            else if (n == 13) fold <= {1'b0,fold[15:0]} + {16'd0,fold[16]};
            else if (n == 14) check_word <= &fold[15:0] ? 16'hFFFF : ~fold[15:0];
        end
    end

    // Network byte order with low MII nibble first
    logic [31:0] crc;
    wire [7:0] octet = (n[7:1] == 48) ? check_word[15:8] :
                       (n[7:1] == 49) ? check_word[7:0] : body[527:520];
    (* IOB = "TRUE" *) logic [3:0] pins;
    (* IOB = "TRUE" *) logic enable;
    assign txd = pins;
    assign tx_en = enable;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            enable <= 0;
            pins <= 0;
            active <= 0;
            n <= 0;
            gap <= 0;
            crc <= 32'hFFFFFFFF;
        end else if (!active) begin
            enable <= 0;
            pins <= 0;
            if (gap != 0) gap <= gap - 1'b1;
            if (take) begin
                body <= {peer_mac,MAC,16'h0800,IP,16'd5005,peer_port,16'd32,16'd0,message};
                active <= 1;
                n <= 0;
                crc <= 32'hFFFFFFFF;
            end
        end else begin
            enable <= 1;
            n <= n + 1'b1;
            if (n < 16) begin
                pins <= n == 15 ? 4'hD : 4'h5;
            end else if (n < 148) begin
                pins <= n[0] ? octet[7:4] : octet[3:0];
                if (n[0]) begin
                    body <= {body[519:0],8'd0};
                    crc <= crc_byte(crc,octet);
                end
            end else begin
                pins <= ~crc[3:0];
                crc <= crc >> 4;
                if (n == 155) begin
                    active <= 0;
                    gap <= 23;
                end
            end
        end
    end
endmodule
