// Simulation stand-ins for the framework modules that tb_top doesn't need, or
// that ModelSim can't compile (the framework's files use names before they
// declare them, which Quartus accepts):
//   hps_io       idle HPS: no download, status 0, no input, no SD image
//   video_mixer  no scandoubler: registers the core's video on ce_pix, the
//                way the real mixer does with the scandoubler off
module hps_io #(parameter CONF_STR = "", WIDE = 0, VDNUM = 1) (
	input              clk_sys,
	inout       [45:0] HPS_BUS,
	output      [35:0] EXT_BUS,
	output      [21:0] gamma_bus,
	output             forced_scandoubler,
	output      [31:0] buttons,
	output     [127:0] status,
	input       [15:0] status_menumask,
	output      [31:0] joystick_0, joystick_1, joystick_2, joystick_3, joystick_4, joystick_5,
	output      [15:0] joystick_l_analog_0, joystick_l_analog_1, joystick_l_analog_2,
	output      [15:0] joystick_l_analog_3, joystick_l_analog_4, joystick_l_analog_5,
	output      [10:0] ps2_key,
	output      [24:0] ps2_mouse,
	output      [15:0] ps2_mouse_ext,
	output [VDNUM-1:0] img_mounted,
	output             img_readonly,
	output      [63:0] img_size,
	input       [31:0] sd_lba[VDNUM],
	input        [5:0] sd_blk_cnt[VDNUM],
	input  [VDNUM-1:0] sd_rd,
	input  [VDNUM-1:0] sd_wr,
	output [VDNUM-1:0] sd_ack,
	output       [8:0] sd_buff_addr,
	output       [7:0] sd_buff_dout,
	input        [7:0] sd_buff_din[VDNUM],
	output             sd_buff_wr,
	output             ioctl_download,
	output      [15:0] ioctl_index,
	output             ioctl_wr,
	output      [26:0] ioctl_addr,
	output       [7:0] ioctl_dout,
	input              ioctl_wait
);
	assign EXT_BUS = 36'd0;
	assign gamma_bus = 22'd0;
	assign forced_scandoubler = 1'b0;
	assign buttons = 32'd0;
	assign status = 128'd0;
	assign {joystick_0, joystick_1, joystick_2, joystick_3, joystick_4, joystick_5} = 192'd0;
	assign {joystick_l_analog_0, joystick_l_analog_1, joystick_l_analog_2} = 48'd0;
	assign {joystick_l_analog_3, joystick_l_analog_4, joystick_l_analog_5} = 48'd0;
	assign ps2_key = 11'd0;
	assign ps2_mouse = 25'd0;
	assign ps2_mouse_ext = 16'd0;
	assign img_mounted = '0;
	assign {img_readonly, img_size} = 65'd0;
	assign sd_ack = '0;
	assign {sd_buff_addr, sd_buff_dout, sd_buff_wr} = 18'd0;
	assign ioctl_download = 1'b0;
	assign ioctl_index = 16'd0;
	assign ioctl_wr = 1'b0;
	assign ioctl_addr = 27'd0;
	assign ioctl_dout = 8'd0;
endmodule

module video_mixer #(parameter LINE_LENGTH = 768, HALF_DEPTH = 0, GAMMA = 0) (
	input            CLK_VIDEO,
	output reg       CE_PIXEL = 1'b0,
	input            ce_pix,
	input            scandoubler,
	input            hq2x,
	inout     [21:0] gamma_bus,
	input      [7:0] R, G, B,
	input            HSync, VSync, HBlank, VBlank,
	input            HDMI_FREEZE,
	output           freeze_sync,
	output reg [7:0] VGA_R = 8'd0, VGA_G = 8'd0, VGA_B = 8'd0,
	output reg       VGA_VS = 1'b0, VGA_HS = 1'b0, VGA_DE = 1'b0
);
	assign freeze_sync = 1'b0;
	always @(posedge CLK_VIDEO) begin
		CE_PIXEL <= ce_pix;
		if (ce_pix) begin
			{VGA_R, VGA_G, VGA_B} <= {R, G, B};
			VGA_HS <= HSync;
			VGA_VS <= VSync;
			VGA_DE <= ~(HBlank | VBlank);
		end
	end
endmodule
