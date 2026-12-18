"""Test the SDK: assemble tests/sdk_test.asm, run it on the emulator, and
check the results it leaves in Save RAM, the data disk and the picture.

    python3 sdk/tests/run.py

Builds the assembler (rtl/rocket88/tools/r88asm) and the emulator (emu) if
they aren't built.
"""
import os
import struct
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SDK = os.path.dirname(HERE)
ROOT = os.path.dirname(SDK)
ASM_DIR = os.path.join(ROOT, "rtl", "rocket88", "tools", "r88asm")
ASM = os.path.join(ASM_DIR, "r88asm")
EMU = os.path.join(ROOT, "emu", "mremu")
OUT = os.path.join(HERE, "out")

failures = []
passed = 0


def check(cond, what):
    global passed
    if cond:
        passed += 1
    else:
        failures.append(what)


def build():
    for path, d in ((ASM, ASM_DIR), (EMU, os.path.join(ROOT, "emu"))):
        if not os.path.exists(path):
            subprocess.run(["make", "-C", d], check=True, capture_output=True)


# Keys and buttons sent while the program runs its input loop (frames ~13-103)
EVENTS = [
    "30,key,1c", "32,keyup,1c",                                 # a
    "34,key,12", "36,key,1c", "38,keyup,1c", "40,keyup,12",     # Shift a: A
    "42,key,16", "44,keyup,16",                                 # 1
    "46,key,174", "48,keyup,174",                               # right arrow (E0 74)
    "50,key,58", "52,keyup,58", "54,key,1c", "56,keyup,1c",     # Caps Lock, a: A
    "58,key,58", "60,keyup,58",                                 # Caps Lock off
    "62,key,14", "64,key,21", "66,keyup,21", "68,keyup,14",     # Ctrl c: 3
    "70,joy0,10", "74,joy0,800", "78,joy0,0",                   # A, then Start, then none
    "80,key,22",                                                # x, held to the end
    "82,mousex,64", "82,mousey,32",                             # mouse to 100, 50
    "84,mousex,FE0C", "86,mousey,3E8",                          # 500 left, 1000 down
    "88,mousebtn,1",
]
KEYS = [ord("a"), ord("A"), ord("1"), 0x83, ord("A"), 3, ord("x")]


