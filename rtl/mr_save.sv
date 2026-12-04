// MiSTeRocket - Save RAM
//
// 32 KB of block RAM (pages $8100-$8103), kept in the program's save file on
// the SD card. MiSTer mounts saves/MiSTeRocket/<program>.sav as SD image 0
// while the program downloads (the "FS1" entry in CONF_STR), and creates the
// file on its first write.
//   - When the download ends, the file is read into Save RAM (or, with no file
//     or an empty one, Save RAM is cleared). `busy` is high meanwhile, and the
//     core keeps the CPU in reset until it falls.
//   - Whenever Save RAM is written, by the CPU or DMA, it is written back to the
//     file once no write has come for half a second, so a program's save
//     reaches the SD card without any action from the user. Writes made during
//     the write-back start another one.
//   - A restart (reset, with no new download) keeps Save RAM as it is.
//
// Port A is the CPU's and DMA's: read data is on a_rdata two clocks after the
// address. Port B moves 512-byte blocks to and from hps_io.

module mr_save (
	input             clk,
	input             prog_dl,			// a program is downloading
	input             dl_end,				// pulse: the download finished

	input      [14:0] a_addr,
	input             a_we,
	input       [7:0] a_wdata,
	output reg  [7:0] a_rdata = 8'd0,

	output            busy,				// loading or clearing: hold the CPU
	output            saving,				// writing back to the SD card

	// hps_io SD image 0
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

`ifdef SIMULATION
localparam [25:0] QUIET = 26'd50_000;		// 0.5 ms, so testbenches see write-backs
`else
localparam [25:0] QUIET = 26'd50_000_000;	// 0.5 s at 100 MHz
`endif

reg        bk_ena = 1'b0;			// a writable save file is mounted
reg        bk_has = 1'b0;			// and it has data
reg        dirty = 1'b0;
reg [25:0] quiet = 26'd0;

localparam [1:0] B_IDLE = 2'd0, B_CLEAR = 2'd1, B_LOAD = 2'd2, B_SAVE = 2'd3;
reg  [1:0] bs = B_IDLE;
reg [14:0] clr = 15'd0;
reg        old_ack = 1'b0, old_dl = 1'b0;

assign busy = (bs == B_CLEAR) || (bs == B_LOAD);
assign saving = (bs == B_SAVE);

always @(posedge clk) begin
	old_ack <= sd_ack;
	old_dl <= prog_dl;
	if (~old_ack & sd_ack) begin
		sd_rd <= 1'b0;
		sd_wr <= 1'b0;
	end

	// Writes: count the quiet time from the last one
	if (a_we) begin
		dirty <= 1'b1;
		quiet <= 26'd0;
	end
	else if (quiet != QUIET) quiet <= quiet + 26'd1;

	case (bs)
		B_IDLE:
			if (dirty && quiet == QUIET && bk_ena && !prog_dl) begin
				dirty <= 1'b0;
				bs <= B_SAVE;
				sd_lba <= 32'd0;
				sd_wr <= 1'b1;
			end

		B_CLEAR: begin
			clr <= clr + 15'd1;
			if (clr == 15'h7FFF) bs <= B_IDLE;
		end

		default:		// B_LOAD, B_SAVE: 64 blocks of 512 bytes
			if (old_ack & ~sd_ack) begin
				if (sd_lba[5:0] == 6'd63) bs <= B_IDLE;
				else begin
					sd_lba <= sd_lba + 32'd1;
					sd_rd <= (bs == B_LOAD);
					sd_wr <= (bs == B_SAVE);
				end
			end
	endcase

	// A new program: its save file is mounted during the download, and loaded
	// (or Save RAM cleared) when the download ends. A write-back still going
	// is dropped: the file it was for is being replaced.
	if (prog_dl && !old_dl) begin
		bk_ena <= 1'b0;
		bk_has <= 1'b0;
		bs <= B_IDLE;
		sd_rd <= 1'b0;
		sd_wr <= 1'b0;
	end
	if (prog_dl && img_mounted) begin
		bk_ena <= !img_readonly;
		bk_has <= (img_size != 64'd0);
	end
	if (dl_end) begin
		dirty <= 1'b0;
		sd_lba <= 32'd0;
		if (bk_ena && bk_has) begin
			bs <= B_LOAD;
			sd_rd <= 1'b1;
		end
		else begin
			bs <= B_CLEAR;
			clr <= 15'd0;
		end
	end
end

// The RAM: port A for the CPU and DMA, port B for the SD card (and clearing)
wire  [7:0] a_q;
wire        b_we = (bs == B_CLEAR) || (bs == B_LOAD && sd_buff_wr && sd_ack);

mr_tdpram #(.DW(8), .AW(15)) ram (
	.clk(clk),
	.we_a(a_we),
	.addr_a(a_addr),
	.d_a(a_wdata),
	.q_a(a_q),
	.we_b(b_we),
	.addr_b(bs == B_CLEAR ? clr : {sd_lba[5:0], sd_buff_addr}),
	.d_b(bs == B_CLEAR ? 8'd0 : sd_buff_dout),
	.q_b(sd_buff_din)
);

always @(posedge clk) a_rdata <= a_q;

endmodule
