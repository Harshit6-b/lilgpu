module regfile_top(
    input clk,
    input [2:0] rwarp,
    input [3:0] ra_a, ra_b, ra_c,
    input [31:0] pc8,
    output [31:0] rd_a, rd_b, rd_c,
    output [31:0] val_a, val_b, val_c,
    output [3:0] nzcv,
    input we, input [2:0] wwarp, input [3:0] wa, input [31:0] wd,
    input fwe, input [2:0] fwarp, input [3:0] fnzcv
);
    regfile regs(.clk(clk),.rwarp(rwarp),.ra_a(ra_a),.ra_b(ra_b),.ra_c(ra_c),
        .rd_a(rd_a),.rd_b(rd_b),.rd_c(rd_c),.nzcv(nzcv),
        .we(we),.wwarp(wwarp),.wa(wa),.wd(wd),
        .fwe(fwe),.fwarp(fwarp),.fnzcv(fnzcv));
    pc_mux ma(.ra(ra_a),.rd(rd_a),.pc8(pc8),.val(val_a));
    pc_mux mb(.ra(ra_b),.rd(rd_b),.pc8(pc8),.val(val_b));
    pc_mux mc(.ra(ra_c),.rd(rd_c),.pc8(pc8),.val(val_c));
endmodule
