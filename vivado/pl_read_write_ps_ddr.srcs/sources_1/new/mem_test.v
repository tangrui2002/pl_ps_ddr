//////////////////////////////////////////////////////////////////////////////////
// Company: ALINXºÚ½ð
// Engineer: ÀÏÃ·
// 
// Create Date: 2016/11/17 10:27:06
// Design Name: 
// Module Name: mem_test
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: KNN classifier ¡ª reads query + dataset from DDR, computes
//   Euclidean distances, maintains Top-K in hardware, writes results back.
//   FSM: WAIT_GO ¡ú READ_QUERY ¡ú READ_INPUT (streaming compute) ¡ú
//         WRITE_RESULTS ¡ú WRITE_DONE ¡ú loop
// 
// Dependencies: 
// 
// Revision:
// Revision 0.03 - KNN accelerator (streaming distance calc + Top-K sort)
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////
module mem_test
#(
	parameter MEM_DATA_BITS = 64,
	parameter ADDR_BITS     = 32,
	parameter N_VECTORS     = 150,
	parameter TOP_K         = 5
)
(
	input  rst,
	input  mem_clk,

	output reg  rd_burst_req,
	output reg  wr_burst_req,
	output reg  [9:0] rd_burst_len,
	output reg  [9:0] wr_burst_len,
	output reg  [ADDR_BITS - 1:0] rd_burst_addr,
	output reg  [ADDR_BITS - 1:0] wr_burst_addr,

	input        rd_burst_data_valid,
	input        wr_burst_data_req,
	input  [MEM_DATA_BITS - 1:0] rd_burst_data,
	output [MEM_DATA_BITS - 1:0] wr_burst_data,

	input        rd_burst_finish,
	input        wr_burst_finish,

	output reg   error
);

// ©¤©¤ FSM states ©¤©¤
localparam WAIT_GO       = 3'd0;
localparam READ_QUERY    = 3'd1;
localparam PRE_READ      = 3'd5;  // 1-cycle gap between QUERY and INPUT reads
localparam READ_INPUT    = 3'd2;
localparam WRITE_RESULTS = 3'd3;
localparam WRITE_DONE    = 3'd4;

// ©¤©¤ DDR word addresses (¡Á8 = AXI byte address) ©¤©¤
localparam CTRL_ADDR   = 32'h02000000;  // byte 0x10000000
localparam QUERY_ADDR  = 32'h02000001;  // byte 0x10000008
localparam INPUT_ADDR  = 32'h02000002;  // byte 0x10000010
localparam OUTPUT_ADDR = 32'h02000100;  // byte 0x10000800

// ©¤©¤ Control word magic values ©¤©¤
localparam CTRL_GO   = 64'ha5a5a5a5a5a5a5a5;
localparam CTRL_DONE = 64'h5a5a5a5a5a5a5a5a;

// ©¤©¤ State / counters ©¤©¤
reg [2:0]  state;
reg [15:0] vec_idx;                     // 0..149 during READ_INPUT
reg [2:0]  wr_idx;                      // 0..4 during WRITE_RESULTS
reg        wr_first;                    // 1=skip next wr_idx inc (compensate aq_axi_master prefetch)
reg [63:0] query_reg;                   // captured query vector
reg [63:0] ctrl_word;                   // captured CTRL word during poll

// ©¤©¤ Distance calculator (combinational) ©¤©¤
// Unpack 4¡Á16-bit from query and candidate vector
wire [15:0] q0, q1, q2, q3;
wire [15:0] v0, v1, v2, v3;

assign q0 = query_reg[15:0];
assign q1 = query_reg[31:16];
assign q2 = query_reg[47:32];
assign q3 = query_reg[63:48];
assign v0 = rd_burst_data[15:0];
assign v1 = rd_burst_data[31:16];
assign v2 = rd_burst_data[47:32];
assign v3 = rd_burst_data[63:48];

// Absolute differences
wire [15:0] diff0 = (q0 > v0) ? (q0 - v0) : (v0 - q0);
wire [15:0] diff1 = (q1 > v1) ? (q1 - v1) : (v1 - q1);
wire [15:0] diff2 = (q2 > v2) ? (q2 - v2) : (v2 - q2);
wire [15:0] diff3 = (q3 > v3) ? (q3 - v3) : (v3 - q3);

