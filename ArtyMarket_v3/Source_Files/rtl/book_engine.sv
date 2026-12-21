`timescale 1ns/1ps
module book_engine #(
    parameter integer STALE_CYCLES = 500000000
)(
    input wire clk, rst_n, kill, overflow,
    input wire [255:0] request,
    input wire request_valid, reply_ready,
    output wire take, initialized,
    output logic [255:0] response,
    output logic reply_valid,
    output wire halted,
    output logic [31:0] update_count, reject_count, intent_count
);
    // Transaction stages and result codes
    localparam [4:0] CLEAR=0, IDLE=1, READ_ORDER=2, LATCH_ORDER=3, CHECK=4,
        OLD_READ=5, OLD_LATCH=6, OLD_CALC=7, OLD_MASK=8, OLD_WRITE=9,
        NEW_READ=10, NEW_LATCH=11, NEW_CALC=12, NEW_MASK=13, NEW_WRITE=14,
        GROUP_PICK=15, LEVEL_PICK=16, DEPTH_READ=17, UPDATE_TOP=18,
        SNAPSHOT=19, CALC_SPREAD=20, SELECT_SPREAD=21, CLIP_SIZE=22,
        RISK_CALC=23, RISK=24, EMIT=25, SEND=26;
    localparam [7:0] OK=0, STALE_SEQ=1, GAP=2, HALTED=3, COLLISION=4, DUPLICATE=5,
        MISSING=6, INVALID=7, OVERRUN=8;
    localparam [31:0] BASE_PRICE=101120;
    logic [4:0] state;
    logic [11:0] clear_idx;
    logic [255:0] cmd;
    logic [7:0] status;
    assign initialized = state != CLEAR;
    assign take = request_valid && state == IDLE && reply_ready;
    assign reply_valid = state == SEND;

    // Byte-aligned command fields
    wire [7:0] kind = cmd[167:160];
    wire side = cmd[152];
    wire venue = cmd[144];
    wire [15:0] symbol_id = cmd[143:128];
    wire [1:0] sym = symbol_id[1:0];
    wire [31:0] seq_num = cmd[127:96];
    wire [31:0] oid = cmd[95:64];
    wire [31:0] price = cmd[63:32];
    wire [31:0] qty = cmd[31:0];
    wire [11:0] slot = {sym,venue,oid[8:0]};
    wire sym_ok = symbol_id >= 42 && symbol_id <= 45;
    wire fields_ok = sym_ok && oid != 0 && (kind == 3 ||
        ((kind == 1 || kind == 2) && price >= BASE_PRICE && price < BASE_PRICE+256 &&
         qty > 0 && qty <= 1000000));

    // Per-venue sequence trackers
    logic [31:0] expected_seq [0:1];
    logic [1:0] frozen;
    wire [31:0] distance = seq_num - expected_seq[venue];
    assign halted = |frozen || overflow;

    // Tagged order slots and aggregate depth RAM
    (* ram_style = "block" *) logic [73:0] orders [0:4095];
    (* ram_style = "block" *) logic [31:0] depth [0:4095];
    logic [73:0] order_q, old_order;
    wire occupied = old_order[73];
    wire [31:0] old_id = old_order[72:41];
    wire old_side = old_order[40];
    wire [7:0] old_level = old_order[39:32];
    wire [31:0] old_qty = old_order[31:0];
    logic [31:0] depth_q, depth_value, next_qty;
    logic [3:0] lane, best_group;
    logic [7:0] best_tick;
    wire removing = state >= OLD_READ && state <= OLD_WRITE;
    wire inserting = state >= NEW_READ && state <= NEW_WRITE;
    wire [7:0] level = removing ? old_level : (inserting ? price[7:0] : best_tick);
    wire [11:0] depth_addr = {lane,level};
    wire order_write = state == NEW_WRITE || (state == OLD_WRITE && kind == 3);
    wire depth_write = state == OLD_WRITE || state == NEW_WRITE;

    // Single write address and enable per block RAM
    wire clearing = state == CLEAR;
    wire [11:0] order_waddr = clearing ? clear_idx : slot;
    wire [73:0] order_wdata = clearing || kind == 3 ? 74'd0 :
                             {1'b1,oid,side,price[7:0],qty};
    wire [11:0] depth_waddr = clearing ? clear_idx : depth_addr;
    wire [31:0] depth_wdata = clearing ? 32'd0 : next_qty;
    wire order_we = clearing || order_write;
    wire depth_we = clearing || depth_write;

    // Independent synchronous read and write ports
    always_ff @(posedge clk)
        if (order_we) orders[order_waddr] <= order_wdata;

    always_ff @(posedge clk)
        if (state == READ_ORDER) order_q <= orders[slot];

    always_ff @(posedge clk)
        if (state == LATCH_ORDER) old_order <= order_q;

    always_ff @(posedge clk)
        if (depth_we) depth[depth_waddr] <= depth_wdata;

    always_ff @(posedge clk)
        if (state == OLD_READ || state == NEW_READ || state == DEPTH_READ)
            depth_q <= depth[depth_addr];

    // Hierarchical price occupancy maps
    (* ram_style = "distributed" *) logic [15:0] levels [0:255];
    logic [15:0] groups [0:15];
    logic [39:0] best [0:15];
    logic [15:0] read_levels, read_groups, next_levels, next_groups;
    logic [15:0] changed_levels, changed_groups;

    // Occupancy comparison in parallel with quantity arithmetic
    always_comb begin
        changed_levels = read_levels;
        changed_levels[level[3:0]] = !removing || depth_value != old_qty;
        changed_groups = read_groups;
        changed_groups[level[7:4]] = |next_levels;
    end

    // Register each RAM read, quantity calculation and mask update
    always_ff @(posedge clk) begin
        if (state == OLD_READ || state == NEW_READ) begin
            read_levels <= levels[depth_addr[11:4]];
            read_groups <= groups[lane];
        end
        if (state == OLD_LATCH || state == NEW_LATCH)
            depth_value <= depth_q;
        if (state == OLD_CALC || state == NEW_CALC) begin
            next_qty <= removing ? depth_value - old_qty : depth_value + qty;
            next_levels <= changed_levels;
        end
        if (state == OLD_MASK || state == NEW_MASK)
            next_groups <= changed_groups;
    end

    // Bid and ask priority encoders
    function automatic [3:0] choose_level(input [15:0] mask, input ask);
        integer j;
        begin
            choose_level = 0;
            for (j=0;j<16;j=j+1) begin
                if (ask && mask[15-j]) choose_level = 4'd15 - j[3:0];
                if (!ask && mask[j]) choose_level = j[3:0];
            end
        end
    endfunction
    always_ff @(posedge clk) begin
        if (state == CLEAR) begin
            levels[clear_idx[7:0]] <= 0;
            groups[clear_idx[3:0]] <= 0;
            best[clear_idx[3:0]] <= 0;
        end else if (depth_write) begin
            levels[depth_addr[11:4]] <= next_levels;
            groups[lane] <= next_groups;
        end else if (state == UPDATE_TOP) begin
            best[lane] <= groups[lane] == 0 ? 40'b0 : {depth_q,best_tick};
        end
    end

    // Staleness timers per symbol and venue
    logic [31:0] age [0:7];
    integer k;
    always_ff @(posedge clk) begin
        for (k=0;k<8;k=k+1) begin
            if (!rst_n) age[k] <= STALE_CYCLES;
            else if (state == UPDATE_TOP && {sym,venue} == k[2:0]) age[k] <= 0;
            else if (age[k] < STALE_CYCLES) age[k] <= age[k] + 1'b1;
        end
    end

    // Registered spread candidates and quantities capped at the order size limit
    logic [39:0] bid_a, ask_a, bid_b, ask_b;
    logic stale_book;
    logic [8:0] ab, ba;
    logic valid_ab, valid_ba;
    logic [6:0] size_bid_a, size_ask_a, size_bid_b, size_ask_b;
    function automatic [6:0] cap_size(input [31:0] q);
        cap_size = q > 100 ? 7'd100 : q[6:0];
    endfunction

    // Select the better cross using registered prices and spreads
    wire cross_ab = valid_ab && !ab[8] && ab >= 3;
    wire cross_ba = valid_ba && !ba[8] && ba >= 3;
    wire prefer_b = cross_ba && (!cross_ab || ba > ab);
    logic opportunity, buy_b;
    logic [7:0] buy_tick, sell_tick;
    logic [6:0] buy_size, sell_size;
    logic [15:0] clip;

    // Reserved simulated positions and paired order limits
    logic signed [17:0] net_a [0:3];
    logic [15:0] reserved;
    logic [3:0] armed;
    wire signed [17:0] signed_clip = $signed({2'b00,clip});
    logic signed [17:0] next_a;
    logic [15:0] next_reserved;
    wire exceeds = next_a > 18'sd200 || next_a < -18'sd200 ||
                   next_reserved > 16'd10000;
    wire fire = status == OK && opportunity && armed[sym] &&
                !kill && !stale_book && !halted && !exceeds;
    logic [7:0] flags;
    logic [31:0] intent;
    wire [39:0] local_bid = venue ? bid_b : bid_a;
    wire [39:0] local_ask = venue ? ask_b : ask_a;
    wire [31:0] bid_px = sym_ok && |local_bid[39:8] ? BASE_PRICE + {24'b0,local_bid[7:0]} : 0;
    wire [31:0] ask_px = sym_ok && |local_ask[39:8] ? BASE_PRICE + {24'b0,local_ask[7:0]} : 0;

    // Order validation before any book write
    logic [7:0] verdict;
    always_comb begin
        verdict = OK;
        if (overflow) verdict = OVERRUN;
        else if (frozen[venue]) verdict = HALTED;
        else if (distance != 0) verdict = distance[31] ? STALE_SEQ : GAP;
        else if (!fields_ok) verdict = INVALID;
        else if (occupied && old_id != oid) verdict = COLLISION;
        else if (kind == 1 && occupied) verdict = DUPLICATE;
        else if (kind != 1 && !occupied) verdict = MISSING;
        else if (kind == 2 && side != old_side) verdict = INVALID;
    end

    // Serialized book updates and one response per admitted command
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= CLEAR;
            clear_idx <= 0;
            cmd <= 0;
            status <= 0;
            lane <= 0;
            best_group <= 0;
            best_tick <= 0;
            expected_seq[0] <= 1;
            expected_seq[1] <= 1;
            frozen <= 0;
            armed <= 4'hF;
            reserved <= 0;
            for (integer j=0;j<4;j=j+1) net_a[j] <= 0;
            update_count <= 0;
            reject_count <= 0;
            intent_count <= 0;
            response <= 0;
        end else begin
            case (state)
                CLEAR: begin
                    clear_idx <= clear_idx + 1'b1;
                    if (&clear_idx) state <= IDLE;
                end
                IDLE: if (take) begin
                    cmd <= request;
                    state <= READ_ORDER;
                end
                READ_ORDER: state <= LATCH_ORDER;
                LATCH_ORDER: state <= CHECK;
                CHECK: begin
                    status <= verdict;
                    if (verdict != OK) begin
                        reject_count <= reject_count + 1'b1;
                        if (verdict != STALE_SEQ) frozen[venue] <= 1;
                        state <= SNAPSHOT;
                    end else begin
                        expected_seq[venue] <= seq_num + 1'b1;
                        lane <= {sym,venue,(kind == 3 ? old_side : side)};
                        state <= kind == 1 ? NEW_READ : OLD_READ;
                    end
                end
                OLD_READ: state <= OLD_LATCH;
                OLD_LATCH: state <= OLD_CALC;
                OLD_CALC: state <= OLD_MASK;
                OLD_MASK: state <= OLD_WRITE;
                OLD_WRITE: state <= kind == 3 ? GROUP_PICK : NEW_READ;
                NEW_READ: state <= NEW_LATCH;
                NEW_LATCH: state <= NEW_CALC;
                NEW_CALC: state <= NEW_MASK;
                NEW_MASK: state <= NEW_WRITE;
                NEW_WRITE: state <= GROUP_PICK;
                GROUP_PICK: begin
                    best_group <= choose_level(groups[lane],lane[0]);
                    state <= LEVEL_PICK;
                end
                LEVEL_PICK: begin
                    best_tick <= {best_group,choose_level(levels[{lane,best_group}],lane[0])};
                    state <= DEPTH_READ;
                end
                DEPTH_READ: state <= UPDATE_TOP;
                UPDATE_TOP: begin
                    update_count <= update_count + 1'b1;
                    state <= SNAPSHOT;
                end
                SNAPSHOT: begin
                    bid_a <= best[{sym,2'b00}];
                    ask_a <= best[{sym,2'b01}];
                    bid_b <= best[{sym,2'b10}];
                    ask_b <= best[{sym,2'b11}];
                    stale_book <= !sym_ok || age[{sym,1'b0}] >= STALE_CYCLES ||
                                             age[{sym,1'b1}] >= STALE_CYCLES;
                    state <= CALC_SPREAD;
                end
                CALC_SPREAD: begin
                    ab <= {1'b0,bid_b[7:0]} - {1'b0,ask_a[7:0]};
                    ba <= {1'b0,bid_a[7:0]} - {1'b0,ask_b[7:0]};
                    valid_ab <= |bid_b[39:8] && |ask_a[39:8];
                    valid_ba <= |bid_a[39:8] && |ask_b[39:8];
                    size_bid_a <= cap_size(bid_a[39:8]);
                    size_ask_a <= cap_size(ask_a[39:8]);
                    size_bid_b <= cap_size(bid_b[39:8]);
                    size_ask_b <= cap_size(ask_b[39:8]);
                    state <= SELECT_SPREAD;
                end
                SELECT_SPREAD: begin
                    opportunity <= sym_ok && (cross_ab || cross_ba);
                    buy_b <= prefer_b;
                    buy_tick <= prefer_b ? ask_b[7:0] : ask_a[7:0];
                    sell_tick <= prefer_b ? bid_a[7:0] : bid_b[7:0];
                    buy_size <= prefer_b ? size_ask_b : size_ask_a;
                    sell_size <= prefer_b ? size_bid_a : size_bid_b;
                    state <= CLIP_SIZE;
                end
                CLIP_SIZE: begin
                    clip <= {9'd0,(buy_size < sell_size ? buy_size : sell_size)};
                    state <= RISK_CALC;
                end
                RISK_CALC: begin
                    next_a <= buy_b ? net_a[sym] - signed_clip : net_a[sym] + signed_clip;
                    next_reserved <= reserved + clip;
                    state <= RISK;
                end
                RISK: begin
                    flags <= {overflow,opportunity,halted,kill,stale_book,
                              opportunity && !fire,fire && buy_b,fire};
                    intent <= fire ? {clip,buy_tick,sell_tick} : 32'b0;
                    if (status == OK && !opportunity) armed[sym] <= 1;
                    if (fire) begin
                        armed[sym] <= 0;
                        reserved <= next_reserved;
                        net_a[sym] <= next_a;
                        intent_count <= intent_count + 1'b1;
                    end
                    state <= EMIT;
                end
                EMIT: begin
                    response <= {cmd[255:192],16'h4D52,8'd1,status,7'd0,venue,flags,
                                 symbol_id,seq_num,bid_px,ask_px,intent};
                    state <= SEND;
                end
                SEND: if (reply_ready) state <= IDLE;
                default: state <= CLEAR;
            endcase
        end
    end
endmodule
