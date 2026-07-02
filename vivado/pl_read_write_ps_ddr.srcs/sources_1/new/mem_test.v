//////////////////////////////////////////////////////////////////////////////////
// Company: ALINX黑金
// Engineer: 老梅
// 
// Create Date: 2016/11/17 10:27:06
// Design Name: 
// Module Name: mem_test
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: ARM-FPGA DDR data exchange demo
//   WAIT_ARM: poll DDR status word for GO signal
//   READ_DATA: read 128 words from INPUT buffer (ARM data) into internal reg array
//   WRITE_DATA: write processed (byte-inverted) data to OUTPUT buffer
//   WR_DONE: write DONE status word back
// 
// Dependencies: 
// 
// Revision:
// Revision 0.02 - Revised for ARM-FPGA exchange demo
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////
module mem_test
#(
	parameter MEM_DATA_BITS = 64,
	parameter ADDR_BITS = 32
)
(
	input rst,                                 /*复位*/
	input mem_clk,                               /*接口时钟*/
	output reg rd_burst_req,                          /*读请求*/
	output reg wr_burst_req,                          /*写请求*/
	output reg[9:0] rd_burst_len,                     /*读数据长度*/
	output reg[9:0] wr_burst_len,                     /*写数据长度*/
	output reg[ADDR_BITS - 1:0] rd_burst_addr,        /*读首地址*/
	output reg[ADDR_BITS - 1:0] wr_burst_addr,        /*写首地址*/
	input rd_burst_data_valid,                  /*读出数据有效*/
	input wr_burst_data_req,                    /*写数据信号*/
	input[MEM_DATA_BITS - 1:0] rd_burst_data,   /*读出的数据*/
	output[MEM_DATA_BITS - 1:0] wr_burst_data,    /*写入的数据*/
	input rd_burst_finish,                      /*读完成*/
	input wr_burst_finish,                      /*写完成*/

	output reg error
);

// FSM states
localparam IDLE       = 4'd0;
localparam WAIT_ARM   = 4'd1;
localparam READ_DATA  = 4'd2;
localparam WRITE_DATA = 4'd3;
localparam WR_DONE    = 4'd4;

// DDR memory map (word addresses, *8 = AXI byte address)
// CTRL_ADDR   = 0x2000000 → AXI byte addr 0x10000000
// INPUT_ADDR  = 0x2000800 → AXI byte addr 0x10004000
// OUTPUT_ADDR = 0x2100000 → AXI byte addr 0x10800000
localparam CTRL_ADDR   = 27'h2000000;
localparam INPUT_ADDR  = 27'h2000800;
localparam OUTPUT_ADDR = 27'h2100000;

// Control word values
localparam CTRL_GO   = 64'ha5a5a5a5a5a5a5a5;
localparam CTRL_DONE = 64'h5a5a5a5a5a5a5a5a;

localparam BURST_LEN = 10'd128;

reg[3:0] state;
reg[6:0] buf_idx;
reg[MEM_DATA_BITS - 1:0] data_buf[0:127];         /*128-word internal buffer*/
reg[MEM_DATA_BITS - 1:0] wr_burst_data_reg;
reg[MEM_DATA_BITS - 1:0] ctrl_word;               /*captured status word from DDR*/

// During WR_DONE state, output CTRL_DONE; otherwise output data_buf content
assign wr_burst_data = (state == WR_DONE) ? CTRL_DONE : wr_burst_data_reg;

// error pulses high for one cycle on completion (visible on ILA/scope)
always@(posedge mem_clk or posedge rst)
begin
	if(rst)
		error <= 1'b0;
	else if(state == WR_DONE && wr_burst_finish)
		error <= 1'b1;
	else
		error <= 1'b0;
end

// Capture control word from status-poll read
// rd_burst_data_valid fires once per word (single-word poll = 1 beat)
always@(posedge mem_clk or posedge rst)
begin
	if(rst)
		ctrl_word <= {MEM_DATA_BITS{1'b0}};
	else if(rd_burst_data_valid)
		ctrl_word <= rd_burst_data;
end

// Buffer index, data buffer storage, and write-data generation
always@(posedge mem_clk or posedge rst)
begin
	if(rst)
	begin
		buf_idx <= 7'd0;
		wr_burst_data_reg <= {MEM_DATA_BITS{1'b0}};
	end
	else if(state == READ_DATA && rd_burst_data_valid)
	begin
		data_buf[buf_idx] <= rd_burst_data;
		buf_idx <= buf_idx + 7'd1;
	end
	else if(state == WRITE_DATA && wr_burst_data_req)
	begin
		// Processing: byte-invert (XOR each byte with 0xFF)
		wr_burst_data_reg <= ~data_buf[buf_idx];
		buf_idx <= buf_idx + 7'd1;
	end
	else if(state != READ_DATA && state != WRITE_DATA)
		buf_idx <= 7'd0;
end

// Main FSM
always@(posedge mem_clk or posedge rst)
begin
	if(rst)
	begin
		state <= IDLE;
		wr_burst_req <= 1'b0;
		rd_burst_req <= 1'b0;
		rd_burst_len <= 10'd0;
		wr_burst_len <= 10'd0;
		rd_burst_addr <= {ADDR_BITS{1'b0}};
		wr_burst_addr <= {ADDR_BITS{1'b0}};
	end
	else
	begin
		case(state)
			IDLE:
			begin
				// Initiate single-word read of CTRL_ADDR to poll for GO
				state <= WAIT_ARM;
				rd_burst_req <= 1'b1;
				rd_burst_len <= 10'd1;
				rd_burst_addr <= CTRL_ADDR;
			end
			WAIT_ARM:
			begin
				if(rd_burst_finish)
				begin
					rd_burst_req <= 1'b0;
					if(ctrl_word == CTRL_GO)
					begin
						// ARM signaled GO: start reading input buffer
						state <= READ_DATA;
						rd_burst_req <= 1'b1;
						rd_burst_len <= BURST_LEN;
						rd_burst_addr <= INPUT_ADDR;
					end
					else
					begin
						// No GO yet: re-poll next cycle
						state <= IDLE;
					end
				end
			end
			READ_DATA:
			begin
				// Read 128 words from INPUT buffer into internal data_buf
				if(rd_burst_finish)
				begin
					rd_burst_req <= 1'b0;
					state <= WRITE_DATA;
					wr_burst_req <= 1'b1;
					wr_burst_len <= BURST_LEN;
					wr_burst_addr <= OUTPUT_ADDR;
				end
			end
			WRITE_DATA:
			begin
				// Write 128 words (byte-inverted) to OUTPUT buffer
				if(wr_burst_finish)
				begin
					wr_burst_req <= 1'b0;
					state <= WR_DONE;
					// Write DONE status to CTRL_ADDR
					wr_burst_req <= 1'b1;
					wr_burst_len <= 10'd1;
					wr_burst_addr <= CTRL_ADDR;
				end
			end
			WR_DONE:
			begin
				// Single-word write of CTRL_DONE to CTRL_ADDR, then re-poll
				if(wr_burst_finish)
				begin
					wr_burst_req <= 1'b0;
					state <= IDLE;
				end
			end
			default:
				state <= IDLE;
		endcase
	end
end

endmodule