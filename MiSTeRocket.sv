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

// Audio arrives in phase 3
assign AUDIO_S = 1;
assign AUDIO_L = 0;
assign AUDIO_R = 0;
assign AUDIO_MIX = 0;

assign LED_DISK = 0;
assign LED_POWER = 0;
assign BUTTONS = 0;

//////////////////////////////////////////////////////////////////

wire         clk_sys;			// 100 MHz
wire [127:0] status;

wire [1:0] ar = status[122:121];

assign VIDEO_ARX = (!ar) ? 12'd4 : (ar - 1'd1);
assign VIDEO_ARY = (!ar) ? 12'd3 : 12'd0;

`include "build_id.v"
localparam CONF_STR = {
	"MiSTeRocket;;",
	"-;",
	"F1,R88,Load Program;",
	"-;",
	"O[122:121],Aspect ratio,Original,Full Screen,[ARC1],[ARC2];",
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
wire  [21:0] gamma_bus;

wire [31:0] joy0, joy1, joy2, joy3, joy4, joy5;
wire [15:0] ana0, ana1, ana2, ana3, ana4, ana5;

wire        ioctl_download;
wire [15:0] ioctl_index;
wire        ioctl_wr;
wire [26:0] ioctl_addr;
wire  [7:0] ioctl_dout;
wire        ioctl_wait;

hps_io #(.CONF_STR(CONF_STR)) hps_io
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
	.locked(pll_locked)
);

wire reset = RESET | status[0] | buttons[1];

///////////////////////   CORE   /////////////////////////////////

wire        sd_ready, sd_start, sd_we, sd_busy, sd_done;
wire [24:0] sd_addr;
wire  [7:0] sd_wdata, sd_rdata;

wire        ce_pix, HSync, VSync, HBlank, VBlank;
wire  [7:0] R, G, B;
wire        loaded, running;

mr_core core
(
	.clk(clk_sys),
	.reset(reset),

	.ioctl_download(ioctl_download),
	.ioctl_index(ioctl_index),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_wait(ioctl_wait),

	.joy0(joy0), .joy1(joy1), .joy2(joy2), .joy3(joy3), .joy4(joy4), .joy5(joy5),
	.ana0(ana0), .ana1(ana1), .ana2(ana2), .ana3(ana3), .ana4(ana4), .ana5(ana5),
	.ps2_key(ps2_key),

	.sd_ready(sd_ready),
	.sd_start(sd_start),
	.sd_we(sd_we),
	.sd_addr(sd_addr),
	.sd_wdata(sd_wdata),
	.sd_rdata(sd_rdata),
	.sd_busy(sd_busy),
	.sd_done(sd_done),

	.ce_pix(ce_pix),
	.R(R), .G(G), .B(B),
	.HSync(HSync), .VSync(VSync), .HBlank(HBlank), .VBlank(VBlank),

	.loaded(loaded),
	.running(running)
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

assign CLK_VIDEO = clk_sys;

video_mixer #(.LINE_LENGTH(320), .GAMMA(1)) video_mixer
(
	.CLK_VIDEO(CLK_VIDEO),
	.CE_PIXEL(CE_PIXEL),
	.ce_pix(ce_pix),

	.scandoubler(scale || forced_scandoubler),
	.hq2x(scale == 1),
	.gamma_bus(gamma_bus),

	.R(R),
	.G(G),
	.B(B),

	.HSync(HSync),
	.VSync(VSync),
	.HBlank(HBlank),
	.VBlank(VBlank),

	.HDMI_FREEZE(1'b0),
	.freeze_sync(),

	.VGA_R(VGA_R),
	.VGA_G(VGA_G),
	.VGA_B(VGA_B),
	.VGA_VS(VGA_VS),
	.VGA_HS(VGA_HS),
	.VGA_DE(VGA_DE)
);

// LED: on while a program is running
assign LED_USER = running;

endmodule
