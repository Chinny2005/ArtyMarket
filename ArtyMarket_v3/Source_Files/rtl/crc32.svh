// Ethernet reflected CRC update
function automatic [31:0] crc_byte(input [31:0] state, input [7:0] octet);
    reg [31:0] c;
    integer i;
    begin
        c = state ^ {24'd0, octet};
        for (i = 0; i < 8; i = i + 1)
            c = (c >> 1) ^ (32'hEDB88320 & {32{c[0]}});
        crc_byte = c;
    end
endfunction