// Squared differences (16¡Á16 ¡ú 32)
wire [31:0] sq0 = diff0 * diff0;
wire [31:0] sq1 = diff1 * diff1;
wire [31:0] sq2 = diff2 * diff2;
wire [31:0] sq3 = diff3 * diff3;

wire [31:0] new_dist = sq0 + sq1 + sq2 + sq3;
wire [63:0] new_entry = {new_dist, 16'd0, vec_idx};

// ©¤©¤ Top-K: 5 independent registers, sorted ascending by distance ©¤©¤
reg [63:0] tk0, tk1, tk2, tk3, tk4;  // tk0 = smallest

// ©¤©¤ Top-K insertion: combinational next-state ©¤©¤
reg [63:0] tk0_nxt, tk1_nxt, tk2_nxt, tk3_nxt, tk4_nxt;
always @(*) begin
	// Default: keep current values
	tk0_nxt = tk0;
	tk1_nxt = tk1;
	tk2_nxt = tk2;
	tk3_nxt = tk3;
	tk4_nxt = tk4;

	// Find insertion point and shift (ascending: 0=smallest, 4=largest)
	if (new_dist < tk0[63:32]) begin
		tk4_nxt = tk3;
		tk3_nxt = tk2;
		tk2_nxt = tk1;
		tk1_nxt = tk0;
		tk0_nxt = new_entry;
	end else if (new_dist < tk1[63:32]) begin
		tk4_nxt = tk3;
		tk3_nxt = tk2;
		tk2_nxt = tk1;
		tk1_nxt = new_entry;
	end else if (new_dist < tk2[63:32]) begin
		tk4_nxt = tk3;
		tk3_nxt = tk2;
		tk2_nxt = new_entry;
	end else if (new_dist < tk3[63:32]) begin
		tk4_nxt = tk3;
		tk3_nxt = new_entry;
	end else if (new_dist < tk4[63:32]) begin
		tk4_nxt = new_entry;
	end
end

// ©¤©¤ wr_burst_data output mux ©¤©¤
assign wr_burst_data = (state == WRITE_RESULTS) ? (wr_idx == 3'd0 ? tk0 :
                                                   wr_idx == 3'd1 ? tk1 :
                                                   wr_idx == 3'd2 ? tk2 :
                                                   wr_idx == 3'd3 ? tk3 : tk4) :
                       (state == WRITE_DONE)    ? CTRL_DONE   : 64'd0;

// ©¤©¤ error pulse on completion ©¤©¤
always @(posedge mem_clk or posedge rst) begin
	if (rst)
		error <= 1'b0;
	else if (state == WRITE_DONE && wr_burst_finish)
		error <= 1'b1;
	else
		error <= 1'b0;
end

// ©¤©¤ Data capture: ctrl_word (WAIT_GO only), query_reg (READ_QUERY only) ©¤©¤
always @(posedge mem_clk or posedge rst) begin
	if (rst) begin
		ctrl_word <= 64'd0;
		query_reg <= 64'd0;
	end else begin
		if (state == WAIT_GO && rd_burst_data_valid)
			ctrl_word <= rd_burst_data;
		if (state == READ_QUERY && rd_burst_data_valid)
			query_reg <= rd_burst_data;
	end
end

// ©¤©¤ Top-K registers + counters (registered) ©¤©¤
always @(posedge mem_clk or posedge rst) begin
	if (rst) begin
		vec_idx <= 16'd0;
		wr_idx  <= 3'd0;
		wr_first <= 1'b1;
		tk0 <= {32'hFFFFFFFF, 16'd0, 16'd0};
		tk1 <= {32'hFFFFFFFF, 16'd0, 16'd0};
		tk2 <= {32'hFFFFFFFF, 16'd0, 16'd0};
		tk3 <= {32'hFFFFFFFF, 16'd0, 16'd0};
		tk4 <= {32'hFFFFFFFF, 16'd0, 16'd0};
	end else begin
		// Initialize Top-K to max on new run (when we start READ_QUERY)
		if (state == WAIT_GO && rd_burst_finish && ctrl_word == CTRL_GO) begin
			tk0 <= {32'hFFFFFFFF, 16'd0, 16'd0};
			tk1 <= {32'hFFFFFFFF, 16'd0, 16'd0};
			tk2 <= {32'hFFFFFFFF, 16'd0, 16'd0};
			tk3 <= {32'hFFFFFFFF, 16'd0, 16'd0};
			tk4 <= {32'hFFFFFFFF, 16'd0, 16'd0};
			vec_idx <= 16'd0;
			wr_idx  <= 3'd0;
			wr_first <= 1'b1;
		end
		// Update Top-K during streaming input
		else if (state == READ_INPUT && rd_burst_data_valid) begin
			tk0 <= tk0_nxt;
			tk1 <= tk1_nxt;
			tk2 <= tk2_nxt;
			tk3 <= tk3_nxt;
			tk4 <= tk4_nxt;
			vec_idx <= vec_idx + 16'd1;
		end
		// Advance write index during result output
		// aq_axi_master asserts an extra prefetch pulse before WVALID;
		// we skip the first wr_burst_data_req to avoid losing tk0
		else if (state == WRITE_RESULTS && wr_burst_data_req) begin
			if (wr_first)
				wr_first <= 1'b0;   // prefetch pulse: discard, don't advance
			else
				wr_idx <= wr_idx + 3'd1;
		end
	end
end

// ©¤©¤ Main FSM ©¤©¤
always @(posedge mem_clk or posedge rst) begin
	if (rst) begin
		state         <= WAIT_GO;
		rd_burst_req  <= 1'b0;
		wr_burst_req  <= 1'b0;
		rd_burst_len  <= 10'd0;
		wr_burst_len  <= 10'd0;
		rd_burst_addr <= {ADDR_BITS{1'b0}};
		wr_burst_addr <= {ADDR_BITS{1'b0}};
	end else begin
		case (state)

			// ©¤©¤©¤ WAIT_GO: poll CTRL for GO signal ©¤©¤©¤
			WAIT_GO: begin
				// Initiate single-word read of CTRL_ADDR
				rd_burst_req  <= 1'b1;
				rd_burst_len  <= 10'd1;
				rd_burst_addr <= CTRL_ADDR;

				if (rd_burst_finish) begin
					rd_burst_req <= 1'b0;
					if (ctrl_word == CTRL_GO)
						state <= READ_QUERY;
					// else stay in WAIT_GO, re-poll next cycle
				end
			end

			// ©¤©¤©¤ READ_QUERY: read query vector (1 word) ©¤©¤©¤
			READ_QUERY: begin
				rd_burst_req  <= 1'b1;
				rd_burst_len  <= 10'd1;
				rd_burst_addr <= QUERY_ADDR;

				if (rd_burst_finish) begin
					rd_burst_req <= 1'b0;
					state <= PRE_READ;  // 1-cycle gap before INPUT read
				end
			end

			// ©¤©¤©¤ PRE_READ: idle cycle to flush AXI pipeline ©¤©¤©¤
			PRE_READ: begin
				state <= READ_INPUT;
			end

			// ©¤©¤©¤ READ_INPUT: burst-read dataset, compute distances ©¤©¤©¤
			READ_INPUT: begin
				rd_burst_req  <= 1'b1;
				rd_burst_len  <= N_VECTORS[9:0];
				rd_burst_addr <= INPUT_ADDR;

				if (rd_burst_finish) begin
					rd_burst_req <= 1'b0;
					state <= WRITE_RESULTS;
				end
			end

			// ©¤©¤©¤ WRITE_RESULTS: burst-write Top-K to OUTPUT ©¤©¤©¤
			WRITE_RESULTS: begin
				wr_burst_req  <= 1'b1;
				wr_burst_len  <= TOP_K[9:0];
				wr_burst_addr <= OUTPUT_ADDR;

				if (wr_burst_finish) begin
					wr_burst_req <= 1'b0;
					state <= WRITE_DONE;
				end
			end

			// ©¤©¤©¤ WRITE_DONE: write CTRL_DONE back to CTRL ©¤©¤©¤
			WRITE_DONE: begin
				wr_burst_req  <= 1'b1;
				wr_burst_len  <= 10'd1;
				wr_burst_addr <= CTRL_ADDR;

				if (wr_burst_finish) begin
					wr_burst_req <= 1'b0;
					state <= WAIT_GO;
				end
			end

			default: state <= WAIT_GO;
		endcase
	end
end

endmodule