def main():
    build()
    os.makedirs(OUT, exist_ok=True)
    prog = os.path.join(OUT, "sdk_test.R88")
    res = subprocess.run([ASM, "-I", SDK, "-o", prog, "-l", os.path.join(OUT, "sdk_test.lst"),
                          os.path.join(HERE, "sdk_test.asm")], capture_output=True, text=True)
    if res.returncode:
        sys.exit("assembly failed:\n" + res.stderr)

    disk = os.path.join(OUT, "test.DAT")
    with open(disk, "wb") as f:
        for block in range(8):
            f.write(bytes(((block * 37 + i) & 0xFF) for i in range(512)))
    save = os.path.join(OUT, "sdk_test.sav")
    if os.path.exists(save):
        os.remove(save)
    shot = os.path.join(OUT, "sdk_test.ppm")
    wav = os.path.join(OUT, "sdk_test.wav")
    args = [EMU, "--headless", "--frames", "150", "-d", disk, "-s", save, "--screenshot", shot,
            "--wav", wav]
    for e in EVENTS:
        args += ["--event", e]
    subprocess.run(args + [prog], check=True)

    with open(save, "rb") as f:
        sav = f.read()
    check(len(sav) == 32768, "the save file is 32 KB")
    check(sav[:4] == b"SDKT", "save_format put the signature at the start of Save RAM")
    r = sav[0x100:0x300]

    def w(o):
        return struct.unpack_from("<H", r, o)[0]

    def expect(offset, values, what):
        got = list(r[offset:offset + len(values)])
        check(got == list(values), "%s: expected %s, got %s" % (
            what, " ".join("%02X" % v for v in values), " ".join("%02X" % v for v in got)))

    def expect16(offset, value, what):
        check(w(offset) == value, "%s: expected %d, got %d" % (what, value, w(offset)))

    # math
    expect16(0x00, 600, "mul8 200 * 3")
    expect16(0x02, 65025, "mul8 255 * 255")
    expect16(0x04, 1234 * 5678 & 0xFFFF, "mul16 1234 * 5678, low")
    expect16(0x06, 1234 * 5678 >> 16, "mul16 1234 * 5678, high")
    expect16(0x08, 0x0001, "mul16 $FFFF * $FFFF, low")
    expect16(0x0A, 0xFFFE, "mul16 $FFFF * $FFFF, high")
    expect16(0x0C, 50000 // 7, "div16 50000 / 7")
    expect16(0x0E, 50000 % 7, "div16 50000 % 7")
    expect16(0x10, 1, "div16 65535 / 40000")
    expect16(0x12, 65535 % 40000, "div16 65535 % 40000")
    expect16(0x14, 1, "div16 65000 / 33000")
    expect16(0x16, 65000 % 33000, "div16 65000 % 33000")
    expect(0x18, [1], "div16 by 0 sets carry")
    expect(0x19, [28, 4], "div8 200 / 7")
    expect(0x1B, [1], "div8 by 0 sets carry")
    check(r[0x1C] == 9 and r[0x1D] == 0, "rand_below 10: from 0 to 9 in 100 tries (got %d-%d)" % (r[0x1D], r[0x1C]))
    check(w(0x1E) != 0, "sdk_rand is not 0")
    # notes
    expect(0x20, [0x4A, 0x40, 0x4E, 0x00, 0x7E], "fm_kc 69, 61, 72, 13, 108")
    expect16(0x26, 590, "psg_note 69 (A440)")
    expect16(0x28, 16836, "psg_note 127")
    expect16(0x2A, 295, "psg_note 57 (A220)")
    # memory
    expect(0x30, b"ABCDEFGHIJ", "mem_copy")
    expect(0x3A, b"zzzz", "mem_fill")
    expect(0x40, b"0101234589", "mem_copy, overlapping, destination after the source")
    expect(0x50, b"2345676789", "mem_copy, overlapping, destination before the source")
    expect(0x60, b"ABCDqqqHIJ", "vram_write, vram_fill and phys_copy at VRAM $10000")
    expect(0x180, b"0123www789", "vram_write and vram_fill at VRAM $30000")
    expect(0x190, b"ABCDqqqHIJ", "VRAM $10000 is separate from $30000")
    # video
    expect(0x70, [1, 2, 3, 0], "pal_set")
    expect(0x78, [0x23, 0x01, 0x45, 0x00, 0xBC, 0x0A, 0x15, 0x8A], "spr_set")
    expect(0x80, [0x07, 0x00, 0x08, 0x00, 0xBC, 0x0A, 0x15, 0x0A], "spr_move and spr_hide")
    # text: "Hi", 12345, AF at row 2, column 3, color 15
    tiles = [ord(ch) - 0x20 for ch in "Hi12345AF"]
    expect(0x90, sum(([t, 0xF0] for t in tiles), []), "text_print, text_dec16, text_hex8 map entries")
    # Save RAM
    expect(0xA8, [1, 0], "save_check before and after save_format")
    # interrupts
    expect(0xB0, [10], "wait_frames 10")
    check(9 <= r[0xB1] <= 11, "raster handler ran once a frame (%d in 10 frames)" % r[0xB1])
    check(160 <= w(0xB2) <= 172, "NMI every ms: about 167 in 10 frames (got %d)" % w(0xB2))
    expect(0xB4, [1], "irq_set with no handler disables the source, keeps the frame")
    # input
    expect(0xBE, [0x10], "joy_pressed saw A")
    expect(0xBD, [0x08], "joy_released saw Start")
    expect(0xBF, [len(KEYS)], "keys from key_get")
    expect(0xC0, KEYS, "key_get: a, Shift a, 1, right arrow, Caps Lock a, Ctrl c")
    expect(0x100, [1, 0, 0], "key_held: x held, a and the right arrow released")
    check(r[0x160] == 100, "mouse_x followed the mouse to 100 (largest seen %d)" % r[0x160])
    expect(0x161, [0, 0, 239, 0], "mouse_x and mouse_y kept on the screen")
    expect(0x165, [1, 1, 0], "mouse_pressed, mouse_btn; kbd_mods 0 at the end")
    expect(0x168, [11], "key_presses counts every press, Shift, Ctrl and Caps Lock too")
    expect(0x169, [100], "mouse_dx: the movement in a frame")
    expect(0x170, sum(([ord(ch) - 0x20, 0xF0] for ch in "   42  0"), []), "text_dec16w pads to the width")
    # sound
    expect(0x104, [0x34, 0x12, 0xC5, 2, 0x40], "psg_set")
    expect(0x109, [0x02, 0x01, 0], "psg_freq, psg_off")
    letters = struct.unpack_from("<H", r, 0x110)[0]
    expect(0x112, [0, 100, 0, 0, 5, 0, 0, 0x00, 0x08, 10, 20, 0x03], "pcm_play's registers (playing, repeat)")
    check(letters > 0x100, "pcm_play's start address")
    expect(0x11E, [0], "pcm_stop")
    expect(0x150, [1, 0x10, 0], "fm_write: timer A's flag and IRQ_STATUS, then reset")
    # video
    expect(0x120, [0x12, 0x03, 0x00, 0x40, 0x01, 0x00, 0x20, 0x00, 0x23, 0x01, 0x56, 0x04, 0x10, 0x20, 0x01],
           "layer_set, layer_scroll")
    expect(0x134, [0x8E, 0x0E, 0x04], "layer_on, layer_off, sprites_on, vid_hires, sprites_off")
    expect(0x140, [10, 20, 30, 0, 40, 50, 60, 0, 70, 80, 90, 0], "pal_load")

    # the FM note sounds while the input loop runs
    with open(wav, "rb") as f:
        wd = f.read()
    samples = struct.unpack("<%dh" % ((len(wd) - 44) // 2), wd[44:])
    mid = samples[2 * 48828 * 2 // 2:2 * 48828 * 2 // 2 + 9000]      # 1 s in: the note is on
    end = samples[-9000:]                                           # after fm_off and its release
    check(max(abs(x) for x in mid) > 2000, "fm_patch and fm_note: the bell sounds (peak %d)"
          % max(abs(x) for x in mid))
    check(max(abs(x) for x in end) < 200, "fm_off: silence at the end (peak %d)" % max(abs(x) for x in end))

    # data disk
    expect(0xD8, [1], "DISK_STATUS: mounted, writable")
    expect(0xD0, [(37 + i) & 0xFF for i in range(4)], "disk_read block 1 into buffer block 3")
    expect(0xD9, [0, 0, 1], "disk_read and disk_write succeed; a read past the end fails")
    with open(disk, "rb") as f:
        data = f.read()
    check(data[1024:1536] == data[512:1024], "disk_write wrote block 1's data to block 2")

    # the picture: "SDK test" in white on the bottom line, nothing above it there
    with open(shot, "rb") as f:
        d = f.read()
    p = d.split(b"\n", 3)
    width = int(p[1].split()[0])
    px = p[3]
    white = sum(1 for y in range(232, 240) for x in range(0, 64)
                if px[(y * width + x) * 3:(y * width + x) * 3 + 3] == b"\xff\xff\xff")
    check(white > 40, "text is drawn on the screen (%d white pixels)" % white)

    for f in failures:
        print("FAIL " + f)
    if failures:
        print("%d of %d checks FAILED" % (len(failures), len(failures) + passed))
        sys.exit(1)
    print("PASS: all %d checks passed" % passed)


if __name__ == "__main__":
    main()
