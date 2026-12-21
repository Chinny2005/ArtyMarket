`timescale 1ns/1ps
module mii_rx(
    input wire clk, rst_n, dv, er,
    input wire [3:0] rxd,
    output logic activity, sof, valid, eof, bad,
    output logic [7:0] data
);
    // PHY input registers
    (* IOB = "TRUE" *) logic [3:0] nibble;
    (* IOB = "TRUE" *) logic v, err;
    always_ff @(posedge clk) begin
        v <= dv;
        err <= er;
        nibble <= rxd;
    end

    // Preamble acquisition and low-nibble-first byte assembly
    logic active, sync_done, half, fault;
    logic [3:0] fives, low_nibble;
    always_ff @(posedge clk) begin
        activity <= 0;
        sof <= 0;
        valid <= 0;
        eof <= 0;
        bad <= 0;
        if (!rst_n || !v) begin
            if (rst_n && active && sync_done) begin
                eof <= 1;
                bad <= fault || half;
            end
            active <= 0;
            fives <= 0;
            sync_done <= 0;
            half <= 0;
            fault <= 0;
            low_nibble <= 0;
            data <= 0;
        end else begin
            active <= 1;
            activity <= !active;
            if (err) fault <= 1;
            if (!sync_done) begin
                if (nibble == 4'h5) begin
                    if (fives != 15) fives <= fives + 1'b1;
                end else if (nibble == 4'hD && fives >= 5) begin
                    sync_done <= 1;
                    sof <= 1;
                end else begin
                    fault <= 1;
                    fives <= 0;
                end
            end else if (!half) begin
                low_nibble <= nibble;
                half <= 1;
            end else begin
                half <= 0;
                valid <= 1;
                data <= {nibble,low_nibble};
            end
        end
    end
endmodule
