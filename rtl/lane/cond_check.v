module cond_check (
    input [3:0] cond,
    input [3:0] nzcv,
    output reg pass
);

    always@(*)begin
        if(cond == 4'b0000 && nzcv[2])begin
            pass = 1;
        end
        else if (cond == 4'b0001 && ~nzcv[2]) begin
            pass = 1;
        end
        else if (cond == 4'b0010 && nzcv[1]) begin
            pass = 1;
        end
        else if (cond == 4'b0011 && ~nzcv[1]) begin
            pass = 1;
        end
        else if (cond == 4'b0100 && nzcv[3]) begin
            pass = 1;
        end
        else if (cond == 4'b0101 && ~nzcv[3]) begin
            pass = 1;
        end
        else if (cond == 4'b0110 && nzcv[0]) begin
            pass = 1;
        end
        else if (cond == 4'b0111 && ~nzcv[0]) begin
            pass = 1;
        end
        else if (cond == 4'b1000 && nzcv[1] && ~nzcv[2]) begin
            pass = 1;
        end
        else if (cond == 4'b1001 && (~nzcv[1] || nzcv[2])) begin
            pass = 1;
        end
        else if (cond == 4'b1010 && (nzcv[3] == nzcv[0])) begin
            pass = 1;
        end
        else if (cond == 4'b1011 && (nzcv[3] != nzcv[0])) begin
            pass = 1;
        end
        else if (cond == 4'b1100 && ~nzcv[2] && (nzcv[3] == nzcv[0])) begin
            pass = 1;
        end
        else if (cond == 4'b1101 && (nzcv[2] || (nzcv[3] != nzcv[0]))) begin
            pass = 1;
        end
        else if (cond == 4'b1110) begin
            pass = 1;
        end
        else if (cond == 4'b1111) begin
            pass = 0;
        end
        else begin
            pass = 0;
        end
    end

endmodule