//============================================================================
//
//  MiSTeRocket - a bare-metal ROCKET88 game console core for MiSTer
//
//  This program is free software: you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation, either version 3 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program.  If not, see <https://www.gnu.org/licenses/>.
//
//============================================================================

module emu
(
	`include "sys/emu_ports.vh"
);

///////// Default values for ports not used in this core /////////

assign ADC_BUS  = 'Z;
assign USER_OUT = '1;
assign {UART_RTS, UART_TXD, UART_DTR} = 0;
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;
assign {DDRAM_CLK, DDRAM_BURSTCNT, DDRAM_ADDR, DDRAM_DIN, DDRAM_BE, DDRAM_RD, DDRAM_WE} = '0;

assign VGA_F1 = 0;
assign VGA_SCALER  = 0;
assign VGA_DISABLE = 0;
assign HDMI_FREEZE = 0;
assign HDMI_BLACKOUT = 0;
assign HDMI_BOB_DEINT = 0;

assign AUDIO_S = 1;			// signed
assign AUDIO_MIX = 0;		// full stereo

wire   saving, disk_active;
assign LED_DISK = {1'b0, saving | disk_active};	// on while Save RAM is written, or the data disk is used
assign LED_POWER = 0;
reg osd_btn = 1'b0;				// opens the OSD at start (see below)
assign BUTTONS = {1'b0, osd_btn};

//////////////////////////////////////////////////////////////////

wire         clk_sys;			// 100 MHz
wire         clk_vid;			// 50 MHz, from the same PLL and in phase with clk_sys
wire [127:0] status;

wire [1:0] ar = status[122:121];

// The aspect ratio asked for; video_freak (below) makes VIDEO_ARX/ARY from it
wire [11:0] arx = (!ar) ? 12'd4 : (ar - 1'd1);
wire [11:0] ary = (!ar) ? 12'd3 : 12'd0;

`include "build_id.v"
localparam CONF_STR = {
	"MiSTeRocket;;",
	"-;",
	"FS1,R88,Load Program;",	// S: mount the program's save file as SD image 0
	"SC1,DAT,Mount Data;",		// the data disk, SD image 1, remembered by MiSTer
	"-;",
	"O[122:121],Aspect ratio,Original,Full Screen,[ARC1],[ARC2];",
	"O[6],640x480 Scale,Integer,Fit;",
	"O[5:3],Scandoubler Fx,None,HQ2x,CRT 25%,CRT 50%,CRT 75%;",
	"-;",
	"T[0],Reset;",
	"R[0],Reset and close OSD;",
	"J1,A,B,X,Y,L,R,Select,Start;",
	"jn,A,B,X,Y,L,R,Select,Start;",
	"v,0;",
	"V,v",`BUILD_DATE
};

wire         forced_scandoubler;
wire   [1:0] buttons;
wire  [10:0] ps2_key;
wire  [24:0] ps2_mouse;
wire  [15:0] ps2_mouse_ext;
wire  [21:0] gamma_bus;

wire [31:0] joy0, joy1, joy2, joy3, joy4, joy5;
wire [15:0] ana0, ana1, ana2, ana3, ana4, ana5;

wire        ioctl_download;
wire [15:0] ioctl_index;
wire        ioctl_wr;
wire [26:0] ioctl_addr;
wire  [7:0] ioctl_dout;
wire        ioctl_wait;

// SD image 0: the save file; 1: the data disk
wire  [1:0] img_mounted;
wire        img_readonly;
wire [63:0] img_size;
wire [31:0] sd_lba, disk_lba;
wire        sd_rd, sd_wr, disk_rd, disk_wr;
wire  [1:0] sd_ack;
wire  [8:0] sd_buff_addr;
wire  [7:0] sd_buff_dout, sd_buff_din, disk_buff_din;
wire        sd_buff_wr;

hps_io #(.CONF_STR(CONF_STR), .VDNUM(2)) hps_io
(
	.clk_sys(clk_sys),
	.HPS_BUS(HPS_BUS),
	.EXT_BUS(),
	.gamma_bus(gamma_bus),

	.forced_scandoubler(forced_scandoubler),

	.buttons(buttons),
	.status(status),
	.status_menumask(16'd0),

	.joystick_0(joy0),
	.joystick_1(joy1),
	.joystick_2(joy2),
	.joystick_3(joy3),
	.joystick_4(joy4),
	.joystick_5(joy5),
	.joystick_l_analog_0(ana0),
	.joystick_l_analog_1(ana1),
	.joystick_l_analog_2(ana2),
	.joystick_l_analog_3(ana3),
	.joystick_l_analog_4(ana4),
	.joystick_l_analog_5(ana5),

	.ps2_key(ps2_key),
	.ps2_mouse(ps2_mouse),
	.ps2_mouse_ext(ps2_mouse_ext),

	.img_mounted(img_mounted),
	.img_readonly(img_readonly),
	.img_size(img_size),
	.sd_lba('{sd_lba, disk_lba}),
	.sd_blk_cnt('{6'd0, 6'd0}),
	.sd_rd({disk_rd, sd_rd}),
	.sd_wr({disk_wr, sd_wr}),
	.sd_ack(sd_ack),
	.sd_buff_addr(sd_buff_addr),
	.sd_buff_dout(sd_buff_dout),
	.sd_buff_din('{sd_buff_din, disk_buff_din}),
	.sd_buff_wr(sd_buff_wr),

	.ioctl_download(ioctl_download),
	.ioctl_index(ioctl_index),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_wait(ioctl_wait)
);

///////////////////////   CLOCKS   ///////////////////////////////

wire pll_locked;
pll pll
(
	.refclk(CLK_50M),
	.rst(1'b0),
	.outclk_0(clk_sys),
	.outclk_1(clk_vid),
	.locked(pll_locked)
);

wire reset = RESET | status[0] | buttons[1];

///////////////////////   CORE   /////////////////////////////////

wire        sd_ready, sd_start, sd_we, sd_busy, sd_done;
wire [24:0] sd_addr;
wire  [7:0] sd_wdata, sd_rdata;
wire [15:0] sd_rword;

wire        ce_pix, HSync, VSync, HBlank, VBlank;
wire  [7:0] R, G, B;
wire        loaded, running, hires;

mr_core core
(
	.clk(clk_sys),
	.reset(reset | ~pll_locked),

	.ioctl_download(ioctl_download),
	.ioctl_index(ioctl_index),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_wait(ioctl_wait),

	.joy0(joy0), .joy1(joy1), .joy2(joy2), .joy3(joy3), .joy4(joy4), .joy5(joy5),
	.ana0(ana0), .ana1(ana1), .ana2(ana2), .ana3(ana3), .ana4(ana4), .ana5(ana5),
	.ps2_key(ps2_key),
	.ps2_mouse(ps2_mouse),
	.ps2_mouse_ext(ps2_mouse_ext),

	.img_mounted(img_mounted[0]),
	.img_readonly(img_readonly),
	.img_size(img_size),
	.sd_lba(sd_lba),
	.sd_rd(sd_rd),
	.sd_wr(sd_wr),
	.sd_ack(sd_ack[0]),
	.sd_buff_addr(sd_buff_addr),
	.sd_buff_dout(sd_buff_dout),
	.sd_buff_din(sd_buff_din),
	.sd_buff_wr(sd_buff_wr),
	.saving(saving),

	.disk_mounted(img_mounted[1]),
	.disk_lba(disk_lba),
	.disk_rd(disk_rd),
	.disk_wr(disk_wr),
	.disk_ack(sd_ack[1]),
	.disk_buff_din(disk_buff_din),
	.disk_active(disk_active),

	.sd_ready(sd_ready),
	.sd_start(sd_start),
	.sd_we(sd_we),
	.sd_addr(sd_addr),
	.sd_wdata(sd_wdata),
	.sd_rdata(sd_rdata),
	.sd_rword(sd_rword),
	.sd_busy(sd_busy),
	.sd_done(sd_done),

	.ce_pix(ce_pix),
	.R(R), .G(G), .B(B),
	.HSync(HSync), .VSync(VSync), .HBlank(HBlank), .VBlank(VBlank),

	.audio_l(AUDIO_L),
	.audio_r(AUDIO_R),

	.loaded(loaded),
	.running(running),
	.hires(hires)
);

mr_sdram sdram
(
	.clk(clk_sys),
	.reset(~pll_locked),
	.ready(sd_ready),
	.start(sd_start),
	.we(sd_we),
	.addr(sd_addr),
	.wdata(sd_wdata),
	.rdata(sd_rdata),
	.rword(sd_rword),
	.busy(sd_busy),
	.done(sd_done),

	.SDRAM_CLK(SDRAM_CLK),
	.SDRAM_CKE(SDRAM_CKE),
	.SDRAM_A(SDRAM_A),
	.SDRAM_BA(SDRAM_BA),
	.SDRAM_DQ(SDRAM_DQ),
	.SDRAM_DQML(SDRAM_DQML),
	.SDRAM_DQMH(SDRAM_DQMH),
	.SDRAM_nCS(SDRAM_nCS),
	.SDRAM_nRAS(SDRAM_nRAS),
	.SDRAM_nCAS(SDRAM_nCAS),
	.SDRAM_nWE(SDRAM_nWE)
);

///////////////////////   VIDEO   ////////////////////////////////

wire [2:0] scale = status[5:3];
wire [2:0] sl = scale ? scale - 1'd1 : 3'd0;
assign VGA_SL = sl[1:0];

// The video path (video_mixer, the scandoubler and Hq2x) runs on clk_vid, at
// half the system clock: Hq2x can't meet timing at 100 MHz. The VDP's outputs
// change at the end of the clock where its ce_pix is high and then hold for 16
// system clocks (8 video clocks) in 320x240, or 4 (2 video clocks) in 640x480. vid_strobe is high for the 2 system clocks
// after that change, so exactly one clk_vid edge sees it, whichever system
// edge clk_vid's edges line up with; that edge takes the pixel into the video
// domain and raises ce_vid for one video clock. Both clocks come from one PLL,
// so these crossings are timed like any other path.
assign CLK_VIDEO = clk_vid;

reg  ce_pix_d = 1'b0, vid_strobe = 1'b0;
always @(posedge clk_sys) begin
	ce_pix_d   <= ce_pix;
	vid_strobe <= ce_pix | ce_pix_d;
end

reg        ce_vid = 1'b0;
reg  [7:0] R_v = 8'd0, G_v = 8'd0, B_v = 8'd0;
reg        HSync_v = 1'b0, VSync_v = 1'b0, HBlank_v = 1'b1, VBlank_v = 1'b1;
always @(posedge clk_vid) begin
	ce_vid <= vid_strobe;
	if (vid_strobe) begin
		R_v <= R;
		G_v <= G;
		B_v <= B;
		HSync_v <= HSync;
		VSync_v <= VSync;
		HBlank_v <= HBlank;
		VBlank_v <= VBlank;
	end
end

video_mixer #(.LINE_LENGTH(320), .GAMMA(1)) video_mixer
(
	.CLK_VIDEO(CLK_VIDEO),
	.CE_PIXEL(CE_PIXEL),
	.ce_pix(ce_vid),

	.scandoubler((scale || forced_scandoubler) && !hires),	// 640x480 is already 31 kHz
	.hq2x(scale == 1 && !hires),
	.gamma_bus(gamma_bus),

	.R(R_v),
	.G(G_v),
	.B(B_v),

	.HSync(HSync_v),
	.VSync(VSync_v),
	.HBlank(HBlank_v),
	.VBlank(VBlank_v),

	.HDMI_FREEZE(1'b0),
	.freeze_sync(),

	.VGA_R(VGA_R),
	.VGA_G(VGA_G),
	.VGA_B(VGA_B),
	.VGA_VS(VGA_VS),
	.VGA_HS(VGA_HS),
	.VGA_DE(VGA_DE)
);

// HDMI size: 640x480 is shown at the largest whole multiple that fits the
// screen (2x at 1080p), unless the OSD says to fit it to the screen's height.
// 320x240 always fits the height. Only the Original aspect ratio is affected:
// video_freak passes the others through, and also 4:3 when the screen is
// smaller than the picture. Nothing is cropped, so its VGA_DE isn't needed.
video_freak video_freak
(
	.CLK_VIDEO(CLK_VIDEO),
	.CE_PIXEL(CE_PIXEL),
	.VGA_VS(VGA_VS),
	.HDMI_WIDTH(HDMI_WIDTH),
	.HDMI_HEIGHT(HDMI_HEIGHT),
	.VGA_DE(),
	.VIDEO_ARX(VIDEO_ARX),
	.VIDEO_ARY(VIDEO_ARY),

	.VGA_DE_IN(VGA_DE),
	.ARX(arx),
	.ARY(ary),
	.CROP_SIZE(12'd0),
	.CROP_OFF(5'd0),
	.SCALE((hires && !status[6]) ? 3'd4 : 3'd0)	// 4: whole multiples both ways
);

// LED: on while a program is running
assign LED_USER = running;

// Open the OSD when the core starts with no program loaded, the way the NES
// core does: 1 second after reset, press the OSD button for 0.2 seconds.
// Main opens the menu when the button is released (holding it for 3 seconds
// or more would do something else).
reg [26:0] osd_timer = 27'd0;
always @(posedge clk_sys) begin
	osd_btn <= 1'b0;
	if (RESET) osd_timer <= 27'd0;
	else if (osd_timer != 27'd120_000_000) begin
		osd_timer <= osd_timer + 27'd1;
		if (osd_timer >= 27'd100_000_000) osd_btn <= ~loaded;
	end
end

endmodule
