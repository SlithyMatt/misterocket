# misterocket
Original Rocket88-based gaming core for the MiSTer

MiSTeRocket is a bare-metal game console core for the MiSTer (DE10-Nano) built around the [ROCKET88](https://github.com/SlithyMatt/rocket88) 8-bit CPU. It has no boot ROM and no resident OS. Each program is loaded from the OSD into memory at a fixed address, execution begins at CPU address $0000, and the program brings its own kernel.

Planned hardware: 32 MB of banked SDRAM, a tile/sprite video processor with 240p and 480p modes, 16-voice PSG + 8-voice FM + 8-channel PCM stereo audio, DMA, up to 6 controllers plus keyboard and mouse, and save data backed by the SD card.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the draft design.

## Getting the Source
The ROCKET88 CPU is included as a git submodule in `rtl/rocket88`. Clone with:
```
git clone --recursive https://github.com/SlithyMatt/misterocket.git
```
or, in an existing clone, run `git submodule update --init`.
