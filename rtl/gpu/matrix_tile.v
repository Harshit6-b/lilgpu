// Scratchpad port-B matrix tile: C[M,N] = A[M,K] * B-transposed[N,K].
// Each input row holds 16 signed int8 values in the low byte of 16 words.
// A and B bases are 512-bit row indices; C base is a 32-bit word index.
module matrix_tile (
    input wire clk,
    input wire rst,
    input wire start,
    input wire [12:0] a_base,
    input wire [12:0] b_base,
    input wire [16:0] c_base,
    input wire [4:0] m_count,
    input wire [4:0] n_count,
    input wire [7:0] k_blocks,
    input wire fp_mode,
    output wire busy,
    output reg done,
    output reg fault,
    output reg [12:0] b_row,
    output reg [63:0] b_we,
    output reg [511:0] b_wdata,
    input wire [511:0] b_rdata
);
    localparam [3:0] IDLE=0, VALIDATE=1, VALIDATE_CHECK=2,
                     READ_A=3, CAP_A=4, READ_B=5,
                     CAP_B=6, FEED=7, WAIT_DOT=8, WRITE_C=9,
                     FP_FEED=10, FP_WAIT=11;
    reg [3:0] state;
    reg [12:0] a_base_q, b_base_q;
    reg [16:0] c_base_q;
    reg [4:0] m_q, n_q, mi, ni;
    reg [7:0] k_q, ki;
    reg mode_q;
    reg [127:0] a_vec, b_vec;
    reg [511:0] a_words, b_words;
    reg [3:0] fp_index;
    reg [31:0] fp_acc;
    reg [31:0] sum_q;
    reg [31:0] a_last_q, b_last_q, c_last_q;
    wire [12:0] a_row = a_base_q + mi * k_q + ki;
    wire [12:0] b_row_addr = b_base_q + ni * k_q + ki;
    wire [16:0] c_word = c_base_q + mi * n_q + ni;
    wire dot_valid;
    wire [31:0] dot_sum;
    wire fp_valid;
    wire [31:0] fp_sum;
    fp_fma4_wrap u_fp_dot (
        .clk(clk), .valid(state == FP_FEED),
        .a(a_words[fp_index*32 +: 32]),
        .b(b_words[fp_index*32 +: 32]),
        .c(fp_acc), .out_valid(fp_valid), .result(fp_sum)
    );
    matrix_dot16 u_dot (
        .clk(clk), .rst(rst), .in_valid(state == FEED),
        .acc_clear(ki == 0), .in_a(a_vec), .in_b(b_vec),
        .out_valid(dot_valid), .out_sum(dot_sum)
    );
    assign busy = state != IDLE;
    integer lane;
    always @(*) begin
        b_row = 13'd0;
        b_we = 64'd0;
        b_wdata = 512'd0;
        case (state)
            READ_A: b_row = a_row;
            READ_B: b_row = b_row_addr;
            WRITE_C: begin
                b_row = c_word[16:4];
                b_we[c_word[3:0]*4 +: 4] = 4'hf;
                b_wdata = {16{sum_q}};
            end
            default: b_row = 13'd0;
        endcase
    end
    always @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            done <= 1'b0;
            fault <= 1'b0;
            mi <= 5'd0;
            ni <= 5'd0;
            ki <= 8'd0;
            mode_q <= 1'b0;
            fp_index <= 4'd0;
            fp_acc <= 32'd0;
        end else begin
            done <= 1'b0;
            fault <= 1'b0;
            case (state)
                IDLE: if (start) begin
                    if (m_count == 0 || n_count == 0 || k_blocks == 0 ||
                        m_count > 16 || n_count > 16 || a_base >= 6144 ||
                        b_base >= 6144 || c_base >= 98304) fault <= 1'b1;
                    else begin
                        a_base_q <= a_base;
                        b_base_q <= b_base;
                        c_base_q <= c_base;
                        m_q <= m_count;
                        n_q <= n_count;
                        k_q <= k_blocks;
                        mode_q <= fp_mode;
                        mi <= 5'd0;
                        ni <= 5'd0;
                        ki <= 8'd0;
                        fp_acc <= 32'd0;
                        state <= VALIDATE;
                    end
                end
                VALIDATE: begin
                    // Isolate descriptor range multiplication from FSM control.
                    a_last_q <= {19'd0, a_base_q} + m_q * k_q - 32'd1;
                    b_last_q <= {19'd0, b_base_q} + n_q * k_q - 32'd1;
                    c_last_q <= {15'd0, c_base_q} + m_q * n_q - 32'd1;
                    state <= VALIDATE_CHECK;
                end
                VALIDATE_CHECK: begin
                    if (a_last_q >= 6144 || b_last_q >= 6144 || c_last_q >= 98304) begin
                        state <= IDLE;
                        fault <= 1'b1;
                    end else state <= READ_A;
                end
                READ_A: state <= CAP_A;
                CAP_A: begin
                    a_words <= b_rdata;
                    for (lane = 0; lane < 16; lane = lane + 1)
                        a_vec[lane*8 +: 8] <= b_rdata[lane*32 +: 8];
                    state <= READ_B;
                end
                READ_B: state <= CAP_B;
                CAP_B: begin
                    b_words <= b_rdata;
                    for (lane = 0; lane < 16; lane = lane + 1)
                        b_vec[lane*8 +: 8] <= b_rdata[lane*32 +: 8];
                    fp_index <= 4'd0;
                    state <= mode_q ? FP_FEED : FEED;
                end
                FEED: state <= WAIT_DOT;
                WAIT_DOT: if (dot_valid) begin
                    if (ki + 8'd1 < k_q) begin
                        ki <= ki + 8'd1;
                        state <= READ_A;
                    end else begin
                        sum_q <= dot_sum;
                        state <= WRITE_C;
                    end
                end
                FP_FEED: state <= FP_WAIT;
                FP_WAIT: if (fp_valid) begin
                    fp_acc <= fp_sum;
                    if (fp_index != 4'd15) begin
                        fp_index <= fp_index + 4'd1;
                        state <= FP_FEED;
                    end else if (ki + 8'd1 < k_q) begin
                        ki <= ki + 8'd1;
                        state <= READ_A;
                    end else begin
                        sum_q <= fp_sum;
                        state <= WRITE_C;
                    end
                end
                WRITE_C: begin
                    ki <= 8'd0;
                    fp_acc <= 32'd0;
                    if (ni + 5'd1 < n_q) begin
                        ni <= ni + 5'd1;
                        state <= READ_A;
                    end else if (mi + 5'd1 < m_q) begin
                        mi <= mi + 5'd1;
                        ni <= 5'd0;
                        state <= READ_A;
                    end else begin
                        state <= IDLE;
                        done <= 1'b1;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
