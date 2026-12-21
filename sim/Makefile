# MiSTeRocket simulation (Icarus Verilog)
#
#   make          run both testbenches
#   make core     tb_core: the core test program (sim/test_prog.asm)
#   make hello    tb_hello: the Hello, World! demo (demo/hello.asm)
#   make bringup  tb_bringup: the bring-up test (demo/bringup.asm)
#   make top      tb_top: the whole emu module from power-on (video output,
#                 SDRAM self-test), with stand-ins for hps_io and video_mixer
#   make vdp      tb_vdp: the VDP alone, every pixel of frames in both modes
#                 against a reference model (tiles, bitmaps, sprites)
#   make video    tb_video: the video demo (demo/video.asm): the sky gradient,
#                 the rocket, and switching to 640x480 and back
#   make apu      tb_apu: the APU alone, every output sample against a
#                 reference model (PSG, PCM, mixer), and the FM
#   make audio    tb_audio: the sound demo (demo/audio.asm) on the whole core;
#                 writes its output to audio.raw
#   make p4       tb_p4: DMA, Save RAM and its save file, the NMI timer and the
#                 mouse (sim/test_p4.asm)
#   make p5       tb_p5: the second DMA channel, the sprite multiplexer and the
#                 data disk (sim/test_p5.asm)
#   make system   tb_system: the system demo (demo/system.asm): Save RAM counts,
#                 the mouse cursor and the NMI clock
#   make stream   tb_stream: the streaming demo (demo/stream.asm): setting up
#                 a data file, streaming it, and the snow of 448 sprites
#   make reload   tb_reload: loading a program over one that runs the NMI
#                 timer (sim/reload_a.asm, sim/reload_b.asm)
#   make demo     assemble the demos into demo/*.R88 (not tracked in git)
#   make clean

