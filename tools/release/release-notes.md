MiSTeRocket is a MiSTer FPGA core for the ROCKET88 8-bit CPU. It runs bare-metal programs (`.R88`) with no OS. This release includes the core, an emulator for Windows, macOS and Linux, the assembly SDK with the r88asm assembler, the C SDK and Starfall source from r88-backends v1.0-beta.2, demos and documentation as PDFs. C compiler toolchains are available separately from [r88-backends](https://github.com/SlithyMatt/r88-backends/releases/tag/v1.0-beta.2).

## Downloads
| File | What it is |
|---|---|
| **MiSTeRocket-@TAG@.zip** | Everything below, plus the SDK, r88asm, the demos (built, with source and data), and the docs as PDFs. Read `README.txt` first. |
| **@RBF@** | The core. Copy it to `_Console` on the SD card, and copy `.R88` programs to `games/MiSTeRocket`. |
| **mremu-windows.zip** | The emulator for Windows (64-bit): `mremu.exe` and `SDL2.dll`. **SDL2.dll is required:** keep it in the same folder as `mremu.exe`. |
| **mremu-macos.zip** | The emulator for macOS 15 or later on Apple Silicon. It includes `libSDL2-2.0.0.dylib`, which must stay beside `mremu`. |
| **mremu-linux.zip** | The emulator for Linux (x86-64), with SDL2 built in. Needs glibc 2.35 or later (Ubuntu 22.04, Debian 12, Fedora 36 or newer). |

## Notes
- **Windows:** `mremu.exe` won't start without `SDL2.dll` in its folder.
- **macOS:** the binaries aren't notarized. If macOS blocks them, run `xattr -dr com.apple.quarantine emulator/macos sdk/r88asm/bin-macos` in the bundle folder (or `xattr -dr com.apple.quarantine mremu-macos` on the unzipped mremu-macos.zip).
- **r88asm** is in the bundle, built for Windows, macOS and Linux (`sdk/r88asm/bin-*`). On other platforms, compile `sdk/r88asm/r88asm.c` with any C99 compiler (`make` in `sdk/r88asm`).
- In the emulator, F9–F12 are reserved for the emulator. With no gamepad connected, the keyboard acts as the controller.
