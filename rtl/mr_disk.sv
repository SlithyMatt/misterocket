// MiSTeRocket - data disk
//
// Block access to a data file that the user mounts from the OSD ("Mount Data",
// the "SC1" entry in CONF_STR: hps_io SD image 1). MiSTer remembers the file
// and mounts it again whenever the core starts. Programs read and write it in
// 512-byte blocks, through a 16 KB buffer (32 blocks) at pages $8300-$8301,
// which the CPU and DMA reach like any other memory. The file must already
// exist (a core can't create files), and it isn't resized: blocks past its end
// can't be read or written.
//
// Registers ($FEE0 + reg_addr):
//   $00-$03  DISK_LBA    block number in the file of the next transfer
//   $04      DISK_BUF    buffer block (0-31) of the next transfer
//   $05      DISK_COUNT  blocks to transfer (0-255); the buffer block wraps
//                        from 31 to 0
//   $06      DISK_CMD    write 1: read blocks from the file into the buffer;
//                        2: write blocks from the buffer to the file.
//                        Read: bit 7 busy, bit 6 error (the last command
//                        found no file, a read-only file, or the file's end)
//   $07      DISK_STATUS bit 0: a file is mounted; bit 1: it is read-only
//   $08-$0B  DISK_SIZE   the file's size in blocks (a partial last block
//                        counts)
// LBA, BUF and COUNT step as each block completes, so they read back the
// progress, and a stopped or finished transfer can be continued by writing
// DISK_CMD again. Don't write them while busy. `done` pulses when a command
// ends, including one that fails.
//
// Port A is the CPU's and DMA's: read data is on a_rdata two clocks after the
// address. Port B moves blocks to and from hps_io.

module mr_disk (
	input             clk,
	input             reset,				// registers to defaults; a transfer stops after its block
	input             run,				// the CPU is running; a transfer stops when it isn't

	input       [3:0] reg_addr,
	input             reg_we,
	input       [7:0] reg_wdata,
	output reg  [7:0] reg_rdata,

	input      [13:0] a_addr,
	input             a_we,
	input       [7:0] a_wdata,
	output reg  [7:0] a_rdata = 8'd0,

	output reg        done = 1'b0,
	output            active,				// a transfer is running

	// hps_io SD image 1
	input             img_mounted,
	input             img_readonly,
	input      [63:0] img_size,
	output reg [31:0] sd_lba = 32'd0,
	output reg        sd_rd = 1'b0,
	output reg        sd_wr = 1'b0,
	input             sd_ack,
	input       [8:0] sd_buff_addr,
	input       [7:0] sd_buff_dout,
	output      [7:0] sd_buff_din,
	input             sd_buff_wr
);

reg        mounted = 1'b0, ro = 1'b0;
reg [31:0] size = 32'd0;				// blocks

reg [31:0] lba = 32'd0;
reg  [4:0] buf_blk = 5'd0;
reg  [7:0] count = 8'd0;
reg        err = 1'b0;

reg        busy = 1'b0;
reg        x_write = 1'b0;				// this transfer writes the file
reg  [4:0] x_blk = 5'd0;				// buffer block of the block in flight
reg        stop = 1'b0;
reg        old_ack = 1'b0;

assign active = busy;

// Size in blocks, rounded up (files over 2 TB are capped)
wire [63:0] blocks = (img_size + 64'd511) >> 9;

always @(posedge clk) begin
	done <= 1'b0;
	old_ack <= sd_ack;
	if (~old_ack & sd_ack) begin
		sd_rd <= 1'b0;
		sd_wr <= 1'b0;
	end

	// A block ends when hps_io drops its acknowledge
	if (busy && old_ack && !sd_ack) begin
		if (stop) begin
			busy <= 1'b0;
			stop <= 1'b0;
		end
		else begin
			lba <= lba + 32'd1;
			buf_blk <= buf_blk + 5'd1;
			count <= count - 8'd1;
			if (count == 8'd1) begin
				busy <= 1'b0;
				done <= 1'b1;
			end
			else if (lba + 32'd1 >= size) begin
				busy <= 1'b0;
				err <= 1'b1;
				done <= 1'b1;
			end
			else begin
				sd_lba <= lba + 32'd1;
				x_blk <= buf_blk + 5'd1;
				sd_rd <= !x_write;
				sd_wr <= x_write;
			end
		end
	end

	if (img_mounted) begin
		mounted <= (img_size != 64'd0);
		ro <= img_readonly;
		size <= (blocks[63:32] != 32'd0) ? 32'hFFFFFFFF : blocks[31:0];
	end

	if (reg_we && !busy) begin
		case (reg_addr)
			4'h0: lba[7:0] <= reg_wdata;
			4'h1: lba[15:8] <= reg_wdata;
			4'h2: lba[23:16] <= reg_wdata;
			4'h3: lba[31:24] <= reg_wdata;
			4'h4: buf_blk <= reg_wdata[4:0];
			4'h5: count <= reg_wdata;
			4'h6: if (reg_wdata == 8'd1 || reg_wdata == 8'd2) begin
				if (count == 8'd0) begin
					err <= 1'b0;
					done <= 1'b1;
				end
				else if (!mounted || (reg_wdata == 8'd2 && ro) || lba >= size) begin
					err <= 1'b1;
					done <= 1'b1;
				end
				else begin
					err <= 1'b0;
					busy <= 1'b1;
					stop <= 1'b0;
					x_write <= (reg_wdata == 8'd2);
					x_blk <= buf_blk;
					sd_lba <= lba;
					sd_rd <= (reg_wdata == 8'd1);
					sd_wr <= (reg_wdata == 8'd2);
				end
			end
			default: ;
		endcase
	end

	// Stop: the block in flight finishes (hps_io has been asked for it), then
	// nothing more
	if (reset || !run) begin
		if (busy) stop <= 1'b1;
	end
	if (reset) begin
		lba <= 32'd0;
		buf_blk <= 5'd0;
		count <= 8'd0;
		err <= 1'b0;
	end
end

always @(*) begin
	case (reg_addr)
		4'h0: reg_rdata = lba[7:0];
		4'h1: reg_rdata = lba[15:8];
		4'h2: reg_rdata = lba[23:16];
		4'h3: reg_rdata = lba[31:24];
		4'h4: reg_rdata = {3'd0, buf_blk};
		4'h5: reg_rdata = count;
		4'h6: reg_rdata = {busy, err, 6'd0};
		4'h7: reg_rdata = {6'd0, ro, mounted};
		4'h8: reg_rdata = size[7:0];
		4'h9: reg_rdata = size[15:8];
		4'hA: reg_rdata = size[23:16];
		4'hB: reg_rdata = size[31:24];
		default: reg_rdata = 8'h00;
	endcase
end

// The buffer: port A for the CPU and DMA, port B for the SD card
wire [7:0] a_q;

mr_tdpram #(.DW(8), .AW(14)) ram (
	.clk(clk),
	.we_a(a_we),
	.addr_a(a_addr),
	.d_a(a_wdata),
	.q_a(a_q),
	.we_b(busy && !x_write && sd_ack && sd_buff_wr),
	.addr_b({x_blk, sd_buff_addr}),
	.d_b(sd_buff_dout),
	.q_b(sd_buff_din)
);

always @(posedge clk) a_rdata <= a_q;

endmodule
