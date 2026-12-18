MiSTeRocket @VERSION@
=======================

A MiSTer FPGA core for the ROCKET88 8-bit CPU. It runs bare-metal programs
(.R88 files) with no OS. Each program gets all of the machine's memory, video
and sound. This bundle has the core, an emulator, the assembly and C SDKs, examples
and the documentation.

Source code: https://github.com/SlithyMatt/misterocket

Contents
--------
core/@RBF@   The core
emulator/windows/               mremu.exe and SDL2.dll, for Windows (64-bit)
emulator/macos/                 mremu and libSDL2-2.0.0.dylib, for macOS 15 or later on Apple Silicon
emulator/linux/                 mremu, for Linux (x86-64, glibc 2.35 or later)
sdk/                            The SDK: library, include files and template.asm
sdk/c/                          C SDK from r88-backends v1.0-beta.4: headers, library and source
sdk/r88asm/                     The r88asm assembler: source, Makefile and README
sdk/r88asm/bin-macos/r88asm     r88asm, built for macOS 15 or later on Apple Silicon
sdk/r88asm/bin-windows/r88asm.exe  r88asm, built for Windows (64-bit)
sdk/r88asm/bin-linux/r88asm     r88asm, built for Linux (x86-64, statically linked)
demos/klondike.R88              Klondike solitaire, built
demos/klondike/                 Klondike's source
demos/picture.R88               A full-screen picture in 256 colors, built
demos/picture/                  The picture demo's source and data
demos/hires.R88                 A 640x480 picture in 16 colors, built
demos/hires/                    The 640x480 picture demo's source and data
demos/starfall/                 Starfall C example and benchmark header
docs/                           The READMEs and docs of MiSTeRocket and jt51, as PDFs. Start with docs/README.pdf
docs/ROCKET88_Datasheet.pdf     The ROCKET88 CPU's datasheet: all of its docs (instruction set, assembler) in one PDF
docs/sdk/C_API.pdf              The C SDK API reference
licenses/                       Licenses for the core, ROCKET88, jt51, Nuked-OPM and SDL2

On a MiSTer
-----------
1. Copy core/@RBF@ to the SD card's _Console folder.
2. Copy the .R88 programs to games/MiSTeRocket.
3. Load the core, then load a program from the OSD.
   Save files go in saves/MiSTeRocket.

The emulator
------------
Windows: keep SDL2.dll in the same folder as mremu.exe. mremu.exe won't run without it.

   mremu.exe ..\..\demos\klondike.R88

macOS: keep libSDL2-2.0.0.dylib in the same folder as mremu. The binaries
aren't notarized. If macOS blocks them, run this in the bundle folder:

   xattr -dr com.apple.quarantine emulator/macos sdk/r88asm/bin-macos
   emulator/macos/mremu demos/klondike.R88

Linux (x86-64): mremu has SDL2 built in, and needs glibc 2.35 or later
(Ubuntu 22.04, Debian 12, Fedora 36 or newer):

   emulator/linux/mremu demos/klondike.R88

Other platforms: build from source with gcc and SDL2 (see docs/emu/README.pdf).

Emulator keys: F9-F12 belong to the emulator. With no gamepad
connected, the keyboard acts as the controller. All options are in docs/emu/README.pdf.

Building programs
-----------------
From the bundle folder:

   sdk/r88asm/bin-macos/r88asm -I sdk -o demos/klondike.R88 demos/klondike/klondike.asm
   sdk/r88asm/bin-macos/r88asm -I sdk -o demos/picture.R88 demos/picture/picture.asm
   sdk/r88asm/bin-macos/r88asm -I sdk -o demos/hires.R88 demos/hires/hires.asm

On Windows, use sdk\r88asm\bin-windows\r88asm.exe the same way:

   sdk\r88asm\bin-windows\r88asm.exe -I sdk -o demos\klondike.R88 demos\klondike\klondike.asm

On Linux, use sdk/r88asm/bin-linux/r88asm the same way as on macOS.

On other platforms, build r88asm first: run "make" in sdk/r88asm, or compile
r88asm.c with any C99 compiler (gcc -O2 -o r88asm r88asm.c). Start a new
program from sdk/template.asm. See docs/sdk/README.pdf for the SDK and
docs/ROCKET88_Datasheet.pdf for the instruction set and the assembler.

For C, install a beta 4 compiler toolchain separately from
https://github.com/SlithyMatt/r88-backends/releases/tag/v1.0-beta.4.
The toolchains include the C SDK and link it by default. To use this bundle's
copy explicitly, from the bundle folder:

   r88-elf-gcc -O2 -Isdk/c/include -Lsdk/c/lib -o starfall.elf demos/starfall/starfall.c
   r88-elf-objcopy -O binary starfall.elf starfall.R88

See docs/sdk/C_API.pdf for C usage.

demos/picture/make_picture.py makes the picture's palette and pixels
(picture.pal, picture.pix) from any image, and with --hires, the 640x480
demo's (hires.pal, hires.pix): give it the image and the output's name, such
as demos/hires/hires. It needs Python 3 and Pillow.
