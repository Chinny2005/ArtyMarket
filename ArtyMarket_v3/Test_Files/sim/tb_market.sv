`timescale 1ns/1ps
module tb_market;
    `include "case_count.svh"
    logic sys=0, rx=0, tx=0, rst_n=0, dv=0, er=0, kill=0;
    logic [3:0] rxd=0;
    wire [3:0] txd;
    wire en, activity, sof, accepted, dropped, ready, halted, overflow;
    wire [31:0] updates, rejects, intents;
    logic [1279:0] vectors [0:CASE_COUNT-1];
    logic [623:0] expected [0:CASE_COUNT-1];
    integer wanted=0, seen=0, decoded=0, n=0, idle=100;
    logic [3:0] target;

    // Independent PHY and core clocks
    always #5 sys = ~sys;
    always #20 rx = ~rx;
    initial begin
        #7;
        forever #20 tx = ~tx;
    end

    // Entire portable hardware pipeline
    accelerator dut(
        .clk(sys),.rst_n(rst_n),.kill(kill),
        .rx_clk(rx),.rx_rst_n(rst_n),.rx_dv(dv),.rx_er(er),.rxd(rxd),
        .tx_clk(tx),.tx_rst_n(rst_n),.txd(txd),.tx_en(en),
        .activity(activity),.sof(sof),.accepted(accepted),.dropped(dropped),
        .initialized(ready),.halted(halted),.overflow(overflow),
        .update_count(updates),.reject_count(rejects),.intent_count(intents)
    );

    // Drive one MII frame and one interframe gap
    task automatic drive(input logic [1279:0] row_data);
        integer length_bytes;
        begin
            length_bytes = int'(row_data[1271:1264]);
            kill = row_data[1272];
            for (integer j=0;j<length_bytes*2;j=j+1) begin
                @(negedge rx);
                dv = 1;
                er = row_data[1273] && j == 64;
                rxd = row_data[1256 - 8*(j/2) + 4*(j%2) +: 4];
            end
            if (row_data[1274]) begin
                @(negedge rx);
                rxd = 4'hC;
            end
            @(negedge rx);
            dv = 0;
            er = 0;
            rxd = 0;
            repeat (23) @(negedge rx);
        end
    endtask

    // Verify the preamble, packet body, reply checksums and gap at the PHY pins
    always @(posedge rx) if (accepted) decoded = decoded + 1;
    always @(posedge tx) begin
        if (en) begin
            if (seen >= wanted || n >= 156) $fatal(1,"Unexpected reply or extra nibble");
            if (n == 0 && idle < 24) $fatal(1,"Interframe gap too short");
            target = expected[seen][616 - 8*(n/2) + 4*(n%2) +: 4];
            if (txd !== target) $fatal(1,"Reply %0d nibble %0d got %x expected %x",seen,n,txd,target);
            n = n+1;
            idle = 0;
        end else begin
            if (n != 0) begin
                if (n != 156) $fatal(1,"Truncated reply");
                seen = seen+1;
                n = 0;
            end
            idle = idle+1;
        end
    end

    // Full-rate scripted traffic
    initial begin
        $readmemh("frames.mem",vectors);
        for (integer j=0;j<CASE_COUNT;j=j+1) begin
            if (^vectors[j] === 1'bx) $fatal(1,"Missing vector %0d",j);
            if (|vectors[j][623:0]) begin
                expected[wanted] = vectors[j][623:0];
                wanted = wanted + 1;
            end
        end
        if (wanted == 0) $fatal(1,"Load frames.mem");
        #300;
        rst_n = 1;
        wait (ready);
        for (integer i=0;i<CASE_COUNT;i=i+1) drive(vectors[i]);
        repeat (800) @(posedge tx);
        if (seen != wanted || decoded != wanted || overflow || !halted) $fatal(1,"Frame counts or fail-stop mismatch");
        if (updates+rejects != wanted || intents != 4) $fatal(1,"Book counters mismatch");
        $display("PASS  %0d MII frames, %0d replies, %0d updates, %0d rejections, %0d intents",CASE_COUNT,seen,updates,rejects,intents);
        $finish;
    end

    // Deadlock guard
    initial begin
        #4000000;
        $fatal(1,"Simulation timeout");
    end
endmodule
