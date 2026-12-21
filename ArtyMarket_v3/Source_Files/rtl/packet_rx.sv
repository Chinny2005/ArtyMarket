`timescale 1ns/1ps
module packet_rx #(
    parameter [47:0] LOCAL_MAC = 48'h020000000002,
    parameter [31:0] HOST_IP = 32'hC0A83201,
    parameter [31:0] LOCAL_IP = 32'hC0A83202,
    parameter [31:0] BCAST_IP = 32'hC0A832FF
)(
    input wire clk, rst_n, sof, valid, eof, bad,
    input wire [7:0] data,
    output logic accepted, dropped,
    output logic [255:0] command_word
);
    `include "crc32.svh"

    // Streaming parser state
    logic [7:0] idx, high_byte;
    logic [47:0] dst, src;
    logic [31:0] source_ip, target_ip, crc;
    logic [15:0] sport, udp_check;
    logic [21:0] ip_sum, udp_sum;
    logic [191:0] payload;
    logic error;
    wire [15:0] pair = {high_byte,data};
    wire format_ok;
    md_payload_decoder decoder(.payload(payload),.format_ok(format_ok));

    // End-around carry reduction
    function automatic sum_ok(input [21:0] acc);
        reg [16:0] tmp;
        begin
            tmp = {1'b0,acc[15:0]} + {11'd0,acc[21:16]};
            sum_ok = (tmp[15:0] + {15'd0,tmp[16]}) == 16'hFFFF;
        end
    endfunction

    // Destination, source and integrity checks
    wire addressed = (dst == LOCAL_MAC || dst == 48'hFFFFFFFFFFFF) &&
                     (target_ip == LOCAL_IP || target_ip == BCAST_IP) &&
                     source_ip == HOST_IP && src != 0 && !src[40] && sport != 0;
    wire checks_ok = sum_ok(ip_sum) && (udp_check == 0 || sum_ok(udp_sum));
    wire frame_ok = !bad && !error && idx == 70 && crc == 32'hDEBB20E3 &&
                    addressed && checks_ok && format_ok;

    // Collect an untagged IPv4 datagram and include the FCS in the CRC
    always_ff @(posedge clk) begin
        accepted <= 0;
        dropped <= 0;
        if (!rst_n || sof) begin
            idx <= 0;
            high_byte <= 0;
            crc <= 32'hFFFFFFFF;
            error <= 0;
            ip_sum <= 0;
            udp_sum <= 22'd49;
            dst <= 0;
            src <= 0;
            source_ip <= 0;
            target_ip <= 0;
            sport <= 0;
            udp_check <= 0;
            payload <= 0;
        end else if (valid) begin
            if (idx != 255) idx <= idx + 1'b1;
            crc <= crc_byte(crc,data);
            if (!idx[0]) high_byte <= data;
            if (idx < 6) dst <= {dst[39:0],data};
            if (idx >= 6 && idx < 12) src <= {src[39:0],data};
            if (idx >= 26 && idx < 30) source_ip <= {source_ip[23:0],data};
            if (idx >= 30 && idx < 34) target_ip <= {target_ip[23:0],data};
            if (idx >= 42 && idx < 66) payload <= {payload[183:0],data};
            if (idx[0] && idx >= 15 && idx <= 33) ip_sum <= ip_sum + {6'd0,pair};
            if (idx[0] && idx >= 27 && idx <= 65) udp_sum <= udp_sum + {6'd0,pair};

            // Fixed header lengths, unfragmented UDP and service port
            case (idx)
                13: if (pair != 16'h0800) error <= 1;
                14: if (data != 8'h45) error <= 1;
                17: if (pair != 52) error <= 1;
                21: if ((pair & 16'hBFFF) != 0) error <= 1;
                22: if (data == 0) error <= 1;
                23: if (data != 17) error <= 1;
                35: sport <= pair;
                37: if (pair != 5005) error <= 1;
                39: if (pair != 32) error <= 1;
                41: udp_check <= pair;
                default: ;
            endcase
        end else if (eof) begin
            accepted <= frame_ok;
            dropped <= !frame_ok;
            if (frame_ok) command_word <= {src,sport,payload};
        end
    end
endmodule