R88 := ../rtl/rocket88
R88ASM := build/r88asm
CPU := $(R88)/verilog/Rocket88.v $(wildcard $(R88)/verilog/r88_*.v)
JT51 := $(wildcard ../rtl/jt51/hdl/jt51*.v)
RTL := ../rtl/mr_core.sv ../rtl/mr_vdp.sv ../rtl/mr_tdpram.sv ../rtl/mr_input.sv ../rtl/mr_sdram.sv ../rtl/mr_apu.sv ../rtl/mr_dma.sv ../rtl/mr_save.sv ../rtl/mr_disk.sv $(JT51)
HARNESS := harness.sv sdram_model.sv
INC := ../sdk/misterocket.inc
SDK := $(wildcard ../sdk/*.inc ../sdk/*.asm)

.PHONY: all core hello bringup top vdp video apu audio p4 p5 system stream reload demo clean
all: core hello

core: build/tb_core.vvp test_prog.mem
	vvp -n build/tb_core.vvp

hello: build/tb_hello.vvp build/hello.R88
	vvp -n build/tb_hello.vvp

demo: build/hello.R88 build/video.R88 build/audio.R88 build/system.R88 build/stream.R88 build/picture.R88 build/hires.R88
	cp build/hello.R88 build/video.R88 build/audio.R88 build/system.R88 build/stream.R88 build/picture.R88 build/hires.R88 ../demo/

build/picture.R88: ../demo/picture.asm ../demo/picture.pal ../demo/picture.pix $(SDK) $(R88ASM)
	$(R88ASM) -I ../sdk -o $@ ../demo/picture.asm

build/hires.R88: ../demo/hires.asm ../demo/hires.pal ../demo/hires.pix $(SDK) $(R88ASM)
	$(R88ASM) -I ../sdk -o $@ ../demo/hires.asm

$(R88ASM): $(R88)/tools/r88asm/r88asm.c
	mkdir -p build
	cc -std=c99 -O2 -o $@ $<

test_prog.mem: test_prog.asm $(INC) $(R88ASM)
	$(R88ASM) -f mem -o $@ -l build/test_prog.lst $(INC) test_prog.asm

p4: build/tb_p4.vvp test_p4.mem
	vvp -n build/tb_p4.vvp

test_p4.mem: test_p4.asm $(INC) $(R88ASM)
	$(R88ASM) -f mem -o $@ -l build/test_p4.lst $(INC) test_p4.asm

build/tb_p4.vvp: tb_p4.sv $(HARNESS) $(RTL) $(CPU)
	mkdir -p build
	iverilog -g2012 -DSIMULATION -s tb_p4 -o $@ tb_p4.sv $(HARNESS) $(RTL) $(CPU)

p5: build/tb_p5.vvp test_p5.mem
	vvp -n build/tb_p5.vvp

test_p5.mem: test_p5.asm $(INC) $(R88ASM)
	$(R88ASM) -f mem -o $@ -l build/test_p5.lst $(INC) test_p5.asm

build/tb_p5.vvp: tb_p5.sv $(HARNESS) $(RTL) $(CPU)
	mkdir -p build
	iverilog -g2012 -DSIMULATION -s tb_p5 -o $@ tb_p5.sv $(HARNESS) $(RTL) $(CPU)

system: build/tb_system.vvp build/system.R88
	vvp -n build/tb_system.vvp

build/system.R88: ../demo/system.asm $(SDK) $(R88ASM)
	$(R88ASM) -I ../sdk -o $@ -l build/system.lst ../demo/system.asm

build/tb_system.vvp: tb_system.sv $(HARNESS) $(RTL) $(CPU)
	mkdir -p build
	iverilog -g2012 -DSIMULATION -s tb_system -o $@ tb_system.sv $(HARNESS) $(RTL) $(CPU)

reload: build/tb_reload.vvp build/reload_a.R88 build/reload_b.R88
	vvp -n build/tb_reload.vvp

build/reload_a.R88: reload_a.asm $(INC) $(R88ASM)
	$(R88ASM) -o $@ $(INC) reload_a.asm

build/reload_b.R88: reload_b.asm $(INC) $(R88ASM)
	$(R88ASM) -o $@ $(INC) reload_b.asm

build/tb_reload.vvp: tb_reload.sv $(HARNESS) $(RTL) $(CPU)
	mkdir -p build
	iverilog -g2012 -DSIMULATION -s tb_reload -o $@ tb_reload.sv $(HARNESS) $(RTL) $(CPU)

stream: build/tb_stream.vvp build/stream.R88
	vvp -n build/tb_stream.vvp

build/stream.R88: ../demo/stream.asm $(SDK) $(R88ASM)
	$(R88ASM) -I ../sdk -o $@ -l build/stream.lst ../demo/stream.asm

build/tb_stream.vvp: tb_stream.sv $(HARNESS) $(RTL) $(CPU)
	mkdir -p build
	iverilog -g2012 -DSIMULATION -s tb_stream -o $@ tb_stream.sv $(HARNESS) $(RTL) $(CPU)

build/hello.R88: ../demo/hello.asm $(SDK) $(R88ASM)
	$(R88ASM) -I ../sdk -o $@ -l build/hello.lst ../demo/hello.asm

build/tb_core.vvp: tb_core.sv $(HARNESS) $(RTL) $(CPU)
	mkdir -p build
	iverilog -g2012 -DSIMULATION -s tb_core -o $@ tb_core.sv $(HARNESS) $(RTL) $(CPU)

bringup: build/tb_bringup.vvp build/bringup.R88
	vvp -n build/tb_bringup.vvp

top: build/tb_top.vvp
	vvp -n build/tb_top.vvp

vdp: build/tb_vdp.vvp
	vvp -n build/tb_vdp.vvp

build/tb_vdp.vvp: tb_vdp.sv ../rtl/mr_vdp.sv ../rtl/mr_tdpram.sv
	mkdir -p build
	iverilog -g2012 -DSIMULATION -s tb_vdp -o $@ tb_vdp.sv ../rtl/mr_vdp.sv ../rtl/mr_tdpram.sv

build/tb_top.vvp: tb_top.sv pll_sim.v top_stubs.sv sdram_model.sv ../sys/video_freak.sv ../sys/math.sv ../MiSTeRocket.sv $(RTL) $(CPU)
	mkdir -p build
	iverilog -g2012 -DSIMULATION -I.. -s tb_top -o $@ tb_top.sv pll_sim.v top_stubs.sv sdram_model.sv ../sys/video_freak.sv ../sys/math.sv ../MiSTeRocket.sv $(RTL) $(CPU)

build/bringup.R88: ../demo/bringup.asm $(INC) $(R88ASM)
	$(R88ASM) -o $@ -l build/bringup.lst $(INC) ../demo/bringup.asm

build/tb_bringup.vvp: tb_bringup.sv $(HARNESS) $(RTL) $(CPU)
	mkdir -p build
	iverilog -g2012 -DSIMULATION -s tb_bringup -o $@ tb_bringup.sv $(HARNESS) $(RTL) $(CPU)

build/tb_hello.vvp: tb_hello.sv $(HARNESS) $(RTL) $(CPU)
	mkdir -p build
	iverilog -g2012 -DSIMULATION -s tb_hello -o $@ tb_hello.sv $(HARNESS) $(RTL) $(CPU)

video: build/tb_video.vvp build/video.R88
	vvp -n build/tb_video.vvp

build/video.R88: ../demo/video.asm $(SDK) $(R88ASM)
	$(R88ASM) -I ../sdk -o $@ -l build/video.lst ../demo/video.asm

build/tb_video.vvp: tb_video.sv $(HARNESS) $(RTL) $(CPU)
	mkdir -p build
	iverilog -g2012 -DSIMULATION -s tb_video -o $@ tb_video.sv $(HARNESS) $(RTL) $(CPU)

apu: build/tb_apu.vvp
	vvp -n build/tb_apu.vvp

build/tb_apu.vvp: tb_apu.sv ../rtl/mr_apu.sv $(JT51)
	mkdir -p build
	iverilog -g2012 -DSIMULATION -s tb_apu -o $@ tb_apu.sv ../rtl/mr_apu.sv $(JT51)

audio: build/tb_audio.vvp build/audio.R88
	vvp -n build/tb_audio.vvp

build/audio.R88: ../demo/audio.asm $(SDK) $(R88ASM)
	$(R88ASM) -I ../sdk -o $@ -l build/audio.lst ../demo/audio.asm

build/tb_audio.vvp: tb_audio.sv $(HARNESS) $(RTL) $(CPU)
	mkdir -p build
	iverilog -g2012 -DSIMULATION -s tb_audio -o $@ tb_audio.sv $(HARNESS) $(RTL) $(CPU)

clean:
	rm -rf build test_prog.mem test_p4.mem test_p5.mem frame.ppm hello.ppm video.ppm video_hires.ppm system.ppm stream.ppm audio.raw jt51.raw
