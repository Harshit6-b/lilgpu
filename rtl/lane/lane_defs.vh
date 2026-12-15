/* verilator lint_off UNUSEDPARAM */

// op_type: what lane_execute computes (must match step 1's alu.v)
localparam [2:0] OT_DP   = 3'd0,
                 OT_MOVW = 3'd1,
                 OT_MOVT = 3'd2,
                 OT_CLZ  = 3'd3,
                 OT_UBFX = 3'd4;

// kind: whose result writeback takes
localparam [2:0] K_ALU = 3'd0,
                 K_MUL = 3'd1,
                 K_LD  = 3'd2,
                 K_ST  = 3'd3,
                 K_BR  = 3'd4,
                 K_FP  = 3'd5;

// decoder classes (step 1 of the decoder)
localparam [3:0] C_UNDEF   = 4'd0,
                 C_DP      = 4'd1,
                 C_MOVW    = 4'd2,
                 C_MOVT    = 4'd3,
                 C_CLZ     = 4'd4,
                 C_UBFX    = 4'd5,
                 C_BX      = 4'd6,
                 C_B       = 4'd7,
                 C_MUL     = 4'd8,
                 C_SMLALXY = 4'd9,
                 C_LS      = 4'd10,
                 C_XLS     = 4'd11,
                 C_LDM     = 4'd12;

// ARM data-processing opcodes, instruction bits [24:21]
localparam [3:0] OP_AND = 4'b0000, OP_EOR = 4'b0001, OP_SUB = 4'b0010, OP_RSB = 4'b0011,
                 OP_ADD = 4'b0100, OP_ADC = 4'b0101, OP_SBC = 4'b0110, OP_RSC = 4'b0111,
                 OP_TST = 4'b1000, OP_TEQ = 4'b1001, OP_CMP = 4'b1010, OP_CMN = 4'b1011,
                 OP_ORR = 4'b1100, OP_MOV = 4'b1101, OP_BIC = 4'b1110, OP_MVN = 4'b1111;

// shift types, instruction bits [6:5]
localparam [1:0] SH_LSL = 2'd0, SH_LSR = 2'd1, SH_ASR = 2'd2, SH_ROR = 2'd3;

// mem_size
localparam [1:0] SZ_BYTE = 2'd0, SZ_HALF = 2'd1, SZ_WORD = 2'd2;

// mul_op
localparam [2:0] M_MUL   = 3'd0, M_MLA   = 3'd1,
                 M_UMULL = 3'd2, M_UMLAL = 3'd3,
                 M_SMULL = 3'd4, M_SMLAL = 3'd5,
                 M_SMLALBB = 3'd6;

// register numbers with a fixed job
localparam [3:0] R_SP = 4'd13, R_LR = 4'd14, R_PC = 4'd15;

/* verilator lint_on UNUSEDPARAM */
